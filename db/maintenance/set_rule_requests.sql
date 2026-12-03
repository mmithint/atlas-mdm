/* =====================================================================
   set_rule_requests.sql        V4-5 (decisions D-151, D-152): whether rule results become requests
   Run in the Fabric query editor of ATLAS_SQL_DB, after v45_1b_guard. Change only the two settings below.
   Writes to : app.app_setting
     RULE_RUN_REQUESTS            OFF    no requests from rule results (any caller)
                                  SAMPLE requests only for the first @sample_size objects of each rule (lowest ATLAS id)
                                  ON     requests for every result
     RULE_RUN_REQUEST_SAMPLE_SIZE the number of objects per rule in SAMPLE
   Nothing else happens here: requests are made only when someone presses "Run rules now" (admin, Rules page), or when
   the data engineer's nightly pipeline runs (not built yet).
   ON for all heaters: about 2,113 requests from his two CREATE_REQUEST rules (handoff v0.4 section 9), before he and Oxy
   have confirmed the fired count (2,017 vs about 600). Tell Devansh before you switch ON (02 DA-70).
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* ---- Your two settings --------------------------------------------------------------------------------------- */
DECLARE @mode        nvarchar(10) = N'SAMPLE';   -- OFF, SAMPLE or ON
DECLARE @sample_size int          = 9;           -- objects per rule in SAMPLE (1 to 50)
/* -------------------------------------------------------------------------------------------------------------- */

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL set_rule_requests wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END
IF @mode NOT IN (N'OFF', N'SAMPLE', N'ON') OR @sample_size IS NULL OR @sample_size NOT BETWEEN 1 AND 50
BEGIN
    PRINT 'FAIL set_rule_requests @mode must be OFF, SAMPLE or ON, and @sample_size 1 to 50. Nothing was changed.';
    RETURN;
END

DECLARE @size nvarchar(400) = CAST(@sample_size AS nvarchar(400));
BEGIN TRY
    BEGIN TRANSACTION;

    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULE_RUN_REQUESTS')
        UPDATE app.app_setting SET setting_value = @mode, updated_by = N'system:set_rule_requests', updated_at_utc = SYSUTCDATETIME()
        WHERE setting_key = N'RULE_RUN_REQUESTS';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULE_RUN_REQUESTS', @mode,
                N'OFF: no requests from rule results. SAMPLE: only for the first RULE_RUN_REQUEST_SAMPLE_SIZE objects of each rule. ON: every result (D-151, D-152).',
                0, NULL, N'system:set_rule_requests', SYSUTCDATETIME());

    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULE_RUN_REQUEST_SAMPLE_SIZE')
        UPDATE app.app_setting SET setting_value = @size, updated_by = N'system:set_rule_requests', updated_at_utc = SYSUTCDATETIME()
        WHERE setting_key = N'RULE_RUN_REQUEST_SAMPLE_SIZE';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULE_RUN_REQUEST_SAMPLE_SIZE', @size,
                N'With RULE_RUN_REQUESTS = SAMPLE: how many objects per rule (lowest ATLAS id first) get requests (D-152).',
                0, NULL, N'system:set_rule_requests', SYSUTCDATETIME());

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL set_rule_requests error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + '. Nothing was changed.';
    RETURN;
END CATCH;

DECLARE @now nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'RULE_RUN_REQUESTS');
DECLARE @eng nvarchar(5)   = (SELECT rules_source FROM app.fn_rules_source());
PRINT 'OK   set_rule_requests RULE_RUN_REQUESTS=' + ISNULL(@now, N'?') + ', sample size=' + @size + ', rules engine=' + ISNULL(@eng, N'?')
      + '. Requests are made at the next "Run rules now".';
