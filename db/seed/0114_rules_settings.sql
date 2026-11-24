/* =====================================================================
   0114_rules_settings.sql      MIG-7 seed: the switch between the rules stand-in and the data engineer's rules engine
   Source    : FINAL_PLAN_2.0/09 section 2.1 ("Row added by seed 0114"); 03 sections 3.4 and 4.5.
   Writes to : app.app_setting (1 row: RULES_SOURCE = DEV)
   Needs     : migration 0002.
   Re-runnable: yes, INSERT-ONLY: the value mig7_switch_rules_to_real.sql writes at gate G3 is never overwritten.
   (0112 is reserved for the routing row of WA-17, 0113 for the field form catalogue of APP-7a.)
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0114.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.app_setting', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0114.1 app.app_setting not found: run migration 0002 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
    SELECT N'RULES_SOURCE', N'DEV',
           N'Which rules engine the rule wrappers call: DEV (the rules stand-in dev.usp_rules_*) until gate G3, then RULES (the data engineer''s rules.* procedures). Set by mig7_switch_rules_to_real.sql, never by hand (03 section 4.5).',
           0, NULL, N'system:seed', SYSUTCDATETIME()
    WHERE NOT EXISTS (SELECT 1 FROM app.app_setting AS a WHERE a.setting_key = N'RULES_SOURCE');
    DECLARE @new int = @@ROWCOUNT;
    DECLARE @src nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'RULES_SOURCE');
    PRINT 'OK  0114 rules settings: ' + CAST(@new AS varchar(12)) + ' new setting(s) of 1; RULES_SOURCE is ' + ISNULL(@src, N'(missing)');
END TRY
BEGIN CATCH
    PRINT 'FAIL 0114.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
