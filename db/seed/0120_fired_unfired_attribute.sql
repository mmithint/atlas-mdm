/* =====================================================================
   0120_fired_unfired_attribute.sql   V4-5 seed (decision D-154): FIRED_UNFIRED becomes an ATLAS attribute field
   Source    : handoff v0.4 (PLAN_3.0/14) sections 5.2 to 5.4 and 6.1: FIRED_UNFIRED is his ATLAS attribute; on HEATER
               classes it is ATLAS-only, on the two vessel classes his map sends it to VE_FIRED_OR_UNFIRED; his build
               resolves the target when class_name is NULL. Values: the constants FIRED, UNFIRED, UNKNOWN (checked in
               app.fn_value_check, D-154).
   Writes to : app.field_catalog (1 row: FIRED_UNFIRED). Before: target VE_FIRED_OR_UNFIRED on any assigned class that
               has it (class rule ANY_ASSIGNED, SAP value list), so heater classes offered no fired target.
               After: class rule ATTRIBUTE like the other eight attributes (seed 0117), characteristic FIRED_UNFIRED, class
               NULL, TEXT 20, no table list.
   Needs     : seeds 0106, 0110, 0117 (migration 0016: class rule ATTRIBUTE).
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0120.0 wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM app.field_catalog WHERE field_code = N'FIRED_UNFIRED')
BEGIN
    PRINT 'FAIL 0120.1 app.field_catalog has no FIRED_UNFIRED row: run seeds 0106, 0110, 0117 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    UPDATE app.field_catalog
    SET data_type = N'TEXT', max_length = 20, allowed_values_source = N'NONE',
        target_table = N'equipment_characteristic', column_name = NULL, characteristic_name = N'FIRED_UNFIRED',
        class_rule = N'ATTRIBUTE', class_name = NULL, change_action = N'SET', domain_name = NULL, domain_parent_column = NULL
    WHERE field_code = N'FIRED_UNFIRED';

    DECLARE @rule nvarchar(12), @chr nvarchar(30);
    SELECT @rule = class_rule, @chr = characteristic_name FROM app.field_catalog WHERE field_code = N'FIRED_UNFIRED';
    PRINT 'OK  0120 FIRED_UNFIRED: class rule ' + ISNULL(@rule, N'?') + ', characteristic ' + ISNULL(@chr, N'?')
          + ' (his build resolves it; values FIRED, UNFIRED, UNKNOWN)';
END TRY
BEGIN CATCH
    PRINT 'FAIL 0120.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
