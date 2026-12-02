/* =====================================================================
   switch_rules_to_de.sql       V4-5 (decision D-150 B, D): the app's rule wrappers call the data engineer's rules engine
   Replaces the planned mig7_switch_rules_to_real.sql (never written). Run once, after the views of v45_1 are in place.
   Writes to : app.app_setting
     RULES_SOURCE      = RULES  (app.fn_rules_source: save, test, publish, retire, run, validate call rules.usp_*)
     RULE_RUN_REQUESTS = OFF    ("Run rules now" stores the run but makes no requests until he confirms run 57, D-150 D)
   Undo      : set RULES_SOURCE back to DEV and re-run the previous rules views (the stand-in's dev storage is kept).
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL switch_rules_to_de wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END

DECLARE @missing int =
      CASE WHEN OBJECT_ID(N'rules.usp_save_rule_draft', N'P') IS NULL THEN 1 ELSE 0 END
    + CASE WHEN OBJECT_ID(N'rules.usp_test_rule', N'P')       IS NULL THEN 1 ELSE 0 END
    + CASE WHEN OBJECT_ID(N'rules.usp_publish_rule', N'P')    IS NULL THEN 1 ELSE 0 END
    + CASE WHEN OBJECT_ID(N'rules.usp_retire_rule', N'P')     IS NULL THEN 1 ELSE 0 END
    + CASE WHEN OBJECT_ID(N'rules.usp_run_rules', N'P')       IS NULL THEN 1 ELSE 0 END
    + CASE WHEN OBJECT_ID(N'rules.usp_validate_change', N'P') IS NULL THEN 1 ELSE 0 END;
IF @missing > 0
BEGIN
    PRINT 'FAIL switch_rules_to_de ' + CAST(@missing AS varchar(12)) + ' of his 6 rules procedures not found. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    BEGIN TRANSACTION;

    UPDATE app.app_setting
    SET setting_value = N'RULES', updated_by = N'system:switch_rules_to_de', updated_at_utc = SYSUTCDATETIME()
    WHERE setting_key = N'RULES_SOURCE';
    IF @@ROWCOUNT = 0
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULES_SOURCE', N'RULES',
                N'Which rules engine the rule wrappers call: DEV (the rules stand-in dev.usp_rules_*) or RULES (the data engineer''s rules.* procedures). Set by db/maintenance/switch_rules_to_de.sql (D-150).',
                0, NULL, N'system:switch_rules_to_de', SYSUTCDATETIME());

    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULE_RUN_REQUESTS')
        UPDATE app.app_setting
        SET setting_value = N'OFF', updated_by = N'system:switch_rules_to_de', updated_at_utc = SYSUTCDATETIME()
        WHERE setting_key = N'RULE_RUN_REQUESTS';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULE_RUN_REQUESTS', N'OFF',
                N'ON: "Run rules now" turns CREATE_REQUEST results into requests. OFF: the run is stored and counted, no requests (D-150 D; until the data engineer confirms his run 57, handoff v0.4 section 9).',
                0, NULL, N'system:switch_rules_to_de', SYSUTCDATETIME());

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL switch_rules_to_de error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + '. Nothing was changed.';
    RETURN;
END CATCH;

DECLARE @src nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'RULES_SOURCE');
DECLARE @req nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'RULE_RUN_REQUESTS');
DECLARE @eng nvarchar(5)   = (SELECT rules_source FROM app.fn_rules_source());
PRINT 'OK   switch_rules_to_de RULES_SOURCE=' + ISNULL(@src, N'?') + ', RULE_RUN_REQUESTS=' + ISNULL(@req, N'?')
      + ', engine the app now calls=' + ISNULL(@eng, N'?');
