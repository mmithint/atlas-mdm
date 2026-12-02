/* =====================================================================
   t_rules_standin.sql       MIG-9 test: the rules stand-in on the data engineer's SEED (PLAN_3.0/03 section 4.5 "The
                             stand-in on the seed", "One signature for both engines"; 09 section 12.8; handoff v0.3 5.3,
                             7.1 to 7.3; decisions D-77, D-93, D-97)
   Objects: dev.usp_rules_exec, dev.usp_rules_save_draft, _test (and preview), _publish, _retire, _run, _validate_change;
   the storage dev.rules_* in his shapes (rules_standin_storage_v3.sql).
   Runs on the seed (D-93): ONE TRANSACTION ROLLED BACK; it never writes his schemas (only the stand-in's storage in dev,
   inside the transaction); it finds its heaters at run time (POV_HEATER members); it prints only OK / FAIL / SKIP / INFO
   with check codes and COUNTS, never a value, a name or an id from his data (hard rule 3), and never an engine message
   (a SQL error text can quote a value). The test's rules are SYN_TRS_*, its proposed value 'SYN TRS 1'.
   Final line: `t_rules_standin RESULT: ...`

   S0  setup: three POV_HEATER equipment (h1, h2 flagged, h3 not) and a text header column without a code list
   S1  text checks: empty, DELETE, two statements, an unknown token, a variable, OPTION -> TEXT
   S2  does not compile -> COMPILE; a missing contract column -> COLUMNS; an app table, and his table named directly
       (not a token) -> TABLE; deny-list words in a literal or a comment are fine
   S3  the 15 tokens resolve to the first-level views over his tables (one query using all 15 runs); INFO rows per token
   S4  save (his parameters): v1 DRAFT with its class and 3 fixtures in his shape (entity_type, expected_outcome,
       created_by); the MIG-7 fixture shape -> 50735; saving again keeps v1
   S5  the three checks (handoff 7.2): a value outside its code list, a class that does not exist, two rows per target,
       proposed = current -> test_check_status FAILED, the version stays DRAFT with no test
   S6  fixtures: no VIOLATES fixture -> fixture_status FAILED; a PASSES object that is flagged -> FAILED; a VIOLATES
       object that is not flagged -> FAILED
   S7  a passing test: @o_status SUCCEEDED, @o_check_status PASSED, TESTED with tested_hash = query_hash, test_check_status
       and fixture_status PASSED, one TEST run row with a positive run id, the sample = the row count
   S8  AC-4: a wording change keeps the test; a SQL change clears it (and the three check columns)
   S9  publish gate: untested -> 50738; TESTED but fixture_status not PASSED -> 50738; a future start -> 50740; v1
       PUBLISHED; a second click changes nothing; v2 published ends v1 at its start, only v2 in force
   S10 preview: the rows (with result_hash), no status change, no results stored, one TEST run row kept (handoff 7.2);
       class applicability: classes the heaters do not have -> no rows
   S11 run (DETECT): positive run id, results on h1 and h2 only; class_code = his primary class, profit centre and
       functional location = his gold; result_hash = handoff 7.1 formula; change_action SET
   S12 validate (overlay): h1 set to the test value is no longer found, h2 still is; only changed objects; nothing
       stored; the scratch tables and views are gone
   S13 retire: no reason -> 50733; v2 RETIRED; running it -> 50744; again -> 50741; testing a published version -> 50737
   S14 the rollback left nothing behind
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
-- V4-5 (D-150 F): this test exercises the rules stand-in in dev; once the app calls his engine it cannot run. Rewritten or
-- retired in APP-10.
IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE' AND setting_value = N'RULES')
BEGIN
    PRINT 'SKIP t_rules_standin RULES_SOURCE is RULES: the app calls the data engineer''s engine (D-150 F); acceptance is on screen';
    PRINT 't_rules_standin RESULT: SKIP';
    RETURN;
END
IF OBJECT_ID(N'dev.usp_rules_exec', N'P') IS NULL OR OBJECT_ID(N'dev.usp_rules_validate_change', N'P') IS NULL
   OR COL_LENGTH(N'dev.rules_rule_fixture', N'expected_outcome') IS NULL OR COL_LENGTH(N'dev.rules_business_rule', N'fixture_status') IS NULL
   OR OBJECT_ID(N'app.vw_gold_equipment', N'V') IS NULL OR OBJECT_ID(N'app.vw_rules_rule_fixture', N'V') IS NULL
BEGIN
    PRINT 'FAIL t_rules_standin run rules_standin_storage_v3, the stand-in procedures and the first-level views of MIG-9 first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @line varchar(4000);
DECLARE @by nvarchar(256) = N'trs.author@example.test', @eq nvarchar(10) = N'EQUIPMENT', @zero bit = 0, @one bit = 1;
DECLARE @rows int, @kind nvarchar(10), @emsg nvarchar(2000), @ms int;
DECLARE @ver int, @st nvarchar(10), @run bigint, @rstat nvarchar(10), @trows int, @cstat nvarchar(10), @cmsg nvarchar(2000), @json nvarchar(max);
DECLARE @pst nvarchar(10), @pmsg nvarchar(400), @vcount int, @k int, @kn int, @q nvarchar(max), @expect nvarchar(10), @fx nvarchar(4000);
DECLARE @cls nvarchar(4000) = N'["*"]', @nocls nvarchar(4000) = N'["SYN_NO_SUCH_CLASS"]';
DECLARE @rid nvarchar(64), @name nvarchar(200) = N'SYN test rule', @descr nvarchar(2000) = N'SYN rule of t_rules_standin', @sev nvarchar(5) = N'ERROR',
        @mode nvarchar(14) = N'CREATE_REQUEST', @owner nvarchar(64) = N'DataQualityOwner', @why nvarchar(400) = N't_rules_standin', @noreason nvarchar(400) = N'';
DECLARE @future datetime2(3) = DATEADD(day, 1, SYSUTCDATETIME()), @detect nvarchar(10) = N'DETECT', @app nvarchar(10) = N'APP', @none nvarchar(64) = NULL;
DECLARE @to1 datetime2(3), @from2 datetime2(3), @runs_before int, @runs_after int, @res_before int, @res_after int, @maxrun bigint;
DECLARE @h1 int, @h2 int, @h3 int, @ids nvarchar(100), @col sysname, @lcol sysname, @val nvarchar(20) = N'SYN TRS 1';
DECLARE @q_ok nvarchar(max), @q_ok2 nvarchar(max), @q_list nvarchar(max), @q_class nvarchar(max), @q_same nvarchar(max), @q_twice nvarchar(max), @q_tokens nvarchar(max);
DECLARE @fix nvarchar(4000), @fix_noviol nvarchar(4000), @fix_passflag nvarchar(4000), @fix_missing nvarchar(4000), @fix_old nvarchar(4000);
DECLARE @changes nvarchar(max), @ready bit = 0;

CREATE TABLE #rules_rows
(
    seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
    column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
    violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
    change_action nvarchar(16) NULL, profit_center_name nvarchar(40) NULL, class_code nvarchar(20) NULL, class_type nvarchar(30) NULL,
    functional_location nvarchar(40) NULL, result_hash char(64) NULL
);

SELECT @maxrun = ISNULL(MAX(run_id), 0) FROM dev.rules_rule_run;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- S0 setup: data found at run time ---------------------------------------------------------------------------------- */
    DECLARE @cand TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, id int NOT NULL);
    INSERT INTO @cand (id)
    SELECT TOP (3) e.atlas_equipment_id
    FROM app.vw_gold_equipment AS e
    JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
    WHERE e.primary_equip_class IS NOT NULL AND e.profit_center_name IS NOT NULL
    ORDER BY e.atlas_equipment_id;
    SELECT @h1 = id FROM @cand WHERE k = 1;
    SELECT @h2 = id FROM @cand WHERE k = 2;
    SELECT @h3 = id FROM @cand WHERE k = 3;
    -- a text header column of his gold.equipment without a code list (cfg.column_domain), for the test rule
    SELECT TOP (1) @col = c.name
    FROM (VALUES (1, N'manufacturer'), (2, N'model_number'), (3, N'manufacturer_serial_number'), (4, N'equipment_description')) AS c(o, name)
    WHERE COL_LENGTH(N'app.vw_gold_equipment', c.name) IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.vw_cfg_column_domain AS d WHERE d.target_table = N'equipment' AND d.column_name = c.name)
    ORDER BY c.o;
    -- a header column WITH a code list, for check 1
    SELECT TOP (1) @lcol = d.column_name FROM app.vw_cfg_column_domain AS d
    WHERE d.target_table = N'equipment' AND COL_LENGTH(N'app.vw_gold_equipment', d.column_name) IS NOT NULL
    ORDER BY d.column_name;

    SET @checks += 1;
    IF @h3 IS NULL OR @col IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP S0 the seed has fewer than 3 POV_HEATER equipment with a primary class and a profit centre, or no text header column without a code list: S4 to S13 are skipped';
    END
    ELSE
    BEGIN
        SET @ready = 1;
        SET @ids = CAST(@h1 AS nvarchar(12)) + N', ' + CAST(@h2 AS nvarchar(12));
        SET @q_ok = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''' + @col + N''' AS column_name,
       CAST(NULL AS nvarchar(30)) AS characteristic_name, CAST(e.' + @col + N' AS nvarchar(400)) AS current_value, N''' + @val + N''' AS proposed_value,
       N''SYN test rule: the field is not the test value'' AS violation_description
