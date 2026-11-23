/* =====================================================================
   t_request_approval_rules.sql   APP-4 change test (client, 18 Nov 2026; Q-479, Q-465), MIG-2 rewrite on targets and the
                                  version-2 statuses
   Objects: app.fn_stage_eligibility, app.fn_return_candidates, app.fn_return_rights, app.fn_request_actions,
            app.usp_request_decide, _resubmit, _cancel. (The screen reads, usp_request_queue and usp_request_detail, are
            rewritten in MIG-3 and tested there by t_request_reads.)
   Fixture mode: session flag, fixture REQUESTS, own people and requests, ONE TRANSACTION ROLLED BACK; flag reset at the end
   and on error.
   Final line: `t_request_approval_rules RESULT: ...`

   R1  an admin in neither group: fn_request_actions says "may decide, as ADMIN"; the admin approves both stages; the events
       record ADMIN and the same person
   R2  return candidates: the submitter, members of both groups, yourself; not an outsider, not an unregistered person
   R3  returned to a member of the accountable group: that person may resubmit but not withdraw; the submitter may withdraw
       but not resubmit (50163); "raised by" never changes
   R4  a refused recipient (outsider) writes nothing (50137); returning it to yourself works
   R5  an orphaned return (the recipient left the group): the submitter may pick it up; an outsider may not
   R6  withdraw: an admin may withdraw anybody's decision-open request; an outsider may not (50173)
   R7  version 2: can_cancel is 0 once approved; can_retry_apply is 1 for an admin on an APPROVED request whose apply failed,
       0 for others and 0 once APPLIED
   R8  version 2: a NEEDS_VALUE request: a member of the holding group may provide the value (can_provide_value) and withdraw it
   R9  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_approval_rules wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.fn_return_candidates', N'IF') IS NULL OR OBJECT_ID(N'app.fn_return_rights', N'IF') IS NULL
   OR OBJECT_ID(N'app.fn_request_actions', N'IF') IS NULL OR OBJECT_ID(N'app.usp_request_apply_approved', N'P') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_request_approval_rules run mig2_2_objects first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int;
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_approval_rules';
DECLARE @approve nvarchar(10) = N'APPROVE', @return nvarchar(10) = N'RETURN', @cmt nvarchar(1000) = N'please fix', @user nvarchar(10) = N'USER';
DECLARE @code nvarchar(200), @nv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run', @rulesrc nvarchar(20) = N'BUSINESS_RULE';
DECLARE @u_req nvarchar(256) = N'tr.requester@example.test', @u_resp nvarchar(256) = N'tr.responsible@example.test',
        @u_acc nvarchar(256) = N'tr.accountable@example.test', @u_admin nvarchar(256) = N'tr.admin@example.test',
        @u_out nvarchar(256) = N'tr.outsider@example.test', @u_unreg nvarchar(256) = N'tr.unregistered@example.test',
        @u_hold nvarchar(256) = N'tr.holder@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group, @ag = accountable_group FROM @route;
    DELETE FROM @route;
    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP EOR', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg2 = responsible_group FROM @route;
    IF @rg IS NULL OR @ag IS NULL OR @rg2 IS NULL OR N'UNROUTED' IN (@rg, @ag, @rg2) OR @rg2 = @rg
        THROW 50999, N'setup: the routes do not give two different responsible groups (run seeds 0103 to 0105).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000024a1', @u_req,   N'TR requester',   1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a2', @u_resp,  N'TR responsible', 1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a3', @u_acc,   N'TR accountable', 1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a4', @u_admin, N'TR admin',       1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a5', @u_out,   N'TR outsider',    1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a6', @u_hold,  N'TR holder',      1, N'test:t_request_approval_rules');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@rg,  @u_resp, 1, N'test:t_request_approval_rules'),
        (@ag,  @u_acc,  1, N'test:t_request_approval_rules'),
        (@rg2, @u_hold, 1, N'test:t_request_approval_rules');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TR admin', N'Admin', N'ALL_ORCM', NULL, 1);
    INSERT INTO dev.rules_business_rule (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
                                         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc)
    VALUES (N'FXT_RULE_R', 1, N'SYN FXT rule R', N'Synthetic rule for t_request_approval_rules', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1',
            REPLICATE('0', 64), N'PUBLISHED', @rg2, @rg2, N'test', N'test:t_request_approval_rules', SYSUTCDATETIME(), N'test:t_request_approval_rules', SYSUTCDATETIME());

    /* ---- R1 an admin decides both stages ----------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TR MFR 1';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_decide = 1 AND decided_as = N'ADMIN')
        SET @txt += N' the admin is not offered the decision as ADMIN;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_out) WHERE can_decide = 0 AND decide_blocked_reason IS NOT NULL)
        SET @txt += N' an outsider is offered the decision;';
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'APPROVED' OR @na <> 1
       OR (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @id AND JSON_VALUE(event_details_json, '$.decided_as') = N'ADMIN') <> 2
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @id AND event_type = N'ACCOUNTABLE_APPROVED' AND JSON_VALUE(event_details_json, '$.same_person_both_stages') = N'true')
        SET @txt += N' the admin''s two approvals gave ' + ISNULL(@ns, N'NULL') + N' or the events do not say ADMIN / same person;';
    /* R7 part 1: approved, not yet applied */
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_cancel = 0 AND can_retry_apply = 1)
       OR NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_req) WHERE can_cancel = 0 AND can_retry_apply = 0)
        SET @txt += N' (R7) on an APPROVED request: cancel must be 0 for everyone, retry only for the admin;';
    EXEC app.usp_request_apply_approved @request_id = @id, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_cancel = 0 AND can_retry_apply = 0)
        SET @txt += N' (R7) once APPLIED, retry and cancel must be 0;';
    IF @txt = N'' PRINT 'OK   R1 an admin in neither group decides both stages (events: ADMIN, same person); R7 cancel 0 once approved, retry only for the admin until applied';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R1/R7' + @txt; END

    /* ---- R2 return candidates ----------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'TR MODEL 2';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_req AND relation = N'SUBMITTER')
       OR NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_acc AND relation = N'ACCOUNTABLE_GROUP')
       OR NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_resp AND is_you = 1)
       OR EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email IN (@u_out, @u_unreg))
        SET @txt += N' the candidates are not submitter + both groups + you, without outsiders;';
    IF @txt = N'' PRINT 'OK   R2 return candidates: the submitter, members of both groups, yourself; no outsider, no unregistered person';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2' + @txt; END

    /* ---- R3 returned to an accountable-group member ------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @return_recipient_type = @user,
         @return_recipient = @u_acc, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'RETURNED' OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @id AND topic = N'REQUEST_RETURNED' AND recipient_email = @u_acc)
        SET @txt += N' the return to the accountable member gave ' + ISNULL(@ns, N'NULL') + N' or did not tell them;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_acc) WHERE can_resubmit = 1 AND can_cancel = 0)
       OR NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_req) WHERE can_resubmit = 0 AND can_cancel = 1)
        SET @txt += N' the flags: the holder may resubmit not withdraw, the submitter withdraw not resubmit;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50163 SET @txt += N' the submitter resubmitting gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_acc, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'PENDING_RESPONSIBLE' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND requested_by = @u_req)
        SET @txt += N' the holder''s resubmit gave ' + ISNULL(@ns, N'NULL') + N' or "raised by" changed;';
    IF @txt = N'' PRINT 'OK   R3 returned to an accountable member: they resubmit (not withdraw); the submitter withdraws (not resubmit, 50163); raised by unchanged';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3' + @txt; END

    /* ---- R4 refused recipient; return to yourself ----------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @id;
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @return_recipient_type = @user,
             @return_recipient = @u_out, @emit_result = @zero;
    END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50137 OR @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @id)
        SET @txt += N' an outsider as recipient gave ' + CAST(@err AS nvarchar(12)) + N' or wrote something;';
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @return_recipient_type = @user,
         @return_recipient = @u_resp, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'RETURNED' OR EXISTS (SELECT 1 FROM app.notification WHERE request_id = @id AND topic = N'REQUEST_RETURNED' AND recipient_email = @u_resp)
        SET @txt += N' returning it to yourself gave ' + ISNULL(@ns, N'NULL') + N' or notified you;';
    IF @txt = N'' PRINT 'OK   R4 an outsider as recipient is refused (50137, nothing written); returning it to yourself works without a notification';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4' + @txt; END

    /* ---- R5 orphaned return ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    UPDATE app.group_membership SET is_active = 0 WHERE group_key = @rg AND user_email = @u_resp;   -- the holder left the group
    IF NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@id, @u_req) WHERE is_orphaned = 1 AND can_resubmit = 1)
       OR NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@id, @u_out) WHERE can_resubmit = 0)
        SET @txt += N' orphaned: the submitter should be able to pick it up, an outsider not;';
    EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_req, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'PENDING_RESPONSIBLE' SET @txt += N' the submitter''s pick-up gave ' + ISNULL(@ns, N'NULL') + N';';
    UPDATE app.group_membership SET is_active = 1 WHERE group_key = @rg AND user_email = @u_resp;
    IF @txt = N'' PRINT 'OK   R5 an orphaned return: the submitter picks it up; an outsider may not';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R5' + @txt; END

    /* ---- R6 withdraw ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_out, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50173 SET @txt += N' an outsider withdrawing gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_admin, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'CANCELLED' SET @txt += N' the admin withdrawing gave ' + ISNULL(@ns, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   R6 an admin may withdraw anybody''s open request; an outsider may not (50173)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6' + @txt; END

    /* ---- R8 NEEDS_VALUE held by a group ---------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:SERIAL_NUMBER';
    DECLARE @rid_rule nvarchar(64) = N'FXT_RULE_R', @rver int = 1;
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900013, @target_code = @code, @new_value = @null_v,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @emit_result = @zero,
         @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'NEEDS_VALUE_CREATED' SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_hold) WHERE can_provide_value = 1 AND can_resubmit = 1 AND can_cancel = 1 AND can_decide = 0)
        SET @txt += N' a holding-group member: provide value and withdraw should be 1, decide 0;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_resp) WHERE can_provide_value = 0 AND can_cancel = 0)
        SET @txt += N' a responsible member may not provide the value or withdraw it;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_hold, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50166 SET @txt += N' providing no value gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_hold, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'CANCELLED' SET @txt += N' the holding member withdrawing gave ' + ISNULL(@ns, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   R8 NEEDS_VALUE: a holding-group member may provide the value (not empty, 50166) or withdraw it; others may not';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tr.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = N'FXT_RULE_R')
        PRINT 'OK   R9 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R9 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_request_approval_rules stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_request_approval_rules RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_request_approval_rules RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
