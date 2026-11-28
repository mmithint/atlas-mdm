/* =====================================================================
   app.fn_field_cascade_levels  APP-7a (decision D-107, DA-47; 09 section 2.1 FIELD_CASCADE_LEVELS)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.

   The Field view's location cascade, read from the setting FIELD_CASCADE_LEVELS ("BU=L1;SUB_ASSET=L2;FACILITY=D3;WELL=D5").
   One row per part: part (BU, SUB_ASSET, FACILITY, WELL), kind (L = the values of the FLOC column level<n>_id; D = the
   FLOCs at hierarchy depth n; P = the FLOC's profit centre, written "PC", n = 0, allowed for BU and SUB_ASSET only;
   D-111), n (1 to 7). A part the setting does not give, or gives badly, takes its default (the values above, [INFERRED]
   from the seed count K5). Since seed 0118 the setting is BU=L1;SUB_ASSET=PC;FACILITY=D3;WELL=D5 (counts K8, K9). The order of the parts is fixed: BU, SUB_ASSET, then FACILITY or WELL.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_field_cascade_levels ()
RETURNS TABLE
AS
RETURN
WITH given AS
(
    SELECT UPPER(LTRIM(RTRIM(LEFT(p.value, CHARINDEX(N'=', p.value) - 1)))) AS part,
           UPPER(LTRIM(RTRIM(SUBSTRING(p.value, CHARINDEX(N'=', p.value) + 1, 10)))) AS spec
    FROM app.app_setting AS s
    CROSS APPLY STRING_SPLIT(s.setting_value, N';') AS p
    WHERE s.setting_key = N'FIELD_CASCADE_LEVELS' AND CHARINDEX(N'=', p.value) > 1
),
parsed AS
(
    SELECT g.part, LEFT(g.spec, 1) AS kind, CASE WHEN g.spec = N'PC' THEN 0 ELSE TRY_CAST(SUBSTRING(g.spec, 2, 2) AS int) END AS n
    FROM given AS g
    WHERE LEFT(g.spec, 1) IN (N'L', N'D') OR g.spec = N'PC'
)
SELECT CAST(d.part AS nvarchar(20)) AS part,
       CAST(COALESCE(p.kind, d.kind) AS nvarchar(1)) AS kind,
       CAST(COALESCE(p.n, d.n) AS int) AS n,
       d.seq
FROM (VALUES (N'BU', N'L', 1, 1), (N'SUB_ASSET', N'L', 2, 2), (N'FACILITY', N'D', 3, 3), (N'WELL', N'D', 5, 3)) AS d (part, kind, n, seq)
OUTER APPLY (SELECT TOP (1) x.kind, x.n FROM parsed AS x
             WHERE x.part = d.part AND ((x.kind = N'P' AND d.part IN (N'BU', N'SUB_ASSET')) OR x.n BETWEEN 1 AND 7)) AS p;
