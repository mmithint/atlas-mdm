/* =====================================================================
   app.fn_new_record_fields     APP-7b New heater request (PLAN_3.0/11 section 9 NEW-03 to NEW-05; decisions D-85,
                                D-113, D-114, D-117; 09 section 12.7)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   Every field of the new heater form, ONE definition for the form, the submit, the "Details for SAP" completion and the
   final-approval check. A value of a new heater is stored in app.new_record_value under the field_code given here.

   Sections
     IDENTITY   EQUIP_CLASS, EQUIPMENT_DESCRIPTION, PID_TAG, EQUIPMENT_TAG_NUMBER (required to submit: the class, the
                description, and the P&ID tag or the Tech ID; NEW-03). Not editable by an approver (D-118)
     OPTIONAL   the field form's other checked fields that apply to new equipment (manufacturer, model, serial, size)
     ATTRIBUTE  the data engineer's ATLAS attributes (class rule ATTRIBUTE), except PID_TAG
     SAP        "Details for SAP" (NEW-05): the required-on-create columns, plus the parent FLOC's plants, planner group and
                cost centre (pre-filled, D-117) and the class defaults category and object type (pre-filled from
                ref.class_header_default)
   Required before the final approval (is_required_final): the gold.equipment columns of the data engineer's field map
   flagged is_required_on_create (cfg.evolve_field_map, EQUIPMENT, active; through app.vw_cfg_evolve_field_map). While
   it has none (0 rows in the seed), the setting NEW_EQUIPMENT_SAP_FALLBACK (D-113) [INFERRED]. Never the profit centre
   (not sent, D-117) and never an identity column (already required to submit). A required column that is a catalogued
   field (user_status_primary = EQUIPMENT_USER_STATUS) keeps the catalogue's code.
   A column the field map names but gold.equipment (app.vw_gold_equipment) does not have is left out. The catalog profile
   is failure_catalog; the ABC indicator has no confirmed column (D-114, DA-64). V4-3a (2 Dec, D-155): his rows decide; the
   ABC indicator is criticality_code (DA-64), catalog profile is not required (v0.4 5.1); the fallback setting is unused.

   Lists: EQUIP_CLASS = list CLASS (class type 002, currently valid); a catalogued field with a domain, or a header column
   that the data engineer's cfg.column_domain names (target_table 'equipment' or '<schema>.equipment' [INFERRED]) = list
   DOMAIN, with the field that holds its parent code (object type under category). The user status on a create takes
   only codes allowed_on_create (handoff section 13.2; D-85).
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_new_record_fields ()
RETURNS TABLE
AS
RETURN
WITH hcols AS
(
    SELECT c.name AS column_name, ty.name AS type_name,
           CASE WHEN ty.name IN (N'nvarchar', N'nchar') THEN c.max_length / 2
                WHEN ty.name IN (N'varchar', N'char') THEN c.max_length END AS max_len,
           c.scale AS num_scale
    FROM sys.columns AS c
    JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
    WHERE c.object_id = OBJECT_ID(N'app.vw_gold_equipment')
),
mapreq AS
(
    SELECT DISTINCT CAST(m.source_column AS nvarchar(128)) AS column_name
    FROM app.vw_cfg_evolve_field_map AS m
    WHERE m.entity_type = N'EQUIPMENT' AND m.is_active = 1 AND m.is_required_on_create = 1 AND m.source_column IS NOT NULL
      AND (m.source_table = N'equipment' OR m.source_table LIKE N'%.equipment')
),
fallback AS
(
    SELECT CAST(LTRIM(RTRIM(a.value)) AS nvarchar(128)) AS column_name
    FROM app.app_setting AS s
    CROSS APPLY STRING_SPLIT(s.setting_value, N',') AS a
    WHERE s.setting_key = N'NEW_EQUIPMENT_SAP_FALLBACK' AND LTRIM(RTRIM(a.value)) <> N''
),
req AS
(
    SELECT r.column_name FROM mapreq AS r
    UNION
    SELECT f.column_name FROM fallback AS f WHERE NOT EXISTS (SELECT 1 FROM mapreq)
),
req_ok AS
(
    SELECT r.column_name
    FROM req AS r
    WHERE r.column_name NOT IN (N'profit_center', N'profit_center_name', N'functional_location', N'equipment_description',
                                N'equipment_tag_number', N'atlas_equipment_id', N'equipment_number', N'record_origin',
                                -- V4-3a (D-155): his "Standard Class" is the class picked in the identity part: the first ADD_CLASS
                                -- value row becomes the standard class (handoff v0.4 6.2), so it is never asked for twice
                                N'primary_equip_class')
      AND EXISTS (SELECT 1 FROM hcols AS h WHERE h.column_name = r.column_name)
),
sapcols AS
(
    SELECT r.column_name FROM req_ok AS r
    UNION
    SELECT v.column_name
    FROM (VALUES (N'category_code'), (N'object_type'), (N'maintenance_plant'), (N'planning_plant'), (N'planner_group'), (N'cost_center')) AS v (column_name)
    WHERE EXISTS (SELECT 1 FROM hcols AS h WHERE h.column_name = v.column_name)
),
cat AS
(
    SELECT fc.field_code, ISNULL(fc.form_label, fc.label) AS label, fc.label AS short_label, fc.target_table, fc.column_name,
           fc.characteristic_name, fc.change_action, fc.data_type, fc.max_length, fc.unit, fc.allowed_values_source, fc.domain_name,
           fc.domain_parent_column, fc.class_rule, fc.form_section, fc.display_order
    FROM app.field_catalog AS fc
    WHERE fc.entity_type = N'EQUIPMENT' AND fc.is_active = 1 AND fc.target_table IS NOT NULL
      AND fc.applies_to IN (N'BOTH', N'NEW') AND fc.class_rule IN (N'NONE', N'ATTRIBUTE')
      AND ISNULL(fc.column_name, N'') <> N'functional_location'
      AND (fc.form_section IN (N'CHECKED', N'ATTRIBUTE') OR fc.field_code IN (N'EQUIPMENT_DESCRIPTION', N'PID_TAG'))
),
allf AS
(
    /* catalogued fields */
    SELECT c.field_code,
           CASE WHEN c.field_code IN (N'EQUIP_CLASS', N'EQUIPMENT_DESCRIPTION', N'PID_TAG', N'EQUIPMENT_TAG_NUMBER') THEN N'IDENTITY'
                WHEN c.column_name IS NOT NULL AND c.target_table = N'equipment' AND c.column_name IN (SELECT s.column_name FROM sapcols AS s) THEN N'SAP'
                WHEN c.class_rule = N'ATTRIBUTE' THEN N'ATTRIBUTE'
                ELSE N'OPTIONAL' END AS section,
           c.label, c.target_table, c.column_name, c.characteristic_name, c.change_action,
           CASE WHEN c.change_action = N'ADD_CLASS' THEN N'CLASS'
                WHEN h.type_name IN (N'int', N'bigint', N'smallint', N'tinyint') THEN N'INTEGER'
                WHEN h.type_name IN (N'decimal', N'numeric') THEN N'DECIMAL'
                WHEN h.type_name IN (N'date', N'datetime2') THEN N'DATE'
                ELSE c.data_type END AS data_type,
           CASE WHEN c.change_action = N'ADD_CLASS' THEN 20 ELSE COALESCE(h.max_len, c.max_length) END AS max_length,
           CASE WHEN h.type_name IN (N'decimal', N'numeric') THEN h.num_scale END AS decimals,
           c.unit,
           CASE WHEN c.change_action = N'ADD_CLASS' THEN N'CLASS' WHEN c.allowed_values_source = N'DOMAIN' THEN N'DOMAIN' ELSE N'NONE' END AS list_kind,
           CASE WHEN c.allowed_values_source = N'DOMAIN' THEN c.domain_name END AS domain_name,
           c.domain_parent_column AS parent_column,
           CASE WHEN c.column_name = N'user_status_primary' THEN 1 ELSE 0 END AS on_create_only,
           CASE WHEN c.field_code IN (N'EQUIP_CLASS', N'EQUIPMENT_DESCRIPTION') THEN 1 ELSE 0 END AS is_required_submit,
           CASE WHEN c.target_table = N'equipment' AND c.column_name IN (SELECT r.column_name FROM req_ok AS r) THEN 1 ELSE 0 END AS is_required_final,
           CAST(NULL AS nvarchar(10)) AS prefill_source,
           CASE WHEN c.field_code = N'EQUIP_CLASS' THEN 1 WHEN c.field_code = N'EQUIPMENT_DESCRIPTION' THEN 2
                WHEN c.field_code = N'PID_TAG' THEN 3 WHEN c.field_code = N'EQUIPMENT_TAG_NUMBER' THEN 4
                ELSE 100 + c.display_order END AS display_order
    FROM cat AS c
    LEFT JOIN hcols AS h ON c.target_table = N'equipment' AND h.column_name = c.column_name
    UNION ALL
    /* "Details for SAP" header columns that no catalogued field covers */
    SELECT N'H:equipment.' + s.column_name, N'SAP',
           COALESCE((SELECT TOP (1) m.column_header FROM app.vw_cfg_evolve_field_map AS m
                     WHERE m.entity_type = N'EQUIPMENT' AND m.source_column = s.column_name AND m.is_active = 1
                     ORDER BY m.is_required_on_create DESC, m.column_order),
                    CASE s.column_name WHEN N'category_code' THEN N'Category' WHEN N'object_type' THEN N'Object type'
                                       WHEN N'maintenance_plant' THEN N'Maintenance plant' WHEN N'planning_plant' THEN N'Planning plant'
                                       WHEN N'planner_group' THEN N'Planner group' WHEN N'cost_center' THEN N'Cost centre'
                                       WHEN N'startup_date' THEN N'Start-up date' WHEN N'failure_catalog' THEN N'Catalog profile'
                                       ELSE s.column_name END),
           N'equipment', s.column_name, CAST(NULL AS nvarchar(30)), N'SET',
           CASE WHEN h.type_name IN (N'int', N'bigint', N'smallint', N'tinyint') THEN N'INTEGER'
                WHEN h.type_name IN (N'decimal', N'numeric') THEN N'DECIMAL'
                WHEN h.type_name IN (N'date', N'datetime2') THEN N'DATE'
                WHEN cd.domain IS NOT NULL THEN N'CODE' ELSE N'TEXT' END,
           h.max_len,
           CASE WHEN h.type_name IN (N'decimal', N'numeric') THEN h.num_scale END,
           CAST(NULL AS nvarchar(20)),
           CASE WHEN cd.domain IS NOT NULL THEN N'DOMAIN' ELSE N'NONE' END,
           CAST(cd.domain AS nvarchar(40)), CAST(NULLIF(cd.parent_column, N'') AS nvarchar(128)), 0, 0,
           CASE WHEN s.column_name IN (SELECT r.column_name FROM req_ok AS r) THEN 1 ELSE 0 END,
           CASE WHEN s.column_name IN (N'maintenance_plant', N'planning_plant', N'planner_group', N'cost_center') THEN N'FLOC'
                WHEN s.column_name IN (N'category_code', N'object_type') THEN N'CLASS' END,
           CASE s.column_name WHEN N'category_code' THEN 301 WHEN N'object_type' THEN 302 WHEN N'user_status_primary' THEN 303
                              WHEN N'startup_date' THEN 304 WHEN N'maintenance_plant' THEN 305 WHEN N'planning_plant' THEN 306
                              WHEN N'failure_catalog' THEN 305 WHEN N'planner_group' THEN 307 WHEN N'cost_center' THEN 308 ELSE 350 END
    FROM sapcols AS s
    JOIN hcols AS h ON h.column_name = s.column_name
    OUTER APPLY (SELECT TOP (1) d.domain, d.parent_column FROM app.vw_cfg_column_domain AS d
                 WHERE d.column_name = s.column_name AND (d.target_table = N'equipment' OR d.target_table LIKE N'%.equipment')) AS cd
    WHERE NOT EXISTS (SELECT 1 FROM cat AS c WHERE c.target_table = N'equipment' AND c.column_name = s.column_name)
)
SELECT
    CAST(a.field_code AS nvarchar(64))      AS field_code,
    CAST(a.section AS nvarchar(10))         AS section,
    CAST(a.label AS nvarchar(100))          AS label,
    CAST(a.target_table AS nvarchar(64))    AS target_table,
    CAST(a.column_name AS nvarchar(128))    AS column_name,
    CAST(a.characteristic_name AS nvarchar(30)) AS characteristic_name,
    CAST(a.change_action AS nvarchar(16))   AS change_action,
    CAST(a.data_type AS nvarchar(10))       AS data_type,
    CAST(a.max_length AS int)               AS max_length,
    CAST(a.decimals AS int)                 AS decimals,
    CAST(a.unit AS nvarchar(20))            AS unit,
    CAST(a.list_kind AS nvarchar(10))       AS list_kind,
    CAST(a.domain_name AS nvarchar(40))     AS domain_name,
    /* the field of this form that holds the parent code of the list (object type under category) */
    CAST((SELECT TOP (1) p.field_code FROM allf AS p WHERE p.target_table = N'equipment' AND p.column_name = a.parent_column) AS nvarchar(64)) AS parent_field_code,
    CAST(a.on_create_only AS bit)           AS on_create_only,
    CAST(a.is_required_submit AS bit)       AS is_required_submit,
    CAST(a.is_required_final AS bit)        AS is_required_final,
    CAST(a.prefill_source AS nvarchar(10))  AS prefill_source,
    CAST(CASE WHEN EXISTS (SELECT 1 FROM mapreq) THEN N'FIELD_MAP' ELSE N'FALLBACK' END AS nvarchar(10)) AS required_source,
    CAST(a.display_order AS int)            AS display_order
FROM allf AS a;
