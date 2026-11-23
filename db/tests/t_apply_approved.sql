/* =====================================================================
   t_apply_approved.sql      MIG-2 test: final approval writes the contract row, and the apply step (FINAL_PLAN_2.0/03
                             sections 4.3, 4.4, 5, 6.1, 7 rules 5 and 6; decisions D-26, D-31)
   Objects: app.usp_request_decide (final stage), app.approved_change / _value and their triggers,
            app.usp_request_apply_approved, app.usp_request_apply_approved_batch, app.usp_request_bulk_decide (needs_apply),
            dev.usp_build_golden (the stand-in, through app.fn_gold_source).
   Fixture mode: session flag, fixture REQUESTS, own people and requests, ONE TRANSACTION ROLLED BACK; flag reset at the
   end and on error. The build called is always the stand-in (a test session never reaches the real build).
   Final line: `t_apply_approved RESULT: ...`

   A1  the accountable approval writes app.approved_change in the same transaction: the request's target, old and new value,
       approver, time; needs_apply = 1; the event says so. A responsible approval writes nothing
   A2  append-only: UPDATE and DELETE of app.approved_change and of app.approved_change_value are refused (50901), rows unchanged
   A3  apply -> APPLIED (PendingSAP): event APPLIED with the build run, last_build_run_id, the value in the mirror
   A4  apply again -> 50182 (only an APPROVED request is applied); nothing written
   A5  an ATLAS-only target (HEAT_DUTY) -> ATLAS_ONLY, closed
   A6  the value changed in gold after the approval -> STALE, closed, STALE event, the requester told (REQUEST_STALE)
   A7  the object left SAP after the approval -> NOT_ELIGIBLE: the request stays APPROVED, event APPLY_FAILED
   A8  a class addition: approved_change has class_name = new_value = the class, old_value NULL (H-05); applied
   A9  bulk approve returns needs_apply; the batch with budget 0 -> DEFERRED (still APPROVED); with budget -> applied
   A10 GOLD_SOURCE = GOLD outside a test session, inside an open transaction -> 50185, the real build is not called
   A11 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_apply_approved wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_apply_approved', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_apply_approved_batch', N'P') IS NULL
   OR OBJECT_ID(N'app.approved_change', N'U') IS NULL OR OBJECT_ID(N'app.tr_approved_change_append_only', N'TR') IS NULL
   OR OBJECT_ID(N'dev.usp_build_golden', N'P') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_apply_approved run mig2_1 and mig2_2 first (0008, the apply procedures) and mig1_1 (the stand-in). Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @s nvarchar(400);
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_apply_approved', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200), @nv nvarchar(400), @sys nvarchar(256) = N'system:t_apply_approved';
DECLARE @u_req nvarchar(256) = N'ta.requester@example.test', @u_resp nvarchar(256) = N'ta.responsible@example.test',
        @u_acc nvarchar(256) = N'ta.accountable@example.test', @u_admin nvarchar(256) = N'ta.admin@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64);
DECLARE @r1 bigint, @r5 bigint, @r6 bigint, @r7 bigint, @r8 bigint, @r9a bigint, @r9b bigint;
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @bulk TABLE (request_id bigint, request_ref nvarchar(12), outcome nvarchar(10), new_status nvarchar(24), needs_apply bit, reason nvarchar(400));
DECLARE @batch TABLE (request_id bigint, request_ref nvarchar(12), outcome nvarchar(16), sync_status nvarchar(12), new_status nvarchar(24), build_run_id int, message nvarchar(400));

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    SELECT @rg = responsible_group, @ag = accountable_group FROM @route;
    IF @rg IS NULL OR @ag IS NULL OR @rg = N'UNROUTED' OR @ag = N'UNROUTED'
        THROW 50999, N'setup: OP RES DB NM does not route to two groups (run seeds 0103 to 0105).', 1;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000021a1', @u_req,   N'TA requester',   1, N'test:t_apply_approved'),
        (N'00000000-0000-4000-8000-0000000021a2', @u_resp,  N'TA responsible', 1, N'test:t_apply_approved'),
        (N'00000000-0000-4000-8000-0000000021a3', @u_acc,   N'TA accountable', 1, N'test:t_apply_approved'),
        (N'00000000-0000-4000-8000-0000000021a4', @u_admin, N'TA admin',       1, N'test:t_apply_approved');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@rg, @u_resp, 1, N'test:t_apply_approved'),
        (@ag, @u_acc,  1, N'test:t_apply_approved');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TA admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- A1 the contract row at final approval ------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'SYN FXT MFR A1';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r1 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'PENDING_ACCOUNTABLE' OR @na <> 0 OR EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r1)
        SET @txt += N' the responsible approval gave ' + ISNULL(@ns, N'NULL') + N' / needs_apply ' + ISNULL(CAST(@na AS nvarchar(2)), N'NULL') + N' or wrote a contract row;';
    EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'APPROVED' OR @na <> 1 SET @txt += N' the final approval gave ' + ISNULL(@ns, N'NULL') + N' / needs_apply ' + ISNULL(CAST(@na AS nvarchar(2)), N'NULL') + N';';
    IF NOT EXISTS (SELECT 1 FROM app.approved_change AS a JOIN app.change_request AS r ON r.request_id = a.change_request_id
                   WHERE a.change_request_id = @r1 AND a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = -900011 AND a.target_table = N'equipment'
                     AND a.column_name = N'manufacturer' AND a.class_name IS NULL AND a.characteristic_name IS NULL AND a.change_action = N'SET'
                     AND a.old_value = N'SYN FXT MFR' AND a.new_value = N'SYN FXT MFR A1' AND a.approved_by = @u_acc
                     AND a.approved_at_utc = r.approved_at_utc AND r.approved_at_utc IS NOT NULL)
        SET @txt += N' the app.approved_change row is missing or wrong;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type = N'ACCOUNTABLE_APPROVED'
                   AND JSON_VALUE(event_details_json, '$.approved_change_written') = N'true')
        SET @txt += N' the ACCOUNTABLE_APPROVED event does not record the contract row;';
    IF @txt = N'' PRINT 'OK   A1 the final approval writes app.approved_change (target, old and new value, approver, time) with needs_apply = 1; the first stage writes none';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A1' + @txt; END

    /* A2 (append-only) runs after this transaction, each refusal in a transaction of its own: an error raised in a
       trigger may end the caller's transaction, so it must not share this one. */

    /* ---- A3 apply -> APPLIED ------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_acc, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF @a_out <> N'APPLIED' OR @a_sync <> N'PendingSAP' OR @a_ns <> N'APPLIED' OR @a_run IS NULL
        SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_sync, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' (' + ISNULL(@a_msg, N'') + N');';
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPLIED' AND last_build_run_id = @a_run AND closed_at_utc IS NULL)
        SET @txt += N' the request is not APPLIED with its build run;';
    IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type = N'APPLIED' AND gold_build_run_id = @a_run
                   AND status_from = N'APPROVED' AND status_to = N'APPLIED')
        SET @txt += N' no APPLIED event with the build run;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_gold_equipment WHERE atlas_equipment_id = -900011 AND manufacturer = N'SYN FXT MFR A1')
       OR NOT EXISTS (SELECT 1 FROM app.vw_gold_applied_change WHERE change_request_id = @r1 AND sync_status = N'PendingSAP')
        SET @txt += N' the value is not in the mirror;';
    IF @txt = N'' PRINT 'OK   A3 apply -> APPLIED (PendingSAP): event with the build run, last_build_run_id, the value in gold';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A3' + @txt; END

    /* ---- A4 apply again -------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @r1;
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_acc, @emit_result = @zero, @o_outcome = @a_out OUTPUT;
    END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50182 AND @n = (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @r1)
        PRINT 'OK   A4 apply of a request that is no longer APPROVED -> 50182, nothing written';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A4 second apply gave ' + CAST(@err AS varchar(12)); END

    /* ---- A5 ATLAS-only ---------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @code = N'F:HEAT_DUTY'; SET @nv = N'3.5';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r5 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @r5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @r5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @r5, @actor = @u_admin, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF @a_out = N'APPLIED' AND @a_sync = N'AtlasOnly' AND @a_ns = N'ATLAS_ONLY'
       AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r5 AND request_status = N'ATLAS_ONLY' AND closed_at_utc IS NOT NULL)
        PRINT 'OK   A5 an ATLAS-only target (HEAT_DUTY) -> ATLAS_ONLY, closed (never exported)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A5 ATLAS-only: ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_sync, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' ' + ISNULL(@a_msg, N''); END

    /* ---- A6 STALE ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'SYN-FXT-M6';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900014, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r6 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @r6, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @r6, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    UPDATE dev.gold_equipment SET model_number = N'SYN-FXT-SAP' WHERE atlas_equipment_id = -900014;   -- the nightly SAP load changed it
    EXEC app.usp_request_apply_approved @request_id = @r6, @actor = @u_acc, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF @a_out = N'STALE' AND @a_ns = N'STALE'
       AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r6 AND request_status = N'STALE' AND closed_at_utc IS NOT NULL)
       AND EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r6 AND event_type = N'STALE' AND gold_build_run_id = @a_run)
       AND EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r6 AND topic = N'REQUEST_STALE' AND recipient_email = @u_req)
       AND EXISTS (SELECT 1 FROM app.vw_gold_equipment WHERE atlas_equipment_id = -900014 AND model_number = N'SYN-FXT-SAP')
        PRINT 'OK   A6 the value changed after the approval -> STALE, closed, STALE event, requester told; gold keeps the SAP value';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A6 stale: ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' ' + ISNULL(@a_msg, N''); END

    /* ---- A7 NOT_ELIGIBLE --------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'SYN-FXT-M7';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900015, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r7 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @r7, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @r7, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    UPDATE dev.gold_equipment SET sap_sync_status = N'NotInSAP' WHERE atlas_equipment_id = -900015;
    EXEC app.usp_request_apply_approved @request_id = @r7, @actor = @u_acc, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF @a_out = N'NOT_ELIGIBLE' AND @a_ns = N'APPROVED'
       AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r7 AND request_status = N'APPROVED' AND closed_at_utc IS NULL)
       AND EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r7 AND event_type = N'APPLY_FAILED' AND status_to = N'APPROVED')
        PRINT 'OK   A7 the object left SAP -> NOT_ELIGIBLE: still APPROVED, event APPLY_FAILED (the decision is not undone)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A7 not eligible: ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' ' + ISNULL(@a_msg, N''); END

    /* ---- A8 class addition -------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SET @code = N'F:EQUIP_CLASS'; SET @nv = N'FXT_EXTRA';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900016, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @r8 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @r8, @actor = @u_admin, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r8 AND target_table = N'equipment_class' AND change_action = N'ADD_CLASS'
               AND class_name = N'FXT_EXTRA' AND new_value = N'FXT_EXTRA' AND old_value IS NULL)
       AND @a_out = N'APPLIED' AND @a_ns = N'APPLIED'
       AND EXISTS (SELECT 1 FROM app.vw_gold_equipment_class WHERE atlas_equipment_id = -900016 AND equip_class = N'FXT_EXTRA')
        PRINT 'OK   A8 a class addition: class_name = new_value = the class, old_value NULL (H-05); applied in gold';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A8 class addition: ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' ' + ISNULL(@a_msg, N''); END

    /* ---- A9 bulk and the batch budget --------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'SYN-FXT-M9A';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900017, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r9a OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    SET @nv = N'SYN-FXT-M9B';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900018, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r9b OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    DECLARE @list nvarchar(100) = CAST(@r9a AS nvarchar(20)) + N',' + CAST(@r9b AS nvarchar(20));
    INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_resp, @decision = @approve;
    IF EXISTS (SELECT 1 FROM @bulk WHERE outcome <> N'DECIDED' OR needs_apply <> 0) SET @txt += N' first-stage bulk wrong;';
    DELETE FROM @bulk;
    INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_acc, @decision = @approve;
    IF (SELECT COUNT(*) FROM @bulk WHERE outcome = N'DECIDED' AND new_status = N'APPROVED' AND needs_apply = 1) <> 2 SET @txt += N' final bulk did not return needs_apply = 1 for both;';
    DECLARE @b0 int = 0, @b120 int = 120;
    INSERT INTO @batch EXEC app.usp_request_apply_approved_batch @request_ids = @list, @actor = @u_acc, @budget_seconds = @b0;
    IF (SELECT COUNT(*) FROM @batch WHERE outcome = N'DEFERRED' AND new_status = N'APPROVED') <> 2
       OR (SELECT COUNT(*) FROM app.change_request WHERE request_id IN (@r9a, @r9b) AND request_status = N'APPROVED') <> 2
        SET @txt += N' budget 0 did not defer both;';
    DELETE FROM @batch;
    INSERT INTO @batch EXEC app.usp_request_apply_approved_batch @request_ids = @list, @actor = @u_acc, @budget_seconds = @b120;
    IF (SELECT COUNT(*) FROM @batch WHERE outcome = N'APPLIED' AND new_status = N'APPLIED' AND build_run_id IS NOT NULL) <> 2
        SET @txt += N' the batch did not apply both;';
    IF @txt = N'' PRINT 'OK   A9 bulk approve returns needs_apply; the batch defers when the budget is spent (still APPROVED) and applies within it';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A9' + @txt; END

    /* ---- A10 the real build is never called inside a transaction ------------------------------------------------------ */
    SET @checks += 1;
    UPDATE app.app_setting SET setting_value = N'GOLD' WHERE setting_key = N'GOLD_SOURCE';
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;   -- outside a test session the setting counts
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_request_apply_approved @request_id = @r7, @actor = @u_acc, @emit_result = @zero, @o_outcome = @a_out OUTPUT;
    END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    IF @err = 50185 AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r7 AND request_status = N'APPROVED')
        PRINT 'OK   A10 GOLD_SOURCE = GOLD inside an open transaction -> 50185 (the real build is never called there)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A10 gave ' + CAST(@err AS varchar(12)) + ', expected 50185'; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- A2 append-only: four refusals, each in its own rolled-back transaction ----------------------------------------
       Each transaction inserts one synthetic contract row (request id -900201, the foreign key to app.change_request
       switched off inside the transaction), tries one forbidden statement, notes the error and whether the row is still
       there, and rolls back whatever state the trigger left. */
    SET @checks += 1; SET @txt = N'';
    DECLARE @k int = 1, @kept int;
    WHILE @k <= 4
    BEGIN
        SELECT @err = 0, @kept = NULL;
        BEGIN TRY
            BEGIN TRANSACTION;
            EXEC (N'ALTER TABLE app.approved_change NOCHECK CONSTRAINT fk_approved_change_request;');
            INSERT INTO app.approved_change (change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                                             change_action, old_value, new_value, approved_by, approved_at_utc)
            VALUES (-900201, N'EQUIPMENT', -900011, N'equipment', N'manufacturer', NULL, NULL, N'SET', N'A', N'B', N'ta.approver@example.test', SYSUTCDATETIME());
            INSERT INTO app.approved_change_value (change_request_id, seq, target_table, column_name, class_name, characteristic_name, change_action, new_value)
            VALUES (-900201, 1, N'equipment', N'manufacturer', NULL, NULL, N'SET', N'B');
            BEGIN TRY
                IF @k = 1 UPDATE app.approved_change SET new_value = N'TAMPERED' WHERE change_request_id = -900201;
                IF @k = 2 DELETE FROM app.approved_change_value WHERE change_request_id = -900201;
                IF @k = 3 UPDATE app.approved_change_value SET new_value = N'TAMPERED' WHERE change_request_id = -900201;
                IF @k = 4 DELETE FROM app.approved_change WHERE change_request_id = -900201;
            END TRY
            BEGIN CATCH
                SET @err = ERROR_NUMBER();
            END CATCH;
            IF XACT_STATE() = 1
                SELECT @kept = (SELECT COUNT(*) FROM app.approved_change WHERE change_request_id = -900201 AND new_value = N'B')
                             + (SELECT COUNT(*) FROM app.approved_change_value WHERE change_request_id = -900201 AND new_value = N'B');
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            SET @err = ERROR_NUMBER();
        END CATCH;
        IF @err <> 50901 OR (@kept IS NOT NULL AND @kept <> 2)
            SET @txt += N' statement ' + CAST(@k AS nvarchar(2)) + N' gave ' + CAST(@err AS nvarchar(12)) + N', rows kept ' + ISNULL(CAST(@kept AS nvarchar(3)), N'(transaction ended)') + N';';
        SET @k += 1;
    END
    IF @txt = N'' PRINT 'OK   A2 app.approved_change and app.approved_change_value refuse UPDATE and DELETE (50901); rows unchanged';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A2' + @txt; END

    /* ---- A11 nothing left ------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.approved_change WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'ta.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'GOLD_SOURCE' AND setting_value = N'GOLD')
       AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
        PRINT 'OK   A11 the rollback left nothing behind (GOLD_SOURCE is DEV again)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A11 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_apply_approved stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_apply_approved RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_apply_approved RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
