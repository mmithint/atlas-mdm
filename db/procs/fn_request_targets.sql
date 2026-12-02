/* =====================================================================
   app.fn_request_targets       MIG-2; FINAL_PLAN_2.0/03 section 4.2 (decision D-30), 09 sections 2.2 and 4.1
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only (first-level views, app tables).
   Tests: db/tests/t_request_targets.sql

   The allow-list: every target a request may name on ONE object (an equipment or a FLOC, by ATLAS id), each with a
   target code. The browser only ever sends a code from this list; app.usp_request_create accepts a code only if it is
   here for that object at that moment, then stores the explicit target columns the gold build expects (handoff 5.2).

   Read cutover (PLAN_3.0 step 2.2, 26 Nov): his column names (D-89): technical columns start with '_' and are never a
   target, nor his primary-class columns; a NULL is_currently_valid counts as valid (DL-12); the field map narrows the
   catalogue's header fields once it has rows (D-88, PLAN_3.0/03 section 3.3).
   V4-5 fix (2 Dec, D-153): his map writes source_table with its schema (gold.equipment, gold.floc); both forms match now.
   Before the fix no map row matched, so the catalogue fallback stayed on and no H: target existed.

   Target codes (03 section 4.2):
     F:<field_code>          a catalogued field (app.field_catalog: active, editable, with a target). APP-7a: class rule
                             ATTRIBUTE = the data engineer's ATLAS attribute (equipment only; characteristic_name = his
                             attribute code, class NULL, his build resolves it; current value from app.vw_equipment_attribute)
     H:<table>.<column>      a header column of the data engineer's field map (cfg.evolve_field_map, sheets of this
                             entity, active, not a key column) that the object's view has; never functional_location (F-03)
     C:<class>:<char>        a characteristic defined by one of the object's assigned classes (ref.class_characteristic_def,
                             class type 002 equipment / 003 FLOC, currently valid)
     C:*:<char>              the same without naming the class: one row per characteristic. When TWO OR MORE assigned
                             classes define it, the row is there with is_ambiguous = 1 and may not be used (50117: "name
                             the class"; handoff section 6)
     K:<class>               a class to add (ADD_CLASS): a class of the object's class type that is not assigned yet
     R:<class>               replace an assigned class (REPLACE_CLASS; MIG-9, D-75, PLAN_3.0/03 section 4.2): one row per
                             assigned class; class_name = current_value = that class; the new value (a class of the
                             same class type, not assigned) is checked by app.fn_value_check. Admin-only while the setting
                             ADMIN_ONLY_TARGETS holds the token REPLACE_CLASS
   A catalogued field and a raw H / C / K code can name the same target (F:MANUFACTURER and
   H:equipment.manufacturer). Both rows are listed; the raw one has is_shadowed = 1 and field_code = the catalogued
   field, so the dialog shows the catalogued label only, while a rule (which names raw targets) can still use it.

   Output, one row per target code:
     target_code, target_kind (F H C K R), field_code, label, target_table, column_name, class_name (NULL for F rows of
     class rule ANY_ASSIGNED / ATLAS_ONLY, C:* rows, header rows and F:..CLASS rows, where the class is the value),
     characteristic_name, change_action (SET or ADD_CLASS),
     data_type      TEXT, CODE, DECIMAL, INTEGER, DATE, CLASS (the header column's SQL type; the SAP definition for a
                    characteristic: NUM -> DECIMAL, DATE -> DATE, CHAR -> CODE with a value list else TEXT; the
                    catalogue for an ATLAS-only characteristic, H-02)
     max_length, decimals, unit
     list_source    NONE, DOMAIN (ref.domain_value: domain_name under domain_parent_code), CLASS_CHARACTERISTIC
                    (ref.class_characteristic_value of class_type_code / resolved_class / characteristic_name), CLASS
                    (the classes of class_type_code not yet assigned)
     domain_name, domain_parent_code (the object's current value of the catalogue's domain_parent_column, e.g. the
                    category under which object types are listed), class_type_code (002 / 003)
     resolved_class the class whose value is read and changed: the named class; for C:* / ANY_ASSIGNED the one
                    assigned class that defines it; for ATLAS-only (no SAP definition) the primary class (H-20)
     routing_class  resolved_class, else the object's primary class (09 section 4.1 class_code)
     current_value  the golden value now (app.vw_target_value, value_seq 1); NULL for ADD_CLASS
     is_key_field, is_admin_only (setting ADMIN_ONLY_TARGETS: <table>.<column> or ADD_CLASS), is_atlas_only,
     is_ambiguous, is_shadowed, display_group, display_order
   An unknown object gives no rows.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_request_targets
(
    @entity_type     nvarchar(10),
    @atlas_entity_id int
)
RETURNS TABLE
AS
RETURN
WITH obj AS
(
    SELECT CAST(N'EQUIPMENT' AS nvarchar(10)) AS entity_type, CAST(N'equipment' AS nvarchar(64)) AS tbl, CAST(N'002' AS nvarchar(3)) AS ctype
    WHERE @entity_type = N'EQUIPMENT' AND EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_entity_id)
    UNION ALL
    SELECT CAST(N'FLOC' AS nvarchar(10)), CAST(N'floc' AS nvarchar(64)), CAST(N'003' AS nvarchar(3))
    WHERE @entity_type = N'FLOC' AND EXISTS (SELECT 1 FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @atlas_entity_id)
),
assigned AS
(
    SELECT c.equip_class AS class_name FROM app.vw_gold_equipment_class AS c
    WHERE @entity_type = N'EQUIPMENT' AND c.atlas_equipment_id = @atlas_entity_id AND c.equip_class IS NOT NULL
    UNION
    SELECT c.floc_class FROM app.vw_gold_floc_class AS c
    WHERE @entity_type = N'FLOC' AND c.atlas_floc_id = @atlas_entity_id AND c.floc_class IS NOT NULL
),
prim AS
(
    SELECT p.primary_class FROM app.vw_primary_class AS p WHERE p.entity_type = @entity_type AND p.atlas_entity_id = @atlas_entity_id
),
defs AS
(
    SELECT d.class AS class_name, d.characteristic AS characteristic_name, d.characteristic_description,
           d.char_data_type, d.char_data_length, d.char_decimal_places, d.char_uom, d.has_value_list,
           COUNT(*) OVER (PARTITION BY d.characteristic) AS n_classes
    FROM app.vw_ref_class_characteristic_def AS d
    JOIN assigned AS a ON a.class_name = d.class
    CROSS JOIN obj
    WHERE d.class_type = obj.ctype AND ISNULL(d.is_currently_valid, 1) = 1
),
vals AS
(
    SELECT v.target_table, v.column_name, v.class_name, v.characteristic_name, v.current_value
    FROM app.vw_target_value AS v
    WHERE v.entity_type = @entity_type AND v.atlas_entity_id = @atlas_entity_id AND v.value_seq = 1
),
hcols AS
(
    SELECT c.name AS column_name, ty.name AS type_name,
           CASE WHEN ty.name IN (N'nvarchar', N'nchar') THEN c.max_length / 2
                WHEN ty.name IN (N'varchar', N'char') THEN c.max_length END AS max_len,
           c.scale AS num_scale
    FROM obj
    JOIN sys.columns AS c ON c.object_id = OBJECT_ID(N'app.vw_gold_' + obj.tbl)
    JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
    WHERE c.name NOT IN (N'atlas_equipment_id', N'equipment_number', N'atlas_floc_id', N'functional_location', N'functional_location_id',
                         N'parent_atlas_floc_id', N'record_origin', N'sap_sync_status', N'primary_equip_class', N'primary_floc_class')
      AND LEFT(c.name, 1) <> N'_'   -- his technical columns (_sap_batch_id, _rebuilt_at_utc; D-89) are never a target
),
fmap AS
(
    SELECT m.source_column AS column_name, MIN(m.column_header) AS header, MIN(m.column_order) AS column_order
    FROM app.vw_cfg_evolve_field_map AS m
    CROSS JOIN obj
    WHERE m.entity_type = obj.entity_type AND (m.source_table = obj.tbl OR m.source_table LIKE N'%.' + obj.tbl) AND m.is_active = 1 AND m.is_key = 0 AND m.source_column IS NOT NULL
    GROUP BY m.source_column
),
cat AS
(
    SELECT fc.field_code, fc.label, fc.data_type, fc.max_length, fc.unit, fc.allowed_values_source, fc.is_key_verification_field,
           fc.display_group, fc.display_order, fc.target_table, fc.column_name, fc.class_rule, fc.class_name, fc.characteristic_name,
           fc.change_action, fc.domain_name, fc.domain_parent_column, fc.applies_to
    FROM app.field_catalog AS fc
    CROSS JOIN obj
    WHERE fc.entity_type = obj.entity_type AND fc.is_active = 1 AND fc.is_editable = 1 AND fc.target_table IS NOT NULL
),
allt AS
(
    /* F, header column */
    SELECT CAST(N'F' AS nvarchar(1)) AS kind, N'F:' + c.field_code AS target_code, c.field_code, c.label, c.target_table, c.column_name,
           CAST(NULL AS nvarchar(20)) AS class_name, CAST(NULL AS nvarchar(30)) AS characteristic_name, c.change_action,
           CASE WHEN h.type_name IN (N'int', N'bigint', N'smallint', N'tinyint') THEN N'INTEGER'
                WHEN h.type_name IN (N'decimal', N'numeric') THEN N'DECIMAL'
                WHEN h.type_name IN (N'date', N'datetime2') THEN N'DATE'
                WHEN c.data_type = N'CODE' THEN N'CODE' ELSE N'TEXT' END AS data_type,
           COALESCE(h.max_len, c.max_length) AS max_length,
           CASE WHEN h.type_name IN (N'decimal', N'numeric') THEN h.num_scale END AS decimals,
           c.unit, CASE WHEN c.allowed_values_source = N'DOMAIN' THEN N'DOMAIN' ELSE N'NONE' END AS list_source,
           c.domain_name, c.domain_parent_column, CAST(NULL AS nvarchar(20)) AS resolved_class,
           c.is_key_verification_field AS is_key, CAST(0 AS bit) AS is_atlas_only, CAST(0 AS bit) AS is_ambiguous,
           c.display_group, c.display_order, CAST(0 AS bit) AS is_attr
    FROM cat AS c
    CROSS JOIN obj
    JOIN hcols AS h ON h.column_name = c.column_name
    WHERE c.target_table = obj.tbl AND c.change_action = N'SET'
      /* D-88: once his field map has active rows for this entity, it decides: a catalogued header field is offered
         only if the map lists its column as active and not a key. While the map is empty (until his GS9) the catalogue
         decides alone. */
      AND (NOT EXISTS (SELECT 1 FROM fmap) OR EXISTS (SELECT 1 FROM fmap AS m WHERE m.column_name = c.column_name))
    UNION ALL
    /* F, characteristic (class rule ANY_ASSIGNED, NAMED, ATLAS_ONLY) */
    SELECT N'F', N'F:' + c.field_code, c.field_code, c.label, c.target_table, CAST(NULL AS nvarchar(128)),
           CASE WHEN c.class_rule = N'NAMED' THEN c.class_name END, c.characteristic_name, c.change_action,
           CASE WHEN c.class_rule = N'ATLAS_ONLY' OR nd.n = 0 THEN c.data_type
                WHEN nd.dt = N'NUM' THEN N'DECIMAL' WHEN nd.dt = N'DATE' THEN N'DATE'
                WHEN nd.has_list = 1 THEN N'CODE' ELSE N'TEXT' END,
           CASE WHEN c.class_rule = N'ATLAS_ONLY' OR nd.n = 0 THEN c.max_length ELSE nd.len END,
           CASE WHEN c.class_rule = N'ATLAS_ONLY' OR nd.n = 0 THEN NULL ELSE nd.dec END,
           CASE WHEN c.class_rule = N'ATLAS_ONLY' OR nd.n = 0 THEN c.unit ELSE ISNULL(nd.uom, c.unit) END,
           CASE WHEN c.class_rule <> N'ATLAS_ONLY' AND nd.n >= 1 AND nd.has_list = 1 THEN N'CLASS_CHARACTERISTIC' ELSE N'NONE' END,
           CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)),
           CASE WHEN c.class_rule = N'NAMED' THEN c.class_name
                WHEN c.class_rule = N'ANY_ASSIGNED' AND nd.n = 1 THEN nd.one_class
                WHEN c.class_rule = N'ATLAS_ONLY' THEN (SELECT TOP (1) p.primary_class FROM prim AS p) END,
           c.is_key_verification_field, CAST(CASE WHEN c.class_rule = N'ATLAS_ONLY' THEN 1 ELSE 0 END AS bit),
           CAST(CASE WHEN c.class_rule = N'ANY_ASSIGNED' AND nd.n >= 2 THEN 1 ELSE 0 END AS bit),
           c.display_group, c.display_order, CAST(0 AS bit)
    FROM cat AS c
    CROSS JOIN obj
    OUTER APPLY (SELECT COUNT(*) AS n, MIN(d.class_name) AS one_class, MIN(d.char_data_type) AS dt,
                        MIN(CAST(d.char_data_length AS int)) AS len, MIN(CAST(d.char_decimal_places AS int)) AS dec,
                        MIN(d.char_uom) AS uom, MAX(CAST(d.has_value_list AS int)) AS has_list
                 FROM defs AS d
                 WHERE d.characteristic_name = c.characteristic_name AND (c.class_rule <> N'NAMED' OR d.class_name = c.class_name)) AS nd
    WHERE c.target_table = obj.tbl + N'_characteristic' AND c.change_action = N'SET' AND c.class_rule <> N'ATTRIBUTE'
      AND (c.class_rule = N'ATLAS_ONLY' OR nd.n >= 1)
      AND (c.class_rule <> N'ATLAS_ONLY' OR EXISTS (SELECT 1 FROM prim))
    UNION ALL
    /* F, ATLAS attribute (class rule ATTRIBUTE; APP-7a, D-80, D-82; handoff v0.3 sections 5.2, 6, 8): the data engineer's
       logical attribute (characteristic_name = his attribute code, class_name NULL). His build resolves the SAP
       characteristic through cfg.atlas_characteristic_map, else stores it under #ATLAS; the app does not name a class.
       Type, length and unit come from the catalogue; the current value from app.vw_equipment_attribute. Equipment only;
       a row meant for new equipment only (applies_to NEW) is not offered on an existing object. */
    SELECT N'F', N'F:' + c.field_code, c.field_code, c.label, c.target_table, CAST(NULL AS nvarchar(128)), CAST(NULL AS nvarchar(20)),
           c.characteristic_name, c.change_action, c.data_type, c.max_length, CAST(NULL AS int), c.unit, N'NONE',
           CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)), CAST(NULL AS nvarchar(20)),
           c.is_key_verification_field, CAST(0 AS bit), CAST(0 AS bit), c.display_group, c.display_order, CAST(1 AS bit)
    FROM cat AS c
    CROSS JOIN obj
    WHERE obj.entity_type = N'EQUIPMENT' AND c.target_table = N'equipment_characteristic' AND c.change_action = N'SET'
      AND c.class_rule = N'ATTRIBUTE' AND c.characteristic_name IS NOT NULL AND c.applies_to <> N'NEW'
    UNION ALL
    /* F, class to add (the class is the value) */
    SELECT N'F', N'F:' + c.field_code, c.field_code, c.label, c.target_table, CAST(NULL AS nvarchar(128)), CAST(NULL AS nvarchar(20)),
           CAST(NULL AS nvarchar(30)), c.change_action, N'CLASS', 20, NULL, NULL, N'CLASS', CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)),
           CAST(NULL AS nvarchar(20)), c.is_key_verification_field, CAST(0 AS bit), CAST(0 AS bit), c.display_group, c.display_order, CAST(0 AS bit)
    FROM cat AS c
    CROSS JOIN obj
    WHERE c.target_table = obj.tbl + N'_class' AND c.change_action = N'ADD_CLASS'
    UNION ALL
    /* H, header columns of the field map */
    SELECT N'H', N'H:' + obj.tbl + N'.' + m.column_name, CAST(NULL AS nvarchar(64)), CAST(m.header AS nvarchar(100)), obj.tbl, m.column_name,
           CAST(NULL AS nvarchar(20)), CAST(NULL AS nvarchar(30)), CAST(N'SET' AS nvarchar(10)),
           CASE WHEN h.type_name IN (N'int', N'bigint', N'smallint', N'tinyint') THEN N'INTEGER'
                WHEN h.type_name IN (N'decimal', N'numeric') THEN N'DECIMAL'
                WHEN h.type_name IN (N'date', N'datetime2') THEN N'DATE' ELSE N'TEXT' END,
           h.max_len, CASE WHEN h.type_name IN (N'decimal', N'numeric') THEN h.num_scale END, CAST(NULL AS nvarchar(20)), N'NONE',
           CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)), CAST(NULL AS nvarchar(20)), CAST(0 AS bit), CAST(0 AS bit), CAST(0 AS bit),
           CAST(N'ADDITIONAL' AS nvarchar(12)), 100 + m.column_order, CAST(0 AS bit)
    FROM fmap AS m
    CROSS JOIN obj
    JOIN hcols AS h ON h.column_name = m.column_name
    UNION ALL
    /* C, characteristic of a named assigned class */
    SELECT N'C', N'C:' + d.class_name + N':' + d.characteristic_name, CAST(NULL AS nvarchar(64)),
           CAST(ISNULL(d.characteristic_description, d.characteristic_name) + CASE WHEN d.n_classes > 1 THEN N' (' + d.class_name + N')' ELSE N'' END AS nvarchar(100)),
           obj.tbl + N'_characteristic', CAST(NULL AS nvarchar(128)), d.class_name, d.characteristic_name, CAST(N'SET' AS nvarchar(10)),
           CASE WHEN d.char_data_type = N'NUM' THEN N'DECIMAL' WHEN d.char_data_type = N'DATE' THEN N'DATE'
                WHEN d.has_value_list = 1 THEN N'CODE' ELSE N'TEXT' END,
           CAST(d.char_data_length AS int), CAST(d.char_decimal_places AS int), CAST(d.char_uom AS nvarchar(20)),
           CASE WHEN d.has_value_list = 1 THEN N'CLASS_CHARACTERISTIC' ELSE N'NONE' END,
           CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)), d.class_name, CAST(0 AS bit), CAST(0 AS bit), CAST(0 AS bit),
           CAST(N'ADDITIONAL' AS nvarchar(12)), 500, CAST(0 AS bit)
    FROM defs AS d
    CROSS JOIN obj
    UNION ALL
    /* C:*, characteristic without the class: usable when one assigned class defines it */
    SELECT N'C', N'C:*:' + d.characteristic_name, CAST(NULL AS nvarchar(64)),
           CAST(ISNULL(MIN(d.characteristic_description), d.characteristic_name) AS nvarchar(100)),
           MIN(obj.tbl) + N'_characteristic', CAST(NULL AS nvarchar(128)), CAST(NULL AS nvarchar(20)), d.characteristic_name, CAST(N'SET' AS nvarchar(10)),
           CASE WHEN MIN(d.char_data_type) = N'NUM' THEN N'DECIMAL' WHEN MIN(d.char_data_type) = N'DATE' THEN N'DATE'
                WHEN MAX(CAST(d.has_value_list AS int)) = 1 THEN N'CODE' ELSE N'TEXT' END,
           MIN(CAST(d.char_data_length AS int)), MIN(CAST(d.char_decimal_places AS int)), CAST(MIN(d.char_uom) AS nvarchar(20)),
           CASE WHEN MAX(CAST(d.has_value_list AS int)) = 1 THEN N'CLASS_CHARACTERISTIC' ELSE N'NONE' END,
           CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)),
           CASE WHEN COUNT(*) = 1 THEN MIN(d.class_name) END, CAST(0 AS bit), CAST(0 AS bit),
           CAST(CASE WHEN COUNT(*) > 1 THEN 1 ELSE 0 END AS bit), CAST(N'ADDITIONAL' AS nvarchar(12)), 400, CAST(0 AS bit)
    FROM defs AS d
    CROSS JOIN obj
    GROUP BY d.characteristic_name
    UNION ALL
    /* K, a class of the object's class type that is not assigned yet */
    SELECT N'K', N'K:' + k.class, CAST(NULL AS nvarchar(64)), CAST(N'Add class ' + k.class AS nvarchar(100)), obj.tbl + N'_class',
           CAST(NULL AS nvarchar(128)), k.class, CAST(NULL AS nvarchar(30)), CAST(N'ADD_CLASS' AS nvarchar(10)), N'CLASS', 20, NULL,
           CAST(NULL AS nvarchar(20)), N'CLASS', CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)), k.class, CAST(0 AS bit),
           CAST(0 AS bit), CAST(0 AS bit), CAST(N'ADDITIONAL' AS nvarchar(12)), 900, CAST(0 AS bit)
    FROM (SELECT DISTINCT d.class FROM app.vw_ref_class AS d CROSS JOIN obj
          WHERE d.class_type = obj.ctype AND ISNULL(d.is_currently_valid, 1) = 1) AS k
    CROSS JOIN obj
    WHERE NOT EXISTS (SELECT 1 FROM assigned AS a WHERE a.class_name = k.class)
    UNION ALL
    /* R, replace an assigned class (REPLACE_CLASS, D-75; MIG-9): the class named is the one replaced; the new value is a
       class of the object's class type that is not assigned yet (list CLASS, the same list as the K rows) */
    SELECT N'R', N'R:' + a.class_name, CAST(NULL AS nvarchar(64)), CAST(N'Replace class ' + a.class_name AS nvarchar(100)), obj.tbl + N'_class',
           CAST(NULL AS nvarchar(128)), a.class_name, CAST(NULL AS nvarchar(30)), CAST(N'REPLACE_CLASS' AS nvarchar(16)), N'CLASS', 20, NULL,
           CAST(NULL AS nvarchar(20)), N'CLASS', CAST(NULL AS nvarchar(40)), CAST(NULL AS nvarchar(128)), a.class_name, CAST(0 AS bit),
           CAST(0 AS bit), CAST(0 AS bit), CAST(N'ADDITIONAL' AS nvarchar(12)), 950, CAST(0 AS bit)
    FROM assigned AS a
    CROSS JOIN obj
)
SELECT
    CAST(r.target_code AS nvarchar(200))     AS target_code,
    r.kind                                   AS target_kind,
    CAST(COALESCE(r.field_code, sh.field_code) AS nvarchar(64)) AS field_code,
    CAST(r.label AS nvarchar(100))           AS label,
    CAST(r.target_table AS nvarchar(64))     AS target_table,
    CAST(r.column_name AS nvarchar(128))     AS column_name,
    CAST(r.class_name AS nvarchar(20))       AS class_name,
    CAST(r.characteristic_name AS nvarchar(30)) AS characteristic_name,
    CAST(r.change_action AS nvarchar(16))    AS change_action,
    CAST(r.data_type AS nvarchar(10))        AS data_type,
    CAST(r.max_length AS int)                AS max_length,
    CAST(r.decimals AS int)                  AS decimals,
    CAST(r.unit AS nvarchar(20))             AS unit,
    CAST(r.list_source AS nvarchar(30))      AS list_source,
    CAST(r.domain_name AS nvarchar(40))      AS domain_name,
    CAST(CASE WHEN r.domain_parent_column IS NOT NULL THEN ISNULL(pv.current_value, N'') END AS nvarchar(40)) AS domain_parent_code,
    (SELECT TOP (1) o.ctype FROM obj AS o)   AS class_type_code,
    CAST(rc.resolved_class AS nvarchar(20))  AS resolved_class,
    CAST(COALESCE(rc.resolved_class, (SELECT TOP (1) p.primary_class FROM prim AS p)) AS nvarchar(20)) AS routing_class,
    CAST(CASE WHEN r.change_action = N'REPLACE_CLASS' THEN r.class_name
              WHEN r.is_attr = 1 THEN av.attribute_value
              ELSE cv.current_value END AS nvarchar(400)) AS current_value,
    CAST(r.is_key AS bit)                    AS is_key_field,
    CAST(CASE WHEN EXISTS (SELECT 1
                           FROM app.app_setting AS s
                           CROSS APPLY STRING_SPLIT(s.setting_value, N',') AS a
                           WHERE s.setting_key = N'ADMIN_ONLY_TARGETS'
                             AND (   LTRIM(RTRIM(a.value)) = r.target_table + N'.' + ISNULL(r.column_name, N'')
                                  OR (LTRIM(RTRIM(a.value)) = N'ADD_CLASS' AND r.change_action = N'ADD_CLASS')
                                  OR (LTRIM(RTRIM(a.value)) = N'REPLACE_CLASS' AND r.change_action = N'REPLACE_CLASS')))
              THEN 1 ELSE 0 END AS bit)      AS is_admin_only,
    r.is_atlas_only,
    r.is_ambiguous,
    CAST(CASE WHEN sh.field_code IS NOT NULL THEN 1 ELSE 0 END AS bit) AS is_shadowed,
    CAST(r.display_group AS nvarchar(12))    AS display_group,
    CAST(r.display_order AS int)             AS display_order
