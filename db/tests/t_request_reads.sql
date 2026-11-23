/* =====================================================================
   t_request_reads.sql       APP-4 test, MIG-3 rewrite (moved from MIG-2: it tests the read procedures MIG-3 rewrites)
   Objects: app.usp_request_queue (seven tabs, filters), app.usp_request_detail (eight sets), app.usp_equipment_requests,
            app.usp_notification_list.
   Fixture mode: session flag, fixture REQUESTS, own people and requests, ONE TRANSACTION ROLLED BACK. Counts that depend
   on what is already in the database are compared as differences to a baseline.
   Final line: `t_request_reads RESULT: ...`

   Q1  the responsible member's RESPONSIBLE tab lists a new request (+1 against the baseline) with can_approve = 1; an
       outsider's does not; MY_REQUESTS lists it for the requester
   Q2  after the final approval and the apply: IN_SAP_FLOW holds it with sap_status PendingSAP; the SAP_STATUS and TARGET
       facets offer it; the target filter and the heater filter keep it
   Q3  a NEEDS_VALUE request held by a group is in the RETURNED tab of a member of that group
   Q4  refusals: 50311 unknown tab, 50315 not a person, 50316 unknown population
   D1  request detail: the request row (apply outcome, approved value), the events incl. APPLIED with its build run, the
       route, the gold row (target value now, SAP value), six checks, the viewer row (can_retry_apply 0 once applied)
   D2  an unknown request -> 50301
   E1  requests of an equipment include the requests on its FLOC; requests of the FLOC only its own
   N1  the notification list shows the approver's message (unread)
   X   the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_reads wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_queue', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_detail', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_floc_detail', N'P') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_request_reads run mig3_1_reads first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @b int;
DECLARE @id bigint, @id2 bigint, @fid bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @a_run int;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @fl nvarchar(10) = N'FLOC', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_reads', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200), @nv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run', @rulesrc nvarchar(20) = N'BUSINESS_RULE';
DECLARE @u_req nvarchar(256) = N'tq.requester@example.test', @u_resp nvarchar(256) = N'tq.responsible@example.test', @u_acc nvarchar(256) = N'tq.accountable@example.test',
        @u_out nvarchar(256) = N'tq.outsider@example.test', @u_hold nvarchar(256) = N'tq.holder@example.test';
DECLARE @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64);
DECLARE @t_resp nvarchar(20) = N'RESPONSIBLE', @t_ret nvarchar(20) = N'RETURNED', @t_flow nvarchar(20) = N'IN_SAP_FLOW', @t_mine nvarchar(20) = N'MY_REQUESTS';
DECLARE @s1 tinyint = 1, @s2 tinyint = 2, @s3 tinyint = 3, @s4 tinyint = 4, @s5 tinyint = 5, @s6 tinyint = 6, @s7 tinyint = 7;
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @cnt TABLE (responsible_count int, accountable_count int, returned_count int, in_sap_flow_count int, closed_count int, rejected_count int, mine_count int);
DECLARE @fac TABLE (facet_kind nvarchar(14), facet_value nvarchar(200), facet_label nvarchar(100), n int);
DECLARE @hdr TABLE (request_id bigint);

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
        (N'00000000-0000-4000-8000-0000000027a1', @u_req,  N'TQ requester',   1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a2', @u_resp, N'TQ responsible', 1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a3', @u_acc,  N'TQ accountable', 1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a4', @u_out,  N'TQ outsider',    1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a5', @u_hold, N'TQ holder',      1, N'test:t_request_reads');
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
        (@rg, @u_resp, 1, N'test:t_request_reads'), (@ag, @u_acc, 1, N'test:t_request_reads'), (@rg2, @u_hold, 1, N'test:t_request_reads');
    INSERT INTO dev.rules_business_rule (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
                                         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc)
    VALUES (N'FXT_RULE_Q', 1, N'SYN FXT rule Q', N'Synthetic rule for t_request_reads', N'EQUIPMENT', N'ERROR', N'CREATE_REQUEST', N'SELECT 1',
            REPLICATE('0', 64), N'PUBLISHED', @rg2, @rg2, N'test', N'test:t_request_reads', SYSUTCDATETIME(), N'test:t_request_reads', SYSUTCDATETIME());

    /* ---- Q1 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @cnt EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @only_set = @s1;
    SELECT @b = responsible_count FROM @cnt; DELETE FROM @cnt;
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TQ MFR';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    INSERT INTO @cnt EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @only_set = @s1;
    IF (SELECT responsible_count FROM @cnt) <> @b + 1 SET @txt += N' the responsible count did not grow by 1;';
    DELETE FROM @cnt;
    SELECT TOP (0) q.*, CAST(0 AS bit) AS can_approve INTO #rows FROM app.vw_request_queue AS q;
    INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @page_size = 100, @only_set = @s3;
    IF NOT EXISTS (SELECT 1 FROM #rows WHERE request_id = @id AND can_approve = 1) SET @txt += N' the row is not in the responsible tab with can_approve 1;';
    DELETE FROM #rows;
    INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_resp, @page_size = 100, @only_set = @s3;
    IF EXISTS (SELECT 1 FROM #rows WHERE request_id = @id) SET @txt += N' an outsider sees it in the responsible tab;';
    DELETE FROM #rows;
    INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_req, @tab = @t_mine, @page_size = 100, @only_set = @s3;
    IF NOT EXISTS (SELECT 1 FROM #rows WHERE request_id = @id AND can_approve = 0) SET @txt += N' not in the requester''s MY_REQUESTS;';
    IF @txt = N'' PRINT 'OK   Q1 RESPONSIBLE tab: +1, can_approve for the member, not shown to an outsider; MY_REQUESTS for the requester';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q1' + @txt; END

    /* ---- Q2 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @id, @actor = @u_acc, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT;
    DELETE FROM #rows;
    DECLARE @tk nvarchar(200) = N'equipment|manufacturer|', @heater nvarchar(10) = N'HEATER', @pend nvarchar(12) = N'PendingSAP';
    INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_flow, @target = @tk, @population = @heater, @sap_status = @pend, @page_size = 100, @only_set = @s3;
    IF NOT EXISTS (SELECT 1 FROM #rows WHERE request_id = @id AND request_status = N'APPLIED' AND sap_status = N'PendingSAP' AND status_group = N'IN_FLIGHT')
        SET @txt += N' not in IN_SAP_FLOW with PendingSAP under the target, heater and SAP-status filters;';
    INSERT INTO @fac EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_flow, @only_set = @s4;
    IF NOT EXISTS (SELECT 1 FROM @fac WHERE facet_kind = N'SAP_STATUS' AND facet_value = N'PendingSAP')
       OR NOT EXISTS (SELECT 1 FROM @fac WHERE facet_kind = N'TARGET' AND facet_value = @tk AND facet_label = N'Manufacturer')
        SET @txt += N' the facets do not offer the SAP status and the target;';
    IF @txt = N'' PRINT 'OK   Q2 after the apply: IN_SAP_FLOW with PendingSAP (open to all); target, heater and SAP-status filters; facets';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q2' + @txt; END

    /* ---- Q3 ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @rid_rule nvarchar(64) = N'FXT_RULE_Q', @rver int = 1;
    SET @code = N'F:SERIAL_NUMBER';
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @null_v,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @emit_result = @zero,
         @o_request_id = @id2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    DELETE FROM #rows;
    INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_hold, @tab = @t_ret, @page_size = 100, @only_set = @s3;
    IF EXISTS (SELECT 1 FROM #rows WHERE request_id = @id2 AND request_status = N'NEEDS_VALUE')
        PRINT 'OK   Q3 a NEEDS_VALUE request held by a group is in the RETURNED tab of a member';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q3 the NEEDS_VALUE request is not in the holder''s RETURNED tab'; END

    /* ---- Q4 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @badtab nvarchar(20) = N'APPROVED', @badpop nvarchar(10) = N'PUMPS', @sys nvarchar(256) = N'system:x';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @badtab; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50311 SET @txt += N' old tab APPROVED gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @sys, @tab = @t_resp; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50315 SET @txt += N' system actor gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @population = @badpop; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50316 SET @txt += N' bad population gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   Q4 refusals 50311 (APPROVED is no longer a tab), 50315, 50316';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q4' + @txt; END

    /* ---- D1 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT TOP (0) * INTO #det FROM app.vw_request_detail;
    INSERT INTO #det EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s1;
    IF NOT EXISTS (SELECT 1 FROM #det WHERE request_id = @id AND apply_outcome = N'APPLIED' AND approved_value = N'TQ MFR' AND applied_build_run_id = @a_run)
        SET @txt += N' set 1;';
    DECLARE @ev TABLE (event_id bigint, event_type nvarchar(24), approval_stage nvarchar(12), actor nvarchar(256), actor_group nvarchar(64), occurred_at_utc datetime2(3),
                       comments nvarchar(1000), status_from nvarchar(24), status_to nvarchar(24), gold_build_run_id int, gold_event_id bigint,
                       decided_as nvarchar(12), same_person_both_stages bit, returned_to nvarchar(256));
    INSERT INTO @ev EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s2;
    IF (SELECT COUNT(*) FROM @ev) <> 4 OR NOT EXISTS (SELECT 1 FROM @ev WHERE event_type = N'APPLIED' AND gold_build_run_id = @a_run)
        SET @txt += N' set 2 (4 events incl. APPLIED with its build run);';
    DECLARE @ro TABLE (route_id int, entity_type nvarchar(10), request_action nvarchar(10), field_or_characteristic nvarchar(64), class_scope nvarchar(10),
                       responsible_role nvarchar(64), accountable_role nvarchar(64));
    INSERT INTO @ro EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s4;
    IF NOT EXISTS (SELECT 1 FROM @ro) SET @txt += N' set 4 (route);';
    DECLARE @gd TABLE (entity_type nvarchar(10), atlas_entity_id int, equipment_number bigint, description nvarchar(40), equipment_tag_number nvarchar(25),
                       functional_location nvarchar(40), profit_center_name nvarchar(40), primary_class nvarchar(20), sap_sync_status nvarchar(12),
                       target_current_value nvarchar(400), target_unit nvarchar(20), sap_value_current nvarchar(400));
    INSERT INTO @gd EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s5;
    IF NOT EXISTS (SELECT 1 FROM @gd WHERE atlas_entity_id = -900011 AND target_current_value = N'TQ MFR' AND sap_value_current = N'SYN FXT MFR' AND equipment_tag_number = N'SYN-FXT-TAG900011')
        SET @txt += N' set 5 (gold now: target value, SAP value);';
    DECLARE @ck TABLE (check_order int, check_code nvarchar(40), check_status nvarchar(12), message nvarchar(400), checked_at_utc datetime2(3));
    INSERT INTO @ck EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s6;
    IF (SELECT COUNT(*) FROM @ck) <> 6 SET @txt += N' set 6 (six checks);';
    DECLARE @vw TABLE (can_decide bit, decide_blocked_reason nvarchar(400), can_approve bit, approve_blocked_reason nvarchar(400), can_resubmit bit,
                       can_provide_value bit, can_cancel bit, can_retry_apply bit, return_to_type nvarchar(10), return_to nvarchar(256),
                       return_to_label nvarchar(256), stage nvarchar(12), decided_as nvarchar(12));
    INSERT INTO @vw EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s7;
    IF NOT EXISTS (SELECT 1 FROM @vw WHERE can_decide = 0 AND can_cancel = 0 AND can_retry_apply = 0) SET @txt += N' set 7 (viewer);';
    IF @txt = N'' PRINT 'OK   D1 request detail: row (apply outcome, approved value), events with the build run, route, gold now + SAP value, six checks, viewer';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL D1' + @txt; END

    /* ---- D2 ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @nope bigint = -1;
    SET @err = 0; BEGIN TRY EXEC app.usp_request_detail @request_id = @nope, @actor_email = @u_acc; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err = 50301 PRINT 'OK   D2 an unknown request -> 50301';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL D2 gave ' + CAST(@err AS varchar(12)); END

    /* ---- E1 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @admin nvarchar(256) = N'tq.admin@example.test';
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
    VALUES (N'00000000-0000-4000-8000-0000000027a6', @admin, N'TQ admin', 1, N'test:t_request_reads');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @admin, N'TQ admin', N'Admin', N'ALL_ORCM', NULL, 1);
    SET @code = N'F:FLOC_CLASS'; SET @nv = N'FXT_YARD';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @fl, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @admin, @emit_result = @zero, @o_request_id = @fid OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    DECLARE @er TABLE (request_id bigint, request_ref nvarchar(12), request_status nvarchar(24), status_group nvarchar(14), is_open bit, entity_type nvarchar(10),
                       atlas_entity_id int, functional_location nvarchar(40), field_code nvarchar(64), target_label nvarchar(100), target_key nvarchar(200),
                       source_label nvarchar(120), sap_status nvarchar(12), requested_at_utc datetime2(3), other_open_requests_same_target int);
    DECLARE @e_id int = -900011;
    INSERT INTO @er EXEC app.usp_equipment_requests @entity_type = @eq, @atlas_entity_id = @e_id, @only_set = @s2;
    IF NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @id) OR NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @fid)
        SET @txt += N' the equipment''s list lacks its own request or its FLOC''s;';
    DELETE FROM @er;
    INSERT INTO @er EXEC app.usp_equipment_requests @entity_type = @fl, @atlas_entity_id = @e_id, @only_set = @s2;
    IF NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @fid) OR EXISTS (SELECT 1 FROM @er WHERE request_id = @id)
        SET @txt += N' the FLOC''s list is wrong;';
    IF @txt = N'' PRINT 'OK   E1 requests of an equipment include its FLOC''s; the FLOC''s list only its own';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + @txt; END

    /* ---- N1 ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @nl TABLE (notification_id bigint, topic nvarchar(30), request_id bigint, request_ref nvarchar(12), title nvarchar(200), body nvarchar(1000),
                       created_at_utc datetime2(3), is_read bit);
    DECLARE @lim int = 50;
    INSERT INTO @nl EXEC app.usp_notification_list @actor_email = @u_resp, @limit = @lim, @only_set = @s2;
    IF EXISTS (SELECT 1 FROM @nl WHERE request_id = @id AND topic = N'REQUEST_PENDING_RESPONSIBLE' AND is_read = 0)
        PRINT 'OK   N1 the notification list shows the approver''s unread message';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL N1 the approver''s notification is missing'; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tq.%@example.test')
        PRINT 'OK   X  the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL X  rows of the test are still there'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_request_reads stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0 PRINT 't_request_reads RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE PRINT 't_request_reads RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
