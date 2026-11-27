/* =====================================================================
   app.vw_target_value          MIG-2; FINAL_PLAN_2.0/09 section 9.2 (second-level view: reads first-level views only)
   Single statement per file; CREATE OR ALTER, safe to run again.

   The current golden value of every target of every object, as text, in the shape of a request's target
   (handoff 5.2): one row per
     - equipment x header column, and FLOC x header column (target_table equipment / floc, column_name set; the header
       row is there even when the value is empty, so "is there such a column" and "what is in it" are one lookup);
     - equipment x class x characteristic x value_seq, and the same for FLOCs (target_table *_characteristic,
       class_name and characteristic_name set).
   Text form: as stored for text; numbers as SQL Server converts them; dates yyyy-mm-dd (style 23); bits 0 / 1.
   Header columns listed: every business column of the handoff 8.3 tables. Not listed: the ATLAS ids, record_origin,
   sap_sync_status and the two load columns (a request never targets them).
   Read cutover (PLAN_3.0 step 2.2): equip_size_dimen added (v0.3; Field view's size check, DL-04).
   Used by app.fn_request_targets (current value, old value proposed to the requester, approval check 2),
   the detail screens and the measures. Key: target_value_key, not nullable.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_target_value
AS
SELECT ISNULL(CAST(N'EQUIPMENT|' + CAST(e.atlas_equipment_id AS nvarchar(12)) + N'|equipment|' + v.column_name AS nvarchar(260)), N'') AS target_value_key,
       CAST(N'EQUIPMENT' AS nvarchar(10))    AS entity_type,
       e.atlas_equipment_id                  AS atlas_entity_id,
       CAST(N'equipment' AS nvarchar(64))    AS target_table,
       CAST(v.column_name AS nvarchar(128))  AS column_name,
       CAST(NULL AS nvarchar(20))            AS class_name,
       CAST(NULL AS nvarchar(30))            AS characteristic_name,
       CAST(1 AS tinyint)                    AS value_seq,
       CAST(v.val AS nvarchar(400))          AS current_value,
       e.sap_sync_status
FROM app.vw_gold_equipment AS e
CROSS APPLY (VALUES
    (N'equipment_description',      CONVERT(nvarchar(400), e.equipment_description)),
    (N'equipment_category',         CONVERT(nvarchar(400), e.equipment_category)),
    (N'category_code',              CONVERT(nvarchar(400), e.category_code)),
    (N'object_type',                CONVERT(nvarchar(400), e.object_type)),
    (N'class_type',                 CONVERT(nvarchar(400), e.class_type)),
    (N'functional_location',        CONVERT(nvarchar(400), e.functional_location)),
    (N'startup_date',               CONVERT(nvarchar(400), e.startup_date, 23)),
    (N'acquisition_date',           CONVERT(nvarchar(400), e.acquisition_date, 23)),
    (N'divested_date',              CONVERT(nvarchar(400), e.divested_date, 23)),
    (N'decommissioned_date',        CONVERT(nvarchar(400), e.decommissioned_date, 23)),
    (N'manufacturer',               CONVERT(nvarchar(400), e.manufacturer)),
    (N'model_number',               CONVERT(nvarchar(400), e.model_number)),
    (N'manufacturer_serial_number', CONVERT(nvarchar(400), e.manufacturer_serial_number)),
    (N'manufacturer_part_number',   CONVERT(nvarchar(400), e.manufacturer_part_number)),
    (N'equip_size_dimen',           CONVERT(nvarchar(400), e.equip_size_dimen)),
    (N'construct_year',             CONVERT(nvarchar(400), e.construct_year)),
    (N'construct_month',            CONVERT(nvarchar(400), e.construct_month)),
    (N'criticality',                CONVERT(nvarchar(400), e.criticality)),
    (N'criticality_code',           CONVERT(nvarchar(400), e.criticality_code)),
    (N'cost_center',                CONVERT(nvarchar(400), e.cost_center)),
    (N'planning_plant',             CONVERT(nvarchar(400), e.planning_plant)),
    (N'maintenance_plant',          CONVERT(nvarchar(400), e.maintenance_plant)),
    (N'planner_group',              CONVERT(nvarchar(400), e.planner_group)),
    (N'planner_group_description',  CONVERT(nvarchar(400), e.planner_group_description)),
    (N'failure_catalog',            CONVERT(nvarchar(400), e.failure_catalog)),
    (N'equipment_tag_number',       CONVERT(nvarchar(400), e.equipment_tag_number)),
    (N'equipment_user_status',      CONVERT(nvarchar(400), e.equipment_user_status)),
    (N'user_status_primary',        CONVERT(nvarchar(400), e.user_status_primary)),
    (N'equipment_system_status',    CONVERT(nvarchar(400), e.equipment_system_status)),
    (N'is_deleted',                 CONVERT(nvarchar(400), e.is_deleted)),
    (N'is_inactive',                CONVERT(nvarchar(400), e.is_inactive)),
    (N'profit_center',              CONVERT(nvarchar(400), e.profit_center)),
    (N'profit_center_name',         CONVERT(nvarchar(400), e.profit_center_name)),
    (N'changed_date',               CONVERT(nvarchar(400), e.changed_date, 23))
) AS v (column_name, val)
UNION ALL
SELECT ISNULL(CAST(N'FLOC|' + CAST(f.atlas_floc_id AS nvarchar(12)) + N'|floc|' + v.column_name AS nvarchar(260)), N''),
       CAST(N'FLOC' AS nvarchar(10)), f.atlas_floc_id, CAST(N'floc' AS nvarchar(64)), CAST(v.column_name AS nvarchar(128)),
       CAST(NULL AS nvarchar(20)), CAST(NULL AS nvarchar(30)), CAST(1 AS tinyint), CAST(v.val AS nvarchar(400)), f.sap_sync_status
FROM app.vw_gold_floc AS f
CROSS APPLY (VALUES
    (N'functional_location',             CONVERT(nvarchar(400), f.functional_location)),
    (N'functional_location_id',          CONVERT(nvarchar(400), f.functional_location_id)),
    (N'functional_location_description', CONVERT(nvarchar(400), f.functional_location_description)),
    (N'parent_functional_location',      CONVERT(nvarchar(400), f.parent_functional_location)),
    (N'functional_location_category',    CONVERT(nvarchar(400), f.functional_location_category)),
    (N'category_code',                   CONVERT(nvarchar(400), f.category_code)),
    (N'tech_object_type',                CONVERT(nvarchar(400), f.tech_object_type)),
    (N'class_type',                      CONVERT(nvarchar(400), f.class_type)),
    (N'location',                        CONVERT(nvarchar(400), f.location)),
    (N'latitude',                        CONVERT(nvarchar(400), f.latitude)),
    (N'longitude',                       CONVERT(nvarchar(400), f.longitude)),
    (N'datum',                           CONVERT(nvarchar(400), f.datum)),
    (N'gis_validated',                   CONVERT(nvarchar(400), f.gis_validated)),
    (N'route',                           CONVERT(nvarchar(400), f.route)),
    (N'criticality',                     CONVERT(nvarchar(400), f.criticality)),
    (N'criticality_code',                CONVERT(nvarchar(400), f.criticality_code)),
    (N'cost_center',                     CONVERT(nvarchar(400), f.cost_center)),
    (N'planning_plant',                  CONVERT(nvarchar(400), f.planning_plant)),
    (N'maintenance_plant',               CONVERT(nvarchar(400), f.maintenance_plant)),
    (N'planner_group',                   CONVERT(nvarchar(400), f.planner_group)),
    (N'planner_group_description',       CONVERT(nvarchar(400), f.planner_group_description)),
    (N'floc_user_status',                CONVERT(nvarchar(400), f.floc_user_status)),
    (N'user_status_primary',             CONVERT(nvarchar(400), f.user_status_primary)),
    (N'floc_system_status',              CONVERT(nvarchar(400), f.floc_system_status)),
    (N'is_deleted',                      CONVERT(nvarchar(400), f.is_deleted)),
    (N'is_inactive',                     CONVERT(nvarchar(400), f.is_inactive)),
    (N'divested_date',                   CONVERT(nvarchar(400), f.divested_date, 23)),
    (N'decommissioned_date',             CONVERT(nvarchar(400), f.decommissioned_date, 23)),
    (N'profit_center',                   CONVERT(nvarchar(400), f.profit_center)),
    (N'profit_center_name',              CONVERT(nvarchar(400), f.profit_center_name)),
    (N'changed_date',                    CONVERT(nvarchar(400), f.changed_date, 23))
) AS v (column_name, val)
UNION ALL
SELECT ISNULL(CAST(N'EQUIPMENT|' + CAST(c.atlas_equipment_id AS nvarchar(12)) + N'|equipment_characteristic|' + c.equip_class + N'|' + c.characteristic
                   + N'|' + CAST(c.value_seq AS nvarchar(3)) AS nvarchar(260)), N''),
       CAST(N'EQUIPMENT' AS nvarchar(10)), c.atlas_equipment_id, CAST(N'equipment_characteristic' AS nvarchar(64)), CAST(NULL AS nvarchar(128)),
       CAST(c.equip_class AS nvarchar(20)), CAST(c.characteristic AS nvarchar(30)), c.value_seq, CAST(c.characteristic_value AS nvarchar(400)),
       c.sap_sync_status
FROM app.vw_gold_equipment_characteristic AS c
UNION ALL
SELECT ISNULL(CAST(N'FLOC|' + CAST(c.atlas_floc_id AS nvarchar(12)) + N'|floc_characteristic|' + c.floc_class + N'|' + c.characteristic
                   + N'|' + CAST(c.value_seq AS nvarchar(3)) AS nvarchar(260)), N''),
       CAST(N'FLOC' AS nvarchar(10)), c.atlas_floc_id, CAST(N'floc_characteristic' AS nvarchar(64)), CAST(NULL AS nvarchar(128)),
       CAST(c.floc_class AS nvarchar(20)), CAST(c.characteristic AS nvarchar(30)), c.value_seq, CAST(c.characteristic_value AS nvarchar(400)),
       c.sap_sync_status
FROM app.vw_gold_floc_characteristic AS c;
