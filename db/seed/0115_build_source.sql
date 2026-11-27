/* =====================================================================
   0115_build_source.sql        Read cutover seed (PLAN_3.0 step 2.2, 26 Nov; decisions D-90, D-92; 09 section 2.1)
   Writes to : app.app_setting
                 BUILD_SOURCE = NONE (insert only: the value the switch file writes later is never overwritten)
                 GOLD_SOURCE  deleted (the first-level views read the data engineer's tables only, D-92)
   Needs     : migration 0002.
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0115.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.app_setting', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0115.1 app.app_setting not found: run migration 0002 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
    SELECT N'BUILD_SOURCE', N'NONE',
           N'Whether the final approval calls the data engineer''s gold.usp_build_golden: NONE (approved requests wait in APPROVED, D-60) until he says REQUEST mode is ready, then DE. Set by its switch file, never by hand (PLAN_3.0/03 section 3.2).',
           0, NULL, N'system:seed', SYSUTCDATETIME()
    WHERE NOT EXISTS (SELECT 1 FROM app.app_setting AS a WHERE a.setting_key = N'BUILD_SOURCE');
    DECLARE @new int = @@ROWCOUNT;
    DELETE FROM app.app_setting WHERE setting_key = N'GOLD_SOURCE';
    DECLARE @gone int = @@ROWCOUNT;
    COMMIT TRANSACTION;
    DECLARE @bs nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'BUILD_SOURCE');
    PRINT 'OK  0115 build source: ' + CAST(@new AS varchar(12)) + ' new setting(s); BUILD_SOURCE is ' + ISNULL(@bs, N'(missing)')
        + '; GOLD_SOURCE rows deleted: ' + CAST(@gone AS varchar(12));
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL 0115.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
