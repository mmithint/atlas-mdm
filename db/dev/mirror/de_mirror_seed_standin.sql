/* =====================================================================
   de_mirror_seed_standin.sql   MIG-7: mock rows for the rules stand-in's mirror tables (decision D-55)
   Needs : de_mirror_seed.sql (the gold mirror rows) and the tables of de_mirror_ddl_standin.sql.
   Loads each table only when it is EMPTY, in one transaction (to reload one: delete its rows, run again).
   Deterministic. Everything is fake: SYN- names, SYN MFR manufacturers, equipment numbers 990000000001..

   DATA PLAN (FINAL_PLAN_2.0/09 section 11)
     dev.sap_equipment   one row per mirror equipment that has an equipment number, copied from dev.gold_equipment
                         as it is when this runs; on every 97th equipment (atlas id -97, -194, ..) SAP holds the
                         manufacturer with " INC" added, an alias, so SAP and gold differ on purpose (30 rows)
     dev.sap_floc        one row per mirror FLOC, copied from dev.gold_floc
     dev.rules_value_alias            SYN MFR A INC / B INC / C INC -> SYN MFR A / B / C (active);
                                      SYN MFR D LTD -> SYN MFR D (not approved yet: is_active 0)
     dev.rules_class_combination_map  the planted CLASS_MISMATCH heaters: equipment class BOILER with class type
                                      FIRED SEPARATOR -> class HEATER; class BOILER with class type LINE HEATER ->
                                      class type BOILER
     dev.rules_data_correction        a Tech ID for each of the first five MISSING_TAG heaters (-127, -254, -381,
                                      -508, -635); entity_key = the equipment number
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL de_mirror_seed_standin wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'dev.sap_equipment', N'U') IS NULL OR OBJECT_ID(N'dev.rules_data_correction', N'U') IS NULL
   OR OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NULL
BEGIN
    PRINT 'FAIL de_mirror_seed_standin the stand-in tables are missing: run de_mirror_ddl_standin first. Nothing was run.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM dev.gold_equipment)
BEGIN
    PRINT 'FAIL de_mirror_seed_standin the gold mirror is empty: run de_mirror_seed first. Nothing was run.';
    RETURN;
END

DECLARE @t0 datetime2(3) = CAST(N'2026-11-20T01:00:00.000' AS datetime2(3));   -- the synthetic SAP load, before the build
DECLARE @batch int = -1;
DECLARE @by nvarchar(256) = N'system:mirror-seed';
DECLARE @loaded nvarchar(400) = N'';

BEGIN TRY
    BEGIN TRANSACTION;

    IF NOT EXISTS (SELECT 1 FROM dev.sap_equipment)
    BEGIN
        INSERT INTO dev.sap_equipment
            (equipment_number, equipment_description, equipment_category, category_code, object_type, class_type,
             functional_location, startup_date, acquisition_date, divested_date, decommissioned_date, manufacturer,
             model_number, manufacturer_serial_number, manufacturer_part_number, construct_year, construct_month, criticality,
             criticality_code, cost_center, planning_plant, maintenance_plant, planner_group, planner_group_description,
             failure_catalog, equipment_tag_number, equipment_user_status, user_status_primary, equipment_system_status,
             is_deleted, is_inactive, profit_center, profit_center_name, changed_date, _row_hash, _source_loaded_at_utc, _batch_id)
        SELECT e.equipment_number, e.equipment_description, e.equipment_category, e.category_code, e.object_type, e.class_type,
               e.functional_location, e.startup_date, e.acquisition_date, e.divested_date, e.decommissioned_date,
               CASE WHEN e.atlas_equipment_id % 97 = 0 AND e.manufacturer IS NOT NULL THEN LEFT(e.manufacturer + N' INC', 30) ELSE e.manufacturer END,
               e.model_number, e.manufacturer_serial_number, e.manufacturer_part_number, e.construct_year, e.construct_month, e.criticality,
               e.criticality_code, e.cost_center, e.planning_plant, e.maintenance_plant, e.planner_group, e.planner_group_description,
               e.failure_catalog, e.equipment_tag_number, e.equipment_user_status, e.user_status_primary, e.equipment_system_status,
               ISNULL(e.is_deleted, 0), ISNULL(e.is_inactive, 0), e.profit_center, e.profit_center_name, e.changed_date,
               CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(N'SYN-SAP-EQ|', e.equipment_number)), 2), @t0, @batch
        FROM dev.gold_equipment AS e
        WHERE e.equipment_number IS NOT NULL;
        SET @loaded += N' sap_equipment ' + CAST(@@ROWCOUNT AS nvarchar(12)) + N';';
    END

    IF NOT EXISTS (SELECT 1 FROM dev.sap_floc)
    BEGIN
        INSERT INTO dev.sap_floc
            (functional_location, functional_location_id, functional_location_description, parent_functional_location,
             functional_location_category, category_code, tech_object_type, class_type, hierarchy_depth, level1_id, level2_id,
             level3_id, level4_id, level5_id, level6_id, level7_id, location, latitude, longitude, latitude_num, longitude_num,
             datum, gis_validated, gis_validated_flag, route, criticality, criticality_code, cost_center, planning_plant,
             maintenance_plant, planner_group, planner_group_description, floc_user_status, user_status_primary,
             floc_system_status, is_deleted, is_inactive, divested_date, decommissioned_date, profit_center, profit_center_name,
             changed_date, _row_hash, _source_loaded_at_utc, _batch_id)
        SELECT f.functional_location, f.functional_location_id, f.functional_location_description, f.parent_functional_location,
               f.functional_location_category, f.category_code, f.tech_object_type, f.class_type, f.hierarchy_depth, f.level1_id,
               f.level2_id, f.level3_id, f.level4_id, f.level5_id, f.level6_id, f.level7_id, f.location, f.latitude, f.longitude,
               f.latitude_num, f.longitude_num, f.datum, f.gis_validated, f.gis_validated_flag, f.route, f.criticality,
               f.criticality_code, f.cost_center, f.planning_plant, f.maintenance_plant, f.planner_group,
               f.planner_group_description, f.floc_user_status, f.user_status_primary, f.floc_system_status, f.is_deleted,
               f.is_inactive, f.divested_date, f.decommissioned_date, f.profit_center, f.profit_center_name, f.changed_date,
               CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(N'SYN-SAP-FL|', f.functional_location)), 2), @t0, @batch
        FROM dev.gold_floc AS f;
        SET @loaded += N' sap_floc ' + CAST(@@ROWCOUNT AS nvarchar(12)) + N';';
    END

    IF NOT EXISTS (SELECT 1 FROM dev.rules_value_alias)
    BEGIN
        INSERT INTO dev.rules_value_alias
            (alias_id, target_table, column_name, characteristic_name, alias_value, canonical_value, is_active, approved_by, approved_at_utc, source_ref) VALUES
            (1, N'equipment', N'manufacturer', NULL, N'SYN MFR A INC', N'SYN MFR A', 1, @by, @t0, N'SYN intake workbook'),
            (2, N'equipment', N'manufacturer', NULL, N'SYN MFR B INC', N'SYN MFR B', 1, @by, @t0, N'SYN intake workbook'),
            (3, N'equipment', N'manufacturer', NULL, N'SYN MFR C INC', N'SYN MFR C', 1, @by, @t0, N'SYN intake workbook'),
            (4, N'equipment', N'manufacturer', NULL, N'SYN MFR D LTD', N'SYN MFR D', 0, NULL, NULL, N'SYN intake workbook (not approved yet)');
        SET @loaded += N' rules_value_alias 4;';
    END

    IF NOT EXISTS (SELECT 1 FROM dev.rules_class_combination_map)
    BEGIN
        INSERT INTO dev.rules_class_combination_map
            (map_id, entity_type, current_floc_class, current_equip_class, current_class_type, current_fired, target_floc_class,
             target_equip_class, target_class_type, target_fired, is_active, source_ref, changed_by, changed_at_utc) VALUES
            (1, N'EQUIPMENT', NULL, N'BOILER', N'FIRED SEPARATOR', NULL, NULL, N'HEATER', N'FIRED SEPARATOR', NULL, 1, N'SYN heater rules draft', @by, @t0),
            (2, N'EQUIPMENT', NULL, N'BOILER', N'LINE HEATER',     NULL, NULL, N'BOILER', N'BOILER',          NULL, 1, N'SYN heater rules draft', @by, @t0);
        SET @loaded += N' rules_class_combination_map 2;';
    END

    IF NOT EXISTS (SELECT 1 FROM dev.rules_data_correction)
    BEGIN
        INSERT INTO dev.rules_data_correction
            (correction_id, entity_type, entity_key, target_table, column_name, characteristic_name, original_value, corrected_value,
             status, reason, requested_by, source_ref)
        SELECT ROW_NUMBER() OVER (ORDER BY e.atlas_equipment_id DESC), N'EQUIPMENT', CAST(e.equipment_number AS nvarchar(40)), N'equipment',
               N'equipment_tag_number', NULL, N'', N'SYN-TAG-FIX-' + RIGHT(N'000' + CAST(-e.atlas_equipment_id AS nvarchar(4)), 4),
               N'ACTIVE', N'SYN correction file: Tech ID read on site', @by, N'SYN correction file'
        FROM dev.gold_equipment AS e
        WHERE e.atlas_equipment_id IN (-127, -254, -381, -508, -635) AND e.equipment_number IS NOT NULL;
        SET @loaded += N' rules_data_correction ' + CAST(@@ROWCOUNT AS nvarchar(12)) + N';';
    END

    COMMIT TRANSACTION;
    IF @loaded = N''
        PRINT 'INFO de_mirror_seed_standin every stand-in table already has rows: nothing loaded';
    ELSE
        PRINT 'OK  de_mirror_seed_standin loaded:' + @loaded;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL de_mirror_seed_standin error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Nothing was loaded.';
END CATCH;
