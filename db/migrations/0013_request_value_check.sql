/* =====================================================================
   0013_request_value_check.sql   MIG-2 fix (found 22 Nov in Fabric: t_request_approval_rules R8, Msg 547)
   ck_change_request_value (0008) allowed an empty new_value only while NEEDS_VALUE, so withdrawing a NEEDS_VALUE request
   (CANCELLED, still without a value) was refused. A request withdrawn before anyone gave the value has none: allow it.
   New rule: new_value IS NOT NULL OR status IN (NEEDS_VALUE, CANCELLED) OR source NEW_CHARACTERISTIC.
   No column changes (09 unchanged). Re-runnable: yes. Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0013 wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.change_request', N'atlas_entity_id') IS NULL
BEGIN
    PRINT 'FAIL 0013 run 0008 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    IF OBJECT_ID(N'app.ck_change_request_value', N'C') IS NOT NULL
       AND OBJECT_DEFINITION(OBJECT_ID(N'app.ck_change_request_value')) NOT LIKE N'%CANCELLED%'
        ALTER TABLE app.change_request DROP CONSTRAINT ck_change_request_value;
    IF OBJECT_ID(N'app.ck_change_request_value', N'C') IS NULL
        EXEC (N'ALTER TABLE app.change_request ADD CONSTRAINT ck_change_request_value CHECK (new_value IS NOT NULL OR request_status IN (N''NEEDS_VALUE'', N''CANCELLED'') OR source_type = N''NEW_CHARACTERISTIC'');');
    PRINT '0013_request_value_check RESULT: a withdrawn request without a value is allowed';
END TRY
BEGIN CATCH
    PRINT 'FAIL 0013 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
