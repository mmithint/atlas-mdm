/* =====================================================================
   t_gold_admin.sql          MIG-4 test: the admin procedures behind getGoldStatus, retryApply and simulateGoldEvent
                             (FINAL_PLAN_2.0/04 MIG-4 items 2 and 2a)
   Objects: app.usp_gold_status, app.usp_request_retry_apply, app.usp_gold_simulate_event (spike support, dropped in APP-10).
   Fixture mode: session flag, fixture REQUESTS, ONE TRANSACTION ROLLED BACK; flag reset at the end and on error.
   Final line: `t_gold_admin RESULT: ...`

   G1  gold status: a person who is not an admin -> 50250; an admin gets DEV, the 20 first-level views, counts
   G2  retry apply: not an admin -> 50250; an admin applies an APPROVED request (APPLIED); again -> 50182
   G3  simulate: not an admin -> 50250; an admin writes SUBMITTED for an applied request, and SAP_DATA_CHANGED for an open
       one (target taken from the request); an unknown request -> 50252; GOLD_SOURCE = GOLD -> 50251
   G4  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_gold_admin wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_gold_status', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_retry_apply', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_gold_simulate_event', N'P') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_gold_admin run mig4_1 first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int;
DECLARE @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_gold_admin', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400), @aid int;
DECLARE @u_admin nvarchar(256) = N'tg.admin@example.test', @u_other nvarchar(256) = N'tg.other@example.test';
DECLARE @g1 bigint, @g2 bigint, @gone bigint = 999999999999;
DECLARE @src nvarchar(4), @mir int, @gold int, @pend int, @wait int;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @ev bigint, @run int, @et nvarchar(24), @sv nvarchar(400);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000061a1', @u_admin, N'TG admin', 1, N'test:t_gold_admin'),
        (N'00000000-0000-4000-8000-0000000061a2', @u_other, N'TG other', 1, N'test:t_gold_admin');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TG admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- G1 gold status ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_status @actor_email = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_gold_status @actor_email = @u_admin, @emit_result = @zero, @o_gold_source = @src OUTPUT, @o_l1_on_mirror = @mir OUTPUT,
         @o_l1_on_gold = @gold OUTPUT, @o_pending_events = @pend OUTPUT, @o_approved_not_applied = @wait OUTPUT;
    IF @src <> N'DEV' OR @mir + @gold <> 20 OR @pend IS NULL OR @wait IS NULL
        SET @txt += N' the admin got source ' + ISNULL(@src, N'NULL') + N', views ' + ISNULL(CAST(@mir AS nvarchar(12)), N'NULL') + N' + ' + ISNULL(CAST(@gold AS nvarchar(12)), N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   G1 gold status: a non-admin -> 50250; an admin gets DEV, 20 first-level views (' + CAST(@mir AS varchar(12)) + ' on the mirror), counts';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G1' + @txt; END

    /* ---- G2 retry apply ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @nv = N'SYN FXT MFR G2', @aid = -900011;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @g1 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    EXEC app.usp_request_decide @request_id = @g1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @g1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    IF @ns <> N'APPROVED' SET @txt += N' setup: the request is ' + ISNULL(@ns, N'NULL') + N', not APPROVED;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @g1, @actor_email = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_request_retry_apply @request_id = @g1, @actor_email = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
    IF @a_out <> N'APPLIED' OR @a_ns <> N'APPLIED' SET @txt += N' the admin''s retry gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @g1, @actor_email = @u_admin, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50182 SET @txt += N' a second retry gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   G2 retry apply: a non-admin -> 50250; an admin applies an APPROVED request (APPLIED); again -> 50182';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G2' + @txt; END

    /* ---- G3 simulate -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @et = N'SUBMITTED', @sv = NULL;
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_simulate_event @actor_email = @u_other, @request_id = @g1, @event_type = @et, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_gold_simulate_event @actor_email = @u_admin, @request_id = @g1, @event_type = @et, @sap_value = @sv, @emit_result = @zero, @o_event_id = @ev OUTPUT, @o_build_run_id = @run OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE event_id = @ev AND event_type = N'SUBMITTED' AND change_request_id = @g1)
        SET @txt += N' no SUBMITTED event for the applied request;';
    -- an open request: SAP changed its target
    SELECT @nv = N'SYN FXT MFR G3', @aid = -900012;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @g2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    SELECT @et = N'SAP_DATA_CHANGED', @sv = N'SYN SAP MFR G3';
    EXEC app.usp_gold_simulate_event @actor_email = @u_admin, @request_id = @g2, @event_type = @et, @sap_value = @sv, @emit_result = @zero, @o_event_id = @ev OUTPUT, @o_build_run_id = @run OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE event_id = @ev AND event_type = N'SAP_DATA_CHANGED' AND change_request_id IS NULL
                   AND atlas_entity_id = -900012 AND target_table = N'equipment' AND column_name = N'manufacturer' AND new_value = N'SYN SAP MFR G3')
        SET @txt += N' no SAP_DATA_CHANGED event on the open request''s target;';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_simulate_event @actor_email = @u_admin, @request_id = @gone, @event_type = @et, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50252 SET @txt += N' an unknown request gave ' + CAST(@err AS nvarchar(12)) + N';';
    UPDATE app.app_setting SET setting_value = N'GOLD' WHERE setting_key = N'GOLD_SOURCE';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_simulate_event @actor_email = @u_admin, @request_id = @g1, @event_type = @et, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    UPDATE app.app_setting SET setting_value = N'DEV' WHERE setting_key = N'GOLD_SOURCE';
    IF @err <> 50251 SET @txt += N' GOLD_SOURCE = GOLD gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   G3 simulate: a non-admin -> 50250; SUBMITTED for an applied request; SAP_DATA_CHANGED on an open request''s target; unknown request -> 50252; on real gold -> 50251';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G3' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- G4 nothing left --------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tg.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'GOLD_SOURCE' AND setting_value = N'GOLD')
        PRINT 'OK   G4 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G4 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_gold_admin stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_gold_admin RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_gold_admin RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
