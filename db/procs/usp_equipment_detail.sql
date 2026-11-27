/* =====================================================================
   app.usp_equipment_detail     APP-2; MIG-3 rewrite on ATLAS ids (FINAL_PLAN_2.0/04 MIG-3 item 1, 03 section 3.3)
                                read path C (D-17); screen S-5; function getEquipmentDetail
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_equipment_search, the first-level views, app.vw_primary_class, app.vw_request_queue,
   app.vw_field_ownership. Test: db/tests/t_equipment_read.sql

   Everything the detail screen needs for ONE equipment, in one call. Six result sets, always in this order (an empty
   set when there is nothing to show; set 1 empty = no such equipment):
     1  equipment        the row of app.vw_equipment_search (header, Tech ID, primary class, population, counts)
     2  floc             the FLOC it is installed at: atlas_floc_id, functional_location, description, parent FLOC,
                         profit centre, user status, primary class, sap_sync_status
     3  classes          its classes: class_seq, class_name, class_description, is_primary, sap_sync_status
     4  characteristics  one row per characteristic of its classes: every definition of an assigned class (with the
                         value, or none yet) and every value without a SAP definition (ATLAS-only, H-02): class_name,
                         characteristic, description, data_type (CHAR / NUM / DATE, or ATLAS for no definition), length,
                         decimals, unit, has_value_list, current_value, sap_sync_status, has_definition
     5  open changes     its requests that are not closed (decision-open, in the SAP flow, or needing attention), with
                         gold's SAP status (sap_status) and the approved value: request_id, request_ref, request_status,
                         status_group, target_label, target_key, old_value, new_value, sap_status, requested_at_utc
     6  owners           app.vw_field_ownership (who approves which catalogue field)
     7  rule status      APP-5: app.vw_equipment_rule_status for the equipment (Valid / Invalid badges), INVALID first,
                         then ERROR before WARN, by rule: rule_id, rule_version, rule_name, severity, request_mode,
                         rule_status, run_id, checked_at_utc, result_count, result_id, violation_description, note,
                         current_value, proposed_value,
                         fix_target_code   the target the S-5 "Fix" button opens the request dialog on: the result's
                                           target code if app.fn_request_targets offers it on this equipment now (a raw
                                           code that a catalogued field shadows becomes F:<field_code>); NULL = nothing
                                           a request can change (ambiguous, not allowed, or no target)
                         fix_target_label, fix_value (the value the dialog starts with: the rule's proposal, or the
                                           class to add), request_id, request_ref, request_status, request_outcome
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read it with INSERT ... EXEC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_equipment_detail
    @atlas_equipment_id int,
    @only_set tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @floc int = (SELECT TOP (1) e.atlas_floc_id FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_equipment_id);

    /* 1 */
    IF @only_set IS NULL OR @only_set = 1
    SELECT s.* FROM app.vw_equipment_search AS s WHERE s.atlas_equipment_id = @atlas_equipment_id;

    /* 2 */
    IF @only_set IS NULL OR @only_set = 2
    SELECT f.atlas_floc_id, f.functional_location, f.functional_location_description AS floc_description,
           pf.functional_location AS parent_functional_location, f.profit_center_name, f.user_status_primary,
           pc.primary_class AS primary_floc_class, f.sap_sync_status
    FROM app.vw_gold_floc AS f
    LEFT JOIN app.vw_gold_floc AS pf ON pf.atlas_floc_id = f.parent_atlas_floc_id
    LEFT JOIN app.vw_primary_class AS pc ON pc.entity_type = N'FLOC' AND pc.atlas_entity_id = f.atlas_floc_id
    WHERE f.atlas_floc_id = @floc;

    /* 3 */
    IF @only_set IS NULL OR @only_set = 3
    SELECT c.class_seq, c.equip_class AS class_name,
           CAST((SELECT TOP (1) d.class_description FROM app.vw_ref_class_characteristic_def AS d
                 WHERE d.class_type = N'002' AND d.class = c.equip_class) AS nvarchar(40)) AS class_description,
           CAST(CASE WHEN c.equip_class = pc.primary_class THEN 1 ELSE 0 END AS bit) AS is_primary,
           c.sap_sync_status
    FROM app.vw_gold_equipment_class AS c
    LEFT JOIN app.vw_primary_class AS pc ON pc.entity_type = N'EQUIPMENT' AND pc.atlas_entity_id = c.atlas_equipment_id
    WHERE c.atlas_equipment_id = @atlas_equipment_id AND c.equip_class IS NOT NULL
    ORDER BY c.class_seq;

    /* 4 */
    IF @only_set IS NULL OR @only_set = 4
    SELECT x.class_name, x.characteristic, x.description, x.data_type, x.length, x.decimals, x.unit, x.has_value_list,
           x.current_value, x.sap_sync_status, x.has_definition
    FROM
    (
        SELECT CAST(d.class AS nvarchar(20)) AS class_name, CAST(d.characteristic AS nvarchar(30)) AS characteristic,
               CAST(d.characteristic_description AS nvarchar(40)) AS description, CAST(d.char_data_type AS nvarchar(5)) AS data_type,
               CAST(d.char_data_length AS int) AS length, CAST(d.char_decimal_places AS int) AS decimals, CAST(d.char_uom AS nvarchar(20)) AS unit,
               CAST(ISNULL(d.has_value_list, 0) AS bit) AS has_value_list, CAST(v.characteristic_value AS nvarchar(70)) AS current_value, v.sap_sync_status,
               CAST(1 AS bit) AS has_definition
        FROM app.vw_gold_equipment_class AS c
        JOIN app.vw_ref_class_characteristic_def AS d ON d.class_type = N'002' AND d.class = c.equip_class AND ISNULL(d.is_currently_valid, 1) = 1
        LEFT JOIN app.vw_gold_equipment_characteristic AS v
               ON v.atlas_equipment_id = c.atlas_equipment_id AND v.equip_class = d.class AND v.characteristic = d.characteristic AND v.value_seq = 1
        WHERE c.atlas_equipment_id = @atlas_equipment_id
        UNION ALL
        SELECT CAST(v.equip_class AS nvarchar(20)), CAST(v.characteristic AS nvarchar(30)),
               CAST(ISNULL(fc.label, v.characteristic) AS nvarchar(40)), CAST(N'ATLAS' AS nvarchar(5)),
               fc.max_length, CAST(NULL AS int), CAST(fc.unit AS nvarchar(20)), CAST(0 AS bit),
               CAST(v.characteristic_value AS nvarchar(70)), v.sap_sync_status, CAST(0 AS bit)
        FROM app.vw_gold_equipment_characteristic AS v
        LEFT JOIN app.field_catalog AS fc ON fc.characteristic_name = v.characteristic AND fc.entity_type = N'EQUIPMENT'
        WHERE v.atlas_equipment_id = @atlas_equipment_id AND v.value_seq = 1
          AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                          WHERE d.class_type = N'002' AND d.class = v.equip_class AND d.characteristic = v.characteristic)
    ) AS x
    ORDER BY x.class_name, x.characteristic;

    /* 5 */
    IF @only_set IS NULL OR @only_set = 5
    SELECT q.request_id, q.request_ref, q.request_status, q.status_group, q.target_label, q.target_key, q.old_value, q.new_value,
           q.sap_status, q.requested_at_utc
    FROM app.vw_request_queue AS q
    WHERE q.entity_type = N'EQUIPMENT' AND q.atlas_entity_id = @atlas_equipment_id AND q.status_group <> N'CLOSED'
    ORDER BY q.requested_at_utc DESC, q.request_id DESC;

    /* 6 */
    IF @only_set IS NULL OR @only_set = 6
    SELECT o.* FROM app.vw_field_ownership AS o;

    /* 7 */
    IF @only_set IS NULL OR @only_set = 7
    BEGIN
        DECLARE @targets TABLE (target_code nvarchar(200) NOT NULL PRIMARY KEY, label nvarchar(200) NULL, field_code nvarchar(64) NULL,
                                is_shadowed bit NOT NULL, is_ambiguous bit NOT NULL);
        IF EXISTS (SELECT 1 FROM app.vw_equipment_rule_status AS s WHERE s.atlas_equipment_id = @atlas_equipment_id AND s.target_code IS NOT NULL)
            INSERT INTO @targets (target_code, label, field_code, is_shadowed, is_ambiguous)
            SELECT t.target_code, t.label, t.field_code, ISNULL(t.is_shadowed, 0), ISNULL(t.is_ambiguous, 0)
            FROM app.fn_request_targets(N'EQUIPMENT', @atlas_equipment_id) AS t;

        SELECT s.rule_id, s.rule_version, s.rule_name, s.severity, s.request_mode, s.rule_status, s.run_id, s.checked_at_utc,
               s.result_count, s.result_id, s.violation_description, s.note, s.current_value, s.proposed_value,
               fx.code AS fix_target_code, CAST(fl.label AS nvarchar(200)) AS fix_target_label,
               CAST(CASE WHEN fx.code IS NULL THEN NULL ELSE s.request_value END AS nvarchar(400)) AS fix_value,
               s.request_id, c.request_ref, c.request_status, s.request_outcome
        FROM app.vw_equipment_rule_status AS s
        LEFT JOIN @targets AS t ON t.target_code = s.target_code AND t.is_ambiguous = 0
        OUTER APPLY (SELECT CAST(CASE WHEN t.target_code IS NULL THEN NULL
                                      WHEN t.is_shadowed = 1 AND t.field_code IS NOT NULL THEN N'F:' + t.field_code
                                      ELSE t.target_code END AS nvarchar(200)) AS code) AS fx
        LEFT JOIN @targets AS fl ON fl.target_code = fx.code
        LEFT JOIN app.change_request AS c ON c.request_id = s.request_id
        WHERE s.atlas_equipment_id = @atlas_equipment_id
        ORDER BY CASE s.rule_status WHEN N'INVALID' THEN 1 WHEN N'NOT_RUN' THEN 2 ELSE 3 END,
                 CASE s.severity WHEN N'ERROR' THEN 1 ELSE 2 END, s.rule_id;
    END
END
