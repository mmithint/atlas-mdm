/* =====================================================================
   t_request_approval_rules.sql   The approval rules of 18 Nov (client: Q-479, Q-465) on the data engineer's seed (MIG-9;
                                  PLAN_3.0/03 section 3.2 "Tests run on the seed", D-93; D-95 Retry apply while waiting)
   Objects: app.fn_stage_eligibility, app.fn_return_candidates, app.fn_return_rights, app.fn_request_actions,
            app.usp_request_decide, _resubmit, _cancel, _apply_approved.
   ONE TRANSACTION ROLLED BACK (also on error). Never writes the data engineer's schemas. Finds at run time a seed heater
   (heater population, a profit centre, no request yet) with two plain text targets that route to the same two different,
   real groups; makes its own people (@example.test): group members with an approver role scoped to the heater's profit
   centre, an admin in neither group, an outsider; a synthetic DRAFT rule through app.usp_rule_save_draft (rolled back)
   for R8. Prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value, a name, an equipment number, a
   group or a profit centre. Final line: `t_request_approval_rules RESULT: ...`

   R1  an admin in neither group: fn_request_actions says "may decide, as ADMIN"; the admin approves both stages; the events
       record ADMIN and the same person
   R2  return candidates: the submitter, members of both groups, yourself; not an outsider, not an unregistered person
   R3  returned to a member of the accountable group: that person may resubmit but not withdraw; the submitter may withdraw
       but not resubmit (50163); "raised by" never changes
   R4  a refused recipient (outsider) writes nothing (50137); returning it to yourself works without a notification
   R5  an orphaned return (the recipient left the group): the submitter may pick it up; an outsider may not
   R6  withdraw: an admin may withdraw anybody's decision-open request; an outsider may not (50173)
   R7  on an APPROVED request: can_cancel is 0 for everyone; D-95 (new): Retry apply for an admin is greyed out with
       retry_apply_blocked_reason while no build is connected (offered when one is), never offered to others; the apply
       answers WAITING and the flags stay
   R8  a NEEDS_VALUE request: a member of the holding group may provide the value (can_provide_value; not empty, 50166) and
       withdraw it; a responsible member may not
   R9  the rollback left nothing behind
   Dropped from the fixture version: "retry 0 once APPLIED" (no build is connected, nothing becomes APPLIED, D-60, D-90).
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
   OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL OR OBJECT_ID(N'app.usp_rule_save_draft', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_request_approval_rules run mig9_1 and mig9_2 first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int;
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0, @one bit = 1;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @build nvarchar(128);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_approval_rules', @upd nvarchar(10) = N'UPDATE';
DECLARE @approve nvarchar(10) = N'APPROVE', @return nvarchar(10) = N'RETURN', @cmt nvarchar(1000) = N'please fix', @user nvarchar(10) = N'USER';
DECLARE @nv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run', @rulesrc nvarchar(20) = N'BUSINESS_RULE';
DECLARE @u_req nvarchar(256) = N'tr.requester@example.test', @u_resp nvarchar(256) = N'tr.responsible@example.test',
        @u_acc nvarchar(256) = N'tr.accountable@example.test', @u_admin nvarchar(256) = N'tr.admin@example.test',
        @u_out nvarchar(256) = N'tr.outsider@example.test', @u_unreg nvarchar(256) = N'tr.unregistered@example.test',
        @u_hold nvarchar(256) = N'tr.holder@example.test';
DECLARE @aid int, @pc nvarchar(40), @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64), @rrole nvarchar(64), @hold nvarchar(64), @appr_role nvarchar(64), @asg int;
DECLARE @c1 nvarchar(200), @c2 nvarchar(200);
DECLARE @i int, @k int, @ok bit, @cnt int, @try int, @t_field nvarchar(64), @t_rcls nvarchar(20), @t_chr nvarchar(30), @t_col nvarchar(128),
        @t_pc nvarchar(40), @r_rg nvarchar(64), @r_ag nvarchar(64), @r_role nvarchar(64), @r1g nvarchar(64), @a1g nvarchar(64), @r1role nvarchar(64);
DECLARE @rule nvarchar(64) = N'SYN_TR_RULE', @rver int, @rst nvarchar(10), @rname nvarchar(200) = N'SYN rule of t_request_approval_rules',
        @rdesc nvarchar(2000) = N'Synthetic draft rule, rolled back', @sev nvarchar(5) = N'ERROR', @mode nvarchar(14) = N'CREATE_REQUEST',
        @rq nvarchar(max) = N'SELECT 1 AS synthetic', @rcls nvarchar(4000) = N'["*"]',
        @hash char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'SYN t_request_approval_rules R8'), 2);
DECLARE @pre TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @tg TABLE (n int PRIMARY KEY, target_code nvarchar(200), field_code nvarchar(64), routing_class nvarchar(20), characteristic_name nvarchar(30),
                   column_name nvarchar(128));
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);
SELECT @build = g.build_procedure FROM app.fn_gold_source() AS g;

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000024a1', @u_req,   N'TR requester',   1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a2', @u_resp,  N'TR responsible', 1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a3', @u_acc,   N'TR accountable', 1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a4', @u_admin, N'TR admin',       1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a5', @u_out,   N'TR outsider',    1, N'test:t_request_approval_rules'),
        (N'00000000-0000-4000-8000-0000000024a6', @u_hold,  N'TR holder',      1, N'test:t_request_approval_rules');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TR admin', N'Admin', N'ALL_ORCM', NULL, 1);
    SELECT TOP (1) @appr_role = ro.role_name FROM app.role AS ro
    WHERE ro.is_active = 1 AND ro.can_responsible_approve = 1 AND ro.can_accountable_approve = 1 AND ro.can_manage_admin = 0
    ORDER BY ro.role_name;

    /* ---- setup: a seed heater with two plain text targets, both routed to the same two different real groups ----- */
    INSERT INTO @pre (aid)
    SELECT TOP (50) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND NULLIF(e.profit_center_name, N'') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = s.atlas_equipment_id)
    ORDER BY s.atlas_equipment_id;
    SELECT @cnt = COUNT(*) FROM @pre;
    SET @i = 1;
    WHILE @i <= @cnt AND @aid IS NULL AND @appr_role IS NOT NULL
    BEGIN
        SELECT @try = p.aid FROM @pre AS p WHERE p.seq = @i;
        DELETE FROM @tg;
        INSERT INTO @tg (n, target_code, field_code, routing_class, characteristic_name, column_name)
        SELECT TOP (2) ROW_NUMBER() OVER (ORDER BY t.display_order, t.target_code), t.target_code, t.field_code, t.routing_class,
               t.characteristic_name, t.column_name
        FROM app.fn_request_targets(N'EQUIPMENT', @try) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
        ORDER BY t.display_order, t.target_code;
        IF (SELECT COUNT(*) FROM @tg) = 2
        BEGIN
            SELECT @t_pc = e.profit_center_name FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @try;
            SELECT @k = 1, @ok = 1, @r1g = NULL, @a1g = NULL, @r1role = NULL;
            WHILE @k <= 2 AND @ok = 1
            BEGIN
                SELECT @t_field = g.field_code, @t_rcls = g.routing_class, @t_chr = g.characteristic_name, @t_col = g.column_name FROM @tg AS g WHERE g.n = @k;
                DELETE FROM @route;
                INSERT INTO @route EXEC app.usp_route_resolve @entity_type = @eq, @request_action = @upd, @profit_center_name = @t_pc,
                     @field_code = @t_field, @class_code = @t_rcls, @characteristic_name = @t_chr, @column_name = @t_col;
                SELECT @r_rg = r.responsible_group, @r_ag = r.accountable_group, @r_role = r.responsible_role FROM @route AS r;
                IF ISNULL(@r_rg, N'UNROUTED') = N'UNROUTED' OR ISNULL(@r_ag, N'UNROUTED') = N'UNROUTED' OR @r_rg = @r_ag
                   OR NOT EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @r_rg AND g.is_active = 1)
                   OR NOT EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @r_ag AND g.is_active = 1)
                   OR (@k > 1 AND (@r_rg <> @r1g OR @r_ag <> @a1g))
                    SET @ok = 0;
                ELSE IF @k = 1
                    SELECT @r1g = @r_rg, @a1g = @r_ag, @r1role = @r_role;
                SET @k += 1;
            END
            IF @ok = 1 SELECT @aid = @try, @pc = @t_pc, @rg = @r1g, @ag = @a1g, @rrole = @r1role;
        END
        SET @i += 1;
    END

    IF @aid IS NULL
    BEGIN
        SET @checks += 8; SET @skips += 8;
        PRINT 'SKIP R1-R8 no heater without requests has two plain text targets routed to two different groups'
              + CASE WHEN @appr_role IS NULL THEN ' (no active non-admin role may approve both stages)' ELSE '' END + '; R9 still runs';
    END
    ELSE
    BEGIN
        SELECT @c1 = target_code FROM @tg WHERE n = 1;
        SELECT @c2 = target_code FROM @tg WHERE n = 2;
        INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
            (@rg, @u_resp, 1, N'test:t_request_approval_rules'),
            (@ag, @u_acc,  1, N'test:t_request_approval_rules');
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_resp, N'TR responsible', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_acc, N'TR accountable', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        SELECT TOP (1) @rg2 = g.group_key
        FROM (SELECT DISTINCT s.profit_center_name FROM app.principal_role_assignment_scope AS s) AS p
        CROSS APPLY app.fn_group_for_role(@rrole, p.profit_center_name) AS g
        JOIN app.security_group AS sg ON sg.group_key = g.group_key AND sg.is_active = 1
        WHERE g.group_key NOT IN (@rg, @ag)
        ORDER BY g.group_key;
        IF @rg2 IS NULL
            SELECT TOP (1) @rg2 = sg.group_key FROM app.security_group AS sg WHERE sg.is_active = 1 AND sg.group_key NOT IN (@rg, @ag) ORDER BY sg.group_key;

        /* ---- R1 an admin decides both stages; R7 the flags of an approved request ----------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-R01';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL INSERT INTO @mine VALUES (@id);
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_decide = 1 AND decided_as = N'ADMIN')
            SET @txt += N' the admin is not offered the decision as ADMIN;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_out) WHERE can_decide = 0 AND decide_blocked_reason IS NOT NULL)
            SET @txt += N' an outsider is offered the decision;';
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @id AND JSON_VALUE(event_details_json, '$.decided_as') = N'ADMIN';
        IF ISNULL(@ns, N'') <> N'APPROVED' OR ISNULL(@na, 0) <> 1 OR @n <> 2
           OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @id AND event_type = N'ACCOUNTABLE_APPROVED' AND JSON_VALUE(event_details_json, '$.same_person_both_stages') = N'true')
            SET @txt += N' the admin''s two approvals gave ' + ISNULL(@ns, N'NULL') + N' or the events do not say ADMIN / same person;';
        IF @txt = N'' PRINT 'OK   R1 an admin in neither group decides both stages (events: ADMIN, same person)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R1' + @txt; END

        SET @checks += 1; SET @txt = N'';
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_req) WHERE can_cancel = 0 AND can_retry_apply = 0 AND retry_apply_blocked_reason IS NULL)
            SET @txt += N' the requester: cancel and retry must be 0, no reason;';
        IF @build IS NULL AND NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_cancel = 0 AND can_retry_apply = 0 AND retry_apply_blocked_reason IS NOT NULL)
            SET @txt += N' D-95: the admin, no build connected: retry must be 0 with a reason, cancel 0;';
        IF @build IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_cancel = 0 AND can_retry_apply = 1 AND retry_apply_blocked_reason IS NULL)
            SET @txt += N' D-95: the admin, a build connected: retry must be 1 without a reason, cancel 0;';
        IF @build IS NULL
        BEGIN
            EXEC app.usp_request_apply_approved @request_id = @id, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
            IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N';';
            IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_admin) WHERE can_cancel = 0 AND can_retry_apply = 0 AND retry_apply_blocked_reason IS NOT NULL)
                SET @txt += N' after the WAITING apply the admin''s flags changed;';
        END
        IF @txt = N'' PRINT 'OK   R7 approved: cancel 0 for everyone; D-95 Retry apply for the admin '
                            + CASE WHEN @build IS NULL THEN 'greyed out with a reason (no build), also after the WAITING apply' ELSE 'offered (build connected)' END + '; never for others';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R7' + @txt; END

        /* ---- R2 return candidates ----------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-R02';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
        IF NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_req AND relation = N'SUBMITTER')
           OR NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_acc AND relation = N'ACCOUNTABLE_GROUP')
           OR NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email = @u_resp AND is_you = 1)
           OR EXISTS (SELECT 1 FROM app.fn_return_candidates(@id, @u_resp) WHERE user_email IN (@u_out, @u_unreg))
            SET @txt += N' the candidates are not submitter + both groups + you, without outsiders;';
        IF @txt = N'' PRINT 'OK   R2 return candidates: the submitter, members of both groups, yourself; no outsider, no unregistered person';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2' + @txt; END

        /* ---- R3 returned to an accountable-group member ------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @return_recipient_type = @user,
             @return_recipient = @u_acc, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'RETURNED' OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @id AND topic = N'REQUEST_RETURNED' AND recipient_email = @u_acc)
            SET @txt += N' the return to the accountable member gave ' + ISNULL(@ns, N'NULL') + N' or did not tell them;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_acc) WHERE can_resubmit = 1 AND can_cancel = 0)
           OR NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_req) WHERE can_resubmit = 0 AND can_cancel = 1)
            SET @txt += N' the flags: the holder may resubmit not withdraw, the submitter withdraw not resubmit;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50163 SET @txt += N' the submitter resubmitting gave ' + CAST(@err AS nvarchar(12)) + N';';
        EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_acc, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF ISNULL(@ns, N'') <> N'PENDING_RESPONSIBLE' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND requested_by = @u_req)
            SET @txt += N' the holder''s resubmit gave ' + ISNULL(@ns, N'NULL') + N' or "raised by" changed;';
        IF @txt = N'' PRINT 'OK   R3 returned to an accountable member: they resubmit (not withdraw); the submitter withdraws (not resubmit, 50163); raised by unchanged';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3' + @txt; END

        /* ---- R4 refused recipient; return to yourself ----------------------------------------------------------- */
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
        IF ISNULL(@ns, N'') <> N'RETURNED' OR EXISTS (SELECT 1 FROM app.notification WHERE request_id = @id AND topic = N'REQUEST_RETURNED' AND recipient_email = @u_resp)
            SET @txt += N' returning it to yourself gave ' + ISNULL(@ns, N'NULL') + N' or notified you;';
        IF @txt = N'' PRINT 'OK   R4 an outsider as recipient is refused (50137, nothing written); returning it to yourself works without a notification';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4' + @txt; END

        /* ---- R5 orphaned return ------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        UPDATE app.group_membership SET is_active = 0 WHERE group_key = @rg AND user_email = @u_resp;   -- the holder (a test person) left the group
        IF NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@id, @u_req) WHERE is_orphaned = 1 AND can_resubmit = 1)
           OR NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@id, @u_out) WHERE can_resubmit = 0)
            SET @txt += N' orphaned: the submitter should be able to pick it up, an outsider not;';
        EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_req, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF ISNULL(@ns, N'') <> N'PENDING_RESPONSIBLE' SET @txt += N' the submitter''s pick-up gave ' + ISNULL(@ns, N'NULL') + N';';
        UPDATE app.group_membership SET is_active = 1 WHERE group_key = @rg AND user_email = @u_resp;
        IF @txt = N'' PRINT 'OK   R5 an orphaned return: the submitter picks it up; an outsider may not';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R5' + @txt; END

        /* ---- R6 withdraw ---------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_out, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50173 SET @txt += N' an outsider withdrawing gave ' + CAST(@err AS nvarchar(12)) + N';';
        EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_admin, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF ISNULL(@ns, N'') <> N'CANCELLED' SET @txt += N' the admin withdrawing gave ' + ISNULL(@ns, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   R6 an admin may withdraw anybody''s open request; an outsider may not (50173)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6' + @txt; END

        /* ---- R8 NEEDS_VALUE held by a group --------------------------------------------------------------------- */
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
            PRINT 'SKIP R8 the synthetic draft rule could not be saved (error ' + CAST(ISNULL(@err, 0) AS varchar(12)) + '; 50277 = RULES_SOURCE is RULES)';
        END
        ELSE
        BEGIN
            INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@hold, @u_hold, 1, N'test:t_request_approval_rules');
            -- the first target's only request is APPROVED (R1), so a rule may flag it again without a value
            EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @null_v,
                 @reason = @why, @requested_by = @sysrule, @source_rule_id = @rule, @source_rule_version = @rver, @source_result_hash = @hash, @emit_result = @zero,
                 @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
            IF ISNULL(@out, N'') <> N'NEEDS_VALUE_CREATED' SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N';';
            IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_hold) WHERE can_provide_value = 1 AND can_resubmit = 1 AND can_cancel = 1 AND can_decide = 0)
                SET @txt += N' a holding-group member: provide value and withdraw should be 1, decide 0;';
            IF @hold <> @rg AND NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@id, @u_resp) WHERE can_provide_value = 0 AND can_cancel = 0)
                SET @txt += N' a responsible member may not provide the value or withdraw it;';
            IF @hold = @rg PRINT 'INFO R8 no second group: the rule is held by the responsible group, so "a responsible member may not" is not tested';
            SET @err = 0;
            BEGIN TRY EXEC app.usp_request_resubmit @request_id = @id, @actor_email = @u_hold, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err <> 50166 SET @txt += N' providing no value gave ' + CAST(@err AS nvarchar(12)) + N';';
            EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_hold, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
            IF ISNULL(@ns, N'') <> N'CANCELLED' SET @txt += N' the holding member withdrawing gave ' + ISNULL(@ns, N'NULL') + N';';
            IF @txt = N'' PRINT 'OK   R8 NEEDS_VALUE: a holding-group member may provide the value (not empty, 50166) or withdraw it; others may not';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END
        END
    END

    ROLLBACK TRANSACTION;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN @mine AS m ON m.request_id = r.request_id)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tr.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE principal_key LIKE N'tr.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.group_membership WHERE user_email LIKE N'tr.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rule)
        PRINT 'OK   R9 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R9 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the message is not printed: a refusal can quote a value of the seed (hard rule 3)
    PRINT 'FAIL t_request_approval_rules stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' in ' + ISNULL(ERROR_PROCEDURE(), 'the test')
          + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ' (message withheld; everything was rolled back)';
END CATCH;

PRINT 't_request_approval_rules RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of '
      + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@skips AS varchar(12)) + ' skipped)';
