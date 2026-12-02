/* =====================================================================
   t_rule_results_to_requests.sql  MIG-9 test: rule results -> app.usp_request_from_rule_results -> requests, on the data
                                   engineer's SEED (PLAN_3.0/03 sections 3.2, 4.5, 5 and 6.3; handoff v0.3 5.4, 7.1;
                                   D-75 REPLACE_CLASS; decision D-93)
   Objects: app.usp_request_from_rule_results, app.rule_result_request, app.usp_request_create (source BUSINESS_RULE),
            app.fn_rule_target_code (8 arguments: REPLACE_CLASS -> R:<current class>), app.notification
            (RULE_REQUESTS_DIGEST); the test's own rules, runs and results in the stand-in's storage (dev).
   Runs on the seed (D-93): ONE TRANSACTION ROLLED BACK; it never writes his schemas; heaters and request targets are found
   at run time; synthetic people *@example.test exist only inside the transaction; it prints only OK / FAIL / SKIP / INFO
   with codes and COUNTS, never a value, a name or an id of his data. Run and result ids are above every id in use.
   Final line: `t_rule_results_to_requests RESULT: ...`

   Run 1 (rule SYN_TRQ_A unless named), on h1, h2, h3 (POV_HEATER equipment without requests sharing one text target T):
     r1  h1, T -> 'SYN TRQ 1'                         CREATED
     r2  h2, T, no proposed value                     NEEDS_VALUE_CREATED (held by the rule's resolution group)
     r3  REPORT_ONLY (rule SYN_TRQ_R) on h3           never read, never recorded
     r4  h1, equipment.functional_location            INVALID_TARGET (refused by usp_request_create, F-03)
     r5  h1, target table pump_curve                  INVALID_TARGET (no target code)
     r6  as r1, another result hash (a higher id)     DUPLICATE_SUPPRESSED (points at r1's request)
     r7  h3, T -> 'SYN TRQ 1', hash H7                CREATED (then rejected)
     r9  rule SYN_TRQ_X, which does not exist          ERROR 50108 (one bad row does not stop the others)
   Run 2: r8 as r7, same hash H7                      REJECTION_MEMORY (points at r7's request)
   Run 3: r10 REPLACE_CLASS on h4 (an assigned class -> a class of its class type not assigned)   CREATED, R:<class>

   Q0  setup: RULES_SOURCE label DEV; the heaters and T found at run time (without T the outcome checks are skipped)
   Q1  run 1: 7 results read (REPORT_ONLY left out): 2 created + 1 needing a value, 1 suppressed, 2 invalid, 1 error;
       every link labelled DEV (app.fn_rules_source().result_source_key)
   Q2  the created request: BUSINESS_RULE, system:rule-run, rule, run, result id and hash, target, values; PENDING_RESPONSIBLE
   Q3  no proposed value -> NEEDS_VALUE, returned to the rule's resolution group
   Q4  invalid targets and the unknown rule are recorded with a message and no request; the duplicate points at the
       open request; the REPORT_ONLY result is not recorded
   Q5  one digest per group holding new requests (RULE_REQUESTS_DIGEST), no message per request
   Q6  a rerun of run 1 creates nothing and sends nothing
   Q7  rejection memory: run 2 -> REJECTION_MEMORY, no new request
   Q8  REPLACE_CLASS: run 3 makes a REPLACE_CLASS request on R:<current class> with the new class as its value (SKIP when
       no heater has a class that can be replaced)
   Q9  refusals: a person who is not an admin (50245), no run (50246), an unknown run (50247); an admin may call it
   Q10 the rollback left nothing behind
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
-- V4-5 (D-150 F): this test exercises the rules stand-in in dev; once the app calls his engine it cannot run. Rewritten or
-- retired in APP-10.
IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE' AND setting_value = N'RULES')
BEGIN
    PRINT 'SKIP t_rule_results_to_requests RULES_SOURCE is RULES: the app calls the data engineer''s engine (D-150 F); acceptance is on screen';
    PRINT 't_rule_results_to_requests RESULT: SKIP';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_from_rule_results', N'P') IS NULL OR OBJECT_ID(N'app.rule_result_request', N'U') IS NULL
   OR OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL OR COL_LENGTH(N'dev.rules_business_rule', N'fixture_status') IS NULL
BEGIN
    PRINT 'FAIL t_rule_results_to_requests run the MIG-9 storage script and the MIG-9 procedures first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @k int, @n int, @st nvarchar(24), @line varchar(4000);
DECLARE @sys nvarchar(256) = N'system:t_rule_results', @zero bit = 0, @nrun bigint = NULL;
DECLARE @made int, @supp int, @req1 bigint, @req7 bigint, @ns nvarchar(24), @na bit, @src nvarchar(10), @groups int, @digests int;
DECLARE @u_resp nvarchar(256) = N'tq.member@example.test', @u_admin nvarchar(256) = N'tq.admin@example.test', @u_other nvarchar(256) = N'tq.other@example.test';
DECLARE @resg nvarchar(64) = N'DataQualityOwner', @reject nvarchar(10) = N'REJECT', @cmt nvarchar(1000) = N't_rule_results: not this one';
DECLARE @t0 datetime2(3) = DATEADD(hour, -1, SYSUTCDATETIME()), @val nvarchar(20) = N'SYN TRQ 1';
DECLARE @h7 char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'trq-hash-7'), 2);
DECLARE @rb bigint, @xb bigint, @run1 bigint, @run2 bigint, @run3 bigint, @bad bigint, @maxrun bigint, @maxres bigint;
DECLARE @h1 int, @h2 int, @h3 int, @h4 int, @code nvarchar(200), @tkind nvarchar(1), @tcol nvarchar(128), @tcls nvarchar(20), @tchr nvarchar(30), @ttable nvarchar(64);
DECLARE @has_target bit = 0, @oldcls nvarchar(20), @newcls nvarchar(20), @rcode nvarchar(200);

SELECT @maxrun = ISNULL(MAX(run_id), 0) FROM dev.rules_rule_run;
SELECT @maxres = ISNULL(MAX(result_id), 0) FROM dev.rules_rule_result;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- Q0 setup ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @src = (SELECT g.result_source_key FROM app.fn_rules_source() AS g);
    DECLARE @cand TABLE (id int NOT NULL PRIMARY KEY);
    INSERT INTO @cand (id)
    SELECT TOP (25) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0 AND e.profit_center_name IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS c WHERE c.entity_type = N'EQUIPMENT' AND c.atlas_entity_id = s.atlas_equipment_id)
    ORDER BY s.atlas_equipment_id;
    DECLARE @tg TABLE (id int NOT NULL, kind nvarchar(1) NOT NULL, code nvarchar(200) NOT NULL, tcol nvarchar(128) NULL, tcls nvarchar(20) NULL, tchr nvarchar(30) NULL);
    INSERT INTO @tg (id, kind, code, tcol, tcls, tchr)
    SELECT c.id, t.target_kind, t.target_code, t.column_name, t.class_name, t.characteristic_name
    FROM @cand AS c
    CROSS APPLY app.fn_request_targets(N'EQUIPMENT', c.id) AS t
    WHERE t.target_kind IN (N'H', N'C') AND t.change_action = N'SET' AND t.is_ambiguous = 0 AND t.is_admin_only = 0
      AND t.data_type = N'TEXT' AND t.list_source = N'NONE' AND ISNULL(t.max_length, 30) >= 10
      AND (t.target_kind = N'H' OR (t.class_name IS NOT NULL AND t.target_code NOT LIKE N'C:*:%'))
      AND ISNULL(t.current_value, N'') <> @val;
    SELECT TOP (1) @code = g.code FROM @tg AS g GROUP BY g.code HAVING COUNT(*) >= 3
    ORDER BY CASE WHEN MIN(g.kind) = N'H' THEN 0 ELSE 1 END, COUNT(*) DESC, g.code;
    DECLARE @three TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, id int NOT NULL);
    IF @code IS NOT NULL
    BEGIN
        SELECT TOP (1) @tkind = g.kind, @tcol = g.tcol, @tcls = g.tcls, @tchr = g.tchr FROM @tg AS g WHERE g.code = @code;
        INSERT INTO @three (id) SELECT TOP (3) g.id FROM @tg AS g WHERE g.code = @code ORDER BY g.id;
        SET @ttable = CASE @tkind WHEN N'H' THEN N'equipment' ELSE N'equipment_characteristic' END;
        IF EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, N'SET', @val, NULL) AS f
                   WHERE f.target_code = @code)
            SET @has_target = 1;
    END
    IF @has_target = 0
    BEGIN
        -- without a shared target the results name a header column; their outcomes are not asserted
        DELETE FROM @three;
        INSERT INTO @three (id) SELECT TOP (3) c.id FROM @cand AS c ORDER BY c.id;
        SELECT @tkind = N'H', @tcol = N'manufacturer', @tcls = NULL, @tchr = NULL, @ttable = N'equipment';
    END
    SELECT @h1 = id FROM @three WHERE k = 1;
    SELECT @h2 = id FROM @three WHERE k = 2;
    SELECT @h3 = id FROM @three WHERE k = 3;
    -- a heater (not h1 to h3) with a class to replace (R) and a class of its class type not assigned (K)
    SELECT TOP (1) @h4 = c.id, @oldcls = r.class_name, @newcls = kk.class_name, @rcode = r.target_code
    FROM @cand AS c
    CROSS APPLY (SELECT TOP (1) t.class_name, t.target_code FROM app.fn_request_targets(N'EQUIPMENT', c.id) AS t
                 WHERE t.target_kind = N'R' AND t.class_name IS NOT NULL ORDER BY t.target_code) AS r
    CROSS APPLY (SELECT TOP (1) t.class_name FROM app.fn_request_targets(N'EQUIPMENT', c.id) AS t
                 WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL ORDER BY t.target_code) AS kk
    WHERE c.id NOT IN (ISNULL(@h1, 0), ISNULL(@h2, 0), ISNULL(@h3, 0))
    ORDER BY c.id;

    IF @h3 IS NULL
    BEGIN
        SET @checks += 9; SET @skips += 10;
        PRINT 'SKIP Q0 to Q9 the seed has no 3 POV_HEATER equipment without requests';
    END
    ELSE
    BEGIN
    SET @line = CASE WHEN ISNULL(@src, N'') = N'DEV' THEN 'OK   Q0 setup: results are labelled DEV; 3 heaters without requests' ELSE 'INFO Q0 setup: results are labelled ' + CAST(ISNULL(@src, N'NULL') AS varchar(10)) + '; 3 heaters without requests' END
              + CASE WHEN @has_target = 1 THEN ' share one text target of kind ' + CAST(@tkind AS varchar(1)) ELSE ' (no shared text target: the outcome checks Q1 to Q3, Q5, Q7 are skipped)' END
              + CASE WHEN @h4 IS NULL THEN '; no heater with a class to replace (Q8 skipped)' ELSE '; a heater with a class to replace' END;
    PRINT @line;
    IF @has_target = 0 SET @skips += 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000095a1', @u_resp,  N'TQ member', 1, N'test:t_rule_results'),
        (N'00000000-0000-4000-8000-0000000095a2', @u_admin, N'TQ admin',  1, N'test:t_rule_results'),
        (N'00000000-0000-4000-8000-0000000095a3', @u_other, N'TQ other',  1, N'test:t_rule_results');
    -- the member is in every active group, so each group's digest reaches it once
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by)
    SELECT g.group_key, @u_resp, 1, N'test:t_rule_results' FROM app.security_group AS g
    WHERE g.is_active = 1 AND NOT EXISTS (SELECT 1 FROM app.group_membership AS m WHERE m.group_key = g.group_key AND m.user_email = @u_resp);
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TQ admin', N'Admin', N'ALL_ORCM', NULL, 1);
    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULE_REQUEST_NOTIFY')
        UPDATE app.app_setting SET setting_value = N'DIGEST' WHERE setting_key = N'RULE_REQUEST_NOTIFY';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULE_REQUEST_NOTIFY', N'DIGEST', N't_rule_results', 0, NULL, N'test:t_rule_results', SYSUTCDATETIME());

    /* ---- the test's rules, runs and results --------------------------------------------------------------------------------- */
    SELECT @rb = MAX(x.v) + 1000 FROM (SELECT ISNULL(MAX(run_id), 0) AS v FROM dev.rules_rule_run
                                       UNION ALL SELECT ISNULL(MAX(run_id), 0) FROM app.rule_result_request
                                       UNION ALL SELECT ISNULL(MAX(source_run_id), 0) FROM app.change_request) AS x;
    SELECT @xb = MAX(x.v) + 1000 FROM (SELECT ISNULL(MAX(result_id), 0) AS v FROM dev.rules_rule_result
                                       UNION ALL SELECT ISNULL(MAX(result_id), 0) FROM app.rule_result_request) AS x;
    SELECT @run1 = @rb + 1, @run2 = @rb + 2, @run3 = @rb + 3, @bad = @rb + 999;

    INSERT INTO dev.rules_business_rule
        (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status, tested_hash,
         test_row_count, test_check_status, test_check_message, fixture_status, owner_group, resolution_group, change_reason, created_by,
         created_at_utc, updated_by, updated_at_utc, published_by, published_at_utc, effective_from_utc)
    VALUES
        (N'SYN_TRQ_A', 1, N'SYN rule to requests', N'synthetic test rule', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1', REPLICATE('0', 64), N'PUBLISHED', REPLICATE('0', 64),
         7, N'PASSED', NULL, N'PASSED', @resg, @resg, N'test', @sys, @t0, @sys, @t0, @sys, @t0, @t0),
        (N'SYN_TRQ_R', 1, N'SYN report only', N'synthetic test rule', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('0', 64), N'PUBLISHED', REPLICATE('0', 64),
         1, N'PASSED', NULL, N'PASSED', @resg, @resg, N'test', @sys, @t0, @sys, @t0, @sys, @t0, @t0);
    INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc, completed_at_utc, status, row_count, duration_ms, error_message) VALUES
        (@run1, N'SYN_TRQ_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 7, 10, NULL),
        (@run1, N'SYN_TRQ_R', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL),
        (@run2, N'SYN_TRQ_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL),
        (@run3, N'SYN_TRQ_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL);
    -- k: result id offset; the duplicate (6) has a higher id than r1, as ids are read in ascending order
    INSERT INTO dev.rules_rule_result
        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
         proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type, functional_location,
         result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
    SELECT @xb + x.k, x.run_id, x.rule_id, 1, N'EQUIPMENT', e.atlas_equipment_id, x.ttable, x.col, x.chr, NULL,
           x.pv, x.descr, CASE WHEN x.rule_id = N'SYN_TRQ_R' THEN N'WARN' ELSE N'ERROR' END,
           CASE WHEN x.rule_id = N'SYN_TRQ_R' THEN N'REPORT_ONLY' ELSE N'CREATE_REQUEST' END,
           e.profit_center_name, e.primary_equip_class, e.class_type, e.functional_location,
           ISNULL(x.hash, CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(N'trq-hash-', x.k)), 2)), @t0, NULL,
           CASE WHEN x.k = 1 THEN N'{"seen":"SYN"}' END, x.cls, N'SET'
    FROM (VALUES
            (1, @h1, @run1, N'SYN_TRQ_A', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN finding', CAST(NULL AS char(64))),
            (2, @h2, @run1, N'SYN_TRQ_A', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, NULL, N'SYN finding without a value', NULL),
            (3, @h3, @run1, N'SYN_TRQ_R', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN report only', NULL),
            (4, @h1, @run1, N'SYN_TRQ_A', N'equipment', N'functional_location', NULL, NULL, N'SYN-FL-MOVE', N'SYN move', NULL),
            (5, @h1, @run1, N'SYN_TRQ_A', N'pump_curve', N'flow', NULL, NULL, N'2', N'SYN unknown table', NULL),
            (6, @h1, @run1, N'SYN_TRQ_A', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN finding again', NULL),
            (7, @h3, @run1, N'SYN_TRQ_A', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN finding', @h7),
            (9, @h2, @run1, N'SYN_TRQ_X', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN rule that does not exist', NULL),
            (8, @h3, @run2, N'SYN_TRQ_A', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, @val, N'SYN finding', @h7))
         AS x(k, id, run_id, rule_id, ttable, col, chr, cls, pv, descr, hash)
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = x.id;
    -- REPLACE_CLASS (D-75, handoff 7.1): current_value = the assigned class, proposed_value = class_name = the new class
    IF @h4 IS NOT NULL
        INSERT INTO dev.rules_rule_result
            (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
             proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type, functional_location,
             result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
        SELECT @xb + 10, @run3, N'SYN_TRQ_A', 1, N'EQUIPMENT', e.atlas_equipment_id, N'equipment_class', NULL, NULL, @oldcls,
               @newcls, N'SYN replace the class', N'ERROR', N'CREATE_REQUEST', e.profit_center_name, e.primary_equip_class, e.class_type,
               e.functional_location, CONVERT(char(64), HASHBYTES('SHA2_256', N'trq-hash-10'), 2), @t0, NULL, NULL, @newcls, N'REPLACE_CLASS'
        FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @h4;

    /* ---- Q1 run 1 ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    SELECT @k = COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND source_key = @src AND @src = N'DEV';
    IF @has_target = 0
    BEGIN
        IF @k = 7 PRINT 'OK   Q1 run 1: 7 results read and recorded, labelled DEV (REPORT_ONLY left out); outcomes not asserted (no shared target)';
        ELSE BEGIN SET @fails += 1; SET @line = 'FAIL Q1 ' + CAST(@k AS varchar(12)) + ' of 7 results recorded with the DEV label'; PRINT @line; END
    END
    ELSE IF @made = 3 AND @supp = 1 AND @k = 7
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'CREATED') = 2
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'NEEDS_VALUE_CREATED') = 1
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'DUPLICATE_SUPPRESSED') = 1
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'INVALID_TARGET') = 2
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1 AND outcome = N'ERROR') = 1
        PRINT 'OK   Q1 run 1: 7 results read (REPORT_ONLY left out), all labelled DEV: 2 created + 1 needing a value (requests_created 3), 1 suppressed, 2 invalid, 1 error';
    ELSE
    BEGIN
        SET @fails += 1;
        SET @line = 'FAIL Q1 requests_created ' + ISNULL(CAST(@made AS varchar(12)), 'NULL') + ', requests_suppressed ' + ISNULL(CAST(@supp AS varchar(12)), 'NULL')
                  + ', rows recorded with the DEV label ' + CAST(@k AS varchar(12)) + '; outcomes: '
                  + ISNULL((SELECT STRING_AGG(CAST(o.outcome + ' ' + CAST(o.n AS varchar(12)) AS varchar(max)), ', ')
                            FROM (SELECT outcome, COUNT(*) AS n FROM app.rule_result_request WHERE run_id = @run1 GROUP BY outcome) AS o), 'none');
        PRINT @line;
    END

    /* ---- Q2 the created request ---------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @req1 = request_id FROM app.rule_result_request WHERE result_id = @xb + 1 AND source_key = @src AND outcome = N'CREATED';
    IF @has_target = 0 BEGIN SET @skips += 1; PRINT 'SKIP Q2 no shared target: no request was created'; END
    ELSE IF EXISTS (SELECT 1 FROM app.change_request
               WHERE request_id = @req1 AND source_type = N'BUSINESS_RULE' AND requested_by = N'system:rule-run' AND source_rule_id = N'SYN_TRQ_A'
                 AND source_rule_version = 1 AND source_run_id = @run1 AND source_result_id = @xb + 1
                 AND source_result_hash = CONVERT(char(64), HASHBYTES('SHA2_256', N'trq-hash-1'), 2)
                 AND atlas_entity_id = @h1 AND target_table = @ttable AND ISNULL(characteristic_name, N'') = ISNULL(@tchr, N'')
                 AND new_value = @val AND request_status = N'PENDING_RESPONSIBLE')
        PRINT 'OK   Q2 the request: BUSINESS_RULE by system:rule-run, with rule, run, result id and hash, target and value; PENDING_RESPONSIBLE';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q2 the request of r1 is missing or wrong'; END

    /* ---- Q3 NEEDS_VALUE ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF @has_target = 0 BEGIN SET @skips += 1; PRINT 'SKIP Q3 no shared target'; END
    ELSE IF EXISTS (SELECT 1 FROM app.rule_result_request AS p JOIN app.change_request AS c ON c.request_id = p.request_id
               WHERE p.result_id = @xb + 2 AND p.source_key = @src AND p.outcome = N'NEEDS_VALUE_CREATED' AND c.request_status = N'NEEDS_VALUE'
                 AND c.new_value IS NULL AND c.return_recipient_type = N'GROUP' AND c.return_recipient = @resg)
        PRINT 'OK   Q3 no proposed value -> NEEDS_VALUE, held by the rule''s resolution group';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q3 the result without a value did not make a NEEDS_VALUE request for the resolution group'; END

    /* ---- Q4 invalid and error rows ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF (SELECT COUNT(*) FROM app.rule_result_request WHERE source_key = @src AND result_id IN (@xb + 4, @xb + 5) AND outcome = N'INVALID_TARGET'
                                                       AND request_id IS NULL AND message IS NOT NULL) <> 2
        SET @txt += N' the two invalid targets are not recorded INVALID_TARGET with a message;';
    IF NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE source_key = @src AND result_id = @xb + 9 AND outcome = N'ERROR' AND request_id IS NULL AND message LIKE N'Error 50108%')
        SET @txt += N' the unknown rule is not recorded ERROR 50108;';
    IF EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = @xb + 3)
        SET @txt += N' the REPORT_ONLY result was recorded;';
    IF @has_target = 1 AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE source_key = @src AND result_id = @xb + 6 AND outcome = N'DUPLICATE_SUPPRESSED' AND request_id = @req1)
        SET @txt += N' the duplicate does not point at the first request;';
    IF @txt = N'' PRINT 'OK   Q4 invalid targets and an unknown rule are recorded with their message and no request; ' + CASE WHEN @has_target = 1 THEN 'the duplicate points at the open request; ' ELSE '' END + 'REPORT_ONLY is not recorded';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL Q4' + @line; END

    /* ---- Q5 one digest per group ----------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @groups = COUNT(DISTINCT CASE WHEN c.request_status = N'NEEDS_VALUE' THEN c.return_recipient ELSE c.responsible_group END)
    FROM app.change_request AS c WHERE c.source_run_id = @run1 AND c.source_rule_id = N'SYN_TRQ_A'
      AND CASE WHEN c.request_status = N'NEEDS_VALUE' THEN c.return_recipient ELSE c.responsible_group END IN (SELECT g.group_key FROM app.security_group AS g WHERE g.is_active = 1);
    SELECT @digests = COUNT(*) FROM app.notification WHERE recipient_email = @u_resp AND topic = N'RULE_REQUESTS_DIGEST';
    IF @has_target = 0 BEGIN SET @skips += 1; PRINT 'SKIP Q5 no shared target: no request, no digest'; END
    ELSE IF @groups >= 1 AND @digests = @groups
       AND NOT EXISTS (SELECT 1 FROM app.notification AS n JOIN app.change_request AS c ON c.request_id = n.request_id
                       WHERE c.source_run_id IN (@run1, @run2) AND c.source_rule_id = N'SYN_TRQ_A' AND n.topic IN (N'REQUEST_PENDING_RESPONSIBLE', N'REQUEST_NEEDS_VALUE'))
    BEGIN
        SET @line = 'OK   Q5 one RULE_REQUESTS_DIGEST per group holding new requests (' + CAST(@groups AS varchar(12)) + ' group(s)); no message per request';
        PRINT @line;
    END
    ELSE BEGIN SET @fails += 1; SET @line = 'FAIL Q5 ' + CAST(@digests AS varchar(12)) + ' digest(s) for a member of every group, ' + CAST(@groups AS varchar(12)) + ' group(s) hold new requests'; PRINT @line; END

    /* ---- Q6 a rerun creates nothing --------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.change_request WHERE source_run_id = @run1 AND source_rule_id = N'SYN_TRQ_A';
    EXEC app.usp_request_from_rule_results @run_id = @run1, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF @made = 0 AND @supp = 0
       AND (SELECT COUNT(*) FROM app.rule_result_request WHERE run_id = @run1) = 7
       AND (SELECT COUNT(*) FROM app.change_request WHERE source_run_id = @run1 AND source_rule_id = N'SYN_TRQ_A') = @n
       AND (SELECT COUNT(*) FROM app.notification WHERE recipient_email = @u_resp AND topic = N'RULE_REQUESTS_DIGEST') = @digests
        PRINT 'OK   Q6 a rerun of the same run: all 7 already processed, nothing created, no new digest';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q6 the rerun created or sent something'; END

    /* ---- Q7 rejection memory ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF @has_target = 0 BEGIN SET @skips += 1; PRINT 'SKIP Q7 no shared target: no request to reject'; END
    ELSE
    BEGIN
        SELECT @req7 = request_id FROM app.rule_result_request WHERE result_id = @xb + 7 AND source_key = @src;
        EXEC app.usp_request_decide @request_id = @req7, @actor_email = @u_admin, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_from_rule_results @run_id = @run2, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
        IF @ns = N'REJECTED' AND @made = 0 AND @supp = 1
           AND EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id = @xb + 8 AND source_key = @src AND outcome = N'REJECTION_MEMORY' AND request_id = @req7)
           AND (SELECT COUNT(*) FROM app.change_request WHERE atlas_entity_id = @h3 AND entity_type = N'EQUIPMENT' AND source_type = N'BUSINESS_RULE') = 1
            PRINT 'OK   Q7 the same result hash after a rejection -> REJECTION_MEMORY (points at the rejected request), no new request';
        ELSE
        BEGIN
            SET @fails += 1; SET @st = (SELECT outcome FROM app.rule_result_request WHERE result_id = @xb + 8 AND source_key = @src);
            SET @line = 'FAIL Q7 rejection memory: decision ' + CAST(ISNULL(@ns, N'NULL') AS varchar(24)) + ', outcome ' + CAST(ISNULL(@st, N'none') AS varchar(24));
            PRINT @line;
        END
    END

    /* ---- Q8 REPLACE_CLASS -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF @h4 IS NULL BEGIN SET @skips += 1; PRINT 'SKIP Q8 the seed has no heater (without requests) with a class to replace and an unassigned class of its class type'; END
    ELSE
    BEGIN
        SET @txt = N'';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_class', NULL, NULL, @newcls, N'REPLACE_CLASS', @newcls, @oldcls) AS f
                       WHERE f.target_code = @rcode AND f.request_value = @newcls)
            SET @txt += N' fn_rule_target_code does not give the R: code of the heater with the new class as the value;';
        EXEC app.usp_request_from_rule_results @run_id = @run3, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
        IF NOT EXISTS (SELECT 1 FROM app.rule_result_request AS p JOIN app.change_request AS c ON c.request_id = p.request_id
                       WHERE p.result_id = @xb + 10 AND p.source_key = @src AND p.outcome = N'CREATED' AND c.change_action = N'REPLACE_CLASS'
                         AND c.atlas_entity_id = @h4 AND c.new_value = @newcls AND c.source_run_id = @run3)
            SET @txt += N' no REPLACE_CLASS request (outcome ' + ISNULL((SELECT p.outcome FROM app.rule_result_request AS p WHERE p.result_id = @xb + 10 AND p.source_key = @src), N'none') + N');';
        IF @txt = N'' PRINT 'OK   Q8 REPLACE_CLASS: the result maps to R:<current class> and becomes a REPLACE_CLASS request with the new class as its value';
        ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL Q8' + @line; END
    END

    /* ---- Q9 refusals ------------------------------------------------------------------------------------------------------------- */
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
    IF @txt = N'' PRINT 'OK   Q9 a person who is not an admin -> 50245; no run -> 50246; an unknown run -> 50247; an admin may call it';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL Q9' + @line; END
    END

    ROLLBACK TRANSACTION;

    /* ---- Q10 nothing left ----------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE source_rule_id LIKE N'SYN[_]TRQ[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE rule_id LIKE N'SYN[_]TRQ[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'SYN[_]TRQ[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_result WHERE result_id > @maxres OR rule_id LIKE N'SYN[_]TRQ[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE run_id > @maxrun)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tq.%@example.test')
        PRINT 'OK   Q10 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q10 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    SET @line = 'FAIL t_rule_results_to_requests stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12))
              + CASE WHEN ERROR_NUMBER() >= 50000 THEN ': ' + CAST(ERROR_MESSAGE() AS varchar(2000)) ELSE ' (everything was rolled back)' END;
    PRINT @line;
END CATCH;

IF @fails = 0
    PRINT 't_rule_results_to_requests RESULT: PASS (' + CAST(@checks - @skips AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks passed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
ELSE
    PRINT 't_rule_results_to_requests RESULT: FAIL (' + CAST(@fails AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks failed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
