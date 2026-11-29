/* =====================================================================
   0119_new_heater.sql          APP-7b seed: the new heater request (PLAN_3.0/11 section 9; decisions D-85, D-113, D-114)
   Source    : 09 section 12.3 "Left for APP-7b" and 12.7; handoff v0.3 sections 8 (PID_TAG CHAR(60), AtlasOnly) and 9
               (the working list of required-on-create columns).
   Writes to : app.field_catalog
                 PID_TAG             new row: the P&ID tag, the data engineer's ATLAS attribute PID_TAG (class rule
                                     ATTRIBUTE, TEXT 60), for new heaters only (applies_to NEW), submit tier 1 (D-85: the
                                     P&ID tag or the Tech ID, at least one; that "or" is a rule of the submit procedure)
                 EQUIP_CLASS, EQUIPMENT_DESCRIPTION  submit_tier 1 (required to submit a new heater), only while NULL
               app.app_setting NEW_EQUIPMENT_SAP_FALLBACK (insert only): the "Details for SAP" required while the data
                 engineer's cfg.evolve_field_map has no row flagged is_required_on_create (D-113) [INFERRED]: his working
                 list; the catalog profile is failure_catalog; no ABC indicator until he confirms its column (D-114).
                 Comma-separated gold.equipment column names.
   Needs     : seeds 0106, 0110, 0117.
   Re-runnable: yes; an admin's later change is never overwritten.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0119.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.field_catalog', N'form_label') IS NULL
   OR NOT EXISTS (SELECT 1 FROM app.field_catalog WHERE field_code = N'NATIONAL_BOARD_NUMBER')
BEGIN
    PRINT 'FAIL 0119.1 run migration 0016 and seed 0117 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    DECLARE @pid int, @tier int, @settings int;

    BEGIN TRANSACTION;

    INSERT INTO app.field_catalog
        (field_code, label, entity_type, data_type, max_length, unit, allowed_values_source, is_key_verification_field, is_editable,
         display_group, display_order, is_mandatory_for_submission, characteristic_name, is_active, target_table, column_name,
         class_rule, class_name, change_action, domain_name, domain_parent_column, form_section, applies_to, allows_does_not_exist,
         submit_tier, form_label)
    SELECT N'PID_TAG', N'P&ID tag', N'EQUIPMENT', N'TEXT', 60, NULL, N'NONE', 0, 1,
           N'ADDITIONAL', 2, 0, N'PID_TAG', 1, N'equipment_characteristic', NULL,
           N'ATTRIBUTE', NULL, N'SET', NULL, NULL, N'ATTRIBUTE', N'NEW', 0,
           1, N'P&ID Tag'
    WHERE NOT EXISTS (SELECT 1 FROM app.field_catalog WHERE field_code = N'PID_TAG');
    SET @pid = @@ROWCOUNT;

    UPDATE app.field_catalog SET submit_tier = 1
    WHERE field_code IN (N'EQUIP_CLASS', N'EQUIPMENT_DESCRIPTION', N'EQUIPMENT_TAG_NUMBER') AND submit_tier IS NULL;
    SET @tier = @@ROWCOUNT;

    INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
    SELECT N'NEW_EQUIPMENT_SAP_FALLBACK', N'category_code,object_type,user_status_primary,maintenance_plant,startup_date,failure_catalog',
           N'New heater, "Details for SAP" (D-113, D-114): the gold.equipment columns required before the final approval while the data engineer''s cfg.evolve_field_map has no active EQUIPMENT row with is_required_on_create = 1. His handoff section 9 working list; catalog profile = failure_catalog; no ABC indicator until he confirms its column (DA-64). His rows replace it automatically.',
           1, N'DA-63', N'system:seed', SYSUTCDATETIME()
    WHERE NOT EXISTS (SELECT 1 FROM app.app_setting AS a WHERE a.setting_key = N'NEW_EQUIPMENT_SAP_FALLBACK');
    SET @settings = @@ROWCOUNT;

    COMMIT TRANSACTION;

    DECLARE @tier1 int = (SELECT COUNT(*) FROM app.field_catalog WHERE submit_tier = 1 AND is_active = 1);
    DECLARE @fb nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'NEW_EQUIPMENT_SAP_FALLBACK');
    PRINT 'OK  0119 new heater: PID_TAG ' + CAST(@pid AS varchar(12)) + ' inserted; submit tier set on ' + CAST(@tier AS varchar(12))
        + ' row(s); ' + CAST(@tier1 AS varchar(12)) + ' active tier-1 fields; NEW_EQUIPMENT_SAP_FALLBACK ' + ISNULL(@fb, N'(missing)')
        + ' (' + CAST(@settings AS varchar(12)) + ' new)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL 0119.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
