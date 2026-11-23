/* =====================================================================
   t_rule_results_to_requests.sql  MIG-4 test: app.usp_request_from_rule_results (FINAL_PLAN_2.0/03 sections 5 and 6.2;
                                   handoff 5.4, G-08; table 09 section 6.1)
   Objects: app.usp_request_from_rule_results, app.rule_result_request, app.usp_request_create (source BUSINESS_RULE),
            app.notification (RULE_REQUESTS_DIGEST); the test's own rules, runs and results in the dev mirror.
   Fixture mode: session flag, fixture REQUESTS, ONE TRANSACTION ROLLED BACK; flag reset at the end and on error.
   Final line: `t_rule_results_to_requests RESULT: ...`

   Run -900901 (rule FXT_RULE_A unless named), results:
     -900101  -900011 fired/unfired UNFIRED -> FIRED            CREATED
     -900102  -900012 fired/unfired, no proposed value           NEEDS_VALUE_CREATED (held by the rule's resolution group)
     -900103  REPORT_ONLY (rule FXT_RULE_R)                      never read, never recorded
     -900104  -900011 functional_location (F-03)                 INVALID_TARGET (refused by usp_request_create)
     -900105  -900011 target table pump_curve                    INVALID_TARGET (no target code)
     -900100  as -900101, another result hash                    DUPLICATE_SUPPRESSED (request of -900101;
                                                                 ids are read in ascending order, so it must be above -900101)
     -900107  -900013 fired/unfired UNFIRED -> FIRED, hash H7    CREATED (then rejected)
     -900109  rule FXT_RULE_X, which does not exist              ERROR (one bad row does not stop the others)
   Run -900902: -900108 as -900107, same hash H7                 REJECTION_MEMORY (request of -900107)

   R1  the result row and OUTPUT parameters of run -900901
   R2  the created request: BUSINESS_RULE, system:rule-run, rule, run, result id and hash, target, PENDING_RESPONSIBLE
   R3  NULL proposed value -> NEEDS_VALUE, returned to the rule's resolution group
   R4  INVALID_TARGET and ERROR are recorded with their message and no request; REPORT_ONLY is not recorded
   R5  one digest per group (RULE_REQUESTS_DIGEST), no per-request notification
   R6  a rerun of the same run creates nothing and sends nothing (all 7 already recorded)
   R7  rejection memory: run -900902 -> REJECTION_MEMORY, no new request
   R8  refusals: a person who is not an admin (50245), no run (50246), an unknown run (50247)
   R9  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_rule_results_to_requests wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_from_rule_results', N'P') IS NULL OR OBJECT_ID(N'app.rule_result_request', N'U') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_rule_results_to_requests run mig4_1 first (and MIG-1, MIG-2). Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @k int, @st nvarchar(24);
DECLARE @sys nvarchar(256) = N'system:t_rule_results', @zero bit = 0, @run1 bigint = -900901, @run2 bigint = -900902, @nrun bigint = NULL, @bad bigint = -900999;
DECLARE @made int, @supp int, @req1 bigint, @req7 bigint, @ns nvarchar(24), @na bit;
DECLARE @u_resp nvarchar(256) = N'tr.responsible@example.test', @u_admin nvarchar(256) = N'tr.admin@example.test', @u_other nvarchar(256) = N'tr.other@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64), @reject nvarchar(10) = N'REJECT', @cmt nvarchar(1000) = N't_rule_results: not this one';
DECLARE @t0 datetime2(3) = CAST(N'2026-11-21T02:00:00.000' AS datetime2(3));
DECLARE @h7 char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-7'), 2);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group, @ag = accountable_group FROM @route;
    IF @rg IS NULL OR @rg = N'UNROUTED'
        THROW 50999, N'setup: OP RES DB NM does not route (run seeds 0103 to 0105).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000051a1', @u_resp,  N'TR responsible', 1, N'test:t_rule_results'),
        (N'00000000-0000-4000-8000-0000000051a2', @u_admin, N'TR admin',       1, N'test:t_rule_results'),
        (N'00000000-0000-4000-8000-0000000051a3', @u_other, N'TR other',       1, N'test:t_rule_results');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@rg, @u_resp, 1, N'test:t_rule_results');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TR admin', N'Admin', N'ALL_ORCM', NULL, 1);

    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULE_REQUEST_NOTIFY')
        UPDATE app.app_setting SET setting_value = N'DIGEST' WHERE setting_key = N'RULE_REQUEST_NOTIFY';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULE_REQUEST_NOTIFY', N'DIGEST', N't_rule_results', 0, NULL, N'test:t_rule_results', SYSUTCDATETIME());

    /* ---- the test's rules, runs and results ---------------------------------------------------------------------------- */
    INSERT INTO dev.rules_business_rule
        (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc, published_by, published_at_utc)
    VALUES
        (N'FXT_RULE_A', 1, N'FXT heaters must be fired', N'synthetic test rule', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1', REPLICATE('0', 64), N'PUBLISHED',
         @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'FXT_RULE_R', 1, N'FXT report only', N'synthetic test rule', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('0', 64), N'PUBLISHED',
         @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0);
    INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc, completed_at_utc, status, row_count, duration_ms, error_message) VALUES
        (@run1, N'FXT_RULE_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 7, 10, NULL),
        (@run1, N'FXT_RULE_R', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL),
        (@run2, N'FXT_RULE_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL);
    INSERT INTO dev.rules_rule_result
        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
         proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type, functional_location,
         result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
    VALUES
        (-900101, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900011, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-1'), 2), @t0, NULL, N'{"seen":"UNFIRED"}', N'FXT_HEATER', N'SET'),
        (-900102, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900012, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', NULL,
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-2'), 2), @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900103, @run1, N'FXT_RULE_R', 1, N'EQUIPMENT', -900014, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT report only', N'WARN', N'REPORT_ONLY', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-3'), 2), @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900104, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900011, N'equipment', N'functional_location', NULL, N'SYN-FXT-FL-11', N'SYN-FXT-FL-12',
         N'FXT move', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', NULL, NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-4'), 2), @t0, NULL, NULL, NULL, N'SET'),
        (-900105, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900011, N'pump_curve', N'flow', NULL, N'1', N'2',
         N'FXT unknown table', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', NULL, NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-5'), 2), @t0, NULL, NULL, NULL, N'SET'),
        (-900100, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900011, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-6'), 2), @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900107, @run1, N'FXT_RULE_A', 1, N'EQUIPMENT', -900013, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         @h7, @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900109, @run1, N'FXT_RULE_X', 1, N'EQUIPMENT', -900015, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT rule that does not exist', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-9'), 2), @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900108, @run2, N'FXT_RULE_A', 1, N'EQUIPMENT', -900013, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, NULL,
         @h7, @t0, NULL, NULL, N'FXT_HEATER', N'SET');

    /* ---- R1 the first run ------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF @made = 3 AND @supp = 1
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1) = 7
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'CREATED') = 2
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'NEEDS_VALUE_CREATED') = 1
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'DUPLICATE_SUPPRESSED') = 1
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'INVALID_TARGET') = 2
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'ERROR') = 1
        PRINT 'OK   R1 run -900901: 7 results read (REPORT_ONLY left out): 2 created + 1 needing a value (requests_created 3), 1 suppressed, 2 invalid, 1 error';
    ELSE BEGIN SET @fails += 1; SET @k = (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1); PRINT 'FAIL R1 requests_created ' + ISNULL(CAST(@made AS varchar(12)), 'NULL') + ', requests_suppressed ' + ISNULL(CAST(@supp AS varchar(12)), 'NULL') + ', rows recorded ' + CAST(@k AS varchar(12)); END

    /* ---- R2 the created request ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @req1 = request_id FROM app.rule_result_request WHERE result_id = -900101 AND outcome = N'CREATED';
    IF EXISTS (SELECT 1 FROM app.change_request
               WHERE request_id = @req1 AND source_type = N'BUSINESS_RULE' AND requested_by = N'system:rule-run' AND source_rule_id = N'FXT_RULE_A'
                 AND source_rule_version = 1 AND source_run_id = @run1 AND source_result_id = -900101
                 AND source_result_hash = CONVERT(char(64), HASHBYTES('SHA2_256', N'tr-hash-1'), 2)
                 AND atlas_entity_id = -900011 AND target_table = N'equipment_characteristic' AND characteristic_name = N'VE_FIRED_OR_UNFIRED'
                 AND old_value = N'UNFIRED' AND new_value = N'FIRED' AND request_status = N'PENDING_RESPONSIBLE')
        PRINT 'OK   R2 the request: BUSINESS_RULE by system:rule-run, with rule, run, result id and hash, target and values; PENDING_RESPONSIBLE';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2 the request of result -900101 is missing or wrong'; END

    /* ---- R3 NEEDS_VALUE ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.rule_result_request AS p JOIN app.change_request AS c ON c.request_id = p.request_id
               WHERE p.result_id = -900102 AND p.outcome = N'NEEDS_VALUE_CREATED' AND c.request_status = N'NEEDS_VALUE' AND c.new_value IS NULL
                 AND c.return_recipient_type = N'GROUP' AND c.return_recipient = @rg)
        PRINT 'OK   R3 no proposed value -> NEEDS_VALUE, held by the rule''s resolution group';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3 the result without a value did not make a NEEDS_VALUE request for the resolution group'; END

    /* ---- R4 invalid and error rows ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF (SELECT COUNT(*) FROM app.rule_result_request WHERE result_id IN (-900104, -900105) AND outcome = N'INVALID_TARGET' AND request_id IS NULL AND message IS NOT NULL) <> 2
        SET @txt += N' the two invalid targets are not recorded INVALID_TARGET with a message;';
    IF NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = -900109 AND outcome = N'ERROR' AND request_id IS NULL AND message LIKE N'Error 50108%')
        SET @txt += N' the unknown rule is not recorded ERROR 50108;';
    IF EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = -900103)
        SET @txt += N' the REPORT_ONLY result was recorded;';
    IF NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = -900100 AND outcome = N'DUPLICATE_SUPPRESSED' AND request_id = @req1)
        SET @txt += N' the duplicate does not point at the first request;';
    IF @txt = N'' PRINT 'OK   R4 invalid targets and an unknown rule are recorded with their message and no request; the duplicate points at the open request; REPORT_ONLY is not recorded';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4' + @txt; END

    /* ---- R5 one digest per group ----------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF (SELECT COUNT(*) FROM app.notification WHERE recipient_email = @u_resp AND topic = N'RULE_REQUESTS_DIGEST') = 1
       AND NOT EXISTS (SELECT 1 FROM app.notification AS n JOIN app.change_request AS c ON c.request_id = n.request_id
                       WHERE c.source_run_id IN (@run1, @run2) AND n.topic IN (N'REQUEST_PENDING_RESPONSIBLE', N'REQUEST_NEEDS_VALUE'))
        PRINT 'OK   R5 one RULE_REQUESTS_DIGEST per group; no message per request';
    ELSE BEGIN SET @fails += 1; SET @k = (SELECT COUNT(*) FROM app.notification WHERE recipient_email = @u_resp AND topic = N'RULE_REQUESTS_DIGEST'); PRINT 'FAIL R5 digest count for a group member: ' + CAST(@k AS varchar(12)); END

    /* ---- R6 a rerun creates nothing ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF @made = 0 AND @supp = 0
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1) = 7
       AND (SELECT COUNT(*) FROM app.change_request WHERE source_run_id = @run1) = 3
       AND (SELECT COUNT(*) FROM app.notification WHERE recipient_email = @u_resp AND topic = N'RULE_REQUESTS_DIGEST') = 1
        PRINT 'OK   R6 a rerun of the same run: all 7 already processed, nothing created, no new digest';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6 the rerun created or sent something'; END

    /* ---- R7 rejection memory ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @req7 = request_id FROM app.rule_result_request WHERE result_id = -900107;
    EXEC app.usp_request_decide @request_id = @req7, @actor_email = @u_admin, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_from_rule_results @run_id = @run2, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF @ns = N'REJECTED' AND @made = 0 AND @supp = 1
       AND EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = -900108 AND outcome = N'REJECTION_MEMORY' AND request_id = @req7)
       AND (SELECT COUNT(*) FROM app.change_request WHERE atlas_entity_id = -900013 AND source_type = N'BUSINESS_RULE') = 1
        PRINT 'OK   R7 the same result hash after a rejection -> REJECTION_MEMORY (points at the rejected request), no new request';
    ELSE BEGIN SET @fails += 1; SET @st = (SELECT outcome FROM app.rule_result_request WHERE result_id = -900108); PRINT 'FAIL R7 rejection memory: decision ' + ISNULL(@ns, N'NULL') + N', outcome ' + ISNULL(@st, N'none'); END

    /* ---- R8 refusals ------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50245 SET @txt += N' a non-admin person gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_from_rule_results @run_id = @nrun, @actor = @sys, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50246 SET @txt += N' no run gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_from_rule_results @run_id = @bad, @actor = @sys, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50247 SET @txt += N' an unknown run gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @u_admin, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 0 SET @txt += N' an admin was refused (' + CAST(@err AS nvarchar(12)) + N');';
    IF @txt = N'' PRINT 'OK   R8 a person who is not an admin -> 50245; no run -> 50246; an unknown run -> 50247; an admin may call it';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- R9 nothing left ----------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE source_run_id IN (@run1, @run2))
       AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id BETWEEN -900199 AND -900100)
       AND NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'FXT[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tr.%@example.test')
        PRINT 'OK   R9 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R9 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_rule_results_to_requests stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_rule_results_to_requests RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_rule_results_to_requests RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
