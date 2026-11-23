/* =====================================================================
   0011_retire_legacy.sql    MIG-3 (FINAL_PLAN_2.0/04 MIG-3 item 2), migration 11
   Retires what version 2 no longer uses:
     app.field_allowed_value          drop-down lists now come only from the data engineer's ref.domain_value and
                                      ref.class_characteristic_value (decision D-39; 09 section 10). Its rows (the two
                                      FIRED / UNFIRED values of seed 0106 and the four status codes of seed 0108) are
                                      copied to dev.bak0011_field_allowed_value first.
     app.usp_request_record_merge     replaced by app.usp_request_apply_approved (MIG-2)
     app.usp_request_mark_exported    replaced by the SUBMITTED event ingested from gold (MIG-4)
   Run in MIG-3 stage mig3_4, after the reads that replaced them are in place. Written with MIG-2 so that
   tools/schema_check.py can compare the whole migration set with 09 offline.
   Re-runnable: yes. Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0011 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.change_request', N'atlas_entity_id') IS NULL
BEGIN
    PRINT 'FAIL 0011 app.change_request is still in the version-1 shape: run MIG-2 (0008) first. Nothing was changed.';
    RETURN;
END

DECLARE @step nvarchar(200) = N'start', @n_src int, @n_bak int;
BEGIN TRY
    SET @step = N'backup app.field_allowed_value';
    IF OBJECT_ID(N'app.field_allowed_value', N'U') IS NOT NULL
    BEGIN
        IF OBJECT_ID(N'dev.bak0011_field_allowed_value', N'U') IS NULL
            EXEC (N'SELECT * INTO dev.bak0011_field_allowed_value FROM app.field_allowed_value;');
        EXEC sys.sp_executesql N'SELECT @s = (SELECT COUNT(*) FROM app.field_allowed_value), @b = (SELECT COUNT(*) FROM dev.bak0011_field_allowed_value);',
             N'@s int OUTPUT, @b int OUTPUT', @s = @n_src OUTPUT, @b = @n_bak OUTPUT;
        IF @n_src <> @n_bak
            THROW 50811, N'dev.bak0011_field_allowed_value does not have the same row count as app.field_allowed_value (an older copy?). Nothing was dropped.', 1;
        SET @step = N'drop app.field_allowed_value';
        DROP TABLE app.field_allowed_value;
        PRINT 'OK  0011 app.field_allowed_value dropped (' + CAST(@n_bak AS varchar(12)) + ' row(s) kept in dev.bak0011_field_allowed_value)';
    END
    ELSE PRINT 'INFO 0011 app.field_allowed_value is already gone';

    SET @step = N'drop app.usp_request_record_merge';
    IF OBJECT_ID(N'app.usp_request_record_merge', N'P') IS NOT NULL DROP PROCEDURE app.usp_request_record_merge;
    SET @step = N'drop app.usp_request_mark_exported';
    IF OBJECT_ID(N'app.usp_request_mark_exported', N'P') IS NOT NULL DROP PROCEDURE app.usp_request_mark_exported;

    PRINT '0011_retire_legacy RESULT: app.field_allowed_value, usp_request_record_merge and usp_request_mark_exported retired';
END TRY
BEGIN CATCH
    PRINT 'FAIL 0011 at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
