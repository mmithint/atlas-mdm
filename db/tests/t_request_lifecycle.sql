/* =====================================================================
   t_request_lifecycle.sql   The request lifecycle on the data engineer's seed (MIG-9; PLAN_3.0/03 sections 3.2 "Tests run
                             on the seed", 4.1 to 4.4; decisions D-31, D-60, D-75, D-90, D-93, D-95)
   Objects: app.usp_request_create, _checks, _decide, _bulk_decide, _resubmit, _cancel, _apply_approved,
            app.usp_notification_enqueue and the helper functions.
   ONE TRANSACTION ROLLED BACK (also on error). Never writes the data engineer's schemas. Finds at run time a seed heater
   (heater population, a profit centre, no request yet) with four plain text targets (catalogued header fields, free text,
   not admin-only) that all route to the same two different, real groups; makes its own people (@example.test) inside the
   transaction: group members with an approver role scoped to the heater's profit centre, an admin, outsiders; a synthetic
   DRAFT rule through the app's own app.usp_rule_save_draft (rolled back) for the rule cases. Synthetic values only
   (SYN-...). Prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value, a name, an equipment
   number, a class, a group or a profit centre. Final line: `t_request_lifecycle RESULT: ...`

   Scenarios (the plan's 16 and the version-2 additions, on the seed)
     S1  create -> responsible approve -> accountable approve (app.approved_change written, as the request) -> apply
         answers WAITING while BUILD_SOURCE = NONE: the request stays APPROVED, no APPLY_FAILED event; notifications to
         the right people; no check FAILs for the responsible member
     S2  reject and return need a comment; reject works and closes; a closed request cannot be decided
     S3  return -> resubmit with a corrected value (the de-duplication key moves with it)
     S4  return -> withdraw; the same change can be raised again afterwards
     S5  a person not in the routed group is refused; the checks say so
     S6  a member of another region's group is refused
     S7  one member of both groups approves both stages; the event records it
     S8  a failing approval check (the requester saw another value: check 2 predicts STALE) blocks approval; the request
         can still be rejected
     S9  a duplicate is suppressed; after a rejection a person can raise it again
     S10 an incompatible open request on the same target is blocked; another target of the same object is not
     S11 bulk of up to 10 with 1 failing check: all others decided, 1 skipped with the reason; an empty list refused
     S12 one event per status change, in an unbroken chain, ending at the request's status
     S13 nothing is deleted or rewritten: no app procedure deletes requests or events, or updates events
     S14 refused inputs: unregistered person, unknown target, unknown object, source and requester that disagree
     S15 an equipment user status outside the domain is refused, one inside it is accepted (domain, D-39)
     S16 a FUNCTIONAL_LOCATION change cannot be requested (F-03, D-28)
     S17 R: target (new, D-75): an admin replaces a class of the heater; check 2 PASS; the final approval writes
         app.approved_change with REPLACE_CLASS, old_value = the class replaced, class_name = new_value = the new class
     E1  a rule request without a value -> NEEDS_VALUE held by the rule's resolution group (told); not decidable; a
         member provides it (VALUE_PROVIDED); the same rule result again is suppressed; after a rejection the rule's
         result is remembered
     E2  withdraw is refused once approved (an APPROVED request waiting for gold cannot be withdrawn)
     E3  the rollback left no test people, requests, notifications or rules behind
   Changed from the fixture version: S1 ends APPROVED / WAITING (not APPLIED: no build is connected, D-60, D-90); S8 and
   S11 make check 2 fail with an old value the requester saw (the seed is never changed); E2 tests an APPROVED request.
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
   OR OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL
   OR OBJECT_ID(N'app.usp_rule_save_draft', N'P') IS NULL OR COL_LENGTH(N'app.change_request', N'target_key') IS NULL
BEGIN
    PRINT 'FAIL t_request_lifecycle run mig9_1 and mig9_2 first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int;
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0, @one bit = 1;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @build nvarchar(128);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @rulesrc nvarchar(20) = N'BUSINESS_RULE', @why nvarchar(400) = N't_request_lifecycle',
        @upd nvarchar(10) = N'UPDATE';
DECLARE @approve nvarchar(10) = N'APPROVE', @reject nvarchar(10) = N'REJECT', @return nvarchar(10) = N'RETURN', @cmt nvarchar(1000) = N'test comment';
DECLARE @code nvarchar(200), @nv nvarchar(400), @oldv nvarchar(400), @null_v nvarchar(400) = NULL, @sysrule nvarchar(256) = N'system:rule-run',
        @stale nvarchar(400) = N'SYN-STALE';
DECLARE @u_req nvarchar(256) = N'tl.requester@example.test', @u_resp nvarchar(256) = N'tl.responsible@example.test',
        @u_acc nvarchar(256) = N'tl.accountable@example.test', @u_both nvarchar(256) = N'tl.both@example.test',
        @u_none nvarchar(256) = N'tl.nobody@example.test', @u_other nvarchar(256) = N'tl.otherregion@example.test',
        @u_hold nvarchar(256) = N'tl.holder@example.test', @u_admin nvarchar(256) = N'tl.admin@example.test',
        @u_unreg nvarchar(256) = N'tl.unregistered@example.test';
DECLARE @aid int, @pc nvarchar(40), @rg nvarchar(64), @ag nvarchar(64), @rg2 nvarchar(64), @rrole nvarchar(64), @hold nvarchar(64), @appr_role nvarchar(64), @asg int;
DECLARE @c1 nvarchar(200), @c2 nvarchar(200), @c3 nvarchar(200), @c4 nvarchar(200), @cur1 nvarchar(400), @f4 nvarchar(64);
DECLARE @i int, @k int, @ok bit, @cnt int, @try int, @t_code nvarchar(200), @t_field nvarchar(64), @t_rcls nvarchar(20), @t_chr nvarchar(30),
        @t_col nvarchar(128), @t_pc nvarchar(40), @r_rg nvarchar(64), @r_ag nvarchar(64), @r_role nvarchar(64), @r1g nvarchar(64), @a1g nvarchar(64), @r1role nvarchar(64);
DECLARE @r1 bigint, @r2 bigint, @r3 bigint, @r4 bigint, @r8 bigint, @r9 bigint, @id9 bigint, @r10 bigint, @rx bigint, @rs bigint, @rr bigint;
DECLARE @rule nvarchar(64) = N'SYN_TL_RULE', @rver int, @rst nvarchar(10), @rname nvarchar(200) = N'SYN rule of t_request_lifecycle',
        @rdesc nvarchar(2000) = N'Synthetic draft rule, rolled back', @sev nvarchar(5) = N'ERROR', @mode nvarchar(14) = N'CREATE_REQUEST',
        @rq nvarchar(max) = N'SELECT 1 AS synthetic', @rcls nvarchar(4000) = N'["*"]',
        @hash char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', N'SYN t_request_lifecycle E1'), 2);
DECLARE @pre TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @bh TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @tg TABLE (n int PRIMARY KEY, target_code nvarchar(200), field_code nvarchar(64), routing_class nvarchar(20), characteristic_name nvarchar(30),
                   column_name nvarchar(128), current_value nvarchar(400));
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @chk TABLE (request_id bigint, request_status nvarchar(24), check_order int, check_code nvarchar(40), check_status nvarchar(12), message nvarchar(400), checked_at_utc datetime2(3));
DECLARE @bulk TABLE (request_id bigint, request_ref nvarchar(12), outcome nvarchar(10), new_status nvarchar(24), needs_apply bit, reason nvarchar(400));
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);
SELECT @build = g.build_procedure FROM app.fn_gold_source() AS g;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- setup: people ---------------------------------------------------------------------------------------- */
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000022a1', @u_req,   N'TL requester',    1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a2', @u_resp,  N'TL responsible',  1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a3', @u_acc,   N'TL accountable',  1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a4', @u_both,  N'TL both stages',  1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a5', @u_none,  N'TL nobody',       1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a6', @u_other, N'TL other region', 1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a7', @u_hold,  N'TL holder',       1, N'test:t_request_lifecycle'),
        (N'00000000-0000-4000-8000-0000000022a8', @u_admin, N'TL admin',        1, N'test:t_request_lifecycle');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TL admin', N'Admin', N'ALL_ORCM', NULL, 1);
    SELECT TOP (1) @appr_role = ro.role_name FROM app.role AS ro
    WHERE ro.is_active = 1 AND ro.can_responsible_approve = 1 AND ro.can_accountable_approve = 1 AND ro.can_manage_admin = 0
    ORDER BY ro.role_name;

    /* ---- setup: a seed heater with four plain text targets, all routed to the same two different real groups ------ */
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
        INSERT INTO @tg (n, target_code, field_code, routing_class, characteristic_name, column_name, current_value)
        SELECT TOP (4) ROW_NUMBER() OVER (ORDER BY t.display_order, t.target_code), t.target_code, t.field_code, t.routing_class,
               t.characteristic_name, t.column_name, t.current_value
        FROM app.fn_request_targets(N'EQUIPMENT', @try) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
        ORDER BY t.display_order, t.target_code;
        IF (SELECT COUNT(*) FROM @tg) = 4
        BEGIN
            SELECT @t_pc = e.profit_center_name FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @try;
            SELECT @k = 1, @ok = 1, @r1g = NULL, @a1g = NULL, @r1role = NULL;
            WHILE @k <= 4 AND @ok = 1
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
        SET @checks += 19; SET @skips += 19;
        PRINT 'SKIP S1-S12 S14-S17 E1 E2 no heater without requests has four plain text targets routed to two different groups'
              + CASE WHEN @appr_role IS NULL THEN ' (no active non-admin role may approve both stages)' ELSE '' END + '; S13 and E3 still run';
    END
    ELSE
    BEGIN
        SELECT @c1 = target_code, @cur1 = current_value FROM @tg WHERE n = 1;
        SELECT @c2 = target_code FROM @tg WHERE n = 2;
        SELECT @c3 = target_code FROM @tg WHERE n = 3;
        SELECT @c4 = target_code, @f4 = field_code FROM @tg WHERE n = 4;

        /* group members, each with the approver role scoped to the heater's profit centre (app.fn_stage_eligibility) */
        INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES
            (@rg, @u_resp, 1, N'test:t_request_lifecycle'),
            (@rg, @u_both, 1, N'test:t_request_lifecycle'),
            (@ag, @u_acc,  1, N'test:t_request_lifecycle'),
            (@ag, @u_both, 1, N'test:t_request_lifecycle');
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_resp, N'TL responsible', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_acc, N'TL accountable', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_both, N'TL both stages', @appr_role, N'PROFIT_CENTER_LIST', NULL, 1);
        SET @asg = SCOPE_IDENTITY();
        INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) VALUES (@asg, @pc);

        /* another region: the responsible role's group for another profit centre (else any other active group) */
        SELECT TOP (1) @rg2 = g.group_key
        FROM (SELECT DISTINCT s.profit_center_name FROM app.principal_role_assignment_scope AS s) AS p
        CROSS APPLY app.fn_group_for_role(@rrole, p.profit_center_name) AS g
        JOIN app.security_group AS sg ON sg.group_key = g.group_key AND sg.is_active = 1
        WHERE g.group_key NOT IN (@rg, @ag)
        ORDER BY g.group_key;
        IF @rg2 IS NULL
            SELECT TOP (1) @rg2 = sg.group_key FROM app.security_group AS sg WHERE sg.is_active = 1 AND sg.group_key NOT IN (@rg, @ag) ORDER BY sg.group_key;
        IF @rg2 IS NOT NULL
            INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@rg2, @u_other, 1, N'test:t_request_lifecycle');

        /* up to six more heaters of the same profit centre whose @c1 routes to the same groups (bulk, S11) */
        SET @i = 1;
        WHILE @i <= @cnt AND (SELECT COUNT(*) FROM @bh) < 6
        BEGIN
            SELECT @try = p.aid FROM @pre AS p WHERE p.seq = @i;
            SET @t_code = NULL;
            IF @try <> @aid
                SELECT TOP (1) @t_code = t.target_code, @t_field = t.field_code, @t_rcls = t.routing_class, @t_chr = t.characteristic_name, @t_col = t.column_name
                FROM app.fn_request_targets(N'EQUIPMENT', @try) AS t
                WHERE t.target_code = @c1 AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
                  AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND ISNULL(t.max_length, 400) >= 10;
            IF @t_code IS NOT NULL
            BEGIN
                SELECT @t_pc = e.profit_center_name FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @try;
                DELETE FROM @route;
                INSERT INTO @route EXEC app.usp_route_resolve @entity_type = @eq, @request_action = @upd, @profit_center_name = @t_pc,
                     @field_code = @t_field, @class_code = @t_rcls, @characteristic_name = @t_chr, @column_name = @t_col;
                IF @t_pc = @pc AND EXISTS (SELECT 1 FROM @route AS r WHERE r.responsible_group = @rg AND r.accountable_group = @ag)
                    INSERT INTO @bh (aid) VALUES (@try);
            END
            SET @i += 1;
        END

        /* ---- S1 the happy path, waiting for gold ---------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L01';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r1 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r1 IS NOT NULL INSERT INTO @mine VALUES (@r1);
        IF NOT (ISNULL(@out, N'') = N'CREATED' AND ISNULL(@rgo, N'') = @rg AND ISNULL(@ago, N'') = @ag AND @ref LIKE N'CR-[0-9]%')
            SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N' (or other groups than the route, or no CR- reference);';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type = N'CREATED' AND status_from IS NULL AND status_to = N'PENDING_RESPONSIBLE'
                       AND JSON_VALUE(event_details_json, '$.target_code') = @c1
                       AND ISNULL(JSON_VALUE(event_details_json, '$.current_value_at_creation'), N'~') = ISNULL(@cur1, N'~'))
            SET @txt += N' no CREATED event with the target and the value at creation;';
        IF NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_PENDING_RESPONSIBLE' AND recipient_email = @u_resp)
           OR EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND recipient_email IN (@u_none, @u_acc, @u_req, @u_other))
            SET @txt += N' the first notification went to the wrong people;';
        DELETE FROM @chk;
        INSERT INTO @chk EXEC app.usp_request_checks @request_id = @r1, @actor_email = @u_resp;
        SELECT @n = COUNT(*), @n2 = SUM(CASE WHEN check_status = N'FAIL' THEN 1 ELSE 0 END) FROM @chk;
        IF @n <> 7 OR @n2 <> 0 OR NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'USER_ELIGIBLE_FOR_STAGE' AND check_status = N'PASS')
            SET @txt += N' checks: ' + CAST(@n AS nvarchar(5)) + N' rows, ' + CAST(ISNULL(@n2, 0) AS nvarchar(5)) + N' FAIL (expected 7 rows, none FAIL, eligible);';
        EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_resp, @decision = @approve, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'PENDING_ACCOUNTABLE' OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_PENDING_ACCOUNTABLE' AND recipient_email = @u_acc)
            SET @txt += N' responsible approval gave ' + ISNULL(@ns, N'NULL') + N' or did not tell the accountable group;';
        EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_acc, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' OR ISNULL(@na, 0) <> 1
           OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r1 AND topic = N'REQUEST_APPROVED' AND recipient_email = @u_req)
            SET @txt += N' final approval gave ' + ISNULL(@ns, N'NULL') + N' (needs_apply, requester told?);';
        IF NOT EXISTS (SELECT 1 FROM app.approved_change AS a JOIN app.change_request AS r ON r.request_id = a.change_request_id
                       WHERE a.change_request_id = @r1 AND a.entity_type = r.entity_type AND a.atlas_entity_id = r.atlas_entity_id
                         AND a.target_table = r.target_table AND ISNULL(a.column_name, N'') = ISNULL(r.column_name, N'') AND a.class_name IS NULL
                         AND a.change_action = N'SET' AND ISNULL(a.old_value, N'~') = ISNULL(r.old_value, N'~') AND a.new_value = N'SYN-L01' AND a.approved_by = @u_acc)
            SET @txt += N' no app.approved_change row as the request;';
        IF @build IS NULL
        BEGIN
            EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_acc, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
            IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N';';
            IF EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type IN (N'APPLY_FAILED', N'APPLIED')) SET @txt += N' the apply wrote an event;';
            IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPROVED' AND closed_at_utc IS NULL) SET @txt += N' the request left APPROVED;';
        END
        ELSE PRINT 'INFO S1 a build is connected (BUILD_SOURCE = DE): the apply is not called inside the test transaction';
        IF @txt = N'' PRINT 'OK   S1 create -> two approvals (approved_change as the request) -> apply WAITING, still APPROVED, no event; notifications to the right people; no check FAILs';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S1' + @txt; END

        /* ---- S2 reject and return need a comment ------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L02';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r2 IS NOT NULL INSERT INTO @mine VALUES (@r2);
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @reject, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50136 SET @txt += N' reject without comment gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @return, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50136 SET @txt += N' return without comment gave ' + CAST(@err AS nvarchar(12)) + N';';
        EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'REJECTED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r2 AND closed_at_utc IS NOT NULL)
           OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @r2 AND topic = N'REQUEST_REJECTED' AND recipient_email = @u_req)
            SET @txt += N' reject gave ' + ISNULL(@ns, N'NULL') + N' (closed, requester told?);';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_decide @request_id = @r2, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50134 SET @txt += N' deciding a closed request gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   S2 reject / return need a comment (50136); reject closes and tells the requester; a closed request cannot be decided (50134)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S2' + @txt; END

        /* ---- S3 return -> resubmit with a corrected value ------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L03';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r3 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r3 IS NOT NULL INSERT INTO @mine VALUES (@r3);
        DECLARE @key1 char(64) = (SELECT deduplication_key FROM app.change_request WHERE request_id = @r3);
        EXEC app.usp_request_decide @request_id = @r3, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'RETURNED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r3 AND return_recipient_type = N'USER' AND return_recipient = @u_req)
            SET @txt += N' return gave ' + ISNULL(@ns, N'NULL') + N' or went elsewhere;';
        SET @nv = N'SYN-L03B';
        DECLARE @why3 nvarchar(400) = N't_request_lifecycle corrected reason';
        EXEC app.usp_request_resubmit @request_id = @r3, @actor_email = @u_req, @new_value = @nv, @comment = @cmt, @reason = @why3, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF ISNULL(@ns, N'') <> N'PENDING_RESPONSIBLE'
           OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r3 AND new_value = N'SYN-L03B' AND deduplication_key <> @key1 AND return_recipient IS NULL)
           OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r3 AND event_type = N'RESUBMITTED' AND status_to = N'PENDING_RESPONSIBLE')
            SET @txt += N' resubmit did not move the value, the key or the status;';
        -- MIG-9 (REQ-07): a given reason replaces the request's reason; the event keeps the previous one
        IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r3 AND reason = @why3)
           OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r3 AND event_type = N'RESUBMITTED'
                            AND JSON_VALUE(event_details_json, '$.previous_reason') = @why AND JSON_VALUE(event_details_json, '$.new_reason') = @why3)
            SET @txt += N' the corrected reason was not stored, or the event lacks previous_reason / new_reason;';
        IF @txt = N'' PRINT 'OK   S3 return to the submitter -> resubmit with a corrected value and reason; the key moves with it; the event keeps the previous reason';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S3' + @txt; END

        /* ---- S4 return -> withdraw; raise again -------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L04';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r4 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r4 IS NOT NULL INSERT INTO @mine VALUES (@r4);
        EXEC app.usp_request_decide @request_id = @r4, @actor_email = @u_resp, @decision = @return, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_cancel @request_id = @r4, @actor_email = @u_req, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF ISNULL(@ns, N'') <> N'CANCELLED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r4 AND closed_at_utc IS NOT NULL)
            SET @txt += N' withdraw gave ' + ISNULL(@ns, N'NULL') + N';';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
        IF ISNULL(@out, N'') <> N'CREATED' OR @id = @r4 SET @txt += N' raising it again gave ' + ISNULL(@out, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   S4 return -> withdraw (closed); the same change can be raised again';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S4' + @txt; END

        /* ---- S5 and S6 who may decide -------------------------------------------------------------------------------- */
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
        IF @rg2 IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP S6 there is no other active group to stand for another region';
        END
        ELSE
        BEGIN
            SET @err = 0;
            BEGIN TRY EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_other, @decision = @approve, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err = 50141 PRINT 'OK   S6 a member of another region''s group is refused (50141)';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL S6 other region gave ' + CAST(@err AS varchar(12)); END
        END

        /* ---- S7 one person, both stages ----------------------------------------------------------------------------- */
        SET @checks += 1;
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_both, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_both, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') = N'APPROVED' AND EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @id AND event_type = N'ACCOUNTABLE_APPROVED'
                                                      AND JSON_VALUE(event_details_json, '$.same_person_both_stages') = N'true'
                                                      AND JSON_VALUE(event_details_json, '$.decided_as') = N'GROUP_MEMBER')
            PRINT 'OK   S7 a member of both groups approves both stages; the event records same_person_both_stages (as a group member)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S7 both stages gave ' + ISNULL(@ns, N'NULL'); END

        /* ---- S8 a failing check blocks approval ----------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L08';
        -- the requester saw another value than gold holds now (as if the nightly load had changed it): check 2 predicts STALE
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c4, @new_value = @nv, @old_value = @stale,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r8 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r8 IS NOT NULL INSERT INTO @mine VALUES (@r8);
        DELETE FROM @chk;
        INSERT INTO @chk EXEC app.usp_request_checks @request_id = @r8, @actor_email = @u_resp;
        IF NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'OLD_VALUE_CURRENT' AND check_status = N'FAIL' AND message LIKE N'%STALE%')
            SET @txt += N' check 2 does not fail (predicting STALE);';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50144 SET @txt += N' approval was not blocked (' + CAST(@err AS nvarchar(12)) + N');';
        EXEC app.usp_request_decide @request_id = @r8, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'REJECTED' SET @txt += N' reject after a failing check gave ' + ISNULL(@ns, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   S8 the requester saw another value: check 2 FAIL (predicts STALE) blocks approval (50144); the request can still be rejected';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S8' + @txt; END

        /* ---- S9 duplicates ---------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L09';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r9 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r9 IS NOT NULL INSERT INTO @mine VALUES (@r9);
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_resp, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF ISNULL(@out, N'') <> N'DUPLICATE_SUPPRESSED' OR @id <> @r9 SET @txt += N' the twin gave ' + ISNULL(@out, N'NULL') + N';';
        EXEC app.usp_request_decide @request_id = @r9, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id9 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id9 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id9) INSERT INTO @mine VALUES (@id9);
        IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' a person raising it after the rejection gave ' + ISNULL(@out, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   S9 a duplicate is suppressed (any requester); after a rejection a person may raise it again';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S9' + @txt; END

        /* ---- S10 incompatible ------------------------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @nv = N'SYN-L10';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c3, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r10 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF ISNULL(@out, N'') <> N'BLOCKED_INCOMPATIBLE' OR @r10 <> @id9 SET @txt += N' a different value on the same target gave ' + ISNULL(@out, N'NULL') + N';';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @r10 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @r10 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @r10) INSERT INTO @mine VALUES (@r10);
        IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' another target of the same object gave ' + ISNULL(@out, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   S10 a different value on the same target is BLOCKED_INCOMPATIBLE; another target of the object is not';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S10' + @txt; END

        /* ---- S11 bulk ---------------------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @list nvarchar(4000) = CAST(@r10 AS nvarchar(20)) + N',' + CAST(@r3 AS nvarchar(20)) + N',' + CAST(@id9 AS nvarchar(20)), @total int = 3, @hb int;
        SET @nv = N'SYN-LBK';
        SET @k = 1;
        WHILE @k <= (SELECT COUNT(*) FROM @bh)
        BEGIN
            SELECT @hb = b.aid FROM @bh AS b WHERE b.seq = @k;
            SET @id = NULL;
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @hb, @target_code = @c1, @new_value = @nv,
                 @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @out = N'CREATED' AND @id IS NOT NULL
            BEGIN
                INSERT INTO @mine VALUES (@id);
                SET @list += N',' + CAST(@id AS nvarchar(20));
                SET @total += 1;
            END
            SET @k += 1;
        END
        SET @nv = N'SYN-L11';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c4, @new_value = @nv, @old_value = @stale,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @rs OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @rs IS NOT NULL INSERT INTO @mine VALUES (@rs);
        SET @list += N',' + CAST(@rs AS nvarchar(20));
        SET @total += 1;
        INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_resp, @decision = @approve;
        SELECT @n = COUNT(*) FROM @bulk WHERE outcome = N'DECIDED' AND new_status = N'PENDING_ACCOUNTABLE';
        SELECT @n2 = COUNT(*) FROM @bulk WHERE outcome = N'SKIPPED' AND request_id = @rs AND reason LIKE N'%OLD_VALUE_CURRENT%';
        IF @n <> @total - 1 OR @n2 <> 1
            SET @txt += N' bulk of ' + CAST(@total AS nvarchar(5)) + N': ' + CAST(@n AS nvarchar(5)) + N' decided, ' + CAST(@n2 AS nvarchar(5)) + N' skipped with the reason;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_bulk_decide @request_ids = N' , ', @actor_email = @u_resp, @decision = @approve; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50151 SET @txt += N' an empty list gave ' + CAST(@err AS nvarchar(12)) + N';';
        -- clean-up inside the test: the stale request is withdrawn, so its target is free for E1
        EXEC app.usp_request_cancel @request_id = @rs, @actor_email = @u_req, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF @txt = N'' PRINT 'OK   S11 bulk of ' + CAST(@total AS varchar(5)) + ' with one failing check: ' + CAST(@total - 1 AS varchar(5))
                            + ' decided, 1 skipped with the reason; an empty list refused (50151)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S11' + @txt; END
    END

    /* ---- S12 the event chain ------------------------------------------------------------------------------------------------ */
    IF @aid IS NOT NULL
    BEGIN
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
        SELECT @n2 = COUNT(*) FROM @mine;
        IF @n = 0 PRINT 'OK   S12 every request of the test (' + CAST(@n2 AS varchar(10)) + '): a CREATED event, an unbroken chain of status changes, the last one = the request''s status';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S12 ' + CAST(@n AS varchar(10)) + ' request(s) have a broken event chain'; END
    END

    /* ---- S13 nothing deleted or rewritten -------------------------------------------------------------------------------------- */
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

    IF @aid IS NOT NULL
    BEGIN
        /* ---- S14 refused inputs -------------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @missing int = (SELECT ISNULL(MAX(e.atlas_equipment_id), 0) + 1 FROM app.vw_gold_equipment AS e);
        SET @nv = N'SYN-L14';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv, @reason = @why, @requested_by = @u_unreg, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50107 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50105 SET @txt += N' a person raising a rule request gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @code = N'C:SYN_NO_CLASS:SYN_NO_CHAR';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50118 SET @txt += N' unknown target gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @missing, @target_code = @c2, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50115 SET @txt += N' unknown object gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   S14 refused: unregistered (50107), source and requester disagree (50105), unknown target (50118), unknown object (50115)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S14' + @txt; END

        /* ---- S15 user status from the domain --------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @us_code nvarchar(200) = NULL, @us_dom nvarchar(40), @us_par nvarchar(40), @us_cur nvarchar(400), @us_good nvarchar(400) = NULL, @us_bad nvarchar(400) = NULL;
        SELECT TOP (1) @us_code = t.target_code, @us_dom = t.domain_name, @us_par = t.domain_parent_code, @us_cur = t.current_value
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_code = N'F:EQUIPMENT_USER_STATUS' AND t.list_source = N'DOMAIN' AND t.is_admin_only = 0;
        IF @us_code IS NOT NULL
        BEGIN
            SELECT TOP (1) @us_good = CAST(d.code AS nvarchar(400)) FROM app.vw_ref_domain_value AS d
            WHERE d.domain = @us_dom AND d.parent_code = ISNULL(@us_par, N'') AND d.is_active = 1 AND d.allowed_in_template = 1
              AND d.code COLLATE Latin1_General_BIN2 <> ISNULL(@us_cur, N'') COLLATE Latin1_General_BIN2
            ORDER BY d.code;
            -- a code of the domain a template may not use (as INAC), else a code that is not in the domain at all
            SELECT TOP (1) @us_bad = CAST(d.code AS nvarchar(400)) FROM app.vw_ref_domain_value AS d
            WHERE d.domain = @us_dom AND (d.is_active = 0 OR d.allowed_in_template = 0)
              AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d2 WHERE d2.domain = @us_dom AND d2.parent_code = ISNULL(@us_par, N'')
                              AND d2.is_active = 1 AND d2.allowed_in_template = 1 AND d2.code COLLATE Latin1_General_BIN2 = d.code COLLATE Latin1_General_BIN2)
            ORDER BY d.code;
            IF @us_bad IS NULL SET @us_bad = N'ZZQ9';
        END
        IF @us_code IS NULL OR @us_good IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP S15 the heater offers no F:EQUIPMENT_USER_STATUS (domain list), or its domain has no other allowed code';
        END
        ELSE
        BEGIN
            SET @err = 0;
            BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @us_code, @new_value = @us_bad, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err <> 50121 SET @txt += N' a code outside the allowed list gave ' + CAST(@err AS nvarchar(12)) + N';';
            SET @id = NULL;
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @us_code, @new_value = @us_good,
                 @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
            IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' an allowed code gave ' + ISNULL(@out, N'NULL') + N';';
            IF @txt = N'' PRINT 'OK   S15 user status: a code a template may not use (or no code) refused (50121), an allowed code accepted';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL S15' + @txt; END
        END

        /* ---- S16 no equipment moves ------------------------------------------------------------------------------------------------ */
        SET @checks += 1;
        SET @code = N'F:FUNCTIONAL_LOCATION'; SET @nv = N'SYN-L16';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv, @reason = @why, @requested_by = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err = 50119 PRINT 'OK   S16 a FUNCTIONAL_LOCATION change cannot be requested (50119; F-03, D-28)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S16 gave ' + CAST(@err AS varchar(12)); END

        /* ---- S17 R: target, replace a class (new, D-75) ------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        DECLARE @rcode nvarchar(200) = NULL, @oldcls nvarchar(20) = NULL, @newcls nvarchar(20) = NULL;
        SELECT TOP (1) @rcode = t.target_code, @oldcls = t.class_name FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t WHERE t.target_kind = N'R' ORDER BY t.target_code;
        SELECT TOP (1) @newcls = t.class_name FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL ORDER BY t.class_name;
        IF @rcode IS NULL AND EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = @aid AND c.equip_class IS NOT NULL)
        BEGIN
            SET @fails += 1;
            PRINT 'FAIL S17 R: target: the heater has an assigned class but app.fn_request_targets offers no R: row';
        END
        ELSE IF @rcode IS NULL OR @newcls IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP S17 R: target: the heater has no assigned class, or its class type has no unassigned class';
        END
        ELSE
        BEGIN
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @rcode, @new_value = @newcls,
                 @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @rr OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @rr IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @rr) INSERT INTO @mine VALUES (@rr);
            IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' the admin''s replacement gave ' + ISNULL(@out, N'NULL') + N';';
            DELETE FROM @chk;
            INSERT INTO @chk EXEC app.usp_request_checks @request_id = @rr, @actor_email = @u_admin;
            IF NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'OLD_VALUE_CURRENT' AND check_status = N'PASS')
                SET @txt += N' check 2 is not PASS while the old class is assigned and the new one is not;';
            SELECT @n = COUNT(*) FROM @chk WHERE check_status = N'FAIL' AND check_order <> 6;
            IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' of checks 1 to 5 and 7 FAIL;';
            EXEC app.usp_request_decide @request_id = @rr, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
            EXEC app.usp_request_decide @request_id = @rr, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
            IF ISNULL(@ns, N'') <> N'APPROVED' OR ISNULL(@na, 0) <> 1 SET @txt += N' two admin approvals gave ' + ISNULL(@ns, N'NULL') + N';';
            IF NOT EXISTS (SELECT 1 FROM app.approved_change AS a
                           WHERE a.change_request_id = @rr AND a.change_action = N'REPLACE_CLASS' AND a.target_table = N'equipment_class'
                             AND a.atlas_entity_id = @aid AND a.column_name IS NULL AND a.characteristic_name IS NULL
                             AND a.old_value COLLATE Latin1_General_BIN2 = @oldcls COLLATE Latin1_General_BIN2
                             AND a.class_name COLLATE Latin1_General_BIN2 = @newcls COLLATE Latin1_General_BIN2
                             AND a.new_value COLLATE Latin1_General_BIN2 = @newcls COLLATE Latin1_General_BIN2)
                SET @txt += N' no app.approved_change row REPLACE_CLASS (old_value = the class replaced, class_name = new_value = the new class);';
            IF @build IS NULL
            BEGIN
                EXEC app.usp_request_apply_approved @request_id = @rr, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
                IF ISNULL(@a_out, N'') <> N'WAITING' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N';';
            END
            IF @txt = N'' PRINT 'OK   S17 R: target: an admin replaces a class; check 2 PASS; final approval writes approved_change REPLACE_CLASS (old = replaced, class = value = new)';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL S17 R: target' + @txt; END
        END

        /* ---- E1 rule request without a value ------------------------------------------------------------------------------------------- */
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
            PRINT 'SKIP E1 the synthetic draft rule could not be saved (error ' + CAST(ISNULL(@err, 0) AS varchar(12)) + '; 50277 = RULES_SOURCE is RULES)';
        END
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM app.group_membership WHERE group_key = @hold AND user_email = @u_hold)
                INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@hold, @u_hold, 1, N'test:t_request_lifecycle');
            EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c4, @new_value = @null_v,
                 @reason = @why, @requested_by = @sysrule, @source_rule_id = @rule, @source_rule_version = @rver, @source_result_hash = @hash, @emit_result = @zero,
                 @o_request_id = @rx OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @rx IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @rx) INSERT INTO @mine VALUES (@rx);
            IF ISNULL(@out, N'') <> N'NEEDS_VALUE_CREATED'
               OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rx AND request_status = N'NEEDS_VALUE' AND new_value IS NULL
                                AND return_recipient_type = N'GROUP' AND return_recipient = @hold AND field_code = @f4 AND source_result_hash = @hash)
               OR NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @rx AND topic = N'REQUEST_NEEDS_VALUE' AND recipient_email = @u_hold)
                SET @txt += N' a rule result without a value gave ' + ISNULL(@out, N'NULL') + N' (held by the resolution group, told?);';
            SET @err = 0;
            BEGIN TRY EXEC app.usp_request_decide @request_id = @rx, @actor_email = @u_resp, @decision = @approve, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err <> 50134 SET @txt += N' a NEEDS_VALUE request could be decided (' + CAST(@err AS nvarchar(12)) + N');';
            EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c4, @new_value = @null_v,
                 @reason = @why, @requested_by = @sysrule, @source_rule_id = @rule, @source_rule_version = @rver, @source_result_hash = @hash, @emit_result = @zero,
                 @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF ISNULL(@out, N'') <> N'DUPLICATE_SUPPRESSED' OR @id <> @rx SET @txt += N' the same rule result again gave ' + ISNULL(@out, N'NULL') + N';';
            SET @nv = N'SYN-LE1';
            EXEC app.usp_request_resubmit @request_id = @rx, @actor_email = @u_hold, @new_value = @nv, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT;
            IF ISNULL(@ns, N'') <> N'PENDING_RESPONSIBLE'
               OR NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rx AND event_type = N'VALUE_PROVIDED' AND actor = @u_hold AND status_from = N'NEEDS_VALUE')
               OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rx AND new_value = N'SYN-LE1' AND return_recipient IS NULL AND reason = @why)
               OR EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rx AND event_type = N'VALUE_PROVIDED'
                            AND JSON_VALUE(event_details_json, '$.new_reason') IS NOT NULL)
                SET @txt += N' providing the value gave ' + ISNULL(@ns, N'NULL') + N' (value, holder cleared, reason kept without @reason?);';
            EXEC app.usp_request_decide @request_id = @rx, @actor_email = @u_resp, @decision = @reject, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
            EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c4, @new_value = @nv,
                 @reason = @why, @requested_by = @sysrule, @source_rule_id = @rule, @source_rule_version = @rver, @source_result_hash = @hash, @emit_result = @zero,
                 @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF ISNULL(@out, N'') <> N'DUPLICATE_SUPPRESSED' OR @id <> @rx SET @txt += N' after the rejection the rule result was not remembered (' + ISNULL(@out, N'NULL') + N');';
            IF @txt = N'' PRINT 'OK   E1 rule result without a value -> NEEDS_VALUE held by the resolution group (told); not decidable; VALUE_PROVIDED; duplicate and rejection memory';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + @txt; END
        END

        /* ---- E2 withdraw refused once approved --------------------------------------------------------------------------------------------- */
        SET @checks += 1;
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_cancel @request_id = @r1, @actor_email = @u_req, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err = 50172 AND EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPROVED')
            PRINT 'OK   E2 an APPROVED request waiting for gold cannot be withdrawn (50172)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL E2 withdrawing an APPROVED request gave ' + CAST(@err AS varchar(12)); END
    END

    ROLLBACK TRANSACTION;

    /* ---- E3 nothing left ------------------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN @mine AS m ON m.request_id = r.request_id)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE principal_key LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.group_membership WHERE user_email LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.notification WHERE recipient_email LIKE N'tl.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule WHERE rule_id = @rule)
        PRINT 'OK   E3 the rollback left no test people, requests, notifications or rules behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E3 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the message is not printed: a refusal can quote a value of the seed (hard rule 3)
    PRINT 'FAIL t_request_lifecycle stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' in ' + ISNULL(ERROR_PROCEDURE(), 'the test')
          + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ' (message withheld; everything was rolled back)';
END CATCH;

PRINT 't_request_lifecycle RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of '
      + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@skips AS varchar(12)) + ' skipped)';
