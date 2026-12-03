/* =====================================================================
   t_request_reads.sql       The request read procedures on the data engineer's seed (MIG-9; PLAN_3.0/03 section 3.2
                             "Tests run on the seed", D-93)
   Objects: app.usp_request_queue (seven tabs, filters, facets), app.usp_request_detail (eight sets),
            app.usp_equipment_requests, app.usp_notification_list.
   ONE TRANSACTION ROLLED BACK (also on error). Never writes the data engineer's schemas. Finds a seed heater at run time
   whose first plain text target routes to two different, real groups; makes its own people (@example.test) in those
   groups, with an approver role scoped to the heater's profit centre; a synthetic DRAFT rule (through the app's own
   app.usp_rule_save_draft, rolled back) for the NEEDS_VALUE case. Counts that depend on what is already in the database
   are compared as differences to a baseline. Prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   value, a name, an equipment number, a group or a profit centre. Final line: `t_request_reads RESULT: ...`

   Q1  the responsible member's RESPONSIBLE tab lists a new request (+1 against the baseline) with can_approve = 1; an
       outsider's does not; MY_REQUESTS lists it for the requester
   Q2  after the final approval (waiting for gold): IN_SAP_FLOW holds it (APPROVED, IN_FLIGHT, no SAP status yet) for
       anybody; the target and heater filters keep it, a PendingSAP filter does not; the TARGET facet offers it
   Q3  a NEEDS_VALUE request held by a group is in the RETURNED tab of a member of that group
   Q4  refusals: 50311 unknown tab, 50315 not a person, 50316 unknown population
   D1  request detail of the approved request: the row (APPROVED, no apply outcome, no build run), three events, the
       route, the object now (target value = the old value, Tech ID = gold's, no SAP value), seven checks NOT_CHECKED, the
       viewer row; D-95 (new): for an admin, can_retry_apply = 0 with retry_apply_blocked_reason while no build is
       connected (1 and no reason when one is)
   D2  an unknown request -> 50301
   E1  requests of an equipment include the requests on its FLOC; requests of the FLOC only its own
   N1  the notification list shows the approver's message (unread)
   X   the rollback left nothing behind
   Dropped from the fixture version: APPLIED / PendingSAP rows, the APPLIED event with its build run and gold's SAP value
   (no build is connected, D-60, D-90; they come back when his build lands).
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_reads wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_queue', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_detail', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_equipment_requests', N'P') IS NULL OR OBJECT_ID(N'app.usp_rule_save_draft', N'P') IS NULL
   OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL OR COL_LENGTH(N'app.change_request', N'target_key') IS NULL
BEGIN
    PRINT 'FAIL t_request_reads run mig9_1 and mig9_2 first. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'tempdb..#rows') IS NOT NULL DROP TABLE #rows;
IF OBJECT_ID(N'tempdb..#det') IS NOT NULL DROP TABLE #det;

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @b int;
DECLARE @id bigint, @id2 bigint, @fid bigint, @eid bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64),
        @ns nvarchar(24), @na bit, @zero bit = 0, @one bit = 1;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @build nvarchar(128);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @fl nvarchar(10) = N'FLOC', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_reads',
        @approve nvarchar(10) = N'APPROVE', @upd nvarchar(10) = N'UPDATE';
DECLARE @nv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run', @rulesrc nvarchar(20) = N'BUSINESS_RULE';
DECLARE @u_req nvarchar(256) = N'tq.requester@example.test', @u_resp nvarchar(256) = N'tq.responsible@example.test',
        @u_acc nvarchar(256) = N'tq.accountable@example.test', @u_out nvarchar(256) = N'tq.outsider@example.test',
        @u_hold nvarchar(256) = N'tq.holder@example.test', @u_admin nvarchar(256) = N'tq.admin@example.test';
DECLARE @t_resp nvarchar(20) = N'RESPONSIBLE', @t_ret nvarchar(20) = N'RETURNED', @t_flow nvarchar(20) = N'IN_SAP_FLOW', @t_mine nvarchar(20) = N'MY_REQUESTS';
DECLARE @s1 tinyint = 1, @s2 tinyint = 2, @s3 tinyint = 3, @s4 tinyint = 4, @s5 tinyint = 5, @s6 tinyint = 6, @s7 tinyint = 7;
DECLARE @aid int, @c1 nvarchar(200), @pc nvarchar(40), @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64), @rrole nvarchar(64), @hold nvarchar(64),
        @appr_role nvarchar(64), @asg int;
DECLARE @i int = 1, @cnt int, @try int, @t_code nvarchar(200), @t_field nvarchar(64), @t_rcls nvarchar(20), @t_chr nvarchar(30),
        @t_col nvarchar(128), @t_pc nvarchar(40), @r_rg nvarchar(64), @r_ag nvarchar(64), @r_role nvarchar(64);
DECLARE @rule nvarchar(64) = N'SYN_TQ_RULE', @rver int, @rst nvarchar(10), @rname nvarchar(200) = N'SYN rule of t_request_reads',
        @rdesc nvarchar(2000) = N'Synthetic draft rule, rolled back', @sev nvarchar(5) = N'ERROR', @mode nvarchar(14) = N'CREATE_REQUEST',
        @rq nvarchar(max) = N'SELECT 1 AS synthetic', @rcls nvarchar(4000) = N'["*"]',
        @hash char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'SYN t_request_reads Q3'), 2);
DECLARE @pre TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @cnt_t TABLE (responsible_count int, accountable_count int, returned_count int, in_sap_flow_count int, closed_count int, rejected_count int, mine_count int);
DECLARE @fac TABLE (facet_kind nvarchar(14), facet_value nvarchar(200), facet_label nvarchar(100), n int);
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);
SELECT @build = g.build_procedure FROM app.fn_gold_source() AS g;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- setup: people, a routed seed heater ------------------------------------------------------------------- */
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000027a1', @u_req,   N'TQ requester',   1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a2', @u_resp,  N'TQ responsible', 1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a3', @u_acc,   N'TQ accountable', 1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a4', @u_out,   N'TQ outsider',    1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a5', @u_hold,  N'TQ holder',      1, N'test:t_request_reads'),
        (N'00000000-0000-4000-8000-0000000027a6', @u_admin, N'TQ admin',       1, N'test:t_request_reads');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TQ admin', N'Admin', N'ALL_ORCM', NULL, 1);

    SELECT TOP (1) @appr_role = ro.role_name FROM app.role AS ro
    WHERE ro.is_active = 1 AND ro.can_responsible_approve = 1 AND ro.can_accountable_approve = 1 AND ro.can_manage_admin = 0
    ORDER BY ro.role_name;

    INSERT INTO @pre (aid)
    SELECT TOP (50) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND NULLIF(e.profit_center_name, N'') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = s.atlas_equipment_id)
    ORDER BY s.atlas_equipment_id;
    SET @cnt = (SELECT COUNT(*) FROM @pre);
    WHILE @i <= @cnt AND @aid IS NULL AND @appr_role IS NOT NULL
    BEGIN
        SELECT @try = p.aid FROM @pre AS p WHERE p.seq = @i;
        SET @t_code = NULL;
        SELECT TOP (1) @t_code = t.target_code, @t_field = t.field_code, @t_rcls = t.routing_class, @t_chr = t.characteristic_name, @t_col = t.column_name
        FROM app.fn_request_targets(N'EQUIPMENT', @try) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
        ORDER BY t.display_order, t.target_code;
        IF @t_code IS NOT NULL
        BEGIN
            SELECT @t_pc = e.profit_center_name FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @try;
            DELETE FROM @route;
            INSERT INTO @route EXEC app.usp_route_resolve @entity_type = @eq, @request_action = @upd, @profit_center_name = @t_pc,
                 @field_code = @t_field, @class_code = @t_rcls, @characteristic_name = @t_chr, @column_name = @t_col;
            SELECT @r_rg = r.responsible_group, @r_ag = r.accountable_group, @r_role = r.responsible_role FROM @route AS r;
            IF @r_rg <> N'UNROUTED' AND @r_ag <> N'UNROUTED' AND @r_rg <> @r_ag
               AND EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @r_rg AND g.is_active = 1)
               AND EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @r_ag AND g.is_active = 1)
                SELECT @aid = @try, @c1 = @t_code, @pc = @t_pc, @rg = @r_rg, @ag = @r_ag, @rrole = @r_role;
        END
        SET @i += 1;
    END

    IF @aid IS NULL
    BEGIN
        SET @checks += 7; SET @skips += 7;
        PRINT 'SKIP Q1 Q2 Q3 D1 D2 E1 N1 no heater without requests has a plain text target routed to two different groups'
              + CASE WHEN @appr_role IS NULL THEN ' (no active non-admin role may approve both stages)' ELSE '' END + '; Q4 still runs';
    END
    ELSE
    BEGIN
        INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
            (@rg, @u_resp, 1, N'test:t_request_reads'), (@ag, @u_acc, 1, N'test:t_request_reads');
        -- the approver role, scoped to the heater's profit centre (app.fn_stage_eligibility: flag and scope on one assignment)
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_resp, N'TQ responsible', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_acc, N'TQ accountable', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        -- another group (another region's responsible group if there is one) for the rule's resolution group
        SELECT TOP (1) @rg2 = g.group_key
        FROM (SELECT DISTINCT s.profit_center_name FROM app.principal_role_assignment_scope AS s) AS p
        CROSS APPLY app.fn_group_for_role(@rrole, p.profit_center_name) AS g
        JOIN app.security_group AS sg ON sg.group_key = g.group_key AND sg.is_active = 1
        WHERE g.group_key NOT IN (@rg, @ag)
        ORDER BY g.group_key;
        IF @rg2 IS NULL
            SELECT TOP (1) @rg2 = sg.group_key FROM app.security_group AS sg WHERE sg.is_active = 1 AND sg.group_key NOT IN (@rg, @ag) ORDER BY sg.group_key;

        /* ---- Q1 ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @cnt_t EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @only_set = @s1;
        SELECT @b = responsible_count FROM @cnt_t; DELETE FROM @cnt_t;
        SET @nv = N'SYN-Q1';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL INSERT INTO @mine VALUES (@id);
        IF ISNULL(@out, N'') <> N'CREATED' OR ISNULL(@rgo, N'') <> @rg OR ISNULL(@ago, N'') <> @ag SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N' or other groups than the route;';
        INSERT INTO @cnt_t EXEC app.usp_request_queue @actor_email = @u_resp, @tab = @t_resp, @only_set = @s1;
        SELECT @n = responsible_count FROM @cnt_t; DELETE FROM @cnt_t;
        IF @n <> @b + 1 SET @txt += N' the responsible count grew by ' + CAST(@n - @b AS nvarchar(12)) + N', not 1;';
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
        IF ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' the two approvals gave ' + ISNULL(@ns, N'NULL') + N';';
        IF @build IS NULL
        BEGIN
            EXEC app.usp_request_apply_approved @request_id = @id, @actor = @u_acc, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
            IF ISNULL(@a_out, N'') <> N'WAITING' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' (expected WAITING);';
        END
        ELSE PRINT 'INFO Q2 a build is connected (BUILD_SOURCE = DE): the apply is not called inside the test transaction';
        DECLARE @tk nvarchar(200) = (SELECT r.target_key FROM app.change_request AS r WHERE r.request_id = @id);
        DECLARE @tl nvarchar(100) = (SELECT r.target_label FROM app.change_request AS r WHERE r.request_id = @id);
        DECLARE @heater nvarchar(10) = N'HEATER', @pend nvarchar(12) = N'PendingSAP';
        DELETE FROM #rows;
        INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_flow, @target = @tk, @population = @heater, @page_size = 100, @only_set = @s3;
        IF NOT EXISTS (SELECT 1 FROM #rows WHERE request_id = @id AND request_status = N'APPROVED' AND status_group = N'IN_FLIGHT' AND sap_status IS NULL)
            SET @txt += N' not in IN_SAP_FLOW (APPROVED, IN_FLIGHT, no SAP status) under the target and heater filters;';
        DELETE FROM #rows;
        INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_flow, @target = @tk, @sap_status = @pend, @page_size = 100, @only_set = @s3;
        IF EXISTS (SELECT 1 FROM #rows WHERE request_id = @id) SET @txt += N' the PendingSAP filter keeps a request gold does not hold yet;';
        INSERT INTO @fac EXEC app.usp_request_queue @actor_email = @u_out, @tab = @t_flow, @only_set = @s4;
        IF NOT EXISTS (SELECT 1 FROM @fac WHERE facet_kind = N'TARGET' AND facet_value = @tk AND facet_label = @tl AND n >= 1)
            SET @txt += N' the TARGET facet does not offer it;';
        IF @txt = N'' PRINT 'OK   Q2 approved, waiting for gold: IN_SAP_FLOW (open to all) under the target and heater filters, not under PendingSAP; TARGET facet';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q2' + @txt; END

        /* ---- Q3 ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @hold = ISNULL(@rg2, @rg);
        BEGIN TRY
            EXEC app.usp_rule_save_draft @actor_email = @u_admin, @is_new = @one, @rule_id = @rule, @rule_name = @rname, @description = @rdesc,
                 @entity_type = @eq, @severity = @sev, @request_mode = @mode, @query_text = @rq, @owner_group = @rg, @resolution_group = @rg2,
                 @classes_json = @rcls, @change_reason = @why, @emit_result = @zero, @o_rule_version = @rver OUTPUT, @o_status = @rst OUTPUT;
        END TRY
        BEGIN CATCH
            IF XACT_STATE() = -1 THROW;
            SET @rver = NULL; SET @err = ERROR_NUMBER();
        END CATCH;
        IF @rver IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP Q3 the synthetic draft rule could not be saved (error ' + CAST(ISNULL(@err, 0) AS varchar(12)) + '; 50277 = RULES_SOURCE is RULES)';
        END
        ELSE
        BEGIN
            INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@hold, @u_hold, 1, N'test:t_request_reads');
            EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @null_v,
                 @reason = @why, @requested_by = @sysrule, @source_rule_id = @rule, @source_rule_version = @rver, @source_result_hash = @hash, @emit_result = @zero,
                 @o_request_id = @id2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id2 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id2) INSERT INTO @mine VALUES (@id2);
            DELETE FROM #rows;
            INSERT INTO #rows EXEC app.usp_request_queue @actor_email = @u_hold, @tab = @t_ret, @page_size = 100, @only_set = @s3;
            IF ISNULL(@out, N'') = N'NEEDS_VALUE_CREATED' AND EXISTS (SELECT 1 FROM #rows WHERE request_id = @id2 AND request_status = N'NEEDS_VALUE')
                PRINT 'OK   Q3 a NEEDS_VALUE request held by a group is in the RETURNED tab of a member';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q3 the rule request gave ' + ISNULL(@out, N'NULL') + ' or is not in the holder''s RETURNED tab'; END
        END
    END

    /* ---- Q4 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @badtab nvarchar(20) = N'APPROVED', @badpop nvarchar(10) = N'PUMPS', @sys nvarchar(256) = N'system:x';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @u_req, @tab = @badtab; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50311 SET @txt += N' old tab APPROVED gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @sys, @tab = @t_resp; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50315 SET @txt += N' system actor gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_request_queue @actor_email = @u_req, @tab = @t_resp, @population = @badpop; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50316 SET @txt += N' bad population gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   Q4 refusals 50311 (APPROVED is no longer a tab), 50315, 50316';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL Q4' + @txt; END

    IF @aid IS NOT NULL
    BEGIN
        /* ---- D1 ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT TOP (0) * INTO #det FROM app.vw_request_detail;
        INSERT INTO #det EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s1;
        IF NOT EXISTS (SELECT 1 FROM #det WHERE request_id = @id AND request_status = N'APPROVED' AND status_group = N'IN_FLIGHT' AND new_value = N'SYN-Q1'
                       AND apply_outcome IS NULL AND applied_build_run_id IS NULL AND approved_value IS NULL AND last_decision_by = @u_acc)
            SET @txt += N' set 1 (the request row);';
        DECLARE @ev TABLE (event_id bigint, event_type nvarchar(24), approval_stage nvarchar(12), actor nvarchar(256), actor_group nvarchar(64), occurred_at_utc datetime2(3),
                           comments nvarchar(1000), status_from nvarchar(24), status_to nvarchar(24), gold_build_run_id int, gold_event_id bigint,
                           decided_as nvarchar(12), same_person_both_stages bit, returned_to nvarchar(256));
        INSERT INTO @ev EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s2;
        SELECT @n = COUNT(*) FROM @ev;
        IF @n <> 3 OR EXISTS (SELECT 1 FROM @ev WHERE event_type IN (N'APPLIED', N'APPLY_FAILED'))
           OR NOT EXISTS (SELECT 1 FROM @ev WHERE event_type = N'ACCOUNTABLE_APPROVED' AND decided_as = N'GROUP_MEMBER' AND same_person_both_stages = 0)
            SET @txt += N' set 2 (' + CAST(@n AS nvarchar(5)) + N' events; expected CREATED and the two approvals as group members);';
        DECLARE @ro TABLE (route_id int, entity_type nvarchar(10), request_action nvarchar(10), field_or_characteristic nvarchar(64), class_scope nvarchar(10),
                           responsible_role nvarchar(64), accountable_role nvarchar(64));
        INSERT INTO @ro EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s4;
        IF NOT EXISTS (SELECT 1 FROM @ro) SET @txt += N' set 4 (route);';
        DECLARE @gd TABLE (entity_type nvarchar(10), atlas_entity_id int, equipment_number bigint, description nvarchar(40), equipment_tag_number nvarchar(25),
                           functional_location nvarchar(40), profit_center_name nvarchar(40), primary_class nvarchar(20), sap_sync_status nvarchar(12),
                           target_current_value nvarchar(400), target_unit nvarchar(20), sap_value_current nvarchar(400));
        INSERT INTO @gd EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s5;
        IF NOT EXISTS (SELECT 1 FROM @gd AS g
                       JOIN app.change_request AS r ON r.request_id = @id
                       JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = @aid
                       WHERE g.atlas_entity_id = @aid AND ISNULL(g.target_current_value, N'~') = ISNULL(r.old_value, N'~') AND g.sap_value_current IS NULL
                         AND ISNULL(g.equipment_tag_number, N'~') = ISNULL(CAST(e.equipment_tag_number AS nvarchar(25)), N'~'))
            SET @txt += N' set 5 (the object now: target value = the old value, Tech ID, no SAP value);';
        DECLARE @ck TABLE (check_order int, check_code nvarchar(40), check_status nvarchar(12), message nvarchar(400), checked_at_utc datetime2(3));
        INSERT INTO @ck EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s6;
        SELECT @n = COUNT(*) FROM @ck WHERE check_status = N'NOT_CHECKED';
        IF (SELECT COUNT(*) FROM @ck) <> 7 OR @n <> 7 SET @txt += N' set 6 (seven checks, NOT_CHECKED once approved);';
        -- set 7: retry_apply_blocked_reason follows can_retry_apply (MIG-9, D-95)
        DECLARE @vw TABLE (can_decide bit, decide_blocked_reason nvarchar(400), can_approve bit, approve_blocked_reason nvarchar(400), can_resubmit bit,
                           can_provide_value bit, can_cancel bit, can_retry_apply bit, retry_apply_blocked_reason nvarchar(200), return_to_type nvarchar(10),
                           return_to nvarchar(256), return_to_label nvarchar(256), stage nvarchar(12), decided_as nvarchar(12));
        INSERT INTO @vw EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_acc, @only_set = @s7;
        IF NOT EXISTS (SELECT 1 FROM @vw WHERE can_decide = 0 AND can_cancel = 0 AND can_retry_apply = 0 AND retry_apply_blocked_reason IS NULL AND stage IS NULL)
            SET @txt += N' set 7 (viewer: an approver on an approved request);';
        DELETE FROM @vw;
        INSERT INTO @vw EXEC app.usp_request_detail @request_id = @id, @actor_email = @u_admin, @only_set = @s7;
        IF @build IS NULL AND NOT EXISTS (SELECT 1 FROM @vw WHERE can_cancel = 0 AND can_retry_apply = 0 AND retry_apply_blocked_reason IS NOT NULL)
            SET @txt += N' set 7 (D-95: an admin, no build connected: Retry apply greyed out with a reason);';
        IF @build IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @vw WHERE can_cancel = 0 AND can_retry_apply = 1 AND retry_apply_blocked_reason IS NULL)
            SET @txt += N' set 7 (D-95: an admin, a build connected: Retry apply offered);';
        IF @txt = N'' PRINT 'OK   D1 request detail: row (approved, waiting), three events, route, object now, seven checks, viewer; D-95 Retry apply '
                            + CASE WHEN @build IS NULL THEN 'greyed out with a reason (no build)' ELSE 'offered (build connected)' END;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL D1' + @txt; END

        /* ---- D2 ------------------------------------------------------------------------------------------- */
        SET @checks += 1;
        DECLARE @nope bigint = (SELECT ISNULL(MAX(request_id), 0) + 1000000 FROM app.change_request);
        SET @err = 0; BEGIN TRY EXEC app.usp_request_detail @request_id = @nope, @actor_email = @u_acc; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err = 50301 PRINT 'OK   D2 an unknown request -> 50301';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL D2 gave ' + CAST(@err AS varchar(12)); END

        /* ---- E1 ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        -- a heater whose FLOC is in gold with a profit centre, has no request, and offers a target (a class to add, or free text)
        DECLARE @he int, @fl_id int, @fcode nvarchar(200), @fval nvarchar(400), @ecode nvarchar(200);
        SELECT TOP (1) @he = p.aid, @fl_id = e.atlas_floc_id
        FROM @pre AS p
        JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = p.aid
        JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id AND NULLIF(f.profit_center_name, N'') IS NOT NULL
        WHERE NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'FLOC' AND r.atlas_entity_id = e.atlas_floc_id)
          AND (p.aid = @aid
               OR EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', p.aid) AS t
                          WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
                            AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10))
          AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'FLOC', e.atlas_floc_id) AS t
                      WHERE (t.target_kind = N'K' AND t.class_name IS NOT NULL)
                         OR (t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE' AND t.is_ambiguous = 0 AND ISNULL(t.max_length, 400) >= 10))
        ORDER BY CASE WHEN p.aid = @aid THEN 0 ELSE 1 END, p.seq;
        IF @he IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP E1 no seed heater has a FLOC in gold with a profit centre, no request and a target to request';
        END
        ELSE
        BEGIN
            SELECT TOP (1) @fcode = t.target_code, @fval = CASE WHEN t.target_kind = N'K' THEN t.class_name ELSE N'SYN-E1' END
            FROM app.fn_request_targets(N'FLOC', @fl_id) AS t
            WHERE (t.target_kind = N'K' AND t.class_name IS NOT NULL)
               OR (t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE' AND t.is_ambiguous = 0 AND ISNULL(t.max_length, 400) >= 10)
            ORDER BY CASE WHEN t.target_kind = N'K' THEN 0 ELSE 1 END, t.display_order, t.target_code;
            IF @he = @aid SET @eid = @id;
            ELSE
            BEGIN
                SELECT TOP (1) @ecode = t.target_code
                FROM app.fn_request_targets(N'EQUIPMENT', @he) AS t
                WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
                  AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
                ORDER BY t.display_order, t.target_code;
                SET @nv = N'SYN-E1';
                IF @ecode IS NOT NULL
                    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @he, @target_code = @ecode, @new_value = @nv,
                         @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @eid OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
                IF @eid IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @eid) INSERT INTO @mine VALUES (@eid);
            END
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @fl, @atlas_entity_id = @fl_id, @target_code = @fcode, @new_value = @fval,
                 @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @fid OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @fid IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @fid) INSERT INTO @mine VALUES (@fid);
            IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' the FLOC request gave ' + ISNULL(@out, N'NULL') + N';';
            DECLARE @er TABLE (request_id bigint, request_ref nvarchar(12), request_status nvarchar(24), status_group nvarchar(14), is_open bit, entity_type nvarchar(10),
                               atlas_entity_id int, functional_location nvarchar(40), field_code nvarchar(64), target_label nvarchar(100), target_key nvarchar(200),
                               source_label nvarchar(120), sap_status nvarchar(12), requested_at_utc datetime2(3), other_open_requests_same_target int,
                               change_action nvarchar(16), old_value nvarchar(400), new_value nvarchar(400));   -- the last three: MIG-9
            INSERT INTO @er EXEC app.usp_equipment_requests @entity_type = @eq, @atlas_entity_id = @he, @only_set = @s2;
            IF @eid IS NULL OR NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @eid) OR NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @fid)
                SET @txt += N' the equipment''s list lacks its own request or its FLOC''s;';
            IF NOT EXISTS (SELECT 1 FROM @er AS x JOIN app.change_request AS r ON r.request_id = x.request_id
                           WHERE x.request_id = @fid AND x.change_action = r.change_action AND ISNULL(x.old_value, N'~') = ISNULL(r.old_value, N'~')
                             AND ISNULL(x.new_value, N'~') = ISNULL(r.new_value, N'~'))
                SET @txt += N' set 2 does not end with the request''s change action, old and new value (MIG-9);';
            DELETE FROM @er;
            INSERT INTO @er EXEC app.usp_equipment_requests @entity_type = @fl, @atlas_entity_id = @fl_id, @only_set = @s2;
            IF NOT EXISTS (SELECT 1 FROM @er WHERE request_id = @fid) OR EXISTS (SELECT 1 FROM @er WHERE request_id = @eid)
                SET @txt += N' the FLOC''s list is wrong;';
            IF @txt = N'' PRINT 'OK   E1 requests of an equipment include its FLOC''s; the FLOC''s list only its own';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + @txt; END
        END

        /* ---- N1 ------------------------------------------------------------------------------------------- */
        SET @checks += 1;
        DECLARE @nl TABLE (notification_id bigint, topic nvarchar(30), request_id bigint, request_ref nvarchar(12), title nvarchar(200), body nvarchar(1000),
                           created_at_utc datetime2(3), is_read bit);
        DECLARE @lim int = 50;
        INSERT INTO @nl EXEC app.usp_notification_list @actor_email = @u_resp, @limit = @lim, @only_set = @s2;
        IF EXISTS (SELECT 1 FROM @nl WHERE request_id = @id AND topic = N'REQUEST_PENDING_RESPONSIBLE' AND is_read = 0)
            PRINT 'OK   N1 the notification list shows the approver''s unread message';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N1 the approver''s notification is missing'; END
    END

    ROLLBACK TRANSACTION;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN @mine AS m ON m.request_id = r.request_id)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tq.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE principal_key LIKE N'tq.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.group_membership WHERE user_email LIKE N'tq.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rule)
        PRINT 'OK   X  the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL X  rows of the test are still there'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the message is not printed: a refusal can quote a value of the seed (hard rule 3)
    PRINT 'FAIL t_request_reads stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' in ' + ISNULL(ERROR_PROCEDURE(), 'the test')
          + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ' (message withheld; everything was rolled back)';
END CATCH;

PRINT 't_request_reads RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of '
      + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@skips AS varchar(12)) + ' skipped)';
