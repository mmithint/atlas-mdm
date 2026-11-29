/* =====================================================================
   0017_field_submission_kind.sql  APP-7b New heater request (PLAN_3.0/09 section 5.0), migration 17
   Changes, re-runnable:
     app.field_submission    submission_kind nvarchar(12) -> nvarchar(16). 0012 allowed 'NEW_EQUIPMENT' in its CHECK but
                             gave the column 12 characters, and the value has 13; nothing wrote it before APP-7b (found
                             by t_new_record, 29 Nov: error 2628). The two CHECKs that read the column are dropped and
                             created again around the change (same definitions as 0012).
   Rows are kept (widening never truncates). Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0017 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.field_submission', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0017 run 0012 first (app.field_submission). Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @step nvarchar(200) = N'start';

BEGIN TRY
    IF COL_LENGTH(N'app.field_submission', N'submission_kind') < 32   -- bytes: nvarchar(16) = 32
    BEGIN
        BEGIN TRANSACTION;
        SET @step = N'drop the two CHECKs';
        IF OBJECT_ID(N'app.ck_field_submission_kind', N'C') IS NOT NULL
            ALTER TABLE app.field_submission DROP CONSTRAINT ck_field_submission_kind;
        IF OBJECT_ID(N'app.ck_field_submission_equipment', N'C') IS NOT NULL
            ALTER TABLE app.field_submission DROP CONSTRAINT ck_field_submission_equipment;
        SET @step = N'widen submission_kind';
        ALTER TABLE app.field_submission ALTER COLUMN submission_kind nvarchar(16) NOT NULL;
        SET @step = N'create the two CHECKs again';
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_kind CHECK (submission_kind IN (N''VERIFY'', N''NEW_EQUIPMENT''));');
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_equipment CHECK (submission_kind = N''NEW_EQUIPMENT'' OR atlas_equipment_id IS NOT NULL);');
        COMMIT TRANSACTION;
        PRINT 'OK  0017 app.field_submission.submission_kind is nvarchar(16)';
    END
    ELSE
        PRINT 'OK  0017 app.field_submission.submission_kind already nvarchar(16) or wider: nothing to do';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0017 app.field_submission at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0017_field_submission_kind RESULT: OK';
ELSE PRINT '0017_field_submission_kind RESULT: ' + CAST(@failed AS varchar(12)) + ' PART(S) FAILED';
