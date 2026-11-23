/* =====================================================================
   t_ingest_gold_events.sql  MIG-4 test: app.usp_ingest_gold_events (FINAL_PLAN_2.0/03 sections 5 and 6.2; handoff 5.4, H-17)
   Objects: app.usp_ingest_gold_events, app.gold_event_watermark, app.gold_event_ingest, app.change_request(_event),
            app.notification, app.subscription; the stand-in dev.usp_build_golden and dev.usp_simulate_gold_event make
            the gold events in the dev mirror.
   Fixture mode: session flag, fixture REQUESTS, own people and requests, ONE TRANSACTION ROLLED BACK; flag reset at the
   end and on error. The DEV watermark is moved to the newest mirror event first, so only this test's events are read.
   Final line: `t_ingest_gold_events RESULT: ...`

   I1  @max_events = 1 reads one event; the APPLIED event the app already wrote from the REQUEST answer -> DUPLICATE
   I2  SUBMITTED moves APPLIED -> SUBMITTED; SAP_MISMATCH moves APPLIED -> SAP_MISMATCH, requester and accountable group told
   I3  SAP_VERIFIED moves SUBMITTED -> SAP_VERIFIED (closed), requester told
   I4  the nightly build applied a deferred change: ingested APPLIED moves APPROVED -> APPLIED; AtlasOnly -> ATLAS_ONLY (closed)
   I5  ingested STALE moves APPROVED -> STALE (closed), requester told
   I6  a later approved change on the same target: the earlier one SUPERSEDED (closed), the later one's APPLIED is a DUPLICATE
   I7  unknown request -> UNKNOWN_REQUEST; no request -> NO_REQUEST; ERROR and a move not in the table -> GOLD_ERROR event,
       status unchanged, IGNORED_TRANSITION; a repeated event (already at that status) -> IGNORED_TRANSITION, no event
   I8  SAP_DATA_CHANGED on an open request -> RECORDED: event on the open request, status unchanged, subscriber told
   I9  a second call reads nothing; watermark = newest event; one ingest row per event; running count advanced
   I10 refusals: a person who is not an admin (50241), @max_events 0 (50242); an admin may call it
   I11 the rollback left nothing behind; the watermark is back where it was
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_ingest_gold_events wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_ingest_gold_events', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_apply_approved', N'P') IS NULL
   OR OBJECT_ID(N'dev.usp_simulate_gold_event', N'P') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_ingest_gold_events run mig4_1 first (and MIG-1, MIG-2). Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @st nvarchar(24);
DECLARE @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400), @a_id int;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_ingest_gold_events', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200), @nv nvarchar(400), @sys nvarchar(256) = N'system:t_ingest', @mode nvarchar(10) = N'REQUEST';
DECLARE @u_req nvarchar(256) = N'ti.requester@example.test', @u_acc nvarchar(256) = N'ti.accountable@example.test',
        @u_admin nvarchar(256) = N'ti.admin@example.test', @u_other nvarchar(256) = N'ti.other@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64);
DECLARE @q1 bigint, @q2 bigint, @q3 bigint, @q4 bigint, @q5 bigint, @q6 bigint, @q7 bigint, @q8 bigint;
DECLARE @read int, @last bigint, @ev bigint, @run int, @mark0 bigint, @mark bigint, @count0 bigint, @e1 bigint, @e2 bigint;
DECLARE @etype nvarchar(24), @sv nvarchar(400), @xnull int = NULL, @tbl nvarchar(64), @colname nvarchar(128), @aid int, @nreq bigint = NULL;
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);

SELECT @mark0 = w.last_event_id, @count0 = w.events_ingested FROM app.gold_event_watermark AS w WHERE w.source_key = N'DEV';

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group, @ag = accountable_group FROM @route;
    IF @rg IS NULL OR @ag IS NULL OR @rg = N'UNROUTED' OR @ag = N'UNROUTED'
        THROW 50999, N'setup: OP RES DB NM does not route to two groups (run seeds 0103 to 0105).', 1;
    IF @mark0 IS NULL
        THROW 50999, N'setup: no DEV row in app.gold_event_watermark (run seed 0111).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000041a1', @u_req,   N'TI requester',  1, N'test:t_ingest_gold_events'),
        (N'00000000-0000-4000-8000-0000000041a2', @u_acc,   N'TI accountable', 1, N'test:t_ingest_gold_events'),
        (N'00000000-0000-4000-8000-0000000041a3', @u_admin, N'TI admin',      1, N'test:t_ingest_gold_events'),
        (N'00000000-0000-4000-8000-0000000041a4', @u_other, N'TI other',      1, N'test:t_ingest_gold_events');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@ag, @u_acc, 1, N'test:t_ingest_gold_events');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TI admin', N'Admin', N'ALL_ORCM', NULL, 1);

    -- only this test's events are read
    UPDATE app.gold_event_watermark SET last_event_id = ISNULL((SELECT MAX(e.event_id) FROM app.vw_gold_sync_event AS e), 0) WHERE source_key = N'DEV';

    /* ---- requests: created by @u_req, both stages decided by the admin ------------------------------------------- */
    -- q1 manufacturer of -900011, applied
    SELECT @code = N'F:MANUFACTURER', @nv = N'SYN FXT MFR I1', @aid = -900011;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q1 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @q1, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    -- q2 model number of -900012, applied
    SELECT @code = N'F:MODEL_NUMBER', @nv = N'SYN-FXT-I2', @aid = -900012;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q2, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q2, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @q2, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    IF (SELECT COUNT(*) FROM app.change_request WHERE request_id IN (@q1, @q2) AND request_status = N'APPLIED') <> 2
        THROW 50999, N'setup: q1 and q2 are not APPLIED after the apply.', 1;

    /* ---- I1 one event, a DUPLICATE ------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SELECT @e1 = MIN(event_id) FROM dev.gold_sync_event WHERE change_request_id = @q1 AND event_type = N'APPLIED';
    SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @q1;
    EXEC app.usp_ingest_gold_events @actor = @sys, @max_events = 1, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @read <> 1 OR @last <> @e1 SET @txt += N' read ' + CAST(@read AS nvarchar(12)) + N' event(s), last ' + ISNULL(CAST(@last AS nvarchar(20)), N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.gold_event_ingest AS g JOIN app.change_request_event AS x ON x.event_id = g.request_event_id
                   WHERE g.source_key = N'DEV' AND g.gold_event_id = @e1 AND g.outcome = N'DUPLICATE' AND x.request_id = @q1 AND x.event_type = N'APPLIED')
        SET @txt += N' the APPLIED event is not recorded as a DUPLICATE of the app''s own APPLIED event;';
    IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @q1) SET @txt += N' an event was written twice;';
    IF (SELECT last_event_id FROM app.gold_event_watermark WHERE source_key = N'DEV') <> @e1 SET @txt += N' the watermark is not at that event;';
    IF @txt = N'' PRINT 'OK   I1 @max_events = 1 reads one event; an APPLIED event already written from the REQUEST answer -> DUPLICATE, nothing written twice';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I1' + @txt; END

    /* ---- I2 SUBMITTED and SAP_MISMATCH --------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @etype = N'SUBMITTED', @sv = NULL;
    EXEC dev.usp_simulate_gold_event @event_type = @etype, @change_request_id = @q1, @sap_value = @sv, @export_batch_id = @xnull, @actor = @sys, @o_event_id = @ev OUTPUT, @o_build_run_id = @run OUTPUT;
    SELECT @etype = N'SAP_MISMATCH', @sv = N'SYN-SAP-OTHER';
    EXEC dev.usp_simulate_gold_event @event_type = @etype, @change_request_id = @q2, @sap_value = @sv, @actor = @sys, @o_event_id = @e2 OUTPUT, @o_build_run_id = @run OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @read <> 3 OR @last <> @e2
       OR (SELECT COUNT(*) FROM app.gold_event_ingest WHERE source_key = N'DEV' AND gold_event_id > @e1 AND outcome = N'STATUS_CHANGED') <> 2
       OR (SELECT COUNT(*) FROM app.gold_event_ingest WHERE source_key = N'DEV' AND gold_event_id > @e1 AND outcome = N'DUPLICATE') <> 1
        SET @txt += N' not 3 read / 2 status changes / 1 duplicate;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q1 AND request_status = N'SUBMITTED')
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @q1 AND event_type = N'SUBMITTED' AND gold_event_id = @ev AND status_from = N'APPLIED' AND status_to = N'SUBMITTED')
        SET @txt += N' q1 is not SUBMITTED with its event;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q2 AND request_status = N'SAP_MISMATCH' AND closed_at_utc IS NULL)
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @q2 AND event_type = N'SAP_MISMATCH' AND gold_event_id = @e2
                      AND JSON_VALUE(event_details_json, '$.new_value') = N'SYN-SAP-OTHER')
        SET @txt += N' q2 is not SAP_MISMATCH with the SAP value in its event;';
    IF NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @q2 AND topic = N'REQUEST_SAP_ISSUE' AND recipient_email = @u_req)
       OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @q2 AND topic = N'REQUEST_SAP_ISSUE' AND recipient_email = @u_acc)
        SET @txt += N' the requester or the accountable group was not told of the mismatch;';
    IF @txt = N'' PRINT 'OK   I2 SUBMITTED: APPLIED -> SUBMITTED; SAP_MISMATCH: APPLIED -> SAP_MISMATCH (not closed), requester and accountable group told';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I2' + @txt; END

    /* ---- I3 SAP_VERIFIED ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    SELECT @etype = N'SAP_VERIFIED', @sv = NULL;
    EXEC dev.usp_simulate_gold_event @event_type = @etype, @change_request_id = @q1, @actor = @sys, @o_event_id = @ev OUTPUT, @o_build_run_id = @run OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @read = 1 AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q1 AND request_status = N'SAP_VERIFIED' AND closed_at_utc IS NOT NULL AND last_build_run_id = @run)
       AND EXISTS (SELECT 1 FROM app.notification WHERE request_id = @q1 AND topic = N'REQUEST_SAP_VERIFIED' AND recipient_email = @u_req)
        PRINT 'OK   I3 SAP_VERIFIED: SUBMITTED -> SAP_VERIFIED, closed, last build run set, requester told';
    ELSE BEGIN SET @fails += 1; SET @st = (SELECT request_status FROM app.change_request WHERE request_id = @q1); PRINT 'FAIL I3 q1 is ' + ISNULL(@st, N'?') + N' after reading ' + CAST(@read AS nvarchar(12)); END

    /* ---- I4 the nightly build applies approved changes ----------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @code = N'F:MANUFACTURER', @nv = N'SYN FXT MFR I4', @aid = -900013;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q3 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q3, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q3, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    SELECT @code = N'F:HEAT_DUTY', @nv = N'3.5', @aid = -900015;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q5 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    -- the nightly build, not the app, applies them (as for a DEFERRED bulk approval)
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @q3, @actor = @sys, @emit_result = @zero, @o_build_run_id = @a_run OUTPUT, @o_outcome = @a_out OUTPUT, @o_message = @a_msg OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_atlas_entity_id = @a_id OUTPUT;
    SET @run = @a_run;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @q5, @actor = @sys, @emit_result = @zero, @o_build_run_id = @a_run OUTPUT, @o_outcome = @a_out OUTPUT, @o_message = @a_msg OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_atlas_entity_id = @a_id OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q3 AND request_status = N'APPLIED' AND last_build_run_id = @run AND closed_at_utc IS NULL)
       OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @q3 AND event_type = N'APPLIED' AND gold_event_id IS NOT NULL AND gold_build_run_id = @run)
        SET @txt += N' q3 is not APPLIED from the ingested event;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q5 AND request_status = N'ATLAS_ONLY' AND closed_at_utc IS NOT NULL)
        SET @txt += N' q5 (HEAT_DUTY, AtlasOnly) is not ATLAS_ONLY;';
    IF @txt = N'' PRINT 'OK   I4 the nightly build applied two approved changes: APPROVED -> APPLIED (event with gold event and build run); AtlasOnly -> ATLAS_ONLY, closed';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I4' + @txt; END

    /* ---- I5 STALE ------------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    SELECT @code = N'F:MODEL_NUMBER', @nv = N'SYN-FXT-I5', @aid = -900014;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q4 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q4, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q4, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    UPDATE dev.gold_equipment SET model_number = N'SYN-FXT-SAP5' WHERE atlas_equipment_id = -900014;   -- the nightly SAP load changed it
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @q4, @actor = @sys, @emit_result = @zero, @o_build_run_id = @a_run OUTPUT, @o_outcome = @a_out OUTPUT, @o_message = @a_msg OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_atlas_entity_id = @a_id OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @a_out = N'STALE'
       AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q4 AND request_status = N'STALE' AND closed_at_utc IS NOT NULL)
       AND EXISTS (SELECT 1 FROM app.notification WHERE request_id = @q4 AND topic = N'REQUEST_STALE' AND recipient_email = @u_req)
        PRINT 'OK   I5 ingested STALE: APPROVED -> STALE, closed, requester told';
    ELSE BEGIN SET @fails += 1; SET @st = (SELECT request_status FROM app.change_request WHERE request_id = @q4); PRINT 'FAIL I5 build said ' + ISNULL(@a_out, N'NULL') + N', q4 is ' + ISNULL(@st, N'?'); END

    /* ---- I6 SUPERSEDED ---------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @code = N'F:MANUFACTURER', @nv = N'SYN FXT MFR I6A', @aid = -900016;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q6 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q6, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q6, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @q6, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    SET @nv = N'SYN FXT MFR I6B';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q7 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @q7, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @q7, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @q7, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q6 AND request_status = N'SUPERSEDED' AND closed_at_utc IS NOT NULL)
        SET @txt += N' q6 is ' + ISNULL((SELECT request_status FROM app.change_request WHERE request_id = @q6), N'?') + N', not SUPERSEDED;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q7 AND request_status = N'APPLIED')
       OR NOT EXISTS (SELECT 1 FROM app.gold_event_ingest AS g JOIN dev.gold_sync_event AS e ON e.event_id = g.gold_event_id
                      WHERE g.source_key = N'DEV' AND e.change_request_id = @q7 AND e.event_type = N'APPLIED' AND g.outcome = N'DUPLICATE')
        SET @txt += N' q7 is not APPLIED with its APPLIED event a DUPLICATE;';
    IF @txt = N'' PRINT 'OK   I6 a later approved change on the same target: the earlier request SUPERSEDED (closed); the later one''s APPLIED is a DUPLICATE';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I6' + @txt; END

    /* ---- I7 unknown, no request, errors, moves not in the table --------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @q1;
    INSERT INTO dev.gold_sync_event (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                                     old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message) VALUES
        (N'APPLIED',      999999999999, N'EQUIPMENT', -900011, N'equipment', N'manufacturer', NULL, NULL, NULL, N'X', NULL, NULL, -1, SYSUTCDATETIME(), N't_ingest unknown'),
        (N'APPLIED',      NULL,         N'EQUIPMENT', -900011, N'equipment', N'manufacturer', NULL, NULL, NULL, N'X', NULL, NULL, -1, SYSUTCDATETIME(), N't_ingest none'),
        (N'ERROR',        @q2,          N'EQUIPMENT', -900012, N'equipment', N'model_number', NULL, NULL, NULL, N'X', NULL, NULL, -1, SYSUTCDATETIME(), N't_ingest error'),
        (N'SAP_REJECTED', @q2,          N'EQUIPMENT', -900012, N'equipment', N'model_number', NULL, NULL, NULL, N'X', NULL, NULL, -1, SYSUTCDATETIME(), N't_ingest illegal'),
        (N'SAP_VERIFIED', @q1,          N'EQUIPMENT', -900011, N'equipment', N'manufacturer', NULL, NULL, NULL, N'X', NULL, NULL, -1, SYSUTCDATETIME(), N't_ingest repeat');
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @read <> 5 SET @txt += N' read ' + CAST(@read AS nvarchar(12)) + N' events, expected 5;';
    IF (SELECT COUNT(*) FROM app.gold_event_ingest AS g JOIN dev.gold_sync_event AS e ON e.event_id = g.gold_event_id AND g.source_key = N'DEV'
        WHERE e.message LIKE N't[_]ingest %'
          AND ((e.message = N't_ingest unknown' AND g.outcome = N'UNKNOWN_REQUEST') OR (e.message = N't_ingest none' AND g.outcome = N'NO_REQUEST')
               OR (e.message IN (N't_ingest error', N't_ingest illegal', N't_ingest repeat') AND g.outcome = N'IGNORED_TRANSITION'))) <> 5
        SET @txt += N' the five outcomes are not UNKNOWN_REQUEST, NO_REQUEST and three IGNORED_TRANSITION;';
    IF (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @q2 AND event_type = N'GOLD_ERROR' AND status_from = N'SAP_MISMATCH' AND status_to = N'SAP_MISMATCH') <> 2
       OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q2 AND request_status = N'SAP_MISMATCH')
        SET @txt += N' q2 does not have two GOLD_ERROR events with its status unchanged;';
    IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @q1)
        SET @txt += N' the repeated SAP_VERIFIED wrote an event;';
    IF @txt = N'' PRINT 'OK   I7 unknown request -> UNKNOWN_REQUEST; none -> NO_REQUEST; ERROR and a move not in the table -> GOLD_ERROR, status unchanged; a repeat -> nothing written';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I7' + @txt; END

    /* ---- I8 SAP_DATA_CHANGED --------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @code = N'F:MANUFACTURER', @nv = N'SYN FXT MFR I8', @aid = -900017;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @q8 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO app.subscription (subscriber_email, topic, entity_type, atlas_entity_id) VALUES (@u_other, N'SAP_CHANGES', N'EQUIPMENT', -900017);
    SELECT @etype = N'SAP_DATA_CHANGED', @sv = N'SYN SAP MFR I8', @tbl = N'equipment', @colname = N'manufacturer';
    EXEC dev.usp_simulate_gold_event @event_type = @etype, @change_request_id = @nreq, @sap_value = @sv, @entity_type = @eq, @atlas_entity_id = @aid,
         @target_table = @tbl, @column_name = @colname, @actor = @sys, @o_event_id = @ev OUTPUT, @o_build_run_id = @run OUTPUT;
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.gold_event_ingest WHERE source_key = N'DEV' AND gold_event_id = @ev AND outcome = N'RECORDED' AND request_event_id IS NOT NULL)
        SET @txt += N' the event is not RECORDED;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @q8 AND event_type = N'SAP_DATA_CHANGED' AND gold_event_id = @ev
                   AND status_from = N'PENDING_RESPONSIBLE' AND status_to = N'PENDING_RESPONSIBLE')
       OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @q8 AND request_status = N'PENDING_RESPONSIBLE')
        SET @txt += N' the open request has no SAP_DATA_CHANGED event, or its status moved;';
    IF NOT EXISTS (SELECT 1 FROM app.notification WHERE recipient_email = @u_other AND topic = N'SUBSCRIBED_CHANGE')
        SET @txt += N' the subscriber was not told;';
    IF @txt = N'' PRINT 'OK   I8 SAP_DATA_CHANGED -> RECORDED: an event on the open request (status unchanged); the subscriber told';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I8' + @txt; END

    /* ---- I9 a second call reads nothing ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SELECT @mark = last_event_id FROM app.gold_event_watermark WHERE source_key = N'DEV';
    EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
    IF @read <> 0 OR @last <> @mark SET @txt += N' the second call read ' + CAST(@read AS nvarchar(12)) + N';';
    IF @mark <> (SELECT MAX(event_id) FROM app.vw_gold_sync_event) SET @txt += N' the watermark is not at the newest event;';
    IF EXISTS (SELECT 1 FROM app.vw_gold_sync_event AS e WHERE e.event_id > @e1 - 1 AND e.event_id <= @mark
               AND NOT EXISTS (SELECT 1 FROM app.gold_event_ingest AS g WHERE g.source_key = N'DEV' AND g.gold_event_id = e.event_id))
        SET @txt += N' an event has no ingest row;';
    IF @txt = N'' PRINT 'OK   I9 a second call reads nothing; the watermark is at the newest event; every event has one ingest row';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I9' + @txt; END

    /* ---- I10 refusals --------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50241 SET @txt += N' a non-admin person gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @sys, @max_events = 0, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50242 SET @txt += N' @max_events 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @u_admin, @emit_result = @zero, @o_events_read = @read OUTPUT; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 0 SET @txt += N' an admin was refused (' + CAST(@err AS nvarchar(12)) + N');';
    IF @txt = N'' PRINT 'OK   I10 a person who is not an admin -> 50241; @max_events 0 -> 50242; an admin may refresh';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I10' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- I11 nothing left ------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'ti.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.subscription WHERE subscriber_email LIKE N'ti.%@example.test')
       AND EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'DEV' AND last_event_id = @mark0 AND events_ingested = @count0)
        PRINT 'OK   I11 the rollback left nothing behind; the DEV watermark is back where it was';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I11 rows of the test are still there after the rollback, or the watermark moved'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_ingest_gold_events stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_ingest_gold_events RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_ingest_gold_events RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
