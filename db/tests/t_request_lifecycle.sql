/* =====================================================================
   t_request_lifecycle.sql   APP-3 test, MIG-2 rewrite on targets and the version-2 statuses (FINAL_PLAN_2.0/03 section 5)
   Objects: app.usp_request_create, _checks, _decide, _bulk_decide, _resubmit, _cancel, _apply_approved,
            app.usp_notification_enqueue and the helper functions.
   Fixture mode: session flag, fixture REQUESTS (negative ids), own people (@example.test), a fixture rule in the dev mirror,
   ONE TRANSACTION ROLLED BACK at the end; the flag is reset at the end and on error. Never touches a data-engineer schema.
   Final line: `t_request_lifecycle RESULT: ...`

   Scenarios (the plan's 16, FINAL PLAN/03 APP-3 step 8, as changed by FINAL_PLAN_2.0/04 MIG-2 item 7)
     S1  create -> responsible approve -> accountable approve (approved_change) -> apply -> APPLIED; notifications to the
         right people. (The SAP part, SUBMITTED -> SAP_VERIFIED, comes from ingested gold events: t_ingest_gold_events, MIG-4)
     S2  reject and return need a comment; reject works and closes; a closed request cannot be decided
     S3  return -> resubmit with a corrected value (the de-duplication key moves with it)
     S4  return -> withdraw; the same change can be raised again afterwards
     S5  a person not in the routed group is refused; the checks say so
     S6  a member of another region's group is refused
     S7  one member of both groups approves both stages; the event records it
     S8  a failing approval check (gold changed: check 2 predicts STALE) blocks approval; the request can still be rejected
     S9  a duplicate is suppressed; after a rejection a person can raise it again
     S10 an incompatible open request on the same target is blocked; another target of the same object is not
     S11 bulk of 10 with 1 failing check: 9 decided, 1 skipped with the reason; bad lists refused
     S12 one event per status change, in an unbroken chain, ending at the request's status
     S13 nothing is deleted or rewritten: no app procedure deletes requests or events, or updates events
     S14 refused inputs: unregistered person, unknown target, unknown object, source and requester that disagree
     S15 an equipment user status outside AVFS / NOPE / OPER / DECM is refused, one inside it is accepted (domain, D-39)
     S16 a FUNCTIONAL_LOCATION change cannot be requested (F-03, D-28; was "a move to an existing FLOC", D-18 superseded)
     E1  a rule request without a value -> NEEDS_VALUE held by the rule's resolution group; a member provides it
         (VALUE_PROVIDED); the same rule result again is suppressed; after a rejection the rule's result is remembered
     E2  withdraw is refused once approved (the version-1 bug: an APPLIED request could be withdrawn)
     E3  the rollback left no test people, requests, notifications or fixture rows behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_lifecycle wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_create', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_apply_approved', N'P') IS NULL
   OR OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
   OR COL_LENGTH(N'app.change_request', N'atlas_entity_id') IS NULL
BEGIN
    PRINT 'FAIL t_request_lifecycle run mig2_1 and mig2_2 first (0008, the version-2 request objects) and mig1_1 (the mirror). Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @emsg nvarchar(2048), @n int, @n2 int, @s nvarchar(400);
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @rulesrc nvarchar(20) = N'BUSINESS_RULE', @why nvarchar(400) = N't_request_lifecycle';
DECLARE @approve nvarchar(10) = N'APPROVE', @reject nvarchar(10) = N'REJECT', @return nvarchar(10) = N'RETURN', @cmt nvarchar(1000) = N'test comment';
DECLARE @code nvarchar(200), @nv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run';
DECLARE @u_req nvarchar(256) = N'tl.requester@example.test', @u_resp nvarchar(256) = N'tl.responsible@example.test',
        @u_acc nvarchar(256) = N'tl.accountable@example.test', @u_both nvarchar(256) = N'tl.both@example.test',
        @u_none nvarchar(256) = N'tl.nobody@example.test', @u_other nvarchar(256) = N'tl.otherregion@example.test',
        @u_unreg nvarchar(256) = N'tl.unregistered@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64);
DECLARE @r1 bigint, @r2 bigint, @r3 bigint, @r4 bigint, @r8 bigint, @r9 bigint, @r10 bigint, @rx bigint;
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @chk TABLE (request_id bigint, request_status nvarchar(24), check_order int, check_code nvarchar(40), check_status nvarchar(12), message nvarchar(400), checked_at_utc datetime2(3));
DECLARE @bulk TABLE (request_id bigint, request_ref nvarchar(12), outcome nvarchar(10), new_status nvarchar(24), needs_apply bit, reason nvarchar(400));
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    /* ---- routing and people ------------------------------------------------------------------------------------ */
    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group, @ag = accountable_group FROM @route;
    DELETE FROM @route;
    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP EOR', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg2 = responsible_group FROM @route;
    IF @rg IS NULL OR @ag IS NULL OR @rg2 IS NULL OR N'UNROUTED' IN (@rg, @ag, @rg2) OR @rg2 = @rg
        THROW 50999, N'setup: OP RES DB NM and OP EOR do not route to two different responsible groups (run seeds 0103 to 0105).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000022a1', @u_req,   N'TL requester',   1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a2', @u_resp,  N'TL responsible', 1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a3', @u_acc,   N'TL accountable', 1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a4', @u_both,  N'TL both stages', 1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a5', @u_none,  N'TL nobody',      1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a6', @u_other, N'TL other region',1, N'test:t_request_lifecycle');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@rg,  @u_resp,  1, N'test:t_request_lifecycle'),
        (@rg,  @u_both,  1, N'test:t_request_lifecycle'),
        (@ag,  @u_acc,   1, N'test:t_request_lifecycle'),
        (@ag,  @u_both,  1, N'test:t_request_lifecycle'),
        (@rg2, @u_other, 1, N'test:t_request_lifecycle');
    -- a fixture rule in the dev mirror, resolution group = the other region's group (holder of NEEDS_VALUE)
    INSERT INTO dev.rules_business_rule (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
                                         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc)
    VALUES (N'FXT_RULE', 1, N'SYN FXT rule', N'Synthetic rule for t_request_lifecycle', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1',
            REPLICATE('0', 64), N'PUBLISHED', @rg2, @rg2, N'test', N'test:t_request_lifecycle', SYSUTCDATETIME(), N'test:t_request_lifecycle', SYSUTCDATETIME());

    /* ---- S1 the happy path -------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TL MFR 1';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r1 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r1);
    IF NOT (@out = N'CREATED' AND @rgo = @rg AND @ago = @ag AND @ref = N'CR-' + RIGHT(N'000000' + CAST(@r1 AS nvarchar(20)), 6))
        SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N' ' + ISNULL(@rgo, N'NULL') + N'/' + ISNULL(@ago, N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type = N'CREATED' AND status_to = N'PENDING_RESPONSIBLE'
                   AND JSON_VALUE(event_details_json, '$.target_code') = N'F:MANUFACTURER' AND JSON_VALUE(event_details_json, '$.current_value_at_creation') = N'SYN FXT MFR')
        SET @txt += N' no CREATED event with the target and the value at creation;';
    IF NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_PENDING_RESPONSIBLE' AND recipient_email = @u_resp)
       OR EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND recipient_email IN (@u_none, @u_acc, @u_req, @u_other))
        SET @txt += N' the first notification went to the wrong people;';
    DELETE FROM @chk;
    INSERT INTO @chk EXEC app.usp_request_checks @request_id = @r1, @actor_email = @u_resp;
    SELECT @n = COUNT(*), @n2 = SUM(CASE WHEN check_status = N'PASS' THEN 1 ELSE 0 END) FROM @chk;
    IF @n <> 6 OR @n2 <> 6 SET @txt += N' checks ' + CAST(@n AS nvarchar(5)) + N' rows, ' + CAST(@n2 AS nvarchar(5)) + N' PASS;';
    EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_resp, @decision = @approve, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'PENDING_ACCOUNTABLE' OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_PENDING_ACCOUNTABLE' AND recipient_email = @u_acc)
        SET @txt += N' responsible approval gave ' + ISNULL(@ns, N'NULL') + N' or did not tell the accountable group;';
    EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'APPROVED' OR @na <> 1 OR NOT EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r1)
       OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_APPROVED' AND recipient_email = @u_req)
        SET @txt += N' final approval gave ' + ISNULL(@ns, N'NULL') + N' without the contract row or the requester''s notification;';
    EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_acc, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF @a_ns <> N'APPLIED' SET @txt += N' apply gave ' + ISNULL(@a_ns, N'NULL') + N' (' + ISNULL(@a_msg, N'') + N');';
    IF @txt = N'' PRINT 'OK   S1 create -> two approvals (contract row) -> apply -> APPLIED; notifications to the right people; six checks PASS';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S1' + @txt; END

    /* ---- S2 reject and return need a comment ---------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'TL MODEL 2';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r2);
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @reject, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50136 SET @txt += N' reject without comment gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @return, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50136 SET @txt += N' return without comment gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'REJECTED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r2 AND closed_at_utc IS NOT NULL)
       OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r2 AND topic = N'REQUEST_REJECTED' AND recipient_email = @u_req)
        SET @txt += N' reject gave ' + ISNULL(@ns, N'NULL') + N' (closed, requester told?);';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50134 SET @txt += N' deciding a closed request gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S2 reject / return need a comment (50136); reject closes and tells the requester; a closed request cannot be decided (50134)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S2' + @txt; END

    /* ---- S3 return -> resubmit with a corrected value ----------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'TL MODEL 3';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900013, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r3 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r3);
    DECLARE @key1 char(64) = (SELECT deduplication_key FROM app.change_request WHERE request_id = @r3);
    EXEC app.usp_request_decide @request_id = @r3, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'RETURNED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r3 AND return_recipient_type = N'USER' AND return_recipient = @u_req)
        SET @txt += N' return gave ' + ISNULL(@ns, N'NULL') + N' or went elsewhere;';
    SET @nv = N'TL MODEL 3B';
    EXEC app.usp_request_resubmit @request_id = @r3, @actor_email = @u_req, @new_value = @nv, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'PENDING_RESPONSIBLE'
       OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r3 AND new_value = N'TL MODEL 3B' AND deduplication_key <> @key1 AND return_recipient IS NULL)
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r3 AND event_type = N'RESUBMITTED' AND status_to = N'PENDING_RESPONSIBLE')
        SET @txt += N' resubmit did not move the value, the key or the status;';
    IF @txt = N'' PRINT 'OK   S3 return to the submitter -> resubmit with a corrected value; the de-duplication key moves with it';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S3' + @txt; END

    /* ---- S4 return -> withdraw; raise again ------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'TL MODEL 4';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900014, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r4 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r4);
    EXEC app.usp_request_decide @request_id = @r4, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_cancel @request_id = @r4, @actor_email = @u_req, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'CANCELLED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r4 AND closed_at_utc IS NOT NULL)
        SET @txt += N' withdraw gave ' + ISNULL(@ns, N'NULL') + N';';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900014, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@id);
    IF @out <> N'CREATED' OR @id = @r4 SET @txt += N' raising it again gave ' + ISNULL(@out, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S4 return -> withdraw (closed); the same change can be raised again';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S4' + @txt; END

    /* ---- S5 and S6 who may decide --------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_none, @decision = @approve, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50141 SET @txt += N' a non-member gave ' + CAST(@err AS nvarchar(12)) + N';';
    DELETE FROM @chk;
    INSERT INTO @chk EXEC app.usp_request_checks @request_id = @id, @actor_email = @u_none;
    IF NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'USER_ELIGIBLE_FOR_STAGE' AND check_status = N'FAIL')
        SET @txt += N' the checks do not say the non-member may not decide;';
    IF @txt = N'' PRINT 'OK   S5 a person not in the routed group is refused (50141); check 6 says FAIL';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S5' + @txt; END

    SET @checks += 1;
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_other, @decision = @approve, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50141 PRINT 'OK   S6 a member of another region''s group is refused (50141)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S6 other region gave ' + CAST(@err AS varchar(12)); END

    /* ---- S7 one person, both stages ------------------------------------------------------------------------------------ */
    SET @checks += 1;
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_both, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_both, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns = N'APPROVED' AND EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @id AND event_type = N'ACCOUNTABLE_APPROVED'
                                     AND JSON_VALUE(event_details_json, '$.same_person_both_stages') = N'true')
        PRINT 'OK   S7 a member of both groups approves both stages; the event records same_person_both_stages';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S7 both stages gave ' + ISNULL(@ns, N'NULL'); END

    /* ---- S8 a failing check blocks approval ----------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TL MFR 8';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900015, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r8 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r8);
    UPDATE dev.gold_equipment SET manufacturer = N'SYN FXT MFR SAP' WHERE atlas_equipment_id = -900015;   -- the nightly load changed it
    DELETE FROM @chk;
    INSERT INTO @chk EXEC app.usp_request_checks @request_id = @r8, @actor_email = @u_resp;
    IF NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'OLD_VALUE_CURRENT' AND check_status = N'FAIL' AND message LIKE N'%STALE%')
        SET @txt += N' check 2 does not fail (predicting STALE);';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50144 SET @txt += N' approval was not blocked (' + CAST(@err AS nvarchar(12)) + N');';
    EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'REJECTED' SET @txt += N' reject after a failing check gave ' + ISNULL(@ns, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S8 gold changed: check 2 FAIL (predicts STALE) blocks approval (50144); the request can still be rejected';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S8' + @txt; END

    /* ---- S9 duplicates ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:SERIAL_NUMBER'; SET @nv = N'TL-SN-9';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r9 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r9);
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_resp, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'DUPLICATE_SUPPRESSED' OR @id <> @r9 SET @txt += N' the twin gave ' + ISNULL(@out, N'NULL') + N';';
    EXEC app.usp_request_decide @request_id = @r9, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@id);
    IF @out <> N'CREATED' SET @txt += N' a person raising it after the rejection gave ' + ISNULL(@out, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S9 a duplicate is suppressed (any requester); after a rejection a person may raise it again';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S9' + @txt; END

    /* ---- S10 incompatible --------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @nv = N'TL-SN-10';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r10 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'BLOCKED_INCOMPATIBLE' OR @r10 <> @id SET @txt += N' a different value on the same target gave ' + ISNULL(@out, N'NULL') + N';';
    SET @code = N'F:EQUIPMENT_DESCRIPTION'; SET @nv = N'TL DESCRIPTION 10';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r10 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@r10);
    IF @out <> N'CREATED' SET @txt += N' another target of the same object gave ' + ISNULL(@out, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S10 a different value on the same target is BLOCKED_INCOMPATIBLE; another target of the object is not';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S10' + @txt; END

    /* ---- S11 bulk ------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @list nvarchar(4000) = N'', @k int = 17, @bad bigint;
    SET @code = N'F:MODEL_NUMBER';
    WHILE @k <= 25
    BEGIN
        SET @nv = N'TL BULK ' + CAST(@k AS nvarchar(5));
        DECLARE @aid int = -900000 - @k;
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        INSERT INTO @mine VALUES (@id);
        SET @list += CAST(@id AS nvarchar(20)) + N',';
        IF @k = 20 SET @bad = @id;
        SET @k += 1;
    END
    SET @code = N'F:EQUIPMENT_DESCRIPTION'; SET @nv = N'TL BULK 11';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@id);
    SET @list += CAST(@id AS nvarchar(20));
    UPDATE dev.gold_equipment SET model_number = N'SYN-FXT-MOVED' WHERE atlas_equipment_id = -900020;   -- one fails check 2
    INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_resp, @decision = @approve;
    SELECT @n = COUNT(*) FROM @bulk WHERE outcome = N'DECIDED' AND new_status = N'PENDING_ACCOUNTABLE';
    SELECT @n2 = COUNT(*) FROM @bulk WHERE outcome = N'SKIPPED' AND request_id = @bad AND reason LIKE N'%OLD_VALUE_CURRENT%';
    IF @n <> 9 OR @n2 <> 1 SET @txt += N' bulk of 10: ' + CAST(@n AS nvarchar(5)) + N' decided, ' + CAST(@n2 AS nvarchar(5)) + N' skipped with the reason;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_bulk_decide @request_ids = N' , ', @actor_email = @u_resp, @decision = @approve; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50151 SET @txt += N' an empty list gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S11 bulk of 10 with one failing check: 9 decided, 1 skipped with the reason; an empty list refused (50151)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S11' + @txt; END

    /* ---- S12 the event chain ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM @mine AS m
    JOIN app.change_request AS r ON r.request_id = m.request_id
    WHERE NOT EXISTS (SELECT 1 FROM app.change_request_event AS e WHERE e.request_id = r.request_id AND e.event_type = N'CREATED' AND e.status_from IS NULL)
       OR r.request_status <> (SELECT TOP (1) e.status_to FROM app.change_request_event AS e WHERE e.request_id = r.request_id AND e.status_to IS NOT NULL ORDER BY e.event_id DESC)
       OR EXISTS (SELECT 1 FROM app.change_request_event AS e
                  CROSS APPLY (SELECT TOP (1) p.status_to FROM app.change_request_event AS p
                               WHERE p.request_id = e.request_id AND p.event_id < e.event_id AND p.status_to IS NOT NULL ORDER BY p.event_id DESC) AS prev
                  WHERE e.request_id = r.request_id AND e.status_from IS NOT NULL AND e.status_from <> prev.status_to);
    IF @n = 0 PRINT 'OK   S12 every request: a CREATED event, an unbroken chain of status changes, the last one = the request''s status';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S12 ' + CAST(@n AS varchar(10)) + ' request(s) have a broken event chain'; END

    /* ---- S13 nothing deleted or rewritten ------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM sys.sql_modules AS m
    JOIN sys.objects AS o ON o.object_id = m.object_id
    WHERE SCHEMA_NAME(o.schema_id) = N'app'
      AND (   m.definition LIKE N'%DELETE FROM app.change_request%'
           OR m.definition LIKE N'%DELETE app.change_request%'
           OR m.definition LIKE N'%UPDATE app.change_request_event%'
           OR m.definition LIKE N'%TRUNCATE TABLE app.change_request%');
    IF @n = 0 PRINT 'OK   S13 no app procedure deletes requests or events, or rewrites events';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S13 ' + CAST(@n AS varchar(10)) + ' app module(s) delete or rewrite request history'; END

    /* ---- S14 refused inputs ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TL MFR 14';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_unreg, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50107 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50105 SET @txt += N' a person raising a rule request gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @code = N'C:NO_CLASS:NO_CHAR';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50118 SET @txt += N' unknown target gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @code = N'F:MANUFACTURER';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900098, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50115 SET @txt += N' unknown object gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S14 refused: unregistered (50107), source and requester disagree (50105), unknown target (50118), unknown object (50115)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S14' + @txt; END

    /* ---- S15 user status from the domain ----------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:EQUIPMENT_USER_STATUS'; SET @nv = N'INAC';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50121 SET @txt += N' INAC gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @nv = N'AVFS';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@id);
    IF @out <> N'CREATED' SET @txt += N' AVFS gave ' + ISNULL(@out, N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   S15 user status: INAC (not allowed in a template) refused (50121), AVFS accepted';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S15' + @txt; END

    /* ---- S16 no equipment moves ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @code = N'F:FUNCTIONAL_LOCATION'; SET @nv = N'SYN-FXT-FL-12';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900021, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50119 PRINT 'OK   S16 a FUNCTIONAL_LOCATION change cannot be requested (50119; F-03, D-28)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S16 gave ' + CAST(@err AS varchar(12)); END

    /* ---- E1 rule request without a value --------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @rid_rule nvarchar(64) = N'FXT_RULE', @rver int = 1, @run bigint = -9001, @res bigint = -9001001;
    DECLARE @hash char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'FXT result 1'), 2);
    SET @code = N'C:*:VE_FIRED_OR_UNFIRED';
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900022, @target_code = @code, @new_value = @null_v,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @source_run_id = @run,
         @source_result_id = @res, @source_result_hash = @hash, @emit_result = @zero,
         @o_request_id = @rx OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @mine VALUES (@rx);
    IF @out <> N'NEEDS_VALUE_CREATED'
       OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rx AND request_status = N'NEEDS_VALUE' AND new_value IS NULL
                        AND return_recipient_type = N'GROUP' AND return_recipient = @rg2 AND field_code = N'FIRED_UNFIRED' AND source_result_hash = @hash)
       OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @rx AND topic = N'REQUEST_NEEDS_VALUE' AND recipient_email = @u_other)
        SET @txt += N' a rule result without a value gave ' + ISNULL(@out, N'NULL') + N' (held by the resolution group, told?);';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_decide @request_id = @rx, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50134 SET @txt += N' a NEEDS_VALUE request could be decided (' + CAST(@err AS nvarchar(12)) + N');';
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900022, @target_code = @code, @new_value = @null_v,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @source_run_id = @run,
         @source_result_id = @res, @source_result_hash = @hash, @emit_result = @zero,
         @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'DUPLICATE_SUPPRESSED' OR @id <> @rx SET @txt += N' the same rule result again gave ' + ISNULL(@out, N'NULL') + N';';
    SET @nv = N'FIRED';
    EXEC app.usp_request_resubmit @request_id = @rx, @actor_email = @u_other, @new_value = @nv, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF @ns <> N'PENDING_RESPONSIBLE'
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rx AND event_type = N'VALUE_PROVIDED' AND actor = @u_other AND status_from = N'NEEDS_VALUE')
       OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rx AND new_value = N'FIRED' AND return_recipient IS NULL)
        SET @txt += N' providing the value gave ' + ISNULL(@ns, N'NULL') + N';';
    EXEC app.usp_request_decide @request_id = @rx, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    SET @nv = N'FIRED';
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900022, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @source_run_id = @run,
         @source_result_id = @res, @source_result_hash = @hash, @emit_result = @zero,
         @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'DUPLICATE_SUPPRESSED' OR @id <> @rx SET @txt += N' after the rejection the rule result was not remembered (' + ISNULL(@out, N'NULL') + N');';
    IF @txt = N'' PRINT 'OK   E1 rule result without a value -> NEEDS_VALUE held by the resolution group (told); not decidable; VALUE_PROVIDED; duplicate and rejection memory';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + @txt; END

    /* ---- E2 withdraw refused once approved -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_cancel @request_id = @r1, @actor_email = @u_req, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50172 AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPLIED')
        PRINT 'OK   E2 an APPLIED request cannot be withdrawn (50172; the version-1 rule would have allowed it)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E2 withdrawing an APPLIED request gave ' + CAST(@err AS varchar(12)); END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- E3 nothing left -------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.notification WHERE recipient_email LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = N'FXT_RULE')
       AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
        PRINT 'OK   E3 the rollback left no test people, requests, notifications or fixture rows behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E3 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    SET @emsg = ERROR_MESSAGE(); SET @err = ERROR_NUMBER();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_request_lifecycle stopped by error ' + CAST(@err AS varchar(12)) + ': ' + @emsg;
END CATCH;

IF @fails = 0
    PRINT 't_request_lifecycle RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_request_lifecycle RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
