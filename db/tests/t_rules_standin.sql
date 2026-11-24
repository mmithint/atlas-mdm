/* =====================================================================
   t_rules_standin.sql       MIG-7 test: the rules stand-in on its own (FINAL_PLAN_2.0/04 MIG-7 items 1, 1a and 5;
                             03 section 4.5 "As built"; handoff 7; DA-11, DA-13 to DA-15, DA-17, DA-27)
   Objects: dev.usp_rules_exec, dev.usp_rules_save_draft, _test, _publish, _retire, _run, _validate_change; the five
   D-55 mirror tables and dev.rules_rule_fixture.
   Fixture mode: session flag, fixture REQUESTS (FXT heaters -900011 .. -900025 and -900031: class FXT_HEATER,
   VE_FIRED_OR_UNFIRED = UNFIRED), ONE TRANSACTION ROLLED BACK; flag reset at the end and on error.
   Rule ids of this test start with FXT_RS_. Final line: `t_rules_standin RESULT: ...`

   S1  text checks: empty, DELETE, two statements, an unknown token, a variable, OPTION -> TEXT
   S2  SQL that does not compile -> COMPILE; a missing contract column -> COLUMNS; a table outside the tokens -> TABLE;
       deny-list words inside a string literal or a comment are fine (the rule runs)
   S3  save: a new rule is version 1 DRAFT with its classes and fixtures; saving it again keeps version 1
   S4  test FAILS: a proposed value outside the list; two rows for one object x target; proposed = current; no BAD
       fixture (DA-14, DA-15). The version stays DRAFT with no test
   S5  test passes: SUCCEEDED, status TESTED, tested_hash = query_hash, one rule_run row in mode TEST
   S6  AC-4: a change of the description keeps the test; a change of the SQL clears it (DRAFT, no tested_hash)
   S7  publish: an untested draft -> 50738; a future start -> 50740; v1 PUBLISHED; again -> ALREADY_PUBLISHED; v2 saved,
       tested, published: v1 ends where v2 starts, only v2 in force (AC-5, AC-10)
   S8  run: one rule -> a DETECT run with its results (result_hash, class_code, profit centre); all rules in force ->
       one run id shared by every rule of the call (DA-17)
   S9  validate: a change to FIRED clears the finding on that heater, the other changed heater is still found; nothing
       stored, the copies are gone (DA-27)
   S10 retire: the version in force is RETIRED; running it -> 50744; retiring again -> 50741; no reason -> 50733
   S11 the 15 tokens all resolve to mirror tables with rows; a preview of a rule on {SAP_EQUIPMENT} and {VALUE_ALIAS}
       finds the planted aliases and stores nothing (DA-13, D-55)
   S12 a published version is never tested again (50737)
   S13 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_rules_standin wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'dev.usp_rules_exec', N'P') IS NULL OR OBJECT_ID(N'dev.usp_rules_validate_change', N'P') IS NULL
   OR OBJECT_ID(N'dev.sap_equipment', N'U') IS NULL OR OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_rules_standin run mig7_1_standin first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @m int;
DECLARE @by nvarchar(256) = N'trs.author@example.test', @eq nvarchar(10) = N'EQUIPMENT', @zero bit = 0, @one bit = 1;
DECLARE @rows int, @kind nvarchar(10), @emsg nvarchar(2000), @ms int;
DECLARE @ver int, @st nvarchar(10), @run bigint, @tstatus nvarchar(10), @trows int, @tms int, @tmsg nvarchar(2000), @json nvarchar(max);
DECLARE @outcome nvarchar(20), @ran int, @failed int, @found int, @rcount int, @k int, @kn int, @q nvarchar(max), @expect nvarchar(10);
DECLARE @cls nvarchar(4000) = N'["FXT_HEATER"]', @all nvarchar(4000) = N'["*"]';
DECLARE @fix nvarchar(4000) = N'[{"atlas_entity_id": -900011, "expect": "BAD"}, {"atlas_entity_id": -900002, "expect": "GOOD"}]';
DECLARE @nofix nvarchar(4000) = N'[{"atlas_entity_id": -900002, "expect": "GOOD"}]';
DECLARE @rid nvarchar(64), @name nvarchar(200) = N'FXT rule', @descr nvarchar(2000) = N'FXT rule of t_rules_standin', @sev nvarchar(5) = N'ERROR',
        @mode nvarchar(14) = N'CREATE_REQUEST', @owner nvarchar(64) = N'DataQualityOwner', @why nvarchar(400) = N't_rules_standin', @noreason nvarchar(400) = N'';
DECLARE @future datetime2(3) = DATEADD(day, 1, SYSUTCDATETIME()), @detect nvarchar(10) = N'DETECT', @app nvarchar(10) = N'APP', @none nvarchar(64) = NULL;
DECLARE @from1 datetime2(3), @to1 datetime2(3), @from2 datetime2(3), @runs_before int, @runs_after int;

-- the rule queries
DECLARE @q_ok nvarchar(max) = N'SELECT N''EQUIPMENT'' AS entity_type, c.atlas_equipment_id AS atlas_entity_id, N''equipment_characteristic'' AS target_table,
       NULL AS column_name, c.characteristic AS characteristic_name, c.characteristic_value AS current_value, N''FIRED'' AS proposed_value,
       N''FXT heater marked UNFIRED'' AS violation_description, c.equip_class AS class_name
FROM {EQUIPMENT_CHAR} AS c
WHERE c.characteristic = N''VE_FIRED_OR_UNFIRED'' AND c.value_normalized = N''UNFIRED'' AND c.atlas_equipment_id BETWEEN -900099 AND -900001';
DECLARE @q_ok2 nvarchar(max) = @q_ok + N' AND c.equip_class = N''FXT_HEATER''';
DECLARE @q_list nvarchar(max) = REPLACE(@q_ok, N'N''FIRED'' AS proposed_value', N'N''WARM'' AS proposed_value');
DECLARE @q_same nvarchar(max) = REPLACE(@q_ok, N'N''FIRED'' AS proposed_value', N'c.characteristic_value AS proposed_value');
DECLARE @q_twice nvarchar(max) = @q_ok + N' UNION ALL ' + @q_ok;
DECLARE @q_alias nvarchar(max) = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table,
       N''manufacturer'' AS column_name, NULL AS characteristic_name, e.manufacturer AS current_value, a.canonical_value AS proposed_value,
       N''SAP holds an alias of the manufacturer'' AS violation_description
FROM {EQUIPMENT} AS e
JOIN {SAP_EQUIPMENT} AS s ON s.equipment_number = e.equipment_number
JOIN {VALUE_ALIAS} AS a ON a.alias_value = s.manufacturer AND a.is_active = 1 AND a.column_name = N''manufacturer''';
DECLARE @q_tokens nvarchar(max) = N'SELECT N''EQUIPMENT'' AS entity_type, -1 AS atlas_entity_id, N''equipment'' AS target_table, NULL AS column_name,
       NULL AS characteristic_name, NULL AS current_value, NULL AS proposed_value, N''every token has rows'' AS violation_description
WHERE EXISTS (SELECT 1 FROM {EQUIPMENT}) AND EXISTS (SELECT 1 FROM {EQUIPMENT_CLASS}) AND EXISTS (SELECT 1 FROM {EQUIPMENT_CHAR})
  AND EXISTS (SELECT 1 FROM {FLOC}) AND EXISTS (SELECT 1 FROM {FLOC_CLASS}) AND EXISTS (SELECT 1 FROM {FLOC_CHAR})
  AND EXISTS (SELECT 1 FROM {POPULATION}) AND EXISTS (SELECT 1 FROM {SAP_EQUIPMENT}) AND EXISTS (SELECT 1 FROM {SAP_FLOC})
  AND EXISTS (SELECT 1 FROM {CLASS_CHAR_DEF}) AND EXISTS (SELECT 1 FROM {CLASS_CHAR_VALUE}) AND EXISTS (SELECT 1 FROM {DOMAIN})
  AND EXISTS (SELECT 1 FROM {CLASS_COMBINATION_MAP}) AND EXISTS (SELECT 1 FROM {VALUE_ALIAS}) AND EXISTS (SELECT 1 FROM {DATA_CORRECTION})';
DECLARE @changes nvarchar(max) = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": -900011, "target_table": "equipment_characteristic", "class_name": "FXT_HEATER",
  "characteristic_name": "VE_FIRED_OR_UNFIRED", "change_action": "SET", "new_value": "FIRED"},
 {"entity_type": "EQUIPMENT", "atlas_entity_id": -900012, "target_table": "equipment", "column_name": "manufacturer", "change_action": "SET",
  "new_value": "SYN FXT MFR NEW"}]';

DECLARE @case TABLE (k int NOT NULL PRIMARY KEY, q nvarchar(max) NOT NULL, expect nvarchar(10) NULL);
INSERT INTO @case (k, q, expect) VALUES
    (1, N'   ', N'TEXT'),
    (2, N'DELETE FROM {EQUIPMENT}', N'TEXT'),
    (3, N'SELECT 1 AS a; SELECT 2 AS b', N'TEXT'),
    (4, N'SELECT e.atlas_equipment_id FROM {NO_SUCH_TOKEN} AS e', N'TEXT'),
    (5, N'SELECT @@SPID AS a', N'TEXT'),
    (6, N'SELECT e.atlas_equipment_id FROM {EQUIPMENT} AS e OPTION (MAXDOP 1)', N'TEXT'),
    (7, N'SELECT e.no_such_column FROM {EQUIPMENT} AS e', N'COMPILE'),
    (8, N'SELECT e.atlas_equipment_id AS atlas_entity_id FROM {EQUIPMENT} AS e', N'COLUMNS'),
    (9, N'SELECT N''EQUIPMENT'' AS entity_type, -1 AS atlas_entity_id, N''equipment'' AS target_table, NULL AS column_name, NULL AS characteristic_name,
          s.setting_value AS current_value, NULL AS proposed_value, N''reads an app table'' AS violation_description FROM app.app_setting AS s', N'TABLE'),
    (10, N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''manufacturer'' AS column_name,
          NULL AS characteristic_name, e.manufacturer AS current_value, NULL AS proposed_value, N''DELETE and UPDATE in a literal; one row'' AS violation_description
          -- a comment that says INSERT INTO and DROP TABLE
          FROM {EQUIPMENT} AS e WHERE e.atlas_equipment_id = -900011', NULL);

CREATE TABLE #rules_rows
(
    seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
    column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
    violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
    change_action nvarchar(16) NULL, profit_center_name nvarchar(40) NULL, class_code nvarchar(20) NULL, class_type nvarchar(30) NULL,
    functional_location nvarchar(40) NULL, result_hash char(64) NULL
);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    /* ---- S1 and S2 the engine's checks, case by case ------------------------------------------------------------------ */
    DECLARE @s1 nvarchar(4000) = N'', @s2 nvarchar(4000) = N'';
    SELECT @k = 1, @kn = MAX(k) FROM @case;
    WHILE @k <= @kn
    BEGIN
        SELECT @q = c.q, @expect = c.expect FROM @case AS c WHERE c.k = @k;
        TRUNCATE TABLE #rules_rows;
        SELECT @rows = NULL, @kind = NULL, @emsg = NULL;
        EXEC dev.usp_rules_exec @query_text = @q, @entity_type = @eq, @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT,
             @o_error_message = @emsg OUTPUT, @o_duration_ms = @ms OUTPUT;
        IF ISNULL(@kind, N'OK') <> ISNULL(@expect, N'OK') OR (@k = 10 AND ISNULL(@rows, 0) <> 1)
        BEGIN
            IF @k <= 6 SET @s1 += N' case ' + CAST(@k AS nvarchar(4)) + N' gave ' + ISNULL(@kind, N'OK') + N' (' + ISNULL(LEFT(@emsg, 120), N'') + N');';
            ELSE SET @s2 += N' case ' + CAST(@k AS nvarchar(4)) + N' gave ' + ISNULL(@kind, N'OK') + N', rows ' + ISNULL(CAST(@rows AS nvarchar(12)), N'NULL') + N' (' + ISNULL(LEFT(@emsg, 120), N'') + N');';
        END
        SET @k += 1;
    END
    SET @checks += 1;
    IF @s1 = N'' PRINT 'OK   S1 text checks: empty, DELETE, two statements, an unknown token, a variable, OPTION -> TEXT';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S1' + @s1; END
    SET @checks += 1;
    IF @s2 = N'' PRINT 'OK   S2 does not compile -> COMPILE; a missing contract column -> COLUMNS; an app table -> TABLE; deny-list words in a literal or a comment are fine';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S2' + @s2; END

    /* ---- S3 save -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'FXT_RS_FIRED';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 1 OR @st <> N'DRAFT' SET @txt += N' first save gave version ' + ISNULL(CAST(@ver AS nvarchar(12)), N'NULL') + N' ' + ISNULL(@st, N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule_class WHERE rule_id = @rid AND rule_version = 1 AND class_code = N'FXT_HEATER')
        SET @txt += N' no class row;';
    IF (SELECT COUNT(*) FROM dev.rules_rule_fixture WHERE rule_id = @rid AND rule_version = 1) <> 2 SET @txt += N' not two fixtures;';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 1 SET @txt += N' second save made version ' + CAST(@ver AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S3 save: version 1 DRAFT with its class and two fixtures; saving again keeps version 1';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S3' + @txt; END

    /* ---- S4 test fails (DA-14, DA-15) ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    DECLARE @fail TABLE (k int NOT NULL PRIMARY KEY, rid nvarchar(64) NOT NULL, q nvarchar(max) NOT NULL, fx nvarchar(4000) NOT NULL, word nvarchar(60) NOT NULL);
    INSERT INTO @fail (k, rid, q, fx, word) VALUES
        (1, N'FXT_RS_LIST',  @q_list,  @fix,   N'list of allowed values'),
        (2, N'FXT_RS_TWICE', @q_twice, @fix,   N'more than one row'),
        (3, N'FXT_RS_SAME',  @q_same,  @fix,   N'already has'),
        (4, N'FXT_RS_NOFIX', @q_ok,    @nofix, N'known-bad');
    SELECT @k = 1, @kn = MAX(k) FROM @fail;
    WHILE @k <= @kn
    BEGIN
        SELECT @rid = f.rid, @q = f.q, @json = f.fx, @expect = NULL FROM @fail AS f WHERE f.k = @k;
        EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
             @request_mode = @mode, @query_text = @q, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
             @fixtures_json = @json, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
        EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = @ver, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
             @o_status = @tstatus OUTPUT, @o_row_count = @trows OUTPUT, @o_duration_ms = @tms OUTPUT, @o_error_message = @tmsg OUTPUT,
             @o_results_json = @json OUTPUT;
        IF @tstatus <> N'FAILED' OR CHARINDEX((SELECT f.word FROM @fail AS f WHERE f.k = @k), ISNULL(@tmsg, N'')) = 0
           OR NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = @ver AND status = N'DRAFT' AND tested_hash IS NULL)
            SET @txt += N' ' + @rid + N' gave ' + ISNULL(@tstatus, N'NULL') + N': ' + ISNULL(LEFT(@tmsg, 150), N'(no message)') + N';';
        SET @k += 1;
    END
    IF @txt = N'' PRINT 'OK   S4 test FAILS on a value outside the list, two rows per target, proposed = current, no BAD fixture; the versions stay DRAFT';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S4' + @txt; END

    /* ---- S5 test passes --------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'FXT_RS_FIRED';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @tstatus OUTPUT, @o_row_count = @trows OUTPUT, @o_duration_ms = @tms OUTPUT, @o_error_message = @tmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    IF @tstatus <> N'SUCCEEDED' OR ISNULL(@trows, 0) < 15 SET @txt += N' the test gave ' + ISNULL(@tstatus, N'NULL') + N', ' + ISNULL(CAST(@trows AS nvarchar(12)), N'NULL') + N' rows: ' + ISNULL(LEFT(@tmsg, 200), N'') + N';';
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND status = N'TESTED' AND tested_hash = query_hash AND test_row_count = @trows)
        SET @txt += N' the version is not TESTED with tested_hash = query_hash;';
    IF NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE run_id = @run AND rule_id = @rid AND mode = N'TEST' AND status = N'SUCCEEDED')
        SET @txt += N' no TEST run row;';
    IF (SELECT COUNT(*) FROM OPENJSON(@json)) <> @trows SET @txt += N' the sample rows do not match the count;';
    IF @txt = N'' PRINT 'OK   S5 test passes: SUCCEEDED, ' + CAST(@trows AS varchar(12)) + ' rows, TESTED with tested_hash = query_hash, a TEST run row';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S5' + @txt; END

    /* ---- S6 AC-4 ------------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @descr = N'FXT rule of t_rules_standin, described again';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @st <> N'TESTED' SET @txt += N' a description change gave ' + ISNULL(@st, N'NULL') + N';';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok2, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @st <> N'DRAFT' OR EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND tested_hash IS NOT NULL)
        SET @txt += N' a SQL change kept the test (' + ISNULL(@st, N'NULL') + N');';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @tstatus OUTPUT, @o_row_count = @trows OUTPUT, @o_duration_ms = @tms OUTPUT, @o_error_message = @tmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    IF @tstatus <> N'SUCCEEDED' SET @txt += N' the new test gave ' + ISNULL(@tstatus, N'NULL') + N': ' + ISNULL(LEFT(@tmsg, 200), N'') + N';';
    IF @txt = N'' PRINT 'OK   S6 AC-4: a description change keeps the test; a SQL change clears it; testing again passes';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S6' + @txt; END

    /* ---- S7 publish -------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; SET @rid = N'FXT_RS_LIST';
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50738 SET @txt += N' an untested draft gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; SET @rid = N'FXT_RS_FIRED';
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @effective_from_utc = @future, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50740 SET @txt += N' a future start gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    IF @outcome <> N'PUBLISHED' SET @txt += N' v1 gave ' + ISNULL(@outcome, N'NULL') + N';';
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    IF @outcome <> N'ALREADY_PUBLISHED' SET @txt += N' the second click gave ' + ISNULL(@outcome, N'NULL') + N';';
    SET @why = N't_rules_standin version 2';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 2 OR @st <> N'DRAFT' SET @txt += N' the new draft is version ' + ISNULL(CAST(@ver AS nvarchar(12)), N'NULL') + N' ' + ISNULL(@st, N'NULL') + N';';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 2, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @tstatus OUTPUT, @o_row_count = @trows OUTPUT, @o_duration_ms = @tms OUTPUT, @o_error_message = @tmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 2, @actor = @by, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    SELECT @to1 = effective_to_utc FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 1;
    SELECT @from2 = effective_from_utc FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 2;
    IF @outcome <> N'PUBLISHED' OR @to1 IS NULL OR @to1 <> @from2 SET @txt += N' v2 ' + ISNULL(@outcome, N'NULL') + N', v1 does not end where v2 starts;';
    SELECT @n = COUNT(*) FROM dev.rules_business_rule WHERE rule_id = @rid AND status = N'PUBLISHED' AND (effective_to_utc IS NULL OR effective_to_utc > SYSUTCDATETIME());
    IF @n <> 1 OR NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 2 AND status = N'PUBLISHED' AND effective_to_utc IS NULL)
        SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' version(s) in force, not only v2;';
    IF @txt = N'' PRINT 'OK   S7 publish: untested -> 50738; future start -> 50740; v1 published, second click ALREADY_PUBLISHED; v2 published, v1 ends at its start, only v2 in force';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S7' + @txt; END

    /* ---- S8 run ---------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    EXEC dev.usp_rules_run @mode = @detect, @rule_id = @rid, @trigger_source = @app, @actor = @by, @emit_result = @zero,
         @o_run_id = @run OUTPUT, @o_rules_run = @ran OUTPUT, @o_rules_failed = @failed OUTPUT, @o_row_count = @found OUTPUT;
    IF @run IS NULL OR @ran <> 1 OR @failed <> 0 OR @found < 15 SET @txt += N' one rule: run ' + ISNULL(CAST(@run AS nvarchar(20)), N'NULL') + N', ' + ISNULL(CAST(@found AS nvarchar(12)), N'NULL') + N' results;';
    IF NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE run_id = @run AND rule_id = @rid AND rule_version = 2 AND mode = N'DETECT' AND status = N'SUCCEEDED' AND row_count = @found)
        SET @txt += N' no DETECT run row;';
    IF (SELECT COUNT(*) FROM dev.rules_rule_result WHERE run_id = @run AND rule_id = @rid AND LEN(result_hash) = 64 AND class_code = N'FXT_HEATER'
                                                     AND profit_center_name IS NOT NULL AND request_mode = N'CREATE_REQUEST' AND severity = N'ERROR') <> @found
        SET @txt += N' the results lack result_hash, class_code, profit centre or the rule''s mode;';
    SELECT @rcount = COUNT(*) FROM (SELECT b.rule_id FROM dev.rules_business_rule AS b
                                    WHERE b.status = N'PUBLISHED' AND (b.effective_to_utc IS NULL OR b.effective_to_utc > SYSUTCDATETIME())
                                    GROUP BY b.rule_id) AS x;
    EXEC dev.usp_rules_run @mode = @detect, @rule_id = @none, @trigger_source = @app, @actor = @by, @emit_result = @zero,
         @o_run_id = @run OUTPUT, @o_rules_run = @ran OUTPUT, @o_rules_failed = @failed OUTPUT, @o_row_count = @found OUTPUT;
    SELECT @n = COUNT(*) FROM dev.rules_rule_run WHERE run_id = @run AND mode = N'DETECT';
    IF @ran <> @rcount OR @n <> @rcount SET @txt += N' all rules: ' + CAST(@rcount AS nvarchar(12)) + N' in force, ' + ISNULL(CAST(@ran AS nvarchar(12)), N'NULL') + N' ran, ' + CAST(@n AS nvarchar(12)) + N' rows share the run id;';
    IF @txt = N'' PRINT 'OK   S8 run: one rule gives a DETECT run with complete results; all ' + CAST(@rcount AS varchar(12)) + ' rules in force share one run id';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S8' + @txt; END

    /* ---- S9 validate ------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @runs_before = COUNT(*) FROM dev.rules_rule_run;
    EXEC dev.usp_rules_validate_change @changes_json = @changes, @actor = @by, @emit_result = @zero, @o_results_json = @json OUTPUT, @o_rule_count = @ran OUTPUT;
    SELECT @runs_after = COUNT(*) FROM dev.rules_rule_run;
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (rule_id nvarchar(64), atlas_entity_id int) AS j WHERE j.rule_id = @rid AND j.atlas_entity_id = -900011)
        SET @txt += N' the heater changed to FIRED is still found;';
    IF NOT EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (rule_id nvarchar(64), atlas_entity_id int) AS j WHERE j.rule_id = @rid AND j.atlas_entity_id = -900012)
        SET @txt += N' the other heater (still UNFIRED) is not found;';
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (atlas_entity_id int) AS j WHERE j.atlas_entity_id NOT IN (-900011, -900012))
        SET @txt += N' rows about objects that were not changed;';
    IF @runs_after <> @runs_before SET @txt += N' validate stored run rows;';
    IF OBJECT_ID(N'dev.rules_vo_' + CAST(@@SPID AS nvarchar(12)) + N'_gold_equipment', N'U') IS NOT NULL SET @txt += N' the copies are still there;';
    IF ISNULL(@ran, 0) < 1 SET @txt += N' no rule ran;';
    IF @txt = N'' PRINT 'OK   S9 validate: FIRED clears the finding on -900011, -900012 is still found, only changed objects, nothing stored, copies gone';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S9' + @txt; END

    /* ---- S10 retire ----------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @noreason, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50733 SET @txt += N' no reason gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @why, @actor = @by, @emit_result = @zero, @o_rule_version = @ver OUTPUT;
    IF @ver <> 2 OR NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND rule_version = 2 AND status = N'RETIRED')
        SET @txt += N' v2 is not RETIRED;';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_run @mode = @detect, @rule_id = @rid, @trigger_source = @app, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50744 SET @txt += N' running it gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @why, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50741 SET @txt += N' retiring again gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S10 retire: no reason -> 50733; v2 RETIRED; running it -> 50744; retiring again -> 50741';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S10' + @txt; END

    /* ---- S11 the tokens; a preview on the SAP and alias tables ------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    TRUNCATE TABLE #rules_rows;
    SELECT @rows = NULL, @kind = NULL, @emsg = NULL;
    EXEC dev.usp_rules_exec @query_text = @q_tokens, @entity_type = @eq, @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT,
         @o_error_message = @emsg OUTPUT, @o_duration_ms = @ms OUTPUT;
    IF @kind IS NOT NULL OR @rows <> 1 SET @txt += N' the 15 tokens: ' + ISNULL(@kind, N'OK') + N', ' + ISNULL(CAST(@rows AS nvarchar(12)), N'NULL') + N' rows (' + ISNULL(LEFT(@emsg, 200), N'one token table is empty') + N');';
    SET @rid = N'FXT_RS_ALIAS';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_alias, @owner_group = @owner, @classes_json = @all, @change_reason = @why, @actor = @by,
         @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    SELECT @runs_before = COUNT(*) FROM dev.rules_rule_run;
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = @ver, @actor = @by, @preview = @one, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @tstatus OUTPUT, @o_row_count = @trows OUTPUT, @o_duration_ms = @tms OUTPUT, @o_error_message = @tmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    SELECT @runs_after = COUNT(*) FROM dev.rules_rule_run;
    IF @tstatus <> N'SUCCEEDED' OR ISNULL(@trows, 0) < 1 SET @txt += N' the alias preview gave ' + ISNULL(@tstatus, N'NULL') + N', ' + ISNULL(CAST(@trows AS nvarchar(12)), N'NULL') + N' rows: ' + ISNULL(LEFT(@tmsg, 200), N'') + N';';
    IF @run IS NOT NULL OR @runs_after <> @runs_before OR NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rid AND status = N'DRAFT')
        SET @txt += N' the preview stored something;';
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (result_hash nvarchar(80)) AS j WHERE LEN(ISNULL(j.result_hash, N'')) <> 64)
        SET @txt += N' a preview row has no result_hash;';
    IF @txt = N'' PRINT 'OK   S11 all 15 tokens resolve to mirror tables with rows; the alias preview finds ' + CAST(@trows AS varchar(12)) + ' heater(s) and stores nothing';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S11' + @txt; END

    /* ---- S12 a published version is never tested again ------------------------------------------------------------------------------------ */
    SET @checks += 1;
    SET @err = 0; SET @rid = N'SYN_HTRT_FIRED';
    BEGIN TRY EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50737 PRINT 'OK   S12 testing a published version -> 50737';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S12 testing a published version gave ' + CAST(@err AS varchar(12)); END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- S13 nothing left ----------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'FXT[_]RS[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_fixture WHERE rule_id LIKE N'FXT[_]RS[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE rule_id LIKE N'FXT[_]RS[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
       AND OBJECT_ID(N'dev.rules_probe_' + CAST(@@SPID AS nvarchar(12)), N'V') IS NULL
        PRINT 'OK   S13 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S13 rows or objects of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_rules_standin stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_rules_standin RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_rules_standin RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
