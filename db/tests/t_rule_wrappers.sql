/* =====================================================================
   t_rule_wrappers.sql       MIG-9 test: the app's rule wrappers on the rules stand-in over the data engineer's SEED
                             (PLAN_3.0/03 section 4.5 "One signature for both engines"; handoff v0.3 5.3; AC-1, AC-4,
                             AC-7, AC-9, AC-11; decision D-93)
   Objects: app.fn_rules_source, app.fn_rule_rights, app.usp_rule_save_draft, _test, _preview, _publish, _retire,
   app.usp_rules_run_now (-> app.usp_request_from_rule_results), app.usp_request_validate, app.usp_rule_get set 5 and 6.
   Runs on the seed (D-93): ONE TRANSACTION ROLLED BACK; it never writes his schemas; heaters and a request target are
   found at run time; synthetic people *@example.test exist only inside the transaction; it prints only OK / FAIL / SKIP /
   INFO with codes and COUNTS, never a value, a name or an id of his data. The test's rule is SYN_TRW_*, its proposed
   value 'SYN TRW 1'. Needs RULES_SOURCE = DEV (the stand-in); otherwise everything is skipped.
   Final line: `t_rule_wrappers RESULT: ...`

   People: admin (Admin role); editor (DataQualityOwner role, member of group DataQualityOwner = the rule's owner group);
   outsider (DataQualityOwner role, not in the group); viewer (registered, no role); publisher (SAPBusinessSupport role);
   resolver (registered, member of ReliabilityandMaintenance = the rule's resolution group); ghost (not registered).

   W0  setup: RULES_SOURCE = DEV; three POV_HEATER equipment without requests that all offer one text target (H or named
       C) a rule can name (h1, h2 flagged; h3 a PASSES fixture). Without such a target the rule uses a header column and
       the checks that need requests (W3 outcomes, W5, W6) are skipped
   W1  save: viewer -> 50270; outsider -> 50271; unknown owner group -> 50274; not new and unknown -> 50273; editor saves
       version 1 with fixtures in his shape; the same id as new again -> 50272 (AC-1); outsider changing it -> 50271
   W2  test: viewer -> 50270; outsider -> 50271; editor -> SUCCEEDED with 2 rows; set 6 of usp_rule_get gives the
       fixtures in his shape; the version shows test_check_status and fixture_status PASSED
   W3  preview: viewer -> 50279; the resolver may (AC-11); both rows would be created; nothing is created (AC-7)
   W4  publish: editor (no publish flag) -> 50275 (AC-9); publisher -> PUBLISHED; again -> ALREADY_PUBLISHED
   W5  run now: editor -> 50276; admin -> one run (positive id), its 2 findings become 2 requests, the links labelled
       DEV (app.fn_rules_source().result_source_key)
   W6  preview again: both rows are now DUPLICATE_SUPPRESSED; none would be created
   W7  validate: ghost -> 50278; the viewer gets the finding on h2, none on h1 (set to the rule's value); advisory
   W8  retire: editor -> 50275; publisher retires v1 (the version in force)
   W9  rights: fn_rule_rights for every person; usp_rule_get set 5 tells the editor from the viewer
   W10 the switch: with RULES_SOURCE = RULES (inside the transaction) the source names his procedures, the results are
       labelled GOLD, and a wrapper refuses to call his engine inside an open transaction (50277)
   W11 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_rule_wrappers wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_rule_save_draft', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_validate', N'P') IS NULL
   OR OBJECT_ID(N'dev.usp_rules_test', N'P') IS NULL OR OBJECT_ID(N'app.vw_rules_rule_fixture', N'V') IS NULL
   OR OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL
BEGIN
    PRINT 'FAIL t_rule_wrappers run the MIG-9 storage script, stand-in procedures, first-level views and wrappers first. Nothing was run.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM app.fn_rules_source() AS s WHERE s.rules_source = N'DEV')
BEGIN
    PRINT 'SKIP t_rule_wrappers RULES_SOURCE is not DEV: the wrappers call the data engineer''s engine, which is never called inside a test transaction';
    PRINT 't_rule_wrappers RESULT: SKIP (0 checks run)';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @before int, @after int, @line varchar(4000);
DECLARE @u_admin nvarchar(256) = N'trw.admin@example.test', @u_editor nvarchar(256) = N'trw.editor@example.test',
        @u_outsider nvarchar(256) = N'trw.outsider@example.test', @u_viewer nvarchar(256) = N'trw.viewer@example.test',
        @u_pub nvarchar(256) = N'trw.publisher@example.test', @u_res nvarchar(256) = N'trw.resolver@example.test',
        @u_ghost nvarchar(256) = N'trw.ghost@example.test';
DECLARE @rid nvarchar(64) = N'SYN_TRW_FLAG', @nope nvarchar(64) = N'SYN_TRW_NO_SUCH';
DECLARE @name nvarchar(200) = N'SYN wrapper rule', @descr nvarchar(2000) = N'SYN rule of t_rule_wrappers', @eq nvarchar(10) = N'EQUIPMENT',
        @sev nvarchar(5) = N'ERROR', @mode nvarchar(14) = N'CREATE_REQUEST', @owner nvarchar(64) = N'DataQualityOwner',
        @resg nvarchar(64) = N'ReliabilityandMaintenance', @badgroup nvarchar(64) = N'SYN_NO_SUCH_GROUP', @why nvarchar(400) = N't_rule_wrappers';
DECLARE @cls nvarchar(4000) = N'["*"]', @val nvarchar(20) = N'SYN TRW 1';
DECLARE @zero bit = 0, @one bit = 1, @ver int, @st nvarchar(10), @run bigint, @tst nvarchar(10), @trows int, @tmsg nvarchar(2000);
DECLARE @rows int, @create int, @outs nvarchar(max), @outcome nvarchar(20), @made int, @supp int, @vjson nvarchar(max), @vcount int;
DECLARE @h1 int, @h2 int, @h3 int, @ids nvarchar(100), @code nvarchar(200), @tkind nvarchar(1), @tcol nvarchar(128), @tcls nvarchar(20), @tchr nvarchar(30);
DECLARE @has_target bit = 0, @q nvarchar(max), @fix nvarchar(4000), @changes nvarchar(max), @ttable nvarchar(64), @ready bit = 0;
DECLARE @rights TABLE (may_edit bit NULL, may_preview bit NULL, may_publish bit NULL, is_admin bit NULL, open_draft_version int NULL);
DECLARE @fixset TABLE (entity_type nvarchar(10) NULL, atlas_entity_id int NULL, expected_outcome nvarchar(8) NULL, note nvarchar(200) NULL);

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- W0 setup ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    DECLARE @cand TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, id int NOT NULL);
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
    IF @code IS NOT NULL
    BEGIN
        SELECT TOP (1) @tkind = g.kind, @tcol = g.tcol, @tcls = g.tcls, @tchr = g.tchr FROM @tg AS g WHERE g.code = @code;
        DECLARE @three TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, id int NOT NULL);
        INSERT INTO @three (id) SELECT TOP (3) g.id FROM @tg AS g WHERE g.code = @code ORDER BY g.id;
        SELECT @h1 = id FROM @three WHERE k = 1;
        SELECT @h2 = id FROM @three WHERE k = 2;
        SELECT @h3 = id FROM @three WHERE k = 3;
        SET @ttable = CASE @tkind WHEN N'H' THEN N'equipment' ELSE N'equipment_characteristic' END;
        IF EXISTS (SELECT 1 FROM app.fn_rule_target_code(@eq, @ttable, @tcol, @tchr, @tcls, N'SET', @val, NULL) AS f WHERE f.target_code = @code)
            SET @has_target = 1;
    END
    IF @has_target = 0
    BEGIN
        -- no shared target: a header column without a code list on three heaters (the request checks are skipped)
        SELECT @h1 = NULL, @h2 = NULL, @h3 = NULL, @tkind = N'H', @tcls = NULL, @tchr = NULL, @ttable = N'equipment';
        SELECT TOP (1) @tcol = c.name
        FROM (VALUES (1, N'manufacturer'), (2, N'model_number'), (3, N'equipment_description')) AS c(o, name)
        WHERE COL_LENGTH(N'app.vw_gold_equipment', c.name) IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM app.vw_cfg_column_domain AS d WHERE d.target_table = N'equipment' AND d.column_name = c.name)
        ORDER BY c.o;
        DELETE FROM @cand;
        INSERT INTO @cand (id)
        SELECT TOP (3) e.atlas_equipment_id FROM app.vw_gold_equipment AS e
        JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
        ORDER BY e.atlas_equipment_id;
        SELECT @h1 = MIN(id) FROM @cand;
        SELECT @h2 = MIN(id) FROM @cand WHERE id > @h1;
        SELECT @h3 = MIN(id) FROM @cand WHERE id > @h2;
    END

    IF @h3 IS NULL OR (@tkind = N'H' AND @tcol IS NULL)
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP W0 the seed has no three POV_HEATER equipment for the test rule: W1 to W8 are skipped';
    END
    ELSE
    BEGIN
        SET @ready = 1;
        SET @ids = CAST(@h1 AS nvarchar(12)) + N', ' + CAST(@h2 AS nvarchar(12));
        IF @tkind = N'H'
            SET @q = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''' + @tcol + N''' AS column_name,
       CAST(NULL AS nvarchar(30)) AS characteristic_name, CAST(e.' + @tcol + N' AS nvarchar(400)) AS current_value, N''' + @val + N''' AS proposed_value,
       N''SYN wrapper rule finding'' AS violation_description, CAST(NULL AS nvarchar(20)) AS class_name
FROM {EQUIPMENT} AS e
WHERE e.atlas_equipment_id IN (' + @ids + N') AND ISNULL(CAST(e.' + @tcol + N' AS nvarchar(400)), N'''') <> N''' + @val + N'''';
        ELSE
            SET @q = N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment_characteristic'' AS target_table,
       CAST(NULL AS nvarchar(128)) AS column_name, N''' + REPLACE(@tchr, N'''', N'''''') + N''' AS characteristic_name, v.cur AS current_value,
       N''' + @val + N''' AS proposed_value, N''SYN wrapper rule finding'' AS violation_description, N''' + REPLACE(@tcls, N'''', N'''''') + N''' AS class_name
FROM {EQUIPMENT} AS e
OUTER APPLY (SELECT TOP (1) CAST(c.characteristic_value AS nvarchar(400)) AS cur FROM {EQUIPMENT_CHAR} AS c
             WHERE c.atlas_equipment_id = e.atlas_equipment_id AND c.equip_class = N''' + REPLACE(@tcls, N'''', N'''''') + N'''
               AND c.characteristic = N''' + REPLACE(@tchr, N'''', N'''''') + N''' ORDER BY c.value_seq) AS v
WHERE e.atlas_equipment_id IN (' + @ids + N') AND ISNULL(v.cur, N'''') <> N''' + @val + N'''';
        SET @fix = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES", "note": "SYN flagged"},'
                 + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h2 AS nvarchar(12)) + N', "expected_outcome": "VIOLATES"},'
                 + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h3 AS nvarchar(12)) + N', "expected_outcome": "PASSES"}]';
        SET @changes = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h1 AS nvarchar(12)) + N', "target_table": "' + @ttable + N'"'
                     + ISNULL(N', "column_name": "' + STRING_ESCAPE(@tcol, 'json') + N'"', N'') + ISNULL(N', "class_name": "' + STRING_ESCAPE(@tcls, 'json') + N'"', N'')
                     + ISNULL(N', "characteristic_name": "' + STRING_ESCAPE(@tchr, 'json') + N'"', N'') + N', "change_action": "SET", "new_value": "' + @val + N'"},'
                     + N' {"entity_type": "EQUIPMENT", "atlas_entity_id": ' + CAST(@h2 AS nvarchar(12)) + N', "target_table": "' + @ttable + N'"'
                     + ISNULL(N', "column_name": "' + STRING_ESCAPE(@tcol, 'json') + N'"', N'') + ISNULL(N', "class_name": "' + STRING_ESCAPE(@tcls, 'json') + N'"', N'')
                     + ISNULL(N', "characteristic_name": "' + STRING_ESCAPE(@tchr, 'json') + N'"', N'') + N', "change_action": "SET", "new_value": "SYN TRW OTHER"}]';
        IF @has_target = 1
            PRINT 'OK   W0 setup: RULES_SOURCE = DEV; 3 POV_HEATER equipment without requests share one text target of kind ' + CAST(@tkind AS varchar(1)) + ' that a rule result maps to';
        ELSE
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP W0 no text H / named C target is offered on 3 heaters without requests: the rule uses a header column; the request outcomes (W3, W5, W6) are skipped';
        END
    END

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000091a1', @u_admin,    N'TRW admin',     1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000091a2', @u_editor,   N'TRW editor',    1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000091a3', @u_outsider, N'TRW outsider',  1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000091a4', @u_viewer,   N'TRW viewer',    1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000091a5', @u_pub,      N'TRW publisher', 1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000091a6', @u_res,      N'TRW resolver',  1, N'test:t_rule_wrappers');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active) VALUES
        (N'USER', @u_admin,    N'TRW admin',     N'Admin',              N'ALL_ORCM', NULL, 1),
        (N'USER', @u_editor,   N'TRW editor',    N'DataQualityOwner',   N'ALL_ORCM', NULL, 1),
        (N'USER', @u_outsider, N'TRW outsider',  N'DataQualityOwner',   N'ALL_ORCM', NULL, 1),
        (N'USER', @u_pub,      N'TRW publisher', N'SAPBusinessSupport', N'ALL_ORCM', NULL, 1);
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@owner, @u_editor, 1, N'test:t_rule_wrappers'),
        (@resg,  @u_res,    1, N'test:t_rule_wrappers');

    IF @ready = 0
    BEGIN
        SET @checks += 8; SET @skips += 8;
        PRINT 'SKIP W1 to W8 no heaters found in W0';
    END
    ELSE
    BEGIN
    /* ---- W1 save ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_viewer, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50270 SET @txt += N' viewer got ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_outsider, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50271 SET @txt += N' outsider got ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_editor, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @badgroup, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50274 SET @txt += N' unknown owner group gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_editor, @is_new = @zero, @rule_id = @nope, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50273 SET @txt += N' an unknown rule gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_save_draft @actor_email = @u_editor, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero, @o_rule_version = @ver OUTPUT, @o_status = @st OUTPUT;
    IF ISNULL(@ver, 0) <> 1 OR ISNULL(@st, N'') <> N'DRAFT' SET @txt += N' the editor''s save did not give v1 DRAFT;';
    IF (SELECT COUNT(*) FROM app.vw_rules_rule_fixture WHERE rule_id = @rid AND rule_version = 1) <> 3 SET @txt += N' not 3 fixtures stored;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_editor, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50272 SET @txt += N' the same id as new gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_outsider, @is_new = @zero, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50271 SET @txt += N' outsider changing it got ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   W1 save: viewer 50270, outsider 50271, unknown group 50274, unknown rule 50273; editor saves v1 with 3 fixtures; same id as new 50272; outsider edit 50271';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W1' + @line; END

    /* ---- W2 test ----------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_test @actor_email = @u_viewer, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50270 SET @txt += N' viewer got ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_test @actor_email = @u_outsider, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50271 SET @txt += N' outsider got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_test @actor_email = @u_editor, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_status = @tst OUTPUT, @o_row_count = @trows OUTPUT, @o_error_message = @tmsg OUTPUT;
    IF ISNULL(@tst, N'') <> N'SUCCEEDED' OR ISNULL(@trows, -1) <> 2 OR @tmsg IS NOT NULL
        SET @txt += N' the editor''s test gave ' + ISNULL(@tst, N'NULL') + N', rows ' + ISNULL(CAST(@trows AS nvarchar(12)), N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND status = N'TESTED'
                     AND test_check_status = N'PASSED' AND fixture_status = N'PASSED')
        SET @txt += N' the version is not TESTED with both statuses PASSED;';
    INSERT INTO @fixset EXEC app.usp_rule_get @actor_email = @u_viewer, @rule_id = @rid, @rule_version = 1, @only_set = 6;
    IF (SELECT COUNT(*) FROM @fixset WHERE entity_type = N'EQUIPMENT' AND expected_outcome IN (N'VIOLATES', N'PASSES')) <> 3
       OR (SELECT COUNT(*) FROM @fixset WHERE expected_outcome = N'VIOLATES' AND atlas_entity_id IN (@h1, @h2)) <> 2
        SET @txt += N' usp_rule_get set 6 does not give the 3 fixtures in his shape;';
    IF @txt = N'' PRINT 'OK   W2 test: viewer 50270, outsider 50271; the editor''s test SUCCEEDED with 2 rows, checks and fixtures PASSED; set 6 gives the fixtures in his shape';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W2' + @line; END

    /* ---- W3 preview -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_preview @actor_email = @u_viewer, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50279 SET @txt += N' viewer got ' + CAST(@err AS nvarchar(12)) + N';';
    SELECT @before = COUNT(*) FROM app.change_request WHERE entity_type = N'EQUIPMENT' AND atlas_entity_id IN (@h1, @h2, @h3);
    EXEC app.usp_rule_preview @actor_email = @u_res, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_row_count = @rows OUTPUT,
         @o_would_create = @create OUTPUT, @o_outcomes_json = @outs OUTPUT;
    SELECT @after = COUNT(*) FROM app.change_request WHERE entity_type = N'EQUIPMENT' AND atlas_entity_id IN (@h1, @h2, @h3);
    IF ISNULL(@rows, -1) <> 2 SET @txt += N' the resolver''s preview found ' + ISNULL(CAST(@rows AS nvarchar(12)), N'NULL') + N' rows;';
    IF @has_target = 1
    BEGIN
        SELECT @n = COUNT(*) FROM OPENJSON(@outs) WITH (would_be nvarchar(24)) AS j WHERE j.would_be <> N'CREATED';
        IF ISNULL(@create, 0) <> 2 OR @n > 0 SET @txt += N' ' + ISNULL(CAST(@create AS nvarchar(12)), N'NULL') + N' would be created, ' + CAST(@n AS nvarchar(12)) + N' other outcome(s);';
    END
    IF @after <> @before SET @txt += N' the preview created requests;';
    IF @txt = N'' PRINT 'OK   W3 preview: viewer 50279; the resolution group may (AC-11): 2 rows' + CASE WHEN @has_target = 1 THEN ', both would be created' ELSE ' (outcomes SKIPPED: no shared target)' END + '; nothing created (AC-7)';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W3' + @line; END

    /* ---- W4 publish -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_publish @actor_email = @u_editor, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50275 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_publish @actor_email = @u_pub, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    IF ISNULL(@outcome, N'') <> N'PUBLISHED' SET @txt += N' the publisher got ' + ISNULL(@outcome, N'NULL') + N';';
    EXEC app.usp_rule_publish @actor_email = @u_pub, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    IF ISNULL(@outcome, N'') <> N'ALREADY_PUBLISHED' SET @txt += N' the second click got ' + ISNULL(@outcome, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   W4 publish: the editor without the publish flag -> 50275 (AC-9); the publisher publishes; a second click -> ALREADY_PUBLISHED';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W4' + @line; END

    /* ---- W5 run now -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rules_run_now @actor_email = @u_editor, @rule_id = @rid, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50276 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rules_run_now @actor_email = @u_admin, @rule_id = @rid, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    IF ISNULL(@run, 0) < 1 SET @txt += N' no run id (or not positive);';
    SELECT @n = COUNT(*) FROM app.rule_result_request AS p
    WHERE p.run_id = @run AND p.rule_id = @rid AND p.source_key = (SELECT g.result_source_key FROM app.fn_rules_source() AS g) AND p.source_key = N'DEV';
    IF @n <> 2 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' result link(s) labelled DEV, not 2;';
    IF @has_target = 1
    BEGIN
        SELECT @n = COUNT(*) FROM app.change_request WHERE source_run_id = @run AND source_rule_id = @rid AND source_type = N'BUSINESS_RULE';
        IF ISNULL(@made, 0) <> 2 OR @n <> 2 SET @txt += N' the run made ' + ISNULL(CAST(@made AS nvarchar(12)), N'NULL') + N' requests (' + CAST(@n AS nvarchar(12)) + N' found);';
    END
    IF @txt = N'' PRINT 'OK   W5 run now: editor 50276; the admin''s run (positive id) gave 2 results linked as DEV' + CASE WHEN @has_target = 1 THEN ', 2 requests made' ELSE ' (requests SKIPPED: no shared target)' END;
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W5' + @line; END

    /* ---- W6 preview again: duplicates ------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @has_target = 0
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP W6 no shared target: the run made no requests to duplicate';
    END
    ELSE
    BEGIN
        EXEC app.usp_rule_preview @actor_email = @u_editor, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_row_count = @rows OUTPUT,
             @o_would_create = @create OUTPUT, @o_outcomes_json = @outs OUTPUT;
        SELECT @n = COUNT(*) FROM OPENJSON(@outs) WITH (would_be nvarchar(24)) AS j WHERE j.would_be <> N'DUPLICATE_SUPPRESSED';
        IF ISNULL(@create, -1) <> 0 OR @n > 0 SET @txt += N' ' + ISNULL(CAST(@create AS nvarchar(12)), N'NULL') + N' would be created, ' + CAST(@n AS nvarchar(12)) + N' not duplicates;';
        IF @txt = N'' PRINT 'OK   W6 preview after the run: both rows duplicate an open request; none would be created';
        ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W6' + @line; END
    END

    /* ---- W7 validate ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_validate @actor_email = @u_ghost, @changes_json = @changes, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50278 SET @txt += N' ghost got ' + CAST(@err AS nvarchar(12)) + N';';
    -- not INSERT ... EXEC: the stand-in rolls back inside (error 3915); read the JSON OUTPUT instead (DA-01)
    EXEC app.usp_request_validate @actor_email = @u_viewer, @changes_json = @changes, @emit_result = @zero, @o_finding_count = @vcount OUTPUT, @o_results_json = @vjson OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM OPENJSON(ISNULL(@vjson, N'[]')) WITH (rule_id nvarchar(64), atlas_entity_id int, rule_name nvarchar(200), severity nvarchar(5)) AS j
                   WHERE j.rule_id = @rid AND j.atlas_entity_id = @h2 AND j.rule_name = @name AND j.severity = @sev)
        SET @txt += N' no finding on h2;';
    IF EXISTS (SELECT 1 FROM OPENJSON(ISNULL(@vjson, N'[]')) WITH (rule_id nvarchar(64), atlas_entity_id int) AS j WHERE j.rule_id = @rid AND j.atlas_entity_id = @h1)
        SET @txt += N' a finding on h1 (set to the rule''s value);';
    IF ISNULL(@vcount, -1) < 1 SET @txt += N' @o_finding_count is not set;';
    IF @txt = N'' PRINT 'OK   W7 validate: ghost 50278; the viewer sees the finding on h2 and none on h1 (advisory); ' + CAST(@vcount AS varchar(12)) + ' finding(s) of all rules in force';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W7' + @line; END

    /* ---- W8 retire --------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_retire @actor_email = @u_editor, @rule_id = @rid, @change_reason = @why, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50275 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_retire @actor_email = @u_pub, @rule_id = @rid, @change_reason = @why, @emit_result = @zero, @o_rule_version = @ver OUTPUT;
    IF ISNULL(@ver, 0) <> 1 OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND status = N'RETIRED')
        SET @txt += N' the publisher did not retire v1;';
    IF @txt = N'' PRINT 'OK   W8 retire: the editor 50275; the publisher retires v1, the version that was in force';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W8' + @line; END
    END

    /* ---- W9 rights ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @ready = 0
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP W9 no rule was saved (W0)';
    END
    ELSE
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_editor, @rid) WHERE rule_exists = 1 AND may_edit = 1 AND may_preview = 1 AND may_publish = 0 AND in_owner_group = 1)
            SET @txt += N' editor;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_outsider, @rid) WHERE may_edit = 0 AND may_preview = 0 AND may_publish = 0)
            SET @txt += N' outsider;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_res, @rid) WHERE may_edit = 0 AND may_preview = 1 AND in_resolution_group = 1)
            SET @txt += N' resolver;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_pub, @rid) WHERE may_edit = 0 AND may_preview = 1 AND may_publish = 1)
            SET @txt += N' publisher;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_admin, @rid) WHERE is_admin = 1 AND may_edit = 1 AND may_preview = 1)
            SET @txt += N' admin;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_viewer, @rid) WHERE is_registered = 1 AND may_edit = 0 AND may_preview = 0 AND may_publish = 0)
            SET @txt += N' viewer;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_rule_rights(@u_ghost, @rid) WHERE is_registered = 0 AND may_edit = 0)
            SET @txt += N' ghost;';
        INSERT INTO @rights EXEC app.usp_rule_get @actor_email = @u_editor, @rule_id = @rid, @only_set = 5;
        INSERT INTO @rights EXEC app.usp_rule_get @actor_email = @u_viewer, @rule_id = @rid, @only_set = 5;
        IF (SELECT COUNT(*) FROM @rights WHERE may_edit = 1) <> 1 OR (SELECT COUNT(*) FROM @rights WHERE may_edit = 0 AND may_publish = 0) <> 1
            SET @txt += N' set 5 does not tell the editor from the viewer;';
        IF @txt = N'' PRINT 'OK   W9 fn_rule_rights: editor, outsider, resolver, publisher, admin, viewer and ghost get their rights; set 5 tells the editor from the viewer';
        ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W9 rights of:' + @line; END
    END

    /* ---- W10 the switch (inside the transaction) ----------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE')
        UPDATE app.app_setting SET setting_value = N'RULES' WHERE setting_key = N'RULES_SOURCE';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULES_SOURCE', N'RULES', N't_rule_wrappers', 0, NULL, N'test:t_rule_wrappers', SYSUTCDATETIME());
    IF NOT EXISTS (SELECT 1 FROM app.fn_rules_source() AS s WHERE s.rules_source = N'RULES' AND s.result_source_key = N'GOLD'
                     AND s.test_procedure = N'rules.usp_test_rule' AND s.validate_procedure = N'rules.usp_validate_change')
        SET @txt += N' fn_rules_source does not name his procedures and the GOLD label;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_test @actor_email = @u_admin, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @ready = 1 AND @err <> 50277 SET @txt += N' the test wrapper inside a transaction gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_validate @actor_email = @u_viewer, @changes_json = @changes, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @ready = 1 AND @err <> 50277 SET @txt += N' the validate wrapper inside a transaction gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   W10 with RULES_SOURCE = RULES the source names his procedures, results are labelled GOLD, and the wrappers refuse inside an open transaction (50277)';
    ELSE BEGIN SET @fails += 1; SET @line = CAST(@txt AS varchar(4000)); PRINT 'FAIL W10' + @line; END

    ROLLBACK TRANSACTION;

    /* ---- W11 nothing left -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'SYN[_]TRW[_]%')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_rule_run WHERE rule_id LIKE N'SYN[_]TRW[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE source_rule_id LIKE N'SYN[_]TRW[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.rule_result_request WHERE rule_id LIKE N'SYN[_]TRW[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'trw.%@example.test')
       AND EXISTS (SELECT 1 FROM app.fn_rules_source() AS s WHERE s.rules_source = N'DEV')
        PRINT 'OK   W11 the rollback left nothing behind; RULES_SOURCE is DEV again';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W11 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    SET @line = 'FAIL t_rule_wrappers stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12))
              + CASE WHEN ERROR_NUMBER() >= 50000 THEN ': ' + CAST(ERROR_MESSAGE() AS varchar(2000)) ELSE ' (everything was rolled back)' END;
    PRINT @line;
END CATCH;

IF @fails = 0
    PRINT 't_rule_wrappers RESULT: PASS (' + CAST(@checks - @skips AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks passed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
ELSE
    PRINT 't_rule_wrappers RESULT: FAIL (' + CAST(@fails AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks failed, ' + CAST(@skips AS varchar(12)) + ' skipped)';
