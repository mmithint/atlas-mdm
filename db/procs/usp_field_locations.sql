/* =====================================================================
   app.usp_field_locations      APP-7a Field view, FV-02 (the manual cascade; decisions D-107, D-111, DA-47)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql (F1)

   One list of the cascade: Business Unit -> Sub Asset -> Facility (or Well). Which FLOC value each part is comes from
   app.fn_field_cascade_levels (setting FIELD_CASCADE_LEVELS; since seed 0118 BU=L1;SUB_ASSET=PC;FACILITY=D3;WELL=D5):
     kind L, level n   the distinct values of level<n>_id of the FLOCs that pass the parent filters
     kind P            the distinct profit centres (profit_center, label profit_center_name) of those FLOCs
     kind D, depth n   the FLOCs at hierarchy depth n that pass the parent filters
   Parent filters: SUB_ASSET needs @bu; FACILITY and WELL need @sub_asset (and @bu when given). A parent value is matched
   against the same FLOC value of the parent's part (its level column, or its profit centre). Deleted FLOCs are left out.
   @all = 0 (default, D-111): only places with at least one heater of the population at or below them (the K8 / K9 counts:
   up to 2007 values under one business unit and 1286 facilities under one profit centre otherwise). @all = 1: every place.
   Each row: code, label (the FLOC's description, or the profit centre's name), the FLOC's ATLAS id and primary class
   where it is one, heater_count. Places with heaters first. At most 2000 rows.
   Refusals: 50501 unknown part, 50502 parent missing.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_locations
    @part      nvarchar(20),
    @bu        nvarchar(40) = NULL,
    @sub_asset nvarchar(40) = NULL,
    @all       bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET @part = UPPER(LTRIM(RTRIM(@part)));
    SET @bu = NULLIF(LTRIM(RTRIM(@bu)), N'');
    SET @sub_asset = NULLIF(LTRIM(RTRIM(@sub_asset)), N'');
    DECLARE @kind nvarchar(1), @n int, @bu_kind nvarchar(1), @bu_n int, @sa_kind nvarchar(1), @sa_n int;
    SELECT @kind = c.kind, @n = c.n FROM app.fn_field_cascade_levels() AS c WHERE c.part = @part;
    SELECT @bu_kind = c.kind, @bu_n = c.n FROM app.fn_field_cascade_levels() AS c WHERE c.part = N'BU';
    SELECT @sa_kind = c.kind, @sa_n = c.n FROM app.fn_field_cascade_levels() AS c WHERE c.part = N'SUB_ASSET';
    IF @kind IS NULL
        THROW 50501, N'Unknown location level: use BU, SUB_ASSET, FACILITY or WELL.', 1;
    IF (@part = N'SUB_ASSET' AND @bu IS NULL) OR (@part IN (N'FACILITY', N'WELL') AND @sub_asset IS NULL)
        THROW 50502, N'Choose the level above first (business unit, then sub asset).', 1;

    DECLARE @pop nvarchar(400) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');

    WITH fl AS
    (
        SELECT g.atlas_floc_id, g.functional_location, g.functional_location_description, g.hierarchy_depth, g.primary_floc_class,
               g.profit_center_name,
               CASE WHEN @kind = N'P' THEN g.profit_center
                    ELSE CASE @n WHEN 1 THEN g.level1_id WHEN 2 THEN g.level2_id WHEN 3 THEN g.level3_id WHEN 4 THEN g.level4_id
                                 WHEN 5 THEN g.level5_id WHEN 6 THEN g.level6_id WHEN 7 THEN g.level7_id END END AS lv,
               CASE WHEN @bu_kind = N'P' THEN g.profit_center
                    ELSE CASE @bu_n WHEN 1 THEN g.level1_id WHEN 2 THEN g.level2_id WHEN 3 THEN g.level3_id WHEN 4 THEN g.level4_id
                                    WHEN 5 THEN g.level5_id WHEN 6 THEN g.level6_id WHEN 7 THEN g.level7_id END END AS bu_v,
               CASE WHEN @sa_kind = N'P' THEN g.profit_center
                    ELSE CASE @sa_n WHEN 1 THEN g.level1_id WHEN 2 THEN g.level2_id WHEN 3 THEN g.level3_id WHEN 4 THEN g.level4_id
                                    WHEN 5 THEN g.level5_id WHEN 6 THEN g.level6_id WHEN 7 THEN g.level7_id END END AS sa_v
        FROM app.vw_gold_floc AS g
        WHERE ISNULL(g.is_deleted, 0) = 0
    ),
    passing AS
    (
        SELECT fl.* FROM fl
        WHERE (@part = N'BU')
           OR (@part = N'SUB_ASSET' AND fl.bu_v = @bu)
           OR (@part IN (N'FACILITY', N'WELL') AND fl.sa_v = @sub_asset AND (@bu IS NULL OR fl.bu_v = @bu))
    ),
    heaters AS
    (
        /* each heater's FLOC, with the value it has for this part (its level column or its profit centre) */
        SELECT hf.atlas_floc_id,
               CASE WHEN @kind = N'P' THEN hf.profit_center
                    ELSE CASE @n WHEN 1 THEN hf.level1_id WHEN 2 THEN hf.level2_id WHEN 3 THEN hf.level3_id WHEN 4 THEN hf.level4_id
                                 WHEN 5 THEN hf.level5_id WHEN 6 THEN hf.level6_id WHEN 7 THEN hf.level7_id END END AS hv
        FROM app.vw_gold_equipment AS e
        JOIN app.vw_gold_population_member AS pm
          ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = @pop
        JOIN app.vw_gold_floc AS hf ON hf.atlas_floc_id = e.atlas_floc_id
    ),
    items AS
    (
        /* kind L or P: the distinct values */
        SELECT p.lv AS code, CAST(NULL AS int) AS atlas_floc_id, MIN(p.profit_center_name) AS pc_name
        FROM passing AS p
        WHERE @kind IN (N'L', N'P') AND p.lv IS NOT NULL
        GROUP BY p.lv
        UNION ALL
        /* kind D: the FLOCs at that depth */
        SELECT p.functional_location, p.atlas_floc_id, CAST(NULL AS nvarchar(40))
        FROM passing AS p
        WHERE @kind = N'D' AND p.hierarchy_depth = @n
    ),
    counted AS
    (
        SELECT i.code, i.atlas_floc_id, i.pc_name, f.atlas_floc_id AS f_id, f.functional_location_description, f.primary_floc_class,
               (SELECT COUNT(*) FROM heaters AS h
                WHERE h.hv = i.code OR (@kind <> N'P' AND h.atlas_floc_id = COALESCE(i.atlas_floc_id, f.atlas_floc_id))) AS heater_count
        FROM items AS i
        OUTER APPLY (SELECT TOP (1) g.atlas_floc_id, g.functional_location_description, g.primary_floc_class
                     FROM app.vw_gold_floc AS g
                     WHERE @kind <> N'P'
                       AND (g.atlas_floc_id = i.atlas_floc_id OR (i.atlas_floc_id IS NULL AND g.functional_location = i.code))
                     ORDER BY CASE WHEN g.atlas_floc_id = i.atlas_floc_id THEN 0 ELSE 1 END) AS f
    )
    SELECT TOP (2000)
           CAST(c.code AS nvarchar(40))                                AS code,
           CAST(CASE WHEN @kind = N'P' THEN COALESCE(c.pc_name, c.code)
                     ELSE COALESCE(c.functional_location_description, c.code) END AS nvarchar(40)) AS label,
           COALESCE(c.atlas_floc_id, c.f_id)                           AS atlas_floc_id,
           CAST(c.primary_floc_class AS nvarchar(20))                  AS primary_floc_class,
           CAST(c.heater_count AS int)                                 AS heater_count
    FROM counted AS c
    WHERE @all = 1 OR c.heater_count > 0
    ORDER BY c.heater_count DESC, c.code;
END;
