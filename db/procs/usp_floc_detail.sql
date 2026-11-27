/* =====================================================================
   app.usp_floc_detail          MIG-3 new (FINAL_PLAN_2.0/04 MIG-3 item 1; 03 section 3.3); function getFlocDetail
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: the first-level views, app.vw_primary_class, app.vw_equipment_search, app.vw_request_queue.
   Test: db/tests/t_equipment_read.sql

   Everything the FLOC panel / screen needs for ONE functional location (FLOC: a place in the plant hierarchy, e.g. a
   facility or a slot where equipment is installed). Six result sets, always in this order (set 1 empty = no such FLOC):
     1  floc             atlas_floc_id, functional_location, description, parent FLOC (parent_atlas_floc_id, V-25),
                         category, hierarchy depth, profit centre, planner group, user status, latitude, longitude,
                         primary class, sap_sync_status
     2  classes          class_seq, class_name, class_description, is_primary, sap_sync_status
     3  characteristics  as usp_equipment_detail set 4, class type 003
     4  equipment        the equipment installed here (at most 200): atlas_equipment_id, equipment_number, description,
                         Tech ID, primary class, in_heater_population, open_request_count
     5  children         the FLOCs directly below it (at most 200): atlas_floc_id, functional_location, description
     6  open changes     its requests that are not closed, as usp_equipment_detail set 5
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read it with INSERT ... EXEC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_floc_detail
    @atlas_floc_id int,
    @only_set tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    /* 1 */
    IF @only_set IS NULL OR @only_set = 1
    SELECT f.atlas_floc_id, f.functional_location, f.functional_location_description AS floc_description,
           f.parent_atlas_floc_id, pf.functional_location AS parent_functional_location, f.functional_location_category,
           f.hierarchy_depth, f.profit_center_name, f.planner_group, f.user_status_primary, f.latitude, f.longitude,
           pc.primary_class AS primary_floc_class, f.sap_sync_status
    FROM app.vw_gold_floc AS f
    LEFT JOIN app.vw_gold_floc AS pf ON pf.atlas_floc_id = f.parent_atlas_floc_id
    LEFT JOIN app.vw_primary_class AS pc ON pc.entity_type = N'FLOC' AND pc.atlas_entity_id = f.atlas_floc_id
    WHERE f.atlas_floc_id = @atlas_floc_id;

    /* 2 */
    IF @only_set IS NULL OR @only_set = 2
    SELECT c.class_seq, c.floc_class AS class_name,
           CAST((SELECT TOP (1) d.class_description FROM app.vw_ref_class_characteristic_def AS d
                 WHERE d.class_type = N'003' AND d.class = c.floc_class) AS nvarchar(40)) AS class_description,
           CAST(CASE WHEN c.floc_class = pc.primary_class THEN 1 ELSE 0 END AS bit) AS is_primary,
           c.sap_sync_status
    FROM app.vw_gold_floc_class AS c
    LEFT JOIN app.vw_primary_class AS pc ON pc.entity_type = N'FLOC' AND pc.atlas_entity_id = c.atlas_floc_id
    WHERE c.atlas_floc_id = @atlas_floc_id AND c.floc_class IS NOT NULL
    ORDER BY c.class_seq;

    /* 3 */
    IF @only_set IS NULL OR @only_set = 3
    SELECT x.class_name, x.characteristic, x.description, x.data_type, x.length, x.decimals, x.unit, x.has_value_list,
           x.current_value, x.sap_sync_status, x.has_definition
    FROM
    (
        SELECT CAST(d.class AS nvarchar(20)) AS class_name, CAST(d.characteristic AS nvarchar(30)) AS characteristic,
               CAST(d.characteristic_description AS nvarchar(40)) AS description, CAST(d.char_data_type AS nvarchar(5)) AS data_type,
               CAST(d.char_data_length AS int) AS length, CAST(d.char_decimal_places AS int) AS decimals, CAST(d.char_uom AS nvarchar(20)) AS unit,
               CAST(ISNULL(d.has_value_list, 0) AS bit) AS has_value_list, CAST(v.characteristic_value AS nvarchar(70)) AS current_value, v.sap_sync_status,
               CAST(1 AS bit) AS has_definition
        FROM app.vw_gold_floc_class AS c
        JOIN app.vw_ref_class_characteristic_def AS d ON d.class_type = N'003' AND d.class = c.floc_class AND ISNULL(d.is_currently_valid, 1) = 1
        LEFT JOIN app.vw_gold_floc_characteristic AS v
               ON v.atlas_floc_id = c.atlas_floc_id AND v.floc_class = d.class AND v.characteristic = d.characteristic AND v.value_seq = 1
        WHERE c.atlas_floc_id = @atlas_floc_id
        UNION ALL
        SELECT CAST(v.floc_class AS nvarchar(20)), CAST(v.characteristic AS nvarchar(30)), CAST(v.characteristic AS nvarchar(40)),
               CAST(N'ATLAS' AS nvarchar(5)), CAST(NULL AS int), CAST(NULL AS int), CAST(NULL AS nvarchar(20)), CAST(0 AS bit),
               CAST(v.characteristic_value AS nvarchar(70)), v.sap_sync_status, CAST(0 AS bit)
        FROM app.vw_gold_floc_characteristic AS v
        WHERE v.atlas_floc_id = @atlas_floc_id AND v.value_seq = 1
          AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                          WHERE d.class_type = N'003' AND d.class = v.floc_class AND d.characteristic = v.characteristic)
    ) AS x
    ORDER BY x.class_name, x.characteristic;

    /* 4 */
    IF @only_set IS NULL OR @only_set = 4
    SELECT TOP (200) s.atlas_equipment_id, s.equipment_number, s.equipment_description, s.equipment_tag_number, s.primary_equip_class,
           s.in_heater_population, s.open_request_count
    FROM app.vw_equipment_search AS s
    WHERE s.atlas_floc_id = @atlas_floc_id
    ORDER BY s.equipment_number, s.atlas_equipment_id;

    /* 5 */
    IF @only_set IS NULL OR @only_set = 5
    SELECT TOP (200) c.atlas_floc_id, c.functional_location, c.functional_location_description AS floc_description
    FROM app.vw_gold_floc AS c
    WHERE c.parent_atlas_floc_id = @atlas_floc_id
    ORDER BY c.functional_location;

    /* 6 */
    IF @only_set IS NULL OR @only_set = 6
    SELECT q.request_id, q.request_ref, q.request_status, q.status_group, q.target_label, q.target_key, q.old_value, q.new_value,
           q.sap_status, q.requested_at_utc
    FROM app.vw_request_queue AS q
    WHERE q.entity_type = N'FLOC' AND q.atlas_entity_id = @atlas_floc_id AND q.status_group <> N'CLOSED'
    ORDER BY q.requested_at_utc DESC, q.request_id DESC;
END
