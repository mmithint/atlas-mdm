/* =====================================================================
   t_rule_reads.sql          MIG-9 test: the rule catalogue, results and badges on the data engineer's SEED
                             (PLAN_3.0/03 sections 3.2 and 4.5; 09 sections 9.2 and 12.8; decision D-93)
   Objects: app.fn_rule_target_code (8 arguments since MIG-9: REPLACE_CLASS), app.vw_rule_current,
   app.vw_equipment_rule_status, app.vw_dq_exception_summary, app.vw_rule_catalog, app.vw_equipment_search
   (invalid_rule_count), app.usp_rule_catalog, app.usp_rule_get (sets 1 to 6), app.usp_rule_results,
   app.usp_equipment_detail (set 7); the first-level views over the stand-in's storage (vw_rules_*, vw_rules_rule_fixture).
   Runs on the seed (D-93): ONE TRANSACTION ROLLED BACK; it writes only app tables and the stand-in's storage in dev, never
   his schemas; its rules, runs and results are its own (SYN_TRR_*, run and result ids above every id in use), on heaters
   found at run time; it prints only OK / FAIL / SKIP / INFO with codes and COUNTS, never a value, a name or an id of his
   data. Final line: `t_rule_reads RESULT: ...`

   The test's rules: SYN_TRR_A v1 PUBLISHED (class = h1's primary class, CREATE_REQUEST, ERROR), v2 DRAFT; run A
   SUCCEEDED with results on h1, h2 (heaters) and hx (outside the heater population when the seed has one); a later run
   F FAILED. SYN_TRR_R v1 PUBLISHED ('*', REPORT_ONLY, WARN); run R with one result on h3. SYN_TRR_W v1 PUBLISHED ('*'),
   never run. SYN_TRR_D v1 DRAFT only; SYN_TRR_OLD v1 RETIRED.

   T1  fn_rule_target_code with typed-in inputs: K / H / C codes, C:* without a class, the class as the ADD_CLASS value,
       REPLACE_CLASS -> R:<current class> with the new class as the value (NULL without a current value), NULL for an
       unknown table
   T2  vw_rule_current: A v1 with its last SUCCESSFUL run (A, not F); W with no run; D and OLD absent
   T3  vw_dq_exception_summary of run A before processing: 3 results, 3 objects, in / outside the population as the seed
       says, 3 not processed, the sample ids
   T4  after app.usp_request_from_rule_results: nothing unprocessed; created + suppressed + not turned = 3
   T5  vw_equipment_rule_status: h1 x A INVALID with target code, value and the link; h4 x A VALID (a heater with A's
       class that A did not flag); h1 x W NOT_RUN; h3 x R INVALID with no request; A absent on equipment without its
       class that it did not flag; one row per key
   T6  vw_equipment_search.invalid_rule_count = the INVALID badges, for the test's heaters
   T7  vw_rule_catalog: PUBLISHED / DRAFT / RETIRED, versions, has_draft, classes, last run FAILED with the valid run's
       counts; usp_rule_catalog set 1: source DEV and the caller's rights
   T8  usp_rule_get: the version in force by default (with test_check_status, test_check_message, fixture_status), a
       named version, the versions and runs lists, set 6 the fixtures in his shape; 50260, 50261
   T9  usp_rule_results: latest successful run by default, population filter, paging, the request link; 50260, 50262,
       50263, 50264
   T10 usp_equipment_detail set 7: the REPORT_ONLY result on h3 offers Fix with the rule's value and no request (when the
       target is offered on the heater); h1's row carries its link
   T11 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_rule_reads wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
-- V4-5 (D-150 F): this test exercises the rules stand-in in dev; once the app calls his engine it cannot run. Rewritten or
-- retired in APP-10.
IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE' AND setting_value = N'RULES')
BEGIN
    PRINT 'SKIP t_rule_reads RULES_SOURCE is RULES: the app calls the data engineer''s engine (D-150 F); acceptance is on screen';
    PRINT 't_rule_reads RESULT: SKIP';
    RETURN;
END
IF OBJECT_ID(N'app.vw_equipment_rule_status', N'V') IS NULL OR OBJECT_ID(N'app.usp_rule_results', N'P') IS NULL
   OR OBJECT_ID(N'app.fn_rule_target_code', N'IF') IS NULL OR OBJECT_ID(N'app.vw_rules_rule_fixture', N'V') IS NULL
   OR COL_LENGTH(N'dev.rules_business_rule', N'fixture_status') IS NULL
BEGIN
    PRINT 'FAIL t_rule_reads run the MIG-9 storage script, first-level views, rule views and procedures first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @s nvarchar(400), @line varchar(4000);
DECLARE @sys nvarchar(256) = N'system:t_rule_reads', @zero bit = 0, @set tinyint, @made int, @supp int;
DECLARE @rA nvarchar(64) = N'SYN_TRR_A', @rR nvarchar(64) = N'SYN_TRR_R', @rW nvarchar(64) = N'SYN_TRR_W', @rX nvarchar(64) = N'SYN_TRR_NO_SUCH';
DECLARE @u_admin nvarchar(256) = N'trr.admin@example.test', @u_other nvarchar(256) = N'trr.other@example.test';
DECLARE @t0 datetime2(3) = DATEADD(hour, -2, SYSUTCDATETIME()), @val nvarchar(20) = N'SYN TRR 1', @valr nvarchar(20) = N'SYN TRR R';
DECLARE @rb bigint, @xb bigint, @runA bigint, @runF bigint, @runR bigint, @maxres bigint, @maxrun bigint;
DECLARE @h1 int, @h2 int, @h3 int, @h4 int, @hx int, @clsA nvarchar(20), @exp_in int, @sample nvarchar(200);
DECLARE @code nvarchar(200), @tkind nvarchar(1), @tcol nvarchar(128), @tcls nvarchar(20), @tchr nvarchar(30), @ttable nvarchar(64), @has_target bit = 0;
DECLARE @head TABLE (rules_source nvarchar(5) NULL, can_edit_rules bit NULL, can_publish_rules bit NULL, can_run_rules bit NULL);
DECLARE @ver TABLE (rule_id nvarchar(64) NULL, rule_version int NULL, rule_name nvarchar(200) NULL, description nvarchar(2000) NULL,
                    entity_type nvarchar(10) NULL, severity nvarchar(5) NULL, request_mode nvarchar(14) NULL, query_text nvarchar(max) NULL,
                    query_hash char(64) NULL, status nvarchar(10) NULL, tested_hash char(64) NULL, test_row_count int NULL,
                    test_check_status nvarchar(10) NULL, test_check_message nvarchar(2000) NULL, fixture_status nvarchar(10) NULL,
                    tested_by nvarchar(256) NULL, tested_at_utc datetime2(3) NULL, effective_from_utc datetime2(3) NULL,
                    effective_to_utc datetime2(3) NULL, owner_group nvarchar(64) NULL, resolution_group nvarchar(64) NULL,
                    change_reason nvarchar(400) NULL, created_by nvarchar(256) NULL, created_at_utc datetime2(3) NULL,
                    updated_by nvarchar(256) NULL, updated_at_utc datetime2(3) NULL, published_by nvarchar(256) NULL,
                    published_at_utc datetime2(3) NULL, is_in_force bit NULL, test_is_current bit NULL, rules_source nvarchar(5) NULL);
DECLARE @vers TABLE (rule_version int NULL, status nvarchar(10) NULL, change_reason nvarchar(400) NULL, updated_by nvarchar(256) NULL,
                     updated_at_utc datetime2(3) NULL, published_by nvarchar(256) NULL, published_at_utc datetime2(3) NULL,
                     effective_from_utc datetime2(3) NULL, effective_to_utc datetime2(3) NULL, query_hash char(64) NULL, is_in_force bit NULL);
DECLARE @runs TABLE (run_id bigint NULL, rule_version int NULL, trigger_source nvarchar(10) NULL, run_status nvarchar(10) NULL,
                     started_at_utc datetime2(3) NULL, completed_at_utc datetime2(3) NULL, duration_ms int NULL, error_message nvarchar(400) NULL,
                     result_count int NULL, object_count int NULL, in_population int NULL, outside_population int NULL, requests_created int NULL,
                     requests_suppressed int NULL, not_turned int NULL, not_processed int NULL, sample_atlas_ids nvarchar(200) NULL);
DECLARE @fixset TABLE (entity_type nvarchar(10) NULL, atlas_entity_id int NULL, expected_outcome nvarchar(8) NULL, note nvarchar(200) NULL);
DECLARE @rh TABLE (run_id bigint NULL, rule_id nvarchar(64) NULL, rule_version int NULL, run_status nvarchar(10) NULL,
                   started_at_utc datetime2(3) NULL, completed_at_utc datetime2(3) NULL, total_rows int NULL, has_more bit NULL);
DECLARE @rows TABLE (result_id bigint NULL, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, object_number nvarchar(40) NULL,
                     tech_id nvarchar(40) NULL, object_description nvarchar(400) NULL, functional_location nvarchar(40) NULL,
                     profit_center_name nvarchar(40) NULL, in_heater_population bit NULL, target_table nvarchar(64) NULL,
                     column_name nvarchar(128) NULL, class_name nvarchar(20) NULL, characteristic_name nvarchar(30) NULL,
                     current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, violation_description nvarchar(400) NULL,
                     note nvarchar(200) NULL, request_mode nvarchar(14) NULL, outcome nvarchar(24) NULL, request_id bigint NULL,
                     request_ref nvarchar(12) NULL, request_status nvarchar(24) NULL);
DECLARE @badge TABLE (rule_id nvarchar(64) NULL, rule_version int NULL, rule_name nvarchar(200) NULL, severity nvarchar(5) NULL,
                      request_mode nvarchar(14) NULL, rule_status nvarchar(8) NULL, run_id bigint NULL, checked_at_utc datetime2(3) NULL,
                      result_count int NULL, result_id bigint NULL, violation_description nvarchar(400) NULL, note nvarchar(200) NULL,
                      current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, fix_target_code nvarchar(200) NULL,
                      fix_target_label nvarchar(200) NULL, fix_value nvarchar(400) NULL, request_id bigint NULL, request_ref nvarchar(12) NULL,
                      request_status nvarchar(24) NULL, request_outcome nvarchar(24) NULL);

SELECT @maxrun = ISNULL(MAX(run_id), 0) FROM dev.rules_rule_run;
SELECT @maxres = ISNULL(MAX(result_id), 0) FROM dev.rules_rule_result;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- T1 target codes (typed-in inputs, no data) -------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_class', NULL, NULL, N'SYN_EXTRA', N'ADD_CLASS', NULL, NULL) WHERE target_code = N'K:SYN_EXTRA' AND request_value = N'SYN_EXTRA')
        SET @txt += N' ADD_CLASS;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment', N'manufacturer', NULL, NULL, N'SET', N'X', N'Y') WHERE target_code = N'H:equipment.manufacturer' AND request_value = N'X')
        SET @txt += N' header;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'FLOC', N'floc_characteristic', NULL, N'SYN_SITE_TYPE', N'SYN_SITE', NULL, N'PAD', NULL) WHERE target_code = N'C:SYN_SITE:SYN_SITE_TYPE')
        SET @txt += N' FLOC characteristic;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_characteristic', NULL, N'SYN_NOTE', NULL, N'SET', NULL, NULL) WHERE target_code = N'C:*:SYN_NOTE' AND request_value IS NULL)
        SET @txt += N' C:* without a class;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_class', NULL, NULL, N'NEWCLS', N'REPLACE_CLASS', N'NEWCLS', N'OLDCLS') WHERE target_code = N'R:OLDCLS' AND request_value = N'NEWCLS')
        SET @txt += N' REPLACE_CLASS;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_class', NULL, NULL, N'NEWCLS', N'REPLACE_CLASS', N'NEWCLS', NULL) WHERE target_code IS NULL)
        SET @txt += N' REPLACE_CLASS without a current class is not NULL;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'pump_curve', N'flow', NULL, NULL, N'SET', N'2', N'1') WHERE target_code IS NULL)
        SET @txt += N' an unknown table is not NULL;';
    IF @txt = N'' PRINT 'OK   T1 fn_rule_target_code: K, H, C and C:* codes; the class as the ADD_CLASS value; REPLACE_CLASS -> R:<current class> with the new class (NULL without a current class); NULL for an unknown table';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T1' + @line; END

    /* ---- setup: heaters and a target found at run time ------------------------------------------------------------------- */
    DECLARE @cand TABLE (id int NOT NULL PRIMARY KEY);
    INSERT INTO @cand (id)
    SELECT TOP (25) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0 AND e.profit_center_name IS NOT NULL
      AND e.primary_equip_class IS NOT NULL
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
      AND ISNULL(t.current_value, N'') NOT IN (@val, @valr);
    SELECT TOP (1) @code = g.code FROM @tg AS g GROUP BY g.code HAVING COUNT(*) >= 3
    ORDER BY CASE WHEN MIN(g.kind) = N'H' THEN 0 ELSE 1 END, COUNT(*) DESC, g.code;
    DECLARE @three TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, id int NOT NULL);
    IF @code IS NOT NULL
    BEGIN
        SELECT TOP (1) @tkind = g.kind, @tcol = g.tcol, @tcls = g.tcls, @tchr = g.tchr FROM @tg AS g WHERE g.code = @code;
        INSERT INTO @three (id) SELECT TOP (3) g.id FROM @tg AS g WHERE g.code = @code ORDER BY g.id;
        SET @has_target = 1;
    END
    ELSE
    BEGIN
        SELECT @tkind = N'H', @tcol = N'manufacturer', @tcls = NULL, @tchr = NULL;
        INSERT INTO @three (id) SELECT TOP (3) c.id FROM @cand AS c ORDER BY c.id;
    END
    SELECT @h1 = id FROM @three WHERE k = 1;
    SELECT @h2 = id FROM @three WHERE k = 2;
    SELECT @h3 = id FROM @three WHERE k = 3;
    SET @ttable = CASE @tkind WHEN N'H' THEN N'equipment' ELSE N'equipment_characteristic' END;
    SELECT @clsA = e.primary_equip_class FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @h1;
    -- a heater with A's class that A does not flag (VALID)
    SELECT TOP (1) @h4 = c.atlas_equipment_id
    FROM app.vw_gold_equipment_class AS c
    JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = c.atlas_equipment_id AND p.population_code = N'POV_HEATER'
    WHERE c.equip_class = @clsA AND c.atlas_equipment_id NOT IN (ISNULL(@h1, 0), ISNULL(@h2, 0), ISNULL(@h3, 0))
    ORDER BY c.atlas_equipment_id;
    -- equipment outside the heater population, else a fourth heater
    SELECT TOP (1) @hx = e.atlas_equipment_id FROM app.vw_gold_equipment AS e
    WHERE NOT EXISTS (SELECT 1 FROM app.vw_gold_population_member AS p WHERE p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER')
    ORDER BY e.atlas_equipment_id;
    IF @hx IS NULL
        SELECT TOP (1) @hx = c.id FROM @cand AS c WHERE c.id NOT IN (ISNULL(@h1, 0), ISNULL(@h2, 0), ISNULL(@h3, 0), ISNULL(@h4, 0)) ORDER BY c.id;

    IF @h3 IS NULL OR @hx IS NULL OR @clsA IS NULL
    BEGIN
        SET @checks += 9; SET @skips += 9;
        PRINT 'SKIP T2 to T10 the seed has no 3 POV_HEATER equipment without requests (with a primary class and a profit centre) plus one more equipment';
    END
    ELSE
    BEGIN
    SELECT @exp_in = COUNT(*) FROM app.vw_gold_population_member AS p
    WHERE p.entity_type = N'EQUIPMENT' AND p.population_code = N'POV_HEATER' AND p.atlas_entity_id IN (@h1, @h2, @hx);
    SET @line = 'INFO setup: 3 heaters without requests' + CASE WHEN @has_target = 1 THEN ' sharing one text target of kind ' + CAST(@tkind AS varchar(1)) ELSE ' (no shared text target: no requests will be made)' END
              + '; a VALID heater with A''s class: ' + CASE WHEN @h4 IS NULL THEN 'none (T5 part skipped)' ELSE 'found' END
              + '; ' + CAST(@exp_in AS varchar(12)) + ' of run A''s 3 objects in the heater population';
    PRINT @line;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000093a1', @u_admin, N'TRR admin', 1, N'test:t_rule_reads'),
        (N'00000000-0000-4000-8000-0000000093a2', @u_other, N'TRR other', 1, N'test:t_rule_reads');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TRR admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- the test's rules, runs and results (ids above every id in use, so no old link can match) ------------------------ */
    SELECT @rb = MAX(x.v) + 1000 FROM (SELECT ISNULL(MAX(run_id), 0) AS v FROM dev.rules_rule_run
                                       UNION ALL SELECT ISNULL(MAX(run_id), 0) FROM app.rule_result_request) AS x;
    SELECT @xb = MAX(x.v) + 1000 FROM (SELECT ISNULL(MAX(result_id), 0) AS v FROM dev.rules_rule_result
                                       UNION ALL SELECT ISNULL(MAX(result_id), 0) FROM app.rule_result_request) AS x;
    SELECT @runA = @rb + 1, @runF = @rb + 2, @runR = @rb + 3;

    INSERT INTO dev.rules_business_rule
        (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status, tested_hash,
         test_row_count, test_check_status, test_check_message, fixture_status, tested_by, tested_at_utc, effective_from_utc, effective_to_utc,
         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc, published_by, published_at_utc)
    VALUES
        (N'SYN_TRR_A',   1, N'SYN rule A', N'synthetic', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1', REPLICATE('A', 64), N'PUBLISHED', REPLICATE('A', 64),
         3, N'PASSED', NULL, N'PASSED', @sys, @t0, @t0, NULL, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'SYN_TRR_A',   2, N'SYN rule A', N'synthetic', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 2', REPLICATE('B', 64), N'DRAFT', NULL,
         NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, NULL, NULL),
        (N'SYN_TRR_R',   1, N'SYN report only', N'synthetic', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('C', 64), N'PUBLISHED', REPLICATE('C', 64),
         1, N'PASSED', NULL, N'PASSED', @sys, @t0, @t0, NULL, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'SYN_TRR_W',   1, N'SYN never run', N'synthetic', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('D', 64), N'PUBLISHED', REPLICATE('D', 64),
         0, N'PASSED', NULL, N'PASSED', @sys, @t0, @t0, NULL, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'SYN_TRR_D',   1, N'SYN draft only', N'synthetic', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('E', 64), N'DRAFT', NULL,
         NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, NULL, NULL),
        (N'SYN_TRR_OLD', 1, N'SYN retired', N'synthetic', N'EQUIPMENT', N'WARN', N'REPORT_ONLY', N'SELECT 1', REPLICATE('F', 64), N'RETIRED', REPLICATE('F', 64),
         0, N'PASSED', NULL, N'PASSED', @sys, @t0, @t0, @t0, N'DataQualityOwner', N'DataQualityOwner', N'test', @sys, @t0, @sys, @t0, @sys, @t0);
    INSERT INTO dev.rules_business_rule_class (rule_id, rule_version, entity_type, class_code) VALUES
        (N'SYN_TRR_A', 1, N'EQUIPMENT', @clsA), (N'SYN_TRR_A', 2, N'EQUIPMENT', @clsA),
        (N'SYN_TRR_R', 1, N'EQUIPMENT', N'*'), (N'SYN_TRR_W', 1, N'EQUIPMENT', N'*'), (N'SYN_TRR_D', 1, N'EQUIPMENT', N'*'),
        (N'SYN_TRR_OLD', 1, N'EQUIPMENT', N'*');
    INSERT INTO dev.rules_rule_fixture (rule_id, rule_version, entity_type, atlas_entity_id, expected_outcome, note, created_by, created_at_utc) VALUES
        (N'SYN_TRR_A', 1, N'EQUIPMENT', @h1, N'VIOLATES', N'SYN flagged', @sys, @t0),
        (N'SYN_TRR_A', 1, N'EQUIPMENT', @h3, N'PASSES', NULL, @sys, @t0);
    INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc, completed_at_utc, status, row_count, duration_ms, error_message) VALUES
        (@runA, N'SYN_TRR_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 3, 10, NULL),
        (@runF, N'SYN_TRR_A', 1, N'DETECT', N'APP', NULL, @sys, DATEADD(hour, 1, @t0), DATEADD(hour, 1, @t0), N'FAILED', NULL, 5, N'SYN the rule failed'),
        (@runR, N'SYN_TRR_R', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL);
    -- results: A on h1, h2, hx (the target found above), R on h3; the engine columns from his gold
    INSERT INTO dev.rules_rule_result
        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
         proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type, functional_location,
         result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
    SELECT @xb + x.k, x.run_id, x.rule_id, 1, N'EQUIPMENT', e.atlas_equipment_id, @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, NULL,
           x.pv, x.descr, x.sev, x.rmode, e.profit_center_name, e.primary_equip_class, e.class_type, e.functional_location,
           CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(N'trr-hash-', x.k)), 2), @t0, x.note, NULL, @tcls, N'SET'
    FROM (VALUES (1, @h1, @runA, N'SYN_TRR_A', @val, N'SYN rule A finding', N'ERROR', N'CREATE_REQUEST', N'SYN note'),
                 (2, @h2, @runA, N'SYN_TRR_A', @val, N'SYN rule A finding', N'ERROR', N'CREATE_REQUEST', NULL),
                 (3, @hx, @runA, N'SYN_TRR_A', @val, N'SYN rule A finding', N'ERROR', N'CREATE_REQUEST', NULL),
                 (4, @h3, @runR, N'SYN_TRR_R', @valr, N'SYN report-only finding', N'WARN', N'REPORT_ONLY', NULL))
         AS x(k, id, run_id, rule_id, pv, descr, sev, rmode, note)
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = x.id;

    /* ---- T2 rules in force ----------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id = @rA AND rule_version = 1 AND last_run_id = @runA AND last_run_version = 1)
        SET @txt += N' A is not v1 with run A;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id = @rW AND last_run_id IS NULL)
        SET @txt += N' W is missing or has a run;';
    IF EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id IN (N'SYN_TRR_D', N'SYN_TRR_OLD'))
        SET @txt += N' a draft or retired rule is in force;';
    IF @txt = N'' PRINT 'OK   T2 vw_rule_current: the version in force and its last successful run (not the failed one); drafts and retired rules left out';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T2' + @line; END

    /* ---- T3 run summary before processing --------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @sample = STRING_AGG(CAST(t.atlas_entity_id AS nvarchar(12)), N', ') WITHIN GROUP (ORDER BY ABS(t.atlas_entity_id), t.atlas_entity_id)
    FROM (SELECT DISTINCT x.atlas_entity_id FROM dev.rules_rule_result AS x WHERE x.run_id = @runA) AS t;
    IF EXISTS (SELECT 1 FROM app.vw_dq_exception_summary
               WHERE run_id = @runA AND rule_id = @rA AND rule_version = 1 AND result_count = 3 AND object_count = 3 AND in_population = @exp_in
                 AND outside_population = 3 - @exp_in AND not_processed = 3 AND requests_created = 0 AND severity = N'ERROR'
                 AND sample_atlas_ids = @sample)
        PRINT 'OK   T3 vw_dq_exception_summary: 3 results on 3 objects, ' + CAST(@exp_in AS varchar(12)) + ' in the population, 3 not processed, the sample ids';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T3 the summary of run A is wrong before processing'; END

    /* ---- T4 after the results became requests ---------------------------------------------------------------------------- */
    SET @checks += 1;
    EXEC app.usp_request_from_rule_results @run_id = @runA, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF EXISTS (SELECT 1 FROM app.vw_dq_exception_summary
               WHERE run_id = @runA AND rule_id = @rA AND not_processed = 0 AND requests_created + requests_suppressed + not_turned = 3
                 AND requests_created = @made)
        PRINT 'OK   T4 after usp_request_from_rule_results: nothing unprocessed, ' + CAST(@made AS varchar(12)) + ' created; the counts add up to 3';
    ELSE BEGIN SET @fails += 1; SET @line = 'FAIL T4 the summary of run A is wrong after processing (created ' + ISNULL(CAST(@made AS varchar(12)), 'NULL') + ')'; PRINT @line; END

    /* ---- T5 badges -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = (SELECT f.target_code FROM app.fn_rule_target_code(N'EQUIPMENT', @ttable, CASE WHEN @tkind = N'H' THEN @tcol END, @tchr, @tcls, N'SET', @val, NULL) AS f);
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status
                   WHERE atlas_equipment_id = @h1 AND rule_id = @rA AND rule_status = N'INVALID' AND result_id = @xb + 1 AND result_count = 1
                     AND target_code = @code AND request_value = @val AND request_outcome IS NOT NULL AND run_id = @runA
                     AND (@has_target = 0 OR request_id IS NOT NULL))
        SET @txt += N' h1 x A is not INVALID with its target, value and link;';
    IF @h4 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status WHERE atlas_equipment_id = @h4 AND rule_id = @rA AND rule_status = N'VALID' AND result_id IS NULL)
        SET @txt += N' h4 x A is not VALID;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status WHERE atlas_equipment_id = @h1 AND rule_id = @rW AND rule_status = N'NOT_RUN')
        SET @txt += N' h1 x W is not NOT_RUN;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status
                   WHERE atlas_equipment_id = @h3 AND rule_id = @rR AND rule_status = N'INVALID' AND request_id IS NULL AND request_value = @valr)
        SET @txt += N' h3 x R is not INVALID without a request;';
    SELECT @n = COUNT(*) FROM app.vw_equipment_rule_status AS s
    WHERE s.rule_id = @rA AND s.result_count = 0
      AND NOT EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = s.atlas_equipment_id AND c.equip_class = @clsA);
    IF @n > 0 SET @txt += N' A shows on ' + CAST(@n AS nvarchar(12)) + N' equipment without its class;';
    IF EXISTS (SELECT s.equipment_rule_key FROM app.vw_equipment_rule_status AS s
               WHERE s.atlas_equipment_id IN (@h1, @h2, @h3, @hx, ISNULL(@h4, @h1)) GROUP BY s.equipment_rule_key HAVING COUNT(*) > 1)
        SET @txt += N' a key appears twice;';
    IF @txt = N'' PRINT 'OK   T5 vw_equipment_rule_status: INVALID with target, value and link; ' + CASE WHEN @h4 IS NULL THEN 'VALID SKIPPED (no heater with A''s class); ' ELSE 'VALID; ' END
                        + 'NOT_RUN; REPORT_ONLY without a request; class applicability; one row per key';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T5' + @line; END

    /* ---- T6 invalid_rule_count ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM app.vw_equipment_search AS e
    WHERE e.atlas_equipment_id IN (@h1, @h2, @h3, ISNULL(@h4, @h1))
      AND ISNULL(e.invalid_rule_count, -1) <> (SELECT COUNT(*) FROM app.vw_equipment_rule_status AS s
                                               WHERE s.atlas_equipment_id = e.atlas_equipment_id AND s.rule_status = N'INVALID');
    IF @n = 0 PRINT 'OK   T6 vw_equipment_search.invalid_rule_count equals the INVALID badges on the test''s heaters';
    ELSE BEGIN SET @fails += 1; SET @line = 'FAIL T6 invalid_rule_count differs from the badges on ' + CAST(@n AS varchar(12)) + ' heater(s)'; PRINT @line; END

    /* ---- T7 catalogue ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog
                   WHERE rule_id = @rA AND catalog_status = N'PUBLISHED' AND shown_version = 1 AND current_version = 1 AND latest_version = 2
                     AND has_draft = 1 AND classes = @clsA AND last_run_id = @runF AND last_run_status = N'FAILED'
                     AND last_run_error = N'SYN the rule failed' AND valid_run_id = @runA AND result_count = 3 AND object_count = 3)
        SET @txt += N' A;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = N'SYN_TRR_D' AND catalog_status = N'DRAFT' AND shown_version = 1 AND current_version IS NULL AND has_draft = 1)
        SET @txt += N' D;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = N'SYN_TRR_OLD' AND catalog_status = N'RETIRED' AND has_draft = 0)
        SET @txt += N' OLD;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = @rW AND catalog_status = N'PUBLISHED' AND valid_run_id IS NULL AND last_run_id IS NULL AND classes = N'*')
        SET @txt += N' W;';
    SET @set = 1; INSERT INTO @head EXEC app.usp_rule_catalog @actor_email = @u_admin, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @head WHERE rules_source = N'DEV' AND can_run_rules = 1) SET @txt += N' the admin''s head row;';
    DELETE FROM @head;
    INSERT INTO @head EXEC app.usp_rule_catalog @actor_email = @u_other, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @head WHERE rules_source = N'DEV' AND can_run_rules = 0) SET @txt += N' another person''s head row;';
    IF @txt = N'' PRINT 'OK   T7 vw_rule_catalog: PUBLISHED / DRAFT / RETIRED, versions, draft, classes, last run FAILED with the valid run''s counts; usp_rule_catalog: DEV and the caller''s rights';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T7 catalogue rows of:' + @line; END

    /* ---- T8 one rule ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @set = 1; INSERT INTO @ver EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @ver WHERE rule_version = 1 AND status = N'PUBLISHED' AND is_in_force = 1 AND test_is_current = 1 AND query_text = N'SELECT 1'
                     AND rules_source = N'DEV' AND test_check_status = N'PASSED' AND fixture_status = N'PASSED' AND test_check_message IS NULL)
        SET @txt += N' the default version is not v1 in force with its check columns;';
    DELETE FROM @ver;
    SET @n = 2; INSERT INTO @ver EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @rule_version = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @ver WHERE rule_version = 2 AND status = N'DRAFT' AND is_in_force = 0 AND test_is_current = 0 AND test_check_status IS NULL)
        SET @txt += N' version 2 is not the draft;';
    SET @set = 3; INSERT INTO @vers EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF (SELECT COUNT(*) FROM @vers) <> 2 OR NOT EXISTS (SELECT 1 FROM @vers WHERE rule_version = 1 AND is_in_force = 1) SET @txt += N' the versions list;';
    SET @set = 4; INSERT INTO @runs EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF (SELECT COUNT(*) FROM @runs) <> 2 OR NOT EXISTS (SELECT 1 FROM @runs WHERE run_id = @runF AND run_status = N'FAILED')
       OR NOT EXISTS (SELECT 1 FROM @runs WHERE run_id = @runA AND result_count = 3) SET @txt += N' the runs list;';
    SET @set = 6; INSERT INTO @fixset EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF (SELECT COUNT(*) FROM @fixset) <> 2 OR NOT EXISTS (SELECT 1 FROM @fixset WHERE entity_type = N'EQUIPMENT' AND atlas_entity_id = @h1 AND expected_outcome = N'VIOLATES')
       OR NOT EXISTS (SELECT 1 FROM @fixset WHERE atlas_entity_id = @h3 AND expected_outcome = N'PASSES')
        SET @txt += N' set 6 does not give the 2 fixtures in his shape;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rX, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50260 SET @txt += N' an unknown rule gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; SET @n = 9;
    BEGIN TRY EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @rule_version = @n, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50261 SET @txt += N' an unknown version gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   T8 usp_rule_get: v1 in force by default with its SQL and check columns, v2 the draft, 2 versions, 2 runs (one FAILED), the fixtures in his shape; 50260, 50261';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T8' + @line; END

    /* ---- T9 results ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @set = 1; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE run_id = @runA AND total_rows = 3 AND has_more = 0 AND run_status = N'SUCCEEDED') SET @txt += N' default run;';
    DELETE FROM @rh;
    SET @s = N'POV_HEATER'; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @population = @s, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE total_rows = @exp_in) SET @txt += N' population filter;';
    DELETE FROM @rh;
    SET @n = 2; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @page_size = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE total_rows = 3 AND has_more = 1) SET @txt += N' has_more;';
    SET @set = 2; INSERT INTO @rows EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @page_size = @n, @only_set = @set;
    IF (SELECT COUNT(*) FROM @rows) <> 2 SET @txt += N' page size;';
    DELETE FROM @rows;
    INSERT INTO @rows EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rows WHERE result_id = @xb + 1 AND outcome IS NOT NULL AND in_heater_population = 1 AND proposed_value = @val
                     AND (@has_target = 0 OR request_ref LIKE N'CR-%'))
        SET @txt += N' the row of h1;';
    IF (SELECT COUNT(*) FROM @rows WHERE in_heater_population = 0) <> 3 - @exp_in SET @txt += N' the rows outside the population;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rX, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50260 SET @txt += N' unknown rule gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rW, @run_id = @runA, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50262 SET @txt += N' another rule''s run gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; SET @n = 0;
    BEGIN TRY EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @page_size = @n, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50263 SET @txt += N' page size 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; SET @s = N'SOME';
    BEGIN TRY EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @population = @s, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50264 SET @txt += N' a wrong population gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   T9 usp_rule_results: latest successful run, population filter, paging, the request link; 50260, 50262, 50263, 50264';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T9' + @line; END

    /* ---- T10 detail set 7 ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @set = 7; SET @n = @h3;
    INSERT INTO @badge EXEC app.usp_equipment_detail @atlas_equipment_id = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rR AND rule_status = N'INVALID' AND request_id IS NULL
                     AND ((@has_target = 1 AND fix_target_code IS NOT NULL AND fix_value = @valr AND fix_target_label IS NOT NULL)
                          OR (@has_target = 0 AND (fix_target_code IS NULL OR fix_value = @valr))))
        SET @txt += N' h3 x R has no Fix with the rule''s value;';
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rW AND rule_status = N'NOT_RUN' AND fix_target_code IS NULL)
        SET @txt += N' h3 x W is not NOT_RUN;';
    DELETE FROM @badge; SET @n = @h1;
    INSERT INTO @badge EXEC app.usp_equipment_detail @atlas_equipment_id = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rA AND rule_status = N'INVALID' AND request_outcome IS NOT NULL
                     AND (@has_target = 0 OR request_ref LIKE N'CR-%'))
        SET @txt += N' h1 does not carry its link;';
    IF @txt = N'' PRINT 'OK   T10 usp_equipment_detail set 7: Fix with the rule''s value for a report-only result' + CASE WHEN @has_target = 0 THEN ' (target not offered: no Fix expected)' ELSE '' END + '; the link of a turned result';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL T10' + @line; END
    END

    ROLLBACK TRANSACTION;

    /* ---- T11 nothing left ------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_fixture WHERE rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_result WHERE result_id > @maxres OR rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE run_id > @maxrun OR rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE source_rule_id LIKE N'SYN[_]TRR[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'trr.%@example.test')
        PRINT 'OK   T11 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T11 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    SET @line = 'FAIL t_rule_reads stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12))
              + CASE WHEN ERROR_NUMBER() >= 50000 THEN ': ' + CAST(ERROR_MESSAGE() AS varchar(2000)) ELSE ' (everything was rolled back)' END;
    PRINT @line;
END CATCH;

IF @fails = 0
    PRINT 't_rule_reads RESULT: PASS (' + CAST(@checks - @skips AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks passed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
ELSE
    PRINT 't_rule_reads RESULT: FAIL (' + CAST(@fails AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks failed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