FROM {EQUIPMENT} AS e
WHERE e.atlas_equipment_id IN (' + @ids + N') AND ISNULL(CAST(e.' + @col + N' AS nvarchar(400)), N'''') <> N''' + @val + N'''';
        SET @q_ok2 = @q_ok + N' AND e.atlas_equipment_id > 0';
        SET @q_twice = @q_ok + N' UNION ALL ' + @q_ok;
        SET @q_same = REPLACE(@q_ok, N'CAST(e.' + @col + N' AS nvarchar(400)) AS current_value', N'N''' + @val + N''' AS current_value');
        SET @q_class = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment_class'' AS target_table,
       CAST(NULL AS nvarchar(128)) AS column_name, CAST(NULL AS nvarchar(30)) AS characteristic_name, CAST(NULL AS nvarchar(400)) AS current_value,
       N''SYN_NO_CLASS'' AS proposed_value, N''SYN test rule: add a class'' AS violation_description, N''SYN_NO_CLASS'' AS class_name, N''ADD_CLASS'' AS change_action
FROM {EQUIPMENT} AS e WHERE e.atlas_equipment_id IN (' + @ids + N')';
        IF @lcol IS NOT NULL
            SET @q_list = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''' + @lcol + N''' AS column_name,
       CAST(NULL AS nvarchar(30)) AS characteristic_name, CAST(NULL AS nvarchar(400)) AS current_value, N''SYNZZ'' AS proposed_value,
       N''SYN test rule: a code'' AS violation_description
FROM {EQUIPMENT} AS e WHERE e.atlas_equipment_id IN (' + @ids + N')';
        SET @fix = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES", "note": "SYN must be flagged"},'
                 + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h2 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES"},'
                 + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h3 AS nvarchar(12)) + N', "expected_outcome": "PASSES"}]';
        SET @fix_noviol = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h3 AS nvarchar(12)) + N', "expected_outcome": "PASSES"}]';
        SET @fix_passflag = N'[{"atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES"}, {"atlas_entity_id": ' + CAST(@h2 AS nvarchar(12)) + N', "expected_outcome": "PASSES"}]';
        SET @fix_missing = N'[{"atlas_entity_id": ' + CAST(@h3 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES"}]';
        SET @fix_old = N'[{"atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "expect": "BAD"}]';
        SET @changes = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "target_table": "equipment", "column_name": "' + @col
                     + N'", "change_action": "SET", "new_value": "' + @val + N'"},'
                     + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h2 AS nvarchar(12)) + N', "target_table": "equipment", "column_name": "' + @col
                     + N'", "change_action": "SET", "new_value": "SYN TRS OTHER"}]';
        PRINT 'OK   S0 setup: 3 POV_HEATER equipment found at run time; a text header column without a code list'
              + CASE WHEN @lcol IS NULL THEN '; no header column with a code list (check 1 on a code list is skipped in S5)' ELSE '; a header column with a code list' END;
    END

    /* ---- S1 and S2 the engine's checks, case by case ---------------------------------------------------------------------- */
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
        (9, N'SELECT N''EQUIPMENT'' AS entity_type, 1 AS atlas_entity_id, N''equipment'' AS target_table, NULL AS column_name, NULL AS characteristic_name,
          s.setting_value AS current_value, NULL AS proposed_value, N''reads an app table'' AS violation_description FROM app.app_setting AS s WHERE 1 = 0', N'TABLE'),
        (10, N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, NULL AS column_name,
          NULL AS characteristic_name, NULL AS current_value, NULL AS proposed_value, N''reads his table, not the token'' AS violation_description
          FROM gold.equipment AS e WHERE 1 = 0', N'TABLE'),
        (11, N'SELECT TOP (1) N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''manufacturer'' AS column_name,
          NULL AS characteristic_name, NULL AS current_value, NULL AS proposed_value, N''DELETE and UPDATE in a literal; one row'' AS violation_description
          -- a comment that says INSERT INTO and DROP TABLE
          FROM {EQUIPMENT} AS e ORDER BY e.atlas_equipment_id', NULL);
    DECLARE @s1 nvarchar(4000) = N'', @s2 nvarchar(4000) = N'';
    SELECT @k = 1, @kn = MAX(k) FROM @case;
    WHILE @k <= @kn
    BEGIN
        SELECT @q = c.q, @expect = c.expect FROM @case AS c WHERE c.k = @k;
        TRUNCATE TABLE #rules_rows;
        SELECT @rows = NULL, @kind = NULL, @emsg = NULL;
        EXEC dev.usp_rules_exec @query_text = @q, @entity_type = @eq, @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT,
             @o_error_message = @emsg OUTPUT, @o_duration_ms = @ms OUTPUT;
        IF ISNULL(@kind, N'OK') <> ISNULL(@expect, N'OK') OR (@k = 11 AND ISNULL(@rows, 0) <> 1)
        BEGIN
            IF @k <= 6 SET @s1 += N' case ' + CAST(@k AS nvarchar(4)) + N' gave ' + ISNULL(@kind, N'OK') + N';';
            ELSE SET @s2 += N' case ' + CAST(@k AS nvarchar(4)) + N' gave ' + ISNULL(@kind, N'OK') + N', rows ' + ISNULL(CAST(@rows AS nvarchar(12)), N'NULL') + N';';
        END
        SET @k += 1;
    END
    SET @checks += 1;
    IF @s1 = N'' PRINT 'OK   S1 text checks: empty, DELETE, two statements, an unknown token, a variable, OPTION -> TEXT';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@s1 AS varchar(4000)); PRINT 'FAIL S1' + @line; END
    SET @checks += 1;
    IF @s2 = N'' PRINT 'OK   S2 does not compile -> COMPILE; a missing contract column -> COLUMNS; an app table and his table named directly -> TABLE; deny-list words in a literal or a comment are fine';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@s2 AS varchar(4000)); PRINT 'FAIL S2' + @line; END

    /* ---- S3 the 15 tokens -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @q_tokens = N'SELECT TOP (1) N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, NULL AS column_name,
       NULL AS characteristic_name, NULL AS current_value, NULL AS proposed_value, N''every token resolves'' AS violation_description
FROM {EQUIPMENT} AS e
WHERE NOT EXISTS (SELECT 1 FROM {EQUIPMENT_CLASS} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {EQUIPMENT_CHAR} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {FLOC} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {FLOC_CLASS} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {FLOC_CHAR} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {POPULATION} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {SAP_EQUIPMENT} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {SAP_FLOC} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {CLASS_CHAR_DEF} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {CLASS_CHAR_VALUE} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {DOMAIN} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {CLASS_COMBINATION_MAP} AS x WHERE 1 = 0)
  AND NOT EXISTS (SELECT 1 FROM {VALUE_ALIAS} AS x WHERE 1 = 0) AND NOT EXISTS (SELECT 1 FROM {DATA_CORRECTION} AS x WHERE 1 = 0)
ORDER BY e.atlas_equipment_id';
    TRUNCATE TABLE #rules_rows;
    SELECT @rows = NULL, @kind = NULL, @emsg = NULL;
    EXEC dev.usp_rules_exec @query_text = @q_tokens, @entity_type = @eq, @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT,
         @o_error_message = @emsg OUTPUT, @o_duration_ms = @ms OUTPUT;
    IF @kind IS NULL AND @rows = 1
        PRINT 'OK   S3 a query using all 15 tokens compiles and runs over the first-level views of his tables (1 row)';
    ELSE BEGIN SET @fails += 1; SET @line = 'FAIL S3 the 15-token query gave ' + CAST(ISNULL(@kind, N'OK') AS varchar(10)) + ', rows ' + ISNULL(CAST(@rows AS varchar(12)), 'NULL'); PRINT @line; END
    SET @line = 'INFO S3 rows behind each token: EQUIPMENT ' + CAST((SELECT COUNT(*) FROM app.vw_gold_equipment) AS varchar(12))
              + ', EQUIPMENT_CLASS ' + CAST((SELECT COUNT(*) FROM app.vw_gold_equipment_class) AS varchar(12))
              + ', EQUIPMENT_CHAR ' + CAST((SELECT COUNT(*) FROM app.vw_gold_equipment_characteristic) AS varchar(12))
              + ', FLOC ' + CAST((SELECT COUNT(*) FROM app.vw_gold_floc) AS varchar(12))
              + ', FLOC_CLASS ' + CAST((SELECT COUNT(*) FROM app.vw_gold_floc_class) AS varchar(12))
              + ', FLOC_CHAR ' + CAST((SELECT COUNT(*) FROM app.vw_gold_floc_characteristic) AS varchar(12))
              + ', POPULATION ' + CAST((SELECT COUNT(*) FROM app.vw_gold_population_member) AS varchar(12))
              + ', SAP_EQUIPMENT ' + CAST((SELECT COUNT(*) FROM app.vw_sap_equipment) AS varchar(12))
              + ', SAP_FLOC ' + CAST((SELECT COUNT(*) FROM app.vw_sap_floc) AS varchar(12))
              + ', CLASS_CHAR_DEF ' + CAST((SELECT COUNT(*) FROM app.vw_ref_class_characteristic_def) AS varchar(12))
              + ', CLASS_CHAR_VALUE ' + CAST((SELECT COUNT(*) FROM app.vw_ref_class_characteristic_value) AS varchar(12))
              + ', DOMAIN ' + CAST((SELECT COUNT(*) FROM app.vw_ref_domain_value) AS varchar(12))
              + ', CLASS_COMBINATION_MAP ' + CAST((SELECT COUNT(*) FROM app.vw_rules_class_combination_map) AS varchar(12))
              + ', VALUE_ALIAS ' + CAST((SELECT COUNT(*) FROM app.vw_rules_value_alias) AS varchar(12))
              + ', DATA_CORRECTION ' + CAST((SELECT COUNT(*) FROM app.vw_rules_data_correction) AS varchar(12));
    PRINT @line;

    IF @ready = 0
    BEGIN
        SET @checks += 10; SET @skips += 10;
        PRINT 'SKIP S4 to S13 no heaters found in S0';
    END
    ELSE
    BEGIN
    /* ---- S4 save ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'SYN_TRS_FLAG';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 1 OR @st <> N'DRAFT' SET @txt += N' first save gave another version or status;';
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule_class WHERE rule_id = @rid AND rule_version = 1 AND class_code = N'*') SET @txt += N' no class row;';
    IF (SELECT COUNT(*) FROM app.vw_rules_rule_fixture WHERE rule_id = @rid AND rule_version = 1 AND entity_type = N'EQUIPMENT' AND created_by = @by) <> 3
       OR (SELECT COUNT(*) FROM app.vw_rules_rule_fixture WHERE rule_id = @rid AND rule_version = 1 AND expected_outcome = N'VIOLATES') <> 2
        SET @txt += N' not 3 fixtures in his shape (2 VIOLATES);';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND test_check_status IS NULL AND fixture_status IS NULL)
        SET @txt += N' the new version has check columns set;';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix_old, @change_reason = @why,
         @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50735 SET @txt += N' the MIG-7 fixture shape gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 1 SET @txt += N' a second save made a new version;';
    IF @txt = N'' PRINT 'OK   S4 save with his parameters: v1 DRAFT with its class and 3 fixtures in his shape; the MIG-7 fixture shape -> 50735; saving again keeps v1';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S4' + @line; END

    /* ---- S5 the three checks ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @fail TABLE (k int NOT NULL PRIMARY KEY, rid nvarchar(64) NOT NULL, q nvarchar(max) NULL, word nvarchar(60) NOT NULL);
    INSERT INTO @fail (k, rid, q, word) VALUES
        (1, N'SYN_TRS_LIST',  @q_list,  N'list of allowed values'),
        (2, N'SYN_TRS_CLASS', @q_class, N'list of allowed values'),
        (3, N'SYN_TRS_TWICE', @q_twice, N'more than one row'),
        (4, N'SYN_TRS_SAME',  @q_same,  N'already has');
    SELECT @k = 1, @kn = MAX(k) FROM @fail;
    WHILE @k <= @kn
    BEGIN
        SELECT @rid = f.rid, @q = f.q FROM @fail AS f WHERE f.k = @k;
        SET @k += 1;
        IF @q IS NULL CONTINUE;   -- no header column with a code list on the seed
        EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
             @request_mode = @mode, @query_text = @q, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
             @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
        EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = @ver, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
             @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
             @o_results_json = @json OUTPUT;
        IF ISNULL(@rstat, N'') <> N'SUCCEEDED' OR ISNULL(@cstat, N'') <> N'FAILED'
           OR CHARINDEX((SELECT f.word FROM @fail AS f WHERE f.k = @k - 1), ISNULL(@cmsg, N'')) = 0
           OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = @ver AND status = N'DRAFT'
                            AND tested_hash IS NULL AND test_check_status = N'FAILED' AND test_check_message IS NOT NULL)
            SET @txt += N' ' + @rid + N' gave run ' + ISNULL(@rstat, N'NULL') + N', checks ' + ISNULL(@cstat, N'NULL') + N';';
    END
    IF @txt = N'' PRINT 'OK   S5 the three checks: a value outside its code list' + CASE WHEN @q_list IS NULL THEN ' (SKIPPED: no coded header column)' ELSE '' END
                        + ', a class that does not exist, two rows per target, proposed = current -> test_check_status FAILED; the versions stay DRAFT';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S5' + @line; END

    /* ---- S6 fixtures ------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @fxs TABLE (k int NOT NULL PRIMARY KEY, rid nvarchar(64) NOT NULL, fx nvarchar(4000) NOT NULL);
    INSERT INTO @fxs (k, rid, fx) VALUES (1, N'SYN_TRS_NOVIOL', @fix_noviol), (2, N'SYN_TRS_PASSFLAG', @fix_passflag), (3, N'SYN_TRS_MISSING', @fix_missing);
    SELECT @k = 1, @kn = MAX(k) FROM @fxs;
    WHILE @k <= @kn
    BEGIN
        SELECT @rid = f.rid, @fx = f.fx FROM @fxs AS f WHERE f.k = @k;
        SET @k += 1;
        EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
             @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fx, @change_reason = @why,
             @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
        EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = @ver, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
             @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
             @o_results_json = @json OUTPUT;
        IF ISNULL(@cstat, N'') <> N'FAILED'
           OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = @ver AND status = N'DRAFT'
                            AND test_check_status = N'PASSED' AND fixture_status = N'FAILED')
            SET @txt += N' ' + @rid + N' gave checks ' + ISNULL(@cstat, N'NULL') + N';';
    END
    IF @txt = N'' PRINT 'OK   S6 fixtures: no VIOLATES fixture, a flagged PASSES object, an unflagged VIOLATES object -> fixture_status FAILED (the three checks PASSED); DRAFT';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S6' + @line; END

    /* ---- S7 a passing test ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'SYN_TRS_FLAG';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    IF ISNULL(@rstat, N'') <> N'SUCCEEDED' OR ISNULL(@cstat, N'') <> N'PASSED' OR ISNULL(@trows, -1) <> 2 OR @cmsg IS NOT NULL
        SET @txt += N' the test gave run ' + ISNULL(@rstat, N'NULL') + N', checks ' + ISNULL(@cstat, N'NULL') + N', rows ' + ISNULL(CAST(@trows AS nvarchar(12)), N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND status = N'TESTED' AND tested_hash = query_hash
                     AND test_row_count = 2 AND test_check_status = N'PASSED' AND fixture_status = N'PASSED' AND test_check_message IS NULL AND tested_by = @by)
        SET @txt += N' the version is not TESTED with tested_hash = query_hash and both statuses PASSED;';
    IF ISNULL(@run, 0) < 1 OR NOT EXISTS (SELECT 1 FROM app.vw_rules_rule_run WHERE run_id = @run AND rule_id = @rid AND mode = N'TEST' AND status = N'SUCCEEDED' AND row_count = 2)
        SET @txt += N' no TEST run row with a positive run id;';
    IF (SELECT COUNT(*) FROM OPENJSON(@json)) <> 2 SET @txt += N' the sample rows do not match the count;';
    IF @txt = N'' PRINT 'OK   S7 test passes: SUCCEEDED, PASSED, 2 rows; TESTED with tested_hash = query_hash, test_check_status and fixture_status PASSED; a TEST run row (positive id)';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S7' + @line; END

    /* ---- S8 AC-4 ------------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @descr = N'SYN rule of t_rules_standin, described again';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @st <> N'TESTED' SET @txt += N' a wording change gave ' + ISNULL(@st, N'NULL') + N';';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok2, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @st <> N'DRAFT' OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND tested_hash IS NULL
                                        AND test_check_status IS NULL AND test_check_message IS NULL AND fixture_status IS NULL)
        SET @txt += N' a SQL change kept the test or its check columns;';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    IF ISNULL(@cstat, N'') <> N'PASSED' SET @txt += N' the new test gave ' + ISNULL(@cstat, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S8 AC-4: a wording change keeps the test; a SQL change clears it and the three check columns; testing again passes';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S8' + @line; END

    /* ---- S9 publish gate -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; SET @rid = N'SYN_TRS_TWICE';
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50738 SET @txt += N' an untested draft gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @rid = N'SYN_TRS_FLAG';
    UPDATE dev.rules_business_rule SET fixture_status = N'FAILED' WHERE rule_id = @rid AND rule_version = 1;   -- in the rolled-back transaction
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50738 SET @txt += N' TESTED with fixture_status FAILED gave ' + CAST(@err AS nvarchar(12)) + N';';
    UPDATE dev.rules_business_rule SET fixture_status = N'PASSED', test_check_status = N'FAILED' WHERE rule_id = @rid AND rule_version = 1;
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50738 SET @txt += N' TESTED with test_check_status FAILED gave ' + CAST(@err AS nvarchar(12)) + N';';
    UPDATE dev.rules_business_rule SET test_check_status = N'PASSED' WHERE rule_id = @rid AND rule_version = 1;
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @effective_from_utc = @future, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50740 SET @txt += N' a future start gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by, @o_status = @pst OUTPUT, @o_message = @pmsg OUTPUT;
    IF ISNULL(@pst, N'') <> N'PUBLISHED' SET @txt += N' v1 gave ' + ISNULL(@pst, N'NULL') + N';';
    SELECT @n = COUNT(*) FROM app.vw_rules_business_rule WHERE rule_id = @rid AND status = N'PUBLISHED';
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 1, @actor = @by, @o_status = @pst OUTPUT, @o_message = @pmsg OUTPUT;
    IF ISNULL(@pst, N'') <> N'PUBLISHED' OR ISNULL(@pmsg, N'') NOT LIKE N'%already%' OR @n <> 1 SET @txt += N' the second click;';
    SET @why = N't_rules_standin version 2';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @cls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF @ver <> 2 OR @st <> N'DRAFT' SET @txt += N' the new draft is not v2 DRAFT;';
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 2, @actor = @by, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    EXEC dev.usp_rules_publish @rule_id = @rid, @rule_version = 2, @actor = @by, @o_status = @pst OUTPUT, @o_message = @pmsg OUTPUT;
    SELECT @to1 = effective_to_utc FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1;
    SELECT @from2 = effective_from_utc FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 2;
    IF ISNULL(@pst, N'') <> N'PUBLISHED' OR @to1 IS NULL OR @to1 <> @from2 SET @txt += N' v2 published does not end v1 at its start;';
    SELECT @n = COUNT(*) FROM app.vw_rule_current WHERE rule_id = @rid AND rule_version = 2;
    IF @n <> 1 SET @txt += N' v2 is not the version in force;';
    IF @txt = N'' PRINT 'OK   S9 publish gate: untested -> 50738; fixture_status or test_check_status not PASSED -> 50738; future start -> 50740; v1 PUBLISHED; a second click changes nothing; v2 ends v1 at its start';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S9' + @line; END

    /* ---- S10 preview and class applicability ---------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'SYN_TRS_FLAG';
    SELECT @runs_before = COUNT(*) FROM dev.rules_rule_run WHERE rule_id = @rid;
    SELECT @res_before = COUNT(*) FROM dev.rules_rule_result;
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 2, @actor = @by, @preview = @one, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    SELECT @runs_after = COUNT(*) FROM dev.rules_rule_run WHERE rule_id = @rid;
    SELECT @res_after = COUNT(*) FROM dev.rules_rule_result;
    IF ISNULL(@rstat, N'') <> N'SUCCEEDED' OR ISNULL(@trows, -1) <> 2 OR @cstat IS NOT NULL SET @txt += N' the preview did not find the 2 heaters;';
    IF @runs_after <> @runs_before + 1 OR @res_after <> @res_before SET @txt += N' the preview stored results or no audit run row;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 2 AND status = N'PUBLISHED') SET @txt += N' the preview changed the status;';
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (result_hash nvarchar(80)) AS j WHERE LEN(ISNULL(j.result_hash, N'')) <> 64)
        SET @txt += N' a preview row has no result_hash;';
    SET @rid = N'SYN_TRS_NOCLASS';
    EXEC dev.usp_rules_save_draft @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev,
         @request_mode = @mode, @query_text = @q_ok, @owner_group = @owner, @classes_json = @nocls, @fixtures_json = @fix, @change_reason = @why,
         @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = @ver, @actor = @by, @preview = @one, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @rstat OUTPUT, @o_row_count = @trows OUTPUT, @o_check_status = @cstat OUTPUT, @o_check_message = @cmsg OUTPUT,
         @o_results_json = @json OUTPUT;
    IF ISNULL(@rstat, N'') <> N'SUCCEEDED' OR ISNULL(@trows, -1) <> 0 SET @txt += N' a rule for a class the heaters do not have kept rows;';
    IF @txt = N'' PRINT 'OK   S10 preview: 2 rows with result_hash, no status change, no results stored, one audit run row; a rule for another class finds nothing (applicability)';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S10' + @line; END

    /* ---- S11 run (DETECT) -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @rid = N'SYN_TRS_FLAG';
    EXEC dev.usp_rules_run @mode = @detect, @rule_id = @rid, @trigger_source = @app, @actor = @by, @o_run_id = @run OUTPUT;
    IF ISNULL(@run, 0) < 1 OR NOT EXISTS (SELECT 1 FROM app.vw_rules_rule_run WHERE run_id = @run AND rule_id = @rid AND rule_version = 2
                                            AND mode = N'DETECT' AND trigger_source = N'APP' AND status = N'SUCCEEDED' AND row_count = 2)
        SET @txt += N' no SUCCEEDED DETECT run row with a positive run id and 2 rows;';
    SELECT @n = COUNT(*) FROM app.vw_rules_rule_result WHERE run_id = @run AND rule_id = @rid;
    SELECT @m = COUNT(*) FROM app.vw_rules_rule_result WHERE run_id = @run AND rule_id = @rid AND atlas_entity_id IN (@h1, @h2) AND result_id > 0
                                                         AND severity = N'ERROR' AND request_mode = N'CREATE_REQUEST' AND change_action = N'SET';
    IF @n <> 2 OR @m <> 2 SET @txt += N' the results are not the 2 heaters with positive ids, the rule''s severity and mode, SET;';
    SELECT @n = COUNT(*) FROM app.vw_rules_rule_result AS x
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = x.atlas_entity_id
    WHERE x.run_id = @run AND x.rule_id = @rid
      AND (ISNULL(x.class_code, N'~') <> ISNULL(e.primary_equip_class, N'~') OR ISNULL(x.profit_center_name, N'~') <> ISNULL(e.profit_center_name, N'~')
           OR ISNULL(x.functional_location, N'~') <> ISNULL(e.functional_location, N'~') OR ISNULL(x.class_type, N'~') <> ISNULL(e.class_type, N'~'));
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' result(s) do not carry his primary class, profit centre, class type or functional location;';
    SELECT @n = COUNT(*) FROM app.vw_rules_rule_result AS x
    WHERE x.run_id = @run AND x.rule_id = @rid
      AND x.result_hash <> CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(x.rule_id, NCHAR(31), x.entity_type, NCHAR(31), x.atlas_entity_id, NCHAR(31),
              x.target_table, NCHAR(31), ISNULL(x.column_name, N''), NCHAR(31), ISNULL(x.characteristic_name, N''), NCHAR(31),
              ISNULL(x.class_name, N''), NCHAR(31), ISNULL(x.change_action, N''), NCHAR(31),
              UPPER(LTRIM(RTRIM(ISNULL(x.current_value, N'')))), NCHAR(31), UPPER(LTRIM(RTRIM(ISNULL(x.proposed_value, N'')))))), 2);
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' result_hash(es) differ from the handoff 7.1 formula;';
    IF @txt = N'' PRINT 'OK   S11 run: a DETECT run (positive id) with 2 results on the flagged heaters; class_code, profit centre, class type, functional location from his gold; result_hash as handoff 7.1';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S11' + @line; END

    /* ---- S12 validate ------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @runs_before = COUNT(*) FROM dev.rules_rule_run;
    SELECT @res_before = COUNT(*) FROM dev.rules_rule_result;
    EXEC dev.usp_rules_validate_change @changes_json = @changes, @actor = @by, @emit_result = @zero, @o_violation_count = @vcount OUTPUT, @o_results_json = @json OUTPUT;
    SELECT @runs_after = COUNT(*) FROM dev.rules_rule_run;
    SELECT @res_after = COUNT(*) FROM dev.rules_rule_result;
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (rule_id nvarchar(64), atlas_entity_id int) AS j WHERE j.rule_id = @rid AND j.atlas_entity_id = @h1)
        SET @txt += N' h1, set to the test value, is still found;';
    IF NOT EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (rule_id nvarchar(64), atlas_entity_id int, rule_version int, severity nvarchar(5)) AS j
                   WHERE j.rule_id = @rid AND j.atlas_entity_id = @h2 AND j.rule_version = 2 AND j.severity = N'ERROR')
        SET @txt += N' h2 is not found;';
    IF EXISTS (SELECT 1 FROM OPENJSON(@json) WITH (atlas_entity_id int) AS j WHERE ISNULL(j.atlas_entity_id, 0) NOT IN (@h1, @h2))
        SET @txt += N' rows about objects that were not changed;';
    IF ISNULL(@vcount, -1) <> (SELECT COUNT(*) FROM OPENJSON(@json)) SET @txt += N' @o_violation_count differs from the rows;';
    IF @runs_after <> @runs_before OR @res_after <> @res_before SET @txt += N' validate stored runs or results;';
    IF OBJECT_ID(N'dev.rules_vo_' + CAST(@@SPID AS nvarchar(12)) + N'_gold_equipment', N'V') IS NOT NULL
       OR OBJECT_ID(N'dev.rules_vo_' + CAST(@@SPID AS nvarchar(12)) + N'_t_gold_equipment', N'U') IS NOT NULL
       OR OBJECT_ID(N'dev.rules_vo_' + CAST(@@SPID AS nvarchar(12)) + N'_ids', N'U') IS NOT NULL
        SET @txt += N' the scratch tables or views are still there;';
    IF @txt = N'' PRINT 'OK   S12 validate: the overlay clears h1, h2 is still found; only changed objects; ' + CAST(@vcount AS varchar(12)) + ' finding(s) of all rules in force; nothing stored; scratch objects gone';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S12' + @line; END

    /* ---- S13 retire ---------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @noreason, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50733 SET @txt += N' no reason gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @why, @actor = @by, @o_status = @pst OUTPUT;
    IF ISNULL(@pst, N'') <> N'RETIRED' OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 2 AND status = N'RETIRED')
        SET @txt += N' v2 is not RETIRED;';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_run @mode = @detect, @rule_id = @rid, @trigger_source = @app, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50744 SET @txt += N' running it gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_retire @rule_id = @rid, @change_reason = @why, @actor = @by; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50741 SET @txt += N' retiring again gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC dev.usp_rules_test @rule_id = @rid, @rule_version = 1, @actor = @by, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50737 SET @txt += N' testing a published version gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S13 retire: no reason -> 50733; v2 RETIRED; running it -> 50744; again -> 50741; testing a published version -> 50737';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL S13' + @line; END
    END

    ROLLBACK TRANSACTION;

    /* ---- S14 nothing left ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'SYN[_]TRS[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_fixture WHERE rule_id LIKE N'SYN[_]TRS[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE rule_id LIKE N'SYN[_]TRS[_]%' OR run_id > @maxrun)
       AND OBJECT_ID(N'dev.rules_probe_' + CAST(@@SPID AS nvarchar(12)), N'V') IS NULL
        PRINT 'OK   S14 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S14 rows or objects of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the error text only for the app's own refusals (50000 and up): a SQL error text can quote a value of his data
    SET @line = 'FAIL t_rules_standin stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12))
              + CASE WHEN ERROR_NUMBER() >= 50000 THEN ': ' + CAST(ERROR_MESSAGE() AS varchar(2000)) ELSE ' (everything was rolled back)' END;
    PRINT @line;
END CATCH;

IF @fails = 0
    PRINT 't_rules_standin RESULT: PASS (' + CAST(@checks - @skips AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks passed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
ELSE
    PRINT 't_rules_standin RESULT: FAIL (' + CAST(@fails AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks failed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
