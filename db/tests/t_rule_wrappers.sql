/* =====================================================================
   t_rule_wrappers.sql       MIG-7 test: the app's rule wrappers on the rules stand-in (FINAL_PLAN_2.0/04 MIG-7 items 2,
                             3 and 5; 03 section 4.5; AC-1, AC-4, AC-7, AC-9, AC-11)
   Objects: app.fn_rules_source, app.fn_rule_rights, app.usp_rule_save_draft, _test, _preview, _publish, _retire,
   app.usp_rules_run_now, app.usp_request_validate, app.usp_rule_get set 5.
   Fixture mode: session flag, fixture REQUESTS, test people *@example.test, ONE TRANSACTION ROLLED BACK; flag reset at
   the end and on error. Rule ids of this test start with FXT_RW_. Final line: `t_rule_wrappers RESULT: ...`

   People: admin (Admin role); editor (DataQualityOwner role, member of group DataQualityOwner = the rule's owner group);
   outsider (DataQualityOwner role, not in the group); viewer (registered, no role: GeneralViewer); publisher
   (SAPBusinessSupport role); resolver (registered, member of ReliabilityandMaintenance = the rule's resolution group);
   ghost (not registered).

   W1  save: viewer -> 50270; outsider -> 50271; unknown owner group -> 50274; not new and unknown -> 50273; editor saves
       version 1; the same id as new again -> 50272 (AC-1); outsider changing it -> 50271
   W2  test: viewer -> 50270; outsider -> 50271; editor -> SUCCEEDED
   W3  preview: viewer -> 50279; the resolver may (AC-11); every row would be CREATED; nothing is created (AC-7)
   W4  publish: editor (no publish flag) -> 50275 (AC-9); publisher -> PUBLISHED
   W5  run now: editor -> 50276; admin -> one run, its CREATE_REQUEST results become requests
   W6  preview again: every row is now DUPLICATE_SUPPRESSED (the open requests of W5); none would be created
   W7  validate: ghost -> 50278; viewer gets the finding on the heater still UNFIRED, none on the one set to FIRED
   W8  retire: editor -> 50275; publisher retires it
   W9  rights and source: usp_rule_get set 5 (editor may edit, viewer may not); a test session gets the stand-in even with
       RULES_SOURCE = RULES
   W10 the rollback left nothing behind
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
   OR OBJECT_ID(N'dev.usp_rules_test', N'P') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_rule_wrappers run mig7_1_standin and mig7_2_wrappers first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @before int, @after int;
DECLARE @u_admin nvarchar(256) = N'trw.admin@example.test', @u_editor nvarchar(256) = N'trw.editor@example.test',
        @u_outsider nvarchar(256) = N'trw.outsider@example.test', @u_viewer nvarchar(256) = N'trw.viewer@example.test',
        @u_pub nvarchar(256) = N'trw.publisher@example.test', @u_res nvarchar(256) = N'trw.resolver@example.test',
        @u_ghost nvarchar(256) = N'trw.ghost@example.test';
DECLARE @rid nvarchar(64) = N'FXT_RW_FIRED', @nope nvarchar(64) = N'FXT_RW_NO_SUCH', @none nvarchar(64) = NULL;
DECLARE @name nvarchar(200) = N'FXT wrapper rule', @descr nvarchar(2000) = N'FXT rule of t_rule_wrappers', @eq nvarchar(10) = N'EQUIPMENT',
        @sev nvarchar(5) = N'ERROR', @mode nvarchar(14) = N'CREATE_REQUEST', @owner nvarchar(64) = N'DataQualityOwner',
        @resg nvarchar(64) = N'ReliabilityandMaintenance', @badgroup nvarchar(64) = N'FXT_NO_SUCH_GROUP', @why nvarchar(400) = N't_rule_wrappers';
DECLARE @cls nvarchar(4000) = N'["FXT_HEATER"]';
DECLARE @fix nvarchar(4000) = N'[{"atlas_entity_id": -900011, "expect": "BAD"}, {"atlas_entity_id": -900002, "expect": "GOOD"}]';
DECLARE @q nvarchar(max) = N'SELECT N''EQUIPMENT'' AS entity_type, c.atlas_equipment_id AS atlas_entity_id, N''equipment_characteristic'' AS target_table,
       NULL AS column_name, c.characteristic AS characteristic_name, c.characteristic_value AS current_value, N''FIRED'' AS proposed_value,
       N''FXT heater marked UNFIRED'' AS violation_description, c.equip_class AS class_name
FROM {EQUIPMENT_CHAR} AS c
WHERE c.characteristic = N''VE_FIRED_OR_UNFIRED'' AND c.value_normalized = N''UNFIRED'' AND c.atlas_equipment_id BETWEEN -900099 AND -900001';
DECLARE @changes nvarchar(max) = N'[{"entity_type": "EQUIPMENT", "atlas_entity_id": -900011, "target_table": "equipment_characteristic", "class_name": "FXT_HEATER",
  "characteristic_name": "VE_FIRED_OR_UNFIRED", "change_action": "SET", "new_value": "FIRED"},
 {"entity_type": "EQUIPMENT", "atlas_entity_id": -900012, "target_table": "equipment", "column_name": "manufacturer", "change_action": "SET",
  "new_value": "SYN FXT MFR NEW"}]';
DECLARE @zero bit = 0, @one bit = 1, @ver int, @st nvarchar(10), @run bigint, @tst nvarchar(10), @trows int, @tmsg nvarchar(2000);
DECLARE @rows int, @create int, @outs nvarchar(max), @outcome nvarchar(20), @made int, @supp int, @found int, @rules int;
DECLARE @rights TABLE (may_edit bit NULL, may_preview bit NULL, may_publish bit NULL, is_admin bit NULL, open_draft_version int NULL);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000071a1', @u_admin,    N'TRW admin',     1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000071a2', @u_editor,   N'TRW editor',    1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000071a3', @u_outsider, N'TRW outsider',  1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000071a4', @u_viewer,   N'TRW viewer',    1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000071a5', @u_pub,      N'TRW publisher', 1, N'test:t_rule_wrappers'),
        (N'00000000-0000-4000-8000-0000000071a6', @u_res,      N'TRW resolver',  1, N'test:t_rule_wrappers');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active) VALUES
        (N'USER', @u_admin,    N'TRW admin',     N'Admin',              N'ALL_ORCM', NULL, 1),
        (N'USER', @u_editor,   N'TRW editor',    N'DataQualityOwner',   N'ALL_ORCM', NULL, 1),
        (N'USER', @u_outsider, N'TRW outsider',  N'DataQualityOwner',   N'ALL_ORCM', NULL, 1),
        (N'USER', @u_pub,      N'TRW publisher', N'SAPBusinessSupport', N'ALL_ORCM', NULL, 1);
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@owner, @u_editor, 1, N'test:t_rule_wrappers'),
        (@resg,  @u_res,    1, N'test:t_rule_wrappers');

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
    IF @ver <> 1 OR @st <> N'DRAFT' SET @txt += N' the editor''s save gave ' + ISNULL(CAST(@ver AS nvarchar(12)), N'NULL') + N' ' + ISNULL(@st, N'NULL') + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_editor, @is_new = @one, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50272 SET @txt += N' the same id as new gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_save_draft @actor_email = @u_outsider, @is_new = @zero, @rule_id = @rid, @rule_name = @name, @description = @descr, @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @q, @owner_group = @owner, @resolution_group = @resg, @classes_json = @cls, @change_reason = @why, @fixtures_json = @fix, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50271 SET @txt += N' outsider changing it got ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   W1 save: viewer 50270, outsider 50271, unknown group 50274, unknown rule 50273; editor saves v1; same id as new 50272; outsider edit 50271';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W1' + @txt; END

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
    IF @tst <> N'SUCCEEDED' OR ISNULL(@trows, 0) < 15 SET @txt += N' the editor''s test gave ' + ISNULL(@tst, N'NULL') + N': ' + ISNULL(LEFT(@tmsg, 200), N'') + N';';
    IF @txt = N'' PRINT 'OK   W2 test: viewer 50270, outsider 50271; the editor''s test SUCCEEDED with ' + CAST(@trows AS varchar(12)) + ' rows';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W2' + @txt; END

    /* ---- W3 preview -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_preview @actor_email = @u_viewer, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50279 SET @txt += N' viewer got ' + CAST(@err AS nvarchar(12)) + N';';
    SELECT @before = COUNT(*) FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001;
    EXEC app.usp_rule_preview @actor_email = @u_res, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_row_count = @rows OUTPUT,
         @o_would_create = @create OUTPUT, @o_outcomes_json = @outs OUTPUT;
    SELECT @after = COUNT(*) FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001;
    SELECT @n = COUNT(*) FROM OPENJSON(@outs) WITH (would_be nvarchar(24)) AS j WHERE j.would_be <> N'CREATED';
    IF ISNULL(@rows, 0) < 15 OR @create <> @rows OR @n > 0
        SET @txt += N' the resolver''s preview: ' + ISNULL(CAST(@rows AS nvarchar(12)), N'NULL') + N' rows, ' + ISNULL(CAST(@create AS nvarchar(12)), N'NULL') + N' would be created, ' + CAST(@n AS nvarchar(12)) + N' other: ' + LEFT(ISNULL(@outs, N''), 300) + N';';
    IF @after <> @before SET @txt += N' the preview created requests;';
    IF @txt = N'' PRINT 'OK   W3 preview: viewer 50279; the resolution group may (AC-11): ' + CAST(@rows AS varchar(12)) + ' rows, all would be created; nothing created (AC-7)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W3' + @txt; END

    /* ---- W4 publish -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_publish @actor_email = @u_editor, @rule_id = @rid, @rule_version = 1, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50275 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_publish @actor_email = @u_pub, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_outcome = @outcome OUTPUT;
    IF @outcome <> N'PUBLISHED' SET @txt += N' the publisher got ' + ISNULL(@outcome, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   W4 publish: the editor without the publish flag -> 50275 (AC-9); the publisher publishes';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W4' + @txt; END

    /* ---- W5 run now -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rules_run_now @actor_email = @u_editor, @rule_id = @rid, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50276 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rules_run_now @actor_email = @u_admin, @rule_id = @rid, @emit_result = @zero, @o_run_id = @run OUTPUT,
         @o_requests_created = @made OUTPUT, @o_requests_suppressed = @supp OUTPUT;
    SELECT @n = COUNT(*) FROM app.change_request WHERE source_run_id = @run AND source_rule_id = @rid AND request_status = N'PENDING_RESPONSIBLE';
    IF @run IS NULL OR ISNULL(@made, 0) < 15 OR @n <> @made
        SET @txt += N' run ' + ISNULL(CAST(@run AS nvarchar(20)), N'NULL') + N' made ' + ISNULL(CAST(@made AS nvarchar(12)), N'NULL') + N' requests (' + CAST(@n AS nvarchar(12)) + N' found);';
    IF @txt = N'' PRINT 'OK   W5 run now: editor 50276; the admin''s run made ' + CAST(@made AS varchar(12)) + ' requests from the findings';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W5' + @txt; END

    /* ---- W6 preview again: duplicates ------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    EXEC app.usp_rule_preview @actor_email = @u_editor, @rule_id = @rid, @rule_version = 1, @emit_result = @zero, @o_row_count = @rows OUTPUT,
         @o_would_create = @create OUTPUT, @o_outcomes_json = @outs OUTPUT;
    SELECT @n = COUNT(*) FROM OPENJSON(@outs) WITH (would_be nvarchar(24)) AS j WHERE j.would_be <> N'DUPLICATE_SUPPRESSED';
    IF @create <> 0 OR @n > 0 SET @txt += N' ' + ISNULL(CAST(@create AS nvarchar(12)), N'NULL') + N' would be created, ' + CAST(@n AS nvarchar(12)) + N' not duplicates: ' + LEFT(ISNULL(@outs, N''), 300) + N';';
    IF @txt = N'' PRINT 'OK   W6 preview after the run: every row is a duplicate of an open request; none would be created';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W6' + @txt; END

    /* ---- W7 validate ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_validate @actor_email = @u_ghost, @changes_json = @changes, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50278 SET @txt += N' ghost got ' + CAST(@err AS nvarchar(12)) + N';';
    DECLARE @vf TABLE (rule_id nvarchar(64) NULL, rule_version int NULL, rule_name nvarchar(200) NULL, severity nvarchar(5) NULL, entity_type nvarchar(10) NULL,
                       atlas_entity_id int NULL, target_table nvarchar(64) NULL, column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL,
                       current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, violation_description nvarchar(400) NULL);
    -- not INSERT ... EXEC: the stand-in rolls back inside (error 3915); read the JSON OUTPUT instead (DA-01)
    DECLARE @vjson nvarchar(max);
    EXEC app.usp_request_validate @actor_email = @u_viewer, @changes_json = @changes, @emit_result = @zero, @o_results_json = @vjson OUTPUT;
    INSERT INTO @vf
    SELECT j.rule_id, j.rule_version, j.rule_name, j.severity, j.entity_type, j.atlas_entity_id, j.target_table, j.column_name,
           j.characteristic_name, j.current_value, j.proposed_value, j.violation_description
    FROM OPENJSON(ISNULL(@vjson, N'[]'))
         WITH (rule_id nvarchar(64), rule_version int, rule_name nvarchar(200), severity nvarchar(5), entity_type nvarchar(10),
               atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128), characteristic_name nvarchar(30),
               current_value nvarchar(400), proposed_value nvarchar(400), violation_description nvarchar(400)) AS j;
    IF NOT EXISTS (SELECT 1 FROM @vf WHERE rule_id = @rid AND atlas_entity_id = -900012 AND rule_name = @name)
        SET @txt += N' no finding on -900012;';
    IF EXISTS (SELECT 1 FROM @vf WHERE rule_id = @rid AND atlas_entity_id = -900011)
        SET @txt += N' a finding on -900011 (set to FIRED);';
    IF @txt = N'' PRINT 'OK   W7 validate: ghost 50278; the viewer sees the finding on -900012 and none on -900011 (advisory)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W7' + @txt; END

    /* ---- W8 retire --------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_rule_retire @actor_email = @u_editor, @rule_id = @rid, @change_reason = @why, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50275 SET @txt += N' the editor got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_rule_retire @actor_email = @u_pub, @rule_id = @rid, @change_reason = @why, @emit_result = @zero, @o_rule_version = @ver OUTPUT;
    IF @ver <> 1 OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rid AND rule_version = 1 AND status = N'RETIRED')
        SET @txt += N' the publisher did not retire v1;';
    IF @txt = N'' PRINT 'OK   W8 retire: the editor 50275; the publisher retires v1';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W8' + @txt; END

    /* ---- W9 rights and source ---------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @rights EXEC app.usp_rule_get @actor_email = @u_editor, @rule_id = @rid, @only_set = 5;
    INSERT INTO @rights EXEC app.usp_rule_get @actor_email = @u_viewer, @rule_id = @rid, @only_set = 5;
    IF (SELECT COUNT(*) FROM @rights WHERE may_edit = 1) <> 1 OR (SELECT COUNT(*) FROM @rights WHERE may_edit = 0 AND may_publish = 0) <> 1
        SET @txt += N' set 5 does not tell the editor from the viewer;';
    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE')
        UPDATE app.app_setting SET setting_value = N'RULES' WHERE setting_key = N'RULES_SOURCE';
    ELSE
        INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
        VALUES (N'RULES_SOURCE', N'RULES', N't_rule_wrappers', 0, NULL, N'test:t_rule_wrappers', SYSUTCDATETIME());
    IF NOT EXISTS (SELECT 1 FROM app.fn_rules_source() AS s WHERE s.rules_source = N'DEV' AND s.test_procedure = N'dev.usp_rules_test' AND s.is_fixture_session = 1)
        SET @txt += N' a test session did not get the stand-in with RULES_SOURCE = RULES;';
    IF @txt = N'' PRINT 'OK   W9 set 5 tells the editor from the viewer; a test session gets the stand-in even with RULES_SOURCE = RULES';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W9' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- W10 nothing left -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id LIKE N'FXT[_]RW[_]%')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'trw.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'RULES_SOURCE' AND setting_value = N'RULES')
        PRINT 'OK   W10 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL W10 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_rule_wrappers stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_rule_wrappers RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_rule_wrappers RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