FROM allt AS r
/* the catalogued field that names the same target as a raw H / C / K row */
OUTER APPLY (SELECT TOP (1) f.field_code
             FROM allt AS f
             WHERE r.kind <> N'F' AND f.kind = N'F' AND f.is_ambiguous = 0 AND f.target_table = r.target_table AND f.change_action = r.change_action
               AND ISNULL(f.column_name, N'') = ISNULL(r.column_name, N'')
               AND ISNULL(f.characteristic_name, N'') = ISNULL(r.characteristic_name, N'')
               AND (f.class_name IS NULL OR f.class_name = r.class_name)
             ORDER BY f.display_order) AS sh
/* the class whose value is read: as listed, else the one defining class, else the primary class (ATLAS-only) */
CROSS APPLY (SELECT CASE WHEN r.change_action IN (N'ADD_CLASS', N'REPLACE_CLASS') THEN r.resolved_class
                         WHEN r.is_attr = 1 THEN NULL      -- an ATLAS attribute: his build resolves the class
                         WHEN r.characteristic_name IS NULL THEN NULL
                         WHEN r.resolved_class IS NOT NULL THEN r.resolved_class
                         WHEN r.is_ambiguous = 1 THEN NULL
                         ELSE (SELECT TOP (1) p.primary_class FROM prim AS p) END AS resolved_class) AS rc
OUTER APPLY (SELECT TOP (1) v.current_value
             FROM vals AS v
             WHERE r.change_action = N'SET'
               AND v.target_table = r.target_table
               AND ISNULL(v.column_name, N'') = ISNULL(r.column_name, N'')
               AND ISNULL(v.characteristic_name, N'') = ISNULL(r.characteristic_name, N'')
               AND (r.characteristic_name IS NULL OR v.class_name = rc.resolved_class)) AS cv
OUTER APPLY (SELECT TOP (1) v.current_value
             FROM vals AS v
             WHERE r.domain_parent_column IS NOT NULL AND v.characteristic_name IS NULL AND v.column_name = r.domain_parent_column) AS pv
/* an ATLAS attribute's value: his map, else handoff section 8's list, else #ATLAS (app.vw_equipment_attribute, D-80) */
OUTER APPLY (SELECT TOP (1) a.attribute_value
             FROM app.vw_equipment_attribute AS a
             WHERE r.is_attr = 1 AND a.atlas_equipment_id = @atlas_entity_id AND a.attribute_code = r.characteristic_name) AS av;
