/* =====================================================================
   t_rule_reads.sql          APP-5 test: the rule catalogue, results and badges (FINAL_PLAN_2.0/04 section 4 APP-5;
                             09 section 9.2)
   Objects: app.fn_rule_target_code, app.vw_rule_current, app.vw_equipment_rule_status, app.vw_dq_exception_summary,
   app.vw_rule_catalog, app.vw_equipment_search (invalid_rule_count), app.usp_rule_catalog, app.usp_rule_get,
   app.usp_rule_results, app.usp_equipment_detail (set 7).
   Fixture mode: session flag, fixture REQUESTS, the test's own rules / runs / results (FXT_*, ids -900911.., -900121..),
   ONE TRANSACTION ROLLED BACK; flag reset at the end and on error. Final line: `t_rule_reads RESULT: ...`

   The test's rules (besides the mirror seed's SYN_* rules, which stay untouched):
     FXT_RULE_A  v1 PUBLISHED (class FXT_HEATER, CREATE_REQUEST, ERROR), v2 DRAFT; run -900911 SUCCEEDED with results on
                 -900011 (fired / unfired), -900012 (manufacturer), -900031 (outside the heater population); a later
                 run -900912 FAILED
     FXT_RULE_R  v1 PUBLISHED (class *, REPORT_ONLY, WARN); run -900913 SUCCEEDED, one result on -900013 (manufacturer)
     FXT_RULE_W  v1 PUBLISHED (class *), never run
     FXT_RULE_D  v1 DRAFT only;  FXT_RULE_OLD  v1 RETIRED

   T1  fn_rule_target_code: K / H / C codes, C:* without a class, the class as the value of ADD_CLASS, NULL for an
       unknown table
   T2  vw_rule_current: FXT_RULE_A v1 with its last SUCCESSFUL run (-900911, not the failed one); FXT_RULE_W with no
       run; FXT_RULE_D and FXT_RULE_OLD absent
   T3  vw_dq_exception_summary of run -900911 before the results are turned into requests: 3 results, 3 objects,
       2 in the population, 1 outside, 3 not processed, sample ids in order
   T4  after app.usp_request_from_rule_results: nothing left unprocessed; created + suppressed + not turned = 3
   T5  vw_equipment_rule_status: INVALID with the target code and request (-900011 x A), VALID (-900014 x A), NOT_RUN
       (x W), REPORT_ONLY INVALID with no request (-900013 x R); A is absent on equipment without class FXT_HEATER
       that it did not flag
   T6  vw_equipment_search.invalid_rule_count = the INVALID rows of the status view, for every fixture equipment
   T7  vw_rule_catalog: statuses PUBLISHED / DRAFT / RETIRED, versions, has_draft, classes, last run FAILED but the valid
       run and its counts from -900911; usp_rule_catalog set 1: source DEV and the caller's rights
   T8  usp_rule_get: the version in force by default, a named version, the versions and runs lists; 50260, 50261
   T9  usp_rule_results: latest successful run by default, population filter, paging; refusals 50260, 50262, 50263, 50264
   T10 usp_equipment_detail set 7: the REPORT_ONLY result on -900013 offers Fix on F:MANUFACTURER with the rule's value;
       -900011's row carries its request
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
IF OBJECT_ID(N'app.vw_equipment_rule_status', N'V') IS NULL OR OBJECT_ID(N'app.usp_rule_results', N'P') IS NULL
   OR OBJECT_ID(N'app.fn_rule_target_code', N'IF') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_rule_reads run app5_1_rule_reads first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @s nvarchar(400);
DECLARE @sys nvarchar(256) = N'system:t_rule_reads', @zero bit = 0, @set tinyint;
DECLARE @runA bigint = -900911, @runF bigint = -900912, @runR bigint = -900913, @made int, @supp int;
DECLARE @rA nvarchar(64) = N'FXT_RULE_A', @rR nvarchar(64) = N'FXT_RULE_R', @rW nvarchar(64) = N'FXT_RULE_W', @rX nvarchar(64) = N'FXT_NO_SUCH_RULE';
DECLARE @u_admin nvarchar(256) = N'trr.admin@example.test', @u_other nvarchar(256) = N'trr.other@example.test';
DECLARE @t0 datetime2(3) = CAST(N'2026-11-21T02:00:00.000' AS datetime2(3));
DECLARE @rg nvarchar(64);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @head TABLE (rules_source nvarchar(4) NULL, can_edit_rules bit NULL, can_publish_rules bit NULL, can_run_rules bit NULL);
DECLARE @ver TABLE (rule_id nvarchar(64) NULL, rule_version int NULL, rule_name nvarchar(200) NULL, description nvarchar(2000) NULL,
                    entity_type nvarchar(10) NULL, severity nvarchar(5) NULL, request_mode nvarchar(14) NULL, query_text nvarchar(max) NULL,
                    query_hash char(64) NULL, status nvarchar(10) NULL, tested_hash char(64) NULL, test_row_count int NULL,
                    tested_by nvarchar(256) NULL, tested_at_utc datetime2(3) NULL, effective_from_utc datetime2(3) NULL,
                    effective_to_utc datetime2(3) NULL, owner_group nvarchar(64) NULL, resolution_group nvarchar(64) NULL,
                    change_reason nvarchar(400) NULL, created_by nvarchar(256) NULL, created_at_utc datetime2(3) NULL,
                    updated_by nvarchar(256) NULL, updated_at_utc datetime2(3) NULL, published_by nvarchar(256) NULL,
                    published_at_utc datetime2(3) NULL, is_in_force bit NULL, test_is_current bit NULL, rules_source nvarchar(4) NULL);
DECLARE @vers TABLE (rule_version int NULL, status nvarchar(10) NULL, change_reason nvarchar(400) NULL, updated_by nvarchar(256) NULL,
                     updated_at_utc datetime2(3) NULL, published_by nvarchar(256) NULL, published_at_utc datetime2(3) NULL,
                     effective_from_utc datetime2(3) NULL, effective_to_utc datetime2(3) NULL, query_hash char(64) NULL, is_in_force bit NULL);
DECLARE @runs TABLE (run_id bigint NULL, rule_version int NULL, trigger_source nvarchar(10) NULL, run_status nvarchar(10) NULL,
                     started_at_utc datetime2(3) NULL, completed_at_utc datetime2(3) NULL, duration_ms int NULL, error_message nvarchar(400) NULL,
                     result_count int NULL, object_count int NULL, in_population int NULL, outside_population int NULL, requests_created int NULL,
                     requests_suppressed int NULL, not_turned int NULL, not_processed int NULL, sample_atlas_ids nvarchar(200) NULL);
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

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group FROM @route;
    IF @rg IS NULL OR @rg = N'UNROUTED'
        THROW 50999, N'setup: OP RES DB NM does not route (run seeds 0103 to 0105).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000071a1', @u_admin, N'TRR admin', 1, N'test:t_rule_reads'),
        (N'00000000-0000-4000-8000-0000000071a2', @u_other, N'TRR other', 1, N'test:t_rule_reads');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TRR admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- the test's rules, runs and results ---------------------------------------------------------------------------- */
    INSERT INTO dev.rules_business_rule
        (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status, tested_hash,
         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc, published_by, published_at_utc)
    VALUES
        (N'FXT_RULE_A',   1, N'FXT heaters must be fired', N'synthetic', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1', REPLICATE('A', 64), N'PUBLISHED', REPLICATE('A', 64), @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'FXT_RULE_A',   2, N'FXT heaters must be fired', N'synthetic', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 2', REPLICATE('B', 64), N'DRAFT',     NULL,              @rg, @rg, N'test', @sys, @t0, @sys, @t0, NULL, NULL),
        (N'FXT_RULE_R',   1, N'FXT report only',           N'synthetic', N'EQUIPMENT', N'WARN',  N'REPORT_ONLY',    N'SELECT 1', REPLICATE('C', 64), N'PUBLISHED', REPLICATE('C', 64), @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'FXT_RULE_W',   1, N'FXT never run',             N'synthetic', N'EQUIPMENT', N'WARN',  N'REPORT_ONLY',    N'SELECT 1', REPLICATE('D', 64), N'PUBLISHED', REPLICATE('D', 64), @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0),
        (N'FXT_RULE_D',   1, N'FXT draft only',            N'synthetic', N'EQUIPMENT', N'WARN',  N'REPORT_ONLY',    N'SELECT 1', REPLICATE('E', 64), N'DRAFT',     NULL,              @rg, @rg, N'test', @sys, @t0, @sys, @t0, NULL, NULL),
        (N'FXT_RULE_OLD', 1, N'FXT retired',               N'synthetic', N'EQUIPMENT', N'WARN',  N'REPORT_ONLY',    N'SELECT 1', REPLICATE('F', 64), N'RETIRED',   REPLICATE('F', 64), @rg, @rg, N'test', @sys, @t0, @sys, @t0, @sys, @t0);
    INSERT INTO dev.rules_business_rule_class (rule_id, rule_version, entity_type, class_code) VALUES
        (N'FXT_RULE_A', 1, N'EQUIPMENT', N'FXT_HEATER'), (N'FXT_RULE_A', 2, N'EQUIPMENT', N'FXT_HEATER'),
        (N'FXT_RULE_R', 1, N'EQUIPMENT', N'*'), (N'FXT_RULE_W', 1, N'EQUIPMENT', N'*'), (N'FXT_RULE_D', 1, N'EQUIPMENT', N'*'),
        (N'FXT_RULE_OLD', 1, N'EQUIPMENT', N'*');
    INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc, completed_at_utc, status, row_count, duration_ms, error_message) VALUES
        (@runA, N'FXT_RULE_A', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 3, 10, NULL),
        (@runF, N'FXT_RULE_A', 1, N'DETECT', N'APP', NULL, @sys, DATEADD(hour, 1, @t0), DATEADD(hour, 1, @t0), N'FAILED', NULL, 5, N'FXT the rule failed'),
        (@runR, N'FXT_RULE_R', 1, N'DETECT', N'NIGHTLY', NULL, @sys, @t0, @t0, N'SUCCEEDED', 1, 10, NULL);
    INSERT INTO dev.rules_rule_result
        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
         proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type, functional_location,
         result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
    VALUES
        (-900121, @runA, N'FXT_RULE_A', 1, N'EQUIPMENT', -900011, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', N'FXT_HEATER', NULL, N'SYN-FXT-FL-11',
         CONVERT(char(64), HASHBYTES('SHA2_256', N'rr-hash-1'), 2), @t0, N'FXT note', NULL, N'FXT_HEATER', N'SET'),
        (-900122, @runA, N'FXT_RULE_A', 1, N'EQUIPMENT', -900012, N'equipment', N'manufacturer', NULL, N'SYN FXT MFR', N'SYN FXT MFR A',
         N'FXT manufacturer', N'ERROR', N'CREATE_REQUEST', N'OP RES DB NM', NULL, NULL, N'SYN-FXT-FL-11',
         CONVERT(char(64), HASHBYTES('SHA2_256', N'rr-hash-2'), 2), @t0, NULL, NULL, NULL, N'SET'),
        (-900123, @runA, N'FXT_RULE_A', 1, N'EQUIPMENT', -900031, N'equipment_characteristic', NULL, N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'FIRED',
         N'FXT heaters must be fired', N'ERROR', N'CREATE_REQUEST', N'OP EOR', N'FXT_HEATER', NULL, N'SYN-FXT-FL-12',
         CONVERT(char(64), HASHBYTES('SHA2_256', N'rr-hash-3'), 2), @t0, NULL, NULL, N'FXT_HEATER', N'SET'),
        (-900124, @runR, N'FXT_RULE_R', 1, N'EQUIPMENT', -900013, N'equipment', N'manufacturer', NULL, N'SYN FXT MFR', N'SYN FXT MFR R',
         N'FXT report-only manufacturer', N'WARN', N'REPORT_ONLY', N'OP RES DB NM', NULL, NULL, N'SYN-FXT-FL-11',
         CONVERT(char(64), HASHBYTES('SHA2_256', N'rr-hash-4'), 2), @t0, NULL, NULL, NULL, N'SET');

    /* ---- T1 target codes ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_class', NULL, NULL, N'FXT_EXTRA', N'ADD_CLASS', NULL) WHERE target_code = N'K:FXT_EXTRA' AND request_value = N'FXT_EXTRA')
        SET @txt += N' ADD_CLASS;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment', N'manufacturer', NULL, NULL, N'SET', N'X') WHERE target_code = N'H:equipment.manufacturer' AND request_value = N'X')
        SET @txt += N' header;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'FLOC', N'floc_characteristic', NULL, N'FXT_SITE_TYPE', N'FXT_SITE', NULL, N'PAD') WHERE target_code = N'C:FXT_SITE:FXT_SITE_TYPE')
        SET @txt += N' FLOC characteristic;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'equipment_characteristic', NULL, N'FXT_NOTE', NULL, N'SET', NULL) WHERE target_code = N'C:*:FXT_NOTE' AND request_value IS NULL)
        SET @txt += N' C:* without a class;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_rule_target_code(N'EQUIPMENT', N'pump_curve', N'flow', NULL, NULL, N'SET', N'2') WHERE target_code IS NULL)
        SET @txt += N' an unknown table is not NULL;';
    IF @txt = N'' PRINT 'OK   T1 fn_rule_target_code: K, H, C and C:* codes, the class as the ADD_CLASS value, NULL for an unknown table';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T1' + @txt; END

    /* ---- T2 rules in force ----------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id = @rA AND rule_version = 1 AND last_run_id = @runA AND last_run_version = 1)
        SET @txt += N' FXT_RULE_A is not v1 with run -900911;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id = @rW AND last_run_id IS NULL)
        SET @txt += N' FXT_RULE_W is missing or has a run;';
    IF EXISTS (SELECT 1 FROM app.vw_rule_current WHERE rule_id IN (N'FXT_RULE_D', N'FXT_RULE_OLD'))
        SET @txt += N' a draft or retired rule is in force;';
    IF @txt = N'' PRINT 'OK   T2 vw_rule_current: the version in force and its last successful run (not the failed one); drafts and retired rules left out';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T2' + @txt; END

    /* ---- T3 run summary before processing --------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.vw_dq_exception_summary
               WHERE run_id = @runA AND rule_id = @rA AND rule_version = 1 AND result_count = 3 AND object_count = 3 AND in_population = 2
                 AND outside_population = 1 AND not_processed = 3 AND requests_created = 0 AND severity = N'ERROR'
                 AND sample_atlas_ids = N'-900011, -900012, -900031')
        PRINT 'OK   T3 vw_dq_exception_summary: 3 results on 3 objects, 2 in the population and 1 outside, 3 not processed, sample ids';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T3 the summary of run -900911 is wrong before processing'; END

    /* ---- T4 after the results became requests ---------------------------------------------------------------------------- */
    SET @checks += 1;
    EXEC app.usp_request_from_rule_results @run_id = @runA, @actor = @sys, @emit_result = @zero, @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF EXISTS (SELECT 1 FROM app.vw_dq_exception_summary
               WHERE run_id = @runA AND rule_id = @rA AND not_processed = 0 AND requests_created + requests_suppressed + not_turned = 3
                 AND requests_created = @made)
        PRINT 'OK   T4 after usp_request_from_rule_results: nothing unprocessed, ' + CAST(@made AS varchar(12)) + ' created; the counts add up to 3';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T4 the summary of run -900911 is wrong after processing (created ' + ISNULL(CAST(@made AS varchar(12)), 'NULL') + ')'; END

    /* ---- T5 badges -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status
                   WHERE atlas_equipment_id = -900011 AND rule_id = @rA AND rule_status = N'INVALID' AND result_id = -900121 AND result_count = 1
                     AND target_code = N'C:FXT_HEATER:VE_FIRED_OR_UNFIRED' AND request_value = N'FIRED' AND request_id IS NOT NULL AND run_id = @runA)
        SET @txt += N' -900011 x A is not INVALID with its target and request;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status WHERE atlas_equipment_id = -900014 AND rule_id = @rA AND rule_status = N'VALID' AND result_id IS NULL)
        SET @txt += N' -900014 x A is not VALID;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status WHERE atlas_equipment_id = -900011 AND rule_id = @rW AND rule_status = N'NOT_RUN')
        SET @txt += N' -900011 x W is not NOT_RUN;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_rule_status
                   WHERE atlas_equipment_id = -900013 AND rule_id = @rR AND rule_status = N'INVALID' AND request_id IS NULL
                     AND target_code = N'H:equipment.manufacturer' AND request_value = N'SYN FXT MFR R')
        SET @txt += N' -900013 x R is not INVALID without a request;';
    IF EXISTS (SELECT 1 FROM app.vw_equipment_rule_status AS s
               WHERE s.rule_id = @rA AND s.result_count = 0
                 AND NOT EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = s.atlas_equipment_id AND c.equip_class = N'FXT_HEATER'))
        SET @txt += N' A shows on equipment without class FXT_HEATER;';
    IF EXISTS (SELECT equipment_rule_key FROM app.vw_equipment_rule_status WHERE atlas_equipment_id BETWEEN -900099 AND -900001 GROUP BY equipment_rule_key HAVING COUNT(*) > 1)
        SET @txt += N' a key appears twice;';
    IF @txt = N'' PRINT 'OK   T5 vw_equipment_rule_status: INVALID with target and request, VALID, NOT_RUN, REPORT_ONLY without a request; class applicability; one row per key';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T5' + @txt; END

    /* ---- T6 invalid_rule_count ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM app.vw_equipment_search AS e
    WHERE e.atlas_equipment_id BETWEEN -900099 AND -900001
      AND ISNULL(e.invalid_rule_count, -1) <> (SELECT COUNT(*) FROM app.vw_equipment_rule_status AS s
                                               WHERE s.atlas_equipment_id = e.atlas_equipment_id AND s.rule_status = N'INVALID');
    IF @n = 0 AND EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = -900013 AND invalid_rule_count = 1)
             AND EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = -900014 AND invalid_rule_count = 0)
        PRINT 'OK   T6 vw_equipment_search.invalid_rule_count equals the INVALID badges for every fixture equipment (1 on -900013, 0 on -900014)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T6 invalid_rule_count differs from the badges on ' + CAST(@n AS varchar(12)) + ' fixture equipment'; END

    /* ---- T7 catalogue ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog
                   WHERE rule_id = @rA AND catalog_status = N'PUBLISHED' AND shown_version = 1 AND current_version = 1 AND latest_version = 2
                     AND has_draft = 1 AND classes = N'FXT_HEATER' AND last_run_id = @runF AND last_run_status = N'FAILED'
                     AND last_run_error = N'FXT the rule failed' AND valid_run_id = @runA AND result_count = 3 AND object_count = 3)
        SET @txt += N' FXT_RULE_A;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = N'FXT_RULE_D' AND catalog_status = N'DRAFT' AND shown_version = 1 AND current_version IS NULL AND has_draft = 1)
        SET @txt += N' FXT_RULE_D;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = N'FXT_RULE_OLD' AND catalog_status = N'RETIRED' AND has_draft = 0)
        SET @txt += N' FXT_RULE_OLD;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rule_catalog WHERE rule_id = @rW AND catalog_status = N'PUBLISHED' AND valid_run_id IS NULL AND last_run_id IS NULL AND classes = N'*')
        SET @txt += N' FXT_RULE_W;';
    SET @set = 1; INSERT INTO @head EXEC app.usp_rule_catalog @actor_email = @u_admin, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @head WHERE rules_source = N'DEV' AND can_run_rules = 1) SET @txt += N' the admin''s head row;';
    DELETE FROM @head;
    INSERT INTO @head EXEC app.usp_rule_catalog @actor_email = @u_other, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @head WHERE rules_source = N'DEV' AND can_run_rules = 0) SET @txt += N' another person''s head row;';
    IF @txt = N'' PRINT 'OK   T7 vw_rule_catalog: PUBLISHED / DRAFT / RETIRED, versions, draft, classes, last run FAILED with the valid run''s counts; usp_rule_catalog: DEV and the caller''s rights';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T7' + @txt; END

    /* ---- T8 one rule ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @set = 1; INSERT INTO @ver EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @ver WHERE rule_version = 1 AND status = N'PUBLISHED' AND is_in_force = 1 AND test_is_current = 1 AND query_text = N'SELECT 1' AND rules_source = N'DEV')
        SET @txt += N' the default version is not v1 in force;';
    DELETE FROM @ver;
    SET @n = 2; INSERT INTO @ver EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @rule_version = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @ver WHERE rule_version = 2 AND status = N'DRAFT' AND is_in_force = 0 AND test_is_current = 0)
        SET @txt += N' version 2 is not the draft;';
    SET @set = 3; INSERT INTO @vers EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF (SELECT COUNT(*) FROM @vers) <> 2 OR NOT EXISTS (SELECT 1 FROM @vers WHERE rule_version = 1 AND is_in_force = 1) SET @txt += N' the versions list;';
    SET @set = 4; INSERT INTO @runs EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF (SELECT COUNT(*) FROM @runs) <> 2 OR NOT EXISTS (SELECT 1 FROM @runs WHERE run_id = @runF AND run_status = N'FAILED')
       OR NOT EXISTS (SELECT 1 FROM @runs WHERE run_id = @runA AND result_count = 3) SET @txt += N' the runs list;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rX, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50260 SET @txt += N' an unknown rule gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; SET @n = 9;
    BEGIN TRY EXEC app.usp_rule_get @actor_email = @u_other, @rule_id = @rA, @rule_version = @n, @only_set = @set; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50261 SET @txt += N' an unknown version gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   T8 usp_rule_get: v1 in force by default with its SQL, v2 the draft, 2 versions, 2 runs (one FAILED); 50260, 50261';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T8' + @txt; END

    /* ---- T9 results ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @set = 1; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE run_id = @runA AND total_rows = 3 AND has_more = 0 AND run_status = N'SUCCEEDED') SET @txt += N' default run;';
    DELETE FROM @rh;
    SET @s = N'POV_HEATER'; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @population = @s, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE total_rows = 2) SET @txt += N' population filter;';
    DELETE FROM @rh;
    SET @n = 2; INSERT INTO @rh EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @page_size = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rh WHERE total_rows = 3 AND has_more = 1) SET @txt += N' has_more;';
    SET @set = 2; INSERT INTO @rows EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @page_size = @n, @only_set = @set;
    IF (SELECT COUNT(*) FROM @rows) <> 2 SET @txt += N' page size;';
    DELETE FROM @rows;
    INSERT INTO @rows EXEC app.usp_rule_results @actor_email = @u_other, @rule_id = @rA, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @rows WHERE result_id = -900121 AND outcome IS NOT NULL AND request_ref LIKE N'CR-%' AND in_heater_population = 1 AND functional_location = N'SYN-FXT-FL-11')
        SET @txt += N' the row of -900121;';
    IF NOT EXISTS (SELECT 1 FROM @rows WHERE result_id = -900123 AND in_heater_population = 0) SET @txt += N' the row outside the population;';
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
    IF @txt = N'' PRINT 'OK   T9 usp_rule_results: latest successful run, population filter, paging, request link; 50260, 50262, 50263, 50264';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T9' + @txt; END

    /* ---- T10 detail set 7 ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @set = 7; SET @n = -900013;
    INSERT INTO @badge EXEC app.usp_equipment_detail @atlas_equipment_id = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rR AND rule_status = N'INVALID' AND fix_target_code = N'F:MANUFACTURER' AND fix_value = N'SYN FXT MFR R'
                   AND fix_target_label IS NOT NULL AND request_id IS NULL)
        SET @txt += N' -900013 has no Fix on F:MANUFACTURER;';
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rW AND rule_status = N'NOT_RUN' AND fix_target_code IS NULL)
        SET @txt += N' -900013 x W is not NOT_RUN;';
    DELETE FROM @badge; SET @n = -900011;
    INSERT INTO @badge EXEC app.usp_equipment_detail @atlas_equipment_id = @n, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @badge WHERE rule_id = @rA AND rule_status = N'INVALID' AND request_ref LIKE N'CR-%' AND request_outcome IS NOT NULL)
        SET @txt += N' -900011 does not carry its request;';
    IF @txt = N'' PRINT 'OK   T10 usp_equipment_detail set 7: Fix on F:MANUFACTURER with the rule''s value for a report-only result; the request of a turned result';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T10' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- T11 nothing left ------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'FXT[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_result WHERE result_id BETWEEN -900199 AND -900100)
       AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE result_id BETWEEN -900199 AND -900100)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'trr.%@example.test')
        PRINT 'OK   T11 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T11 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_rule_reads stopped at line ' + CAST(ERROR_LINE() AS varchar(12)) + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0 PRINT 't_rule_reads RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE PRINT 't_rule_reads RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
