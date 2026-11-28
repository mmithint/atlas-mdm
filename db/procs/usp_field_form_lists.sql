/* =====================================================================
   app.usp_field_form_lists     APP-7a Field view, FV-09 (the correction lists; decision D-84)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql (F4)

   The drop-down lists of the corrections, the same for every equipment, so the screen loads them once per visit.
   One result set: list_kind, code, label, sort_order.
     USER_STATUS        the data engineer's user statuses that may be used in the template (ref.domain_value of the
                        catalogue's domain for EQUIPMENT_USER_STATUS: active, allowed_in_template)
     EQUIP_CLASS        SAP's equipment classes (class type 002, currently valid)
     FLOC_CLASS         SAP's FLOC classes (class type 003, currently valid)
     GOLD_MANUFACTURER, GOLD_MODEL_NUMBER, GOLD_CLASS_TYPE
                        the values already in gold (distinct, not blank), at most 3000 each; manufacturer and model also
                        allow "not in the list: type it" on the screen (allows_does_not_exist)
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_form_lists
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @status_domain nvarchar(40) =
        (SELECT TOP (1) c.domain_name FROM app.field_catalog AS c WHERE c.field_code = N'EQUIPMENT_USER_STATUS');

    SELECT x.list_kind, x.code, x.label, x.sort_order
    FROM (
        SELECT CAST(N'USER_STATUS' AS nvarchar(20)) AS list_kind, CAST(d.code AS nvarchar(70)) AS code,
               CAST(ISNULL(d.description, d.code) AS nvarchar(100)) AS label, CAST(ISNULL(d.sort_order, 0) AS int) AS sort_order
        FROM app.vw_ref_domain_value AS d
        WHERE d.domain = @status_domain AND ISNULL(d.parent_code, N'') = N'' AND d.is_active = 1 AND d.allowed_in_template = 1
        UNION ALL
        SELECT N'EQUIP_CLASS', CAST(k.class AS nvarchar(70)), CAST(k.class AS nvarchar(100)), 0
        FROM (SELECT DISTINCT d.class FROM app.vw_ref_class_characteristic_def AS d
              WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1) AS k
        UNION ALL
        SELECT N'FLOC_CLASS', CAST(k.class AS nvarchar(70)), CAST(k.class AS nvarchar(100)), 0
        FROM (SELECT DISTINCT d.class FROM app.vw_ref_class_characteristic_def AS d
              WHERE d.class_type = N'003' AND ISNULL(d.is_currently_valid, 1) = 1) AS k
        UNION ALL
        SELECT N'GOLD_MANUFACTURER', CAST(m.v AS nvarchar(70)), CAST(m.v AS nvarchar(100)), 0
        FROM (SELECT DISTINCT TOP (3000) LTRIM(RTRIM(e.manufacturer)) AS v FROM app.vw_gold_equipment AS e
              WHERE NULLIF(LTRIM(RTRIM(e.manufacturer)), N'') IS NOT NULL ORDER BY LTRIM(RTRIM(e.manufacturer))) AS m
        UNION ALL
        SELECT N'GOLD_MODEL_NUMBER', CAST(m.v AS nvarchar(70)), CAST(m.v AS nvarchar(100)), 0
        FROM (SELECT DISTINCT TOP (3000) LTRIM(RTRIM(e.model_number)) AS v FROM app.vw_gold_equipment AS e
              WHERE NULLIF(LTRIM(RTRIM(e.model_number)), N'') IS NOT NULL ORDER BY LTRIM(RTRIM(e.model_number))) AS m
        UNION ALL
        SELECT N'GOLD_CLASS_TYPE', CAST(m.v AS nvarchar(70)), CAST(m.v AS nvarchar(100)), 0
        FROM (SELECT DISTINCT TOP (3000) LTRIM(RTRIM(e.class_type)) AS v FROM app.vw_gold_equipment AS e
              WHERE NULLIF(LTRIM(RTRIM(e.class_type)), N'') IS NOT NULL ORDER BY LTRIM(RTRIM(e.class_type))) AS m
    ) AS x
    ORDER BY x.list_kind, x.sort_order, x.code;
END;
