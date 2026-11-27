/* =====================================================================
   t_admin_access.sql        APP-9a: groups, memberships, role assignments, roles, routes, the read-only lists and the
                             lock-out guard (PLAN_3.0/11 section 5 ADM-02 to ADM-09; PLAN_3.0/09 section 3; D-74, D-78, D-105)
   Objects: app.usp_admin_groups, app.usp_admin_membership_set, app.usp_admin_assignments, app.usp_admin_assignment_save,
            app.usp_admin_roles, app.usp_admin_role_save, app.usp_admin_routes, app.usp_admin_route_save,
            app.usp_admin_reference, app.fn_active_admins, app.fn_profit_center_choices.
   Runs on the seed: ONE TRANSACTION ROLLED BACK; never writes the data engineer's schemas; prints only OK / FAIL / SKIP /
   INFO lines with codes and counts, never a value (hard rule 3). Synthetic people (@example.test), the group
   TA-ACCESS-GROUP and the roles TA_ACCESS_ADMIN / TA_NEW_ROLE exist only inside the transaction. For A7 the admin flag
   of every other role is cleared inside the transaction (rolled back). Final line: `t_admin_access RESULT: ...`

   A1  who: a non-admin gets 50400 from every read and write of this file
   A2  memberships: add (CREATE), add again 50422, remove (DEACTIVATE, the row kept), unknown group 50420, unknown person
       50421; each change audited; the group read counts active 2 / registered 1 for an invited + a registered member
   A3  role assignments: unknown role 50430; unknown group 50432; a list without names, names with ALL_ORCM and an unknown
       profit centre 50431; a list assignment stores its scope rows; UPDATE to ALL_ORCM removes them; deactivate and
       reactivate; each audited (SKIP the list part when no profit centre is known)
   A4  roles: a name that is not valid 50440; create; the same name again 50440; update the flags; GeneralViewer cannot be
       deactivated 50442; deactivate and reactivate; unknown role 50441
   A5  routes: a stage that is neither a role nor an alias 50450; LIST without classes and ANY with classes 50451; a bad
       entity 50453; create a LIST route with two classes; UPDATE to ANY removes them; deactivate; unknown route 50452
   A6  read-only lists: an unknown area 50470; CLASS_VALUES without a class 50471; INFO counts of the lists and whether
       the field map is configured (GS9)
   A7  lock-out guard through a group (the test admin is the only admin): removing the membership, deactivating the
       assignment, clearing the role's admin flag and deactivating the role are each refused (50401) and undone
   A8  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_admin_access wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_admin_assignment_save', N'P') IS NULL OR OBJECT_ID(N'app.usp_admin_route_save', N'P') IS NULL
   OR OBJECT_ID(N'app.fn_active_admins', N'IF') IS NULL OR OBJECT_ID(N'app.admin_audit_log', N'U') IS NULL
BEGIN
    PRINT 'FAIL t_admin_access run the APP-9a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @k int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0, @one bit = 1;
DECLARE @u_admin nvarchar(256) = N'ta.admin@example.test', @u_other nvarchar(256) = N'ta.other@example.test',
        @u_inv nvarchar(256) = N'ta.invited@example.test', @u_ghost nvarchar(256) = N'ta.ghost@example.test';
DECLARE @grp nvarchar(64) = N'TA-ACCESS-GROUP', @bad_grp nvarchar(64) = N'TA-NO-SUCH-GROUP', @arole nvarchar(64) = N'TA_ACCESS_ADMIN',
        @nrole nvarchar(100) = N'TA_NEW_ROLE', @bad_role nvarchar(100) = N'9 bad/role', @gv nvarchar(100) = N'GeneralViewer', @no_role nvarchar(64) = N'TA_NO_SUCH_ROLE';
DECLARE @create nvarchar(12) = N'CREATE', @update nvarchar(12) = N'UPDATE', @deact nvarchar(12) = N'DEACTIVATE', @react nvarchar(12) = N'REACTIVATE';
DECLARE @t_user nvarchar(10) = N'USER', @t_group nvarchar(10) = N'GROUP', @all nvarchar(20) = N'ALL_ORCM', @list nvarchar(20) = N'PROFIT_CENTER_LIST',
        @pc nvarchar(40), @no_pc nvarchar(40) = N'TA NO SUCH PROFIT CENTRE', @empty nvarchar(10) = N'';
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @bad_ent nvarchar(10) = N'PUMP', @upd nvarchar(10) = N'UPDATE', @field nvarchar(64) = N'TA_FIELD',
        @cs_list nvarchar(10) = N'LIST', @cs_any nvarchar(10) = N'ANY', @classes nvarchar(100) = N'TA_CLASS_A,TA_CLASS_B', @resp nvarchar(64), @acc nvarchar(64);
DECLARE @aid int, @gaid int, @rid int, @gone int = 2000000000;
DECLARE @a_domains nvarchar(20) = N'DOMAINS', @a_classes nvarchar(20) = N'CLASSES', @a_values nvarchar(20) = N'CLASS_VALUES', @a_map nvarchar(20) = N'FIELD_MAP', @a_bad nvarchar(20) = N'NOPE';
DECLARE @act_n int, @reg_n int, @cfg bit, @rows int;
DECLARE @dom TABLE (row_count int, truncated bit);
DECLARE @cls TABLE (class_type nvarchar(3), class nvarchar(20), class_description nvarchar(40), characteristic_count int);

BEGIN TRY
    BEGIN TRANSACTION;

    /* setup: an admin through a group (role TA_ACCESS_ADMIN assigned to group TA-ACCESS-GROUP), a plain registered
       person, an invited person without a user id */
    INSERT INTO app.role (role_name, description, can_view, can_submit_requests, can_request_edit_business_rules, can_publish_business_rules,
                          can_request_edit_evidence_guidance, can_publish_evidence_guidance, can_responsible_approve, can_accountable_approve,
                          can_manage_admin, is_active)
    VALUES (@arole, N't_admin_access', 1, 1, 0, 0, 0, 0, 0, 0, 1, 1);
    INSERT INTO app.security_group (group_key, display_name, group_source, entra_object_id, is_active) VALUES (@grp, N'TA access group', NULL, NULL, 1);
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by, bound_at_utc) VALUES
        (N'00000000-0000-4000-8000-0000000a9201', @u_admin, N'TA admin', 1, N'test:t_admin_access', SYSUTCDATETIME()),
        (N'00000000-0000-4000-8000-0000000a9202', @u_other, N'TA other', 1, N'test:t_admin_access', SYSUTCDATETIME()),
        (NULL, @u_inv, N'TA invited', 1, NULL, NULL);
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, role_name, scope_type, is_active) VALUES (N'GROUP', @grp, @arole, N'ALL_ORCM', 1);
    SET @gaid = CAST(SCOPE_IDENTITY() AS int);
    INSERT INTO app.group_membership (group_key, user_email, is_active, added_by) VALUES (@grp, @u_admin, 1, N'test:t_admin_access');
    SELECT TOP (1) @pc = c.profit_center_name FROM app.fn_profit_center_choices() AS c ORDER BY c.profit_center_name;
    SELECT TOP (1) @resp = r.role_name FROM app.role AS r WHERE r.is_active = 1 AND r.role_name <> @arole ORDER BY r.role_name;
    SET @acc = @resp;

    /* ---- A1 who -------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_groups @actor_email = @u_other; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' groups ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignments @actor_email = @u_other; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' assignments ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_roles @actor_email = @u_other; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' roles ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_routes @actor_email = @u_other; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' routes ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_reference @actor_email = @u_other, @area = @a_domains; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' reference ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_membership_set @actor_email = @u_other, @group_key = @grp, @user_email = @u_other, @is_member = @one, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' membership ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_other, @mode = @deact, @assignment_id = @gaid, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' assignment save ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_other, @mode = @deact, @role_name = @arole, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' role save ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_other, @mode = @deact, @route_id = @gone, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' route save ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   A1 a non-admin gets 50400 from every Admin read and write of this file';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A1' + @txt; END

    /* ---- A2 memberships ----------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_other, @is_member = @one, @emit_result = @zero;
    EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_inv, @is_member = @one, @emit_result = @zero;
    IF (SELECT COUNT(*) FROM app.group_membership WHERE group_key = @grp AND user_email IN (@u_other, @u_inv) AND is_active = 1) <> 2 SET @txt += N' add did not write two active rows;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_other, @is_member = @one, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50422 SET @txt += N' add again gave ' + CAST(@err AS nvarchar(12)) + N';';
    /* group counts: admin + other registered, invited not: active 3, registered 2 */
    SELECT @act_n = COUNT(*), @reg_n = ISNULL(SUM(CASE WHEN i.identity_id IS NOT NULL THEN 1 ELSE 0 END), 0)
    FROM app.group_membership AS m
    LEFT JOIN app.principal_identity AS i ON i.user_email = m.user_email AND i.is_active = 1 AND i.external_id IS NOT NULL
    WHERE m.group_key = @grp AND m.is_active = 1;
    IF @act_n <> 3 OR @reg_n <> 2 SET @txt += N' active / registered members ' + CAST(@act_n AS nvarchar(12)) + N' / ' + CAST(@reg_n AS nvarchar(12)) + N' (expected 3 / 2);';
    EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_inv, @is_member = @zero, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.group_membership WHERE group_key = @grp AND user_email = @u_inv AND is_active = 0) SET @txt += N' remove did not keep an inactive row;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @bad_grp, @user_email = @u_other, @is_member = @one, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50420 SET @txt += N' unknown group gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_ghost, @is_member = @one, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50421 SET @txt += N' unknown person gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @n = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'MEMBERSHIP');
    IF @n <> 3 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' MEMBERSHIP audit rows (expected 3);';
    IF @txt = N'' PRINT 'OK   A2 memberships: add, add again 50422, remove keeps the row, unknown group 50420, unknown person 50421; 3 audit rows; registered members counted apart from invited ones';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A2' + @txt; END

    /* ---- A3 role assignments -------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_user, @principal_key = @u_other, @role_name = @no_role, @scope_type = @all, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50430 SET @txt += N' unknown role gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_group, @principal_key = @bad_grp, @role_name = @arole, @scope_type = @all, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50432 SET @txt += N' unknown group gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_user, @principal_key = @u_other, @role_name = @arole, @scope_type = @list, @profit_centers = @empty, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50431 SET @txt += N' a list without names gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_user, @principal_key = @u_other, @role_name = @arole, @scope_type = @list, @profit_centers = @no_pc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50431 SET @txt += N' an unknown profit centre gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @pc IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A3 no profit centre is known (no scope rows and none in gold); the list part is not tested';
    END
    ELSE
    BEGIN
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_user, @principal_key = @u_other, @role_name = @arole, @scope_type = @all, @profit_centers = @pc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50431 SET @txt += N' names with ALL_ORCM gave ' + CAST(@err AS nvarchar(12)) + N';';
        /* write procedures use SAVE TRANSACTION, which INSERT ... EXEC refuses (3916): the new id is read from the table */
        EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @create, @principal_type = @t_user, @principal_key = @u_other, @role_name = @arole, @scope_type = @list, @profit_centers = @pc, @emit_result = @zero;
        SET @aid = (SELECT MAX(assignment_id) FROM app.principal_role_assignment WHERE principal_type = N'USER' AND principal_key = @u_other AND role_name = @arole);
        IF (SELECT COUNT(*) FROM app.principal_role_assignment_scope WHERE assignment_id = @aid) <> 1 SET @txt += N' the list assignment has no scope row;';
        EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @update, @assignment_id = @aid, @role_name = @arole, @scope_type = @all, @emit_result = @zero;
        IF EXISTS (SELECT 1 FROM app.principal_role_assignment_scope WHERE assignment_id = @aid)
           OR NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE assignment_id = @aid AND scope_type = N'ALL_ORCM')
            SET @txt += N' UPDATE to ALL_ORCM did not clear the scope;';
        EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @deact, @assignment_id = @aid, @emit_result = @zero;
        EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @react, @assignment_id = @aid, @emit_result = @zero;
        IF NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE assignment_id = @aid AND is_active = 1) SET @txt += N' not active after reactivation;';
        SET @n = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'ROLE_ASSIGNMENT');
        IF @n <> 4 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' ROLE_ASSIGNMENT audit rows (expected 4);';
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @deact, @assignment_id = @gone, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50433 SET @txt += N' unknown assignment gave ' + CAST(@err AS nvarchar(12)) + N';';
    END
    IF @txt = N'' PRINT 'OK   A3 role assignments: refusals 50430 / 50431 / 50432 / 50433; a list scope stored and cleared by ALL_ORCM; deactivate / reactivate; audited';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A3' + @txt; END

    /* ---- A4 roles ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @create, @role_name = @bad_role, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50440 SET @txt += N' a bad name gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @create, @role_name = @nrole, @can_view = @one, @can_submit_requests = @one, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @nrole AND can_view = 1 AND can_submit_requests = 1 AND can_manage_admin = 0 AND is_active = 1) SET @txt += N' create did not store the flags;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @create, @role_name = @nrole, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50440 SET @txt += N' the same name again gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @update, @role_name = @nrole, @can_view = @one, @can_responsible_approve = @one, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @nrole AND can_responsible_approve = 1 AND can_submit_requests = 0) SET @txt += N' update did not set the flags;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @deact, @role_name = @gv, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50442 SET @txt += N' deactivating GeneralViewer gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @deact, @role_name = @nrole, @emit_result = @zero;
    EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @react, @role_name = @nrole, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @nrole AND is_active = 1) SET @txt += N' not active after reactivation;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @update, @role_name = @no_role, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50441 SET @txt += N' unknown role gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @n = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'ROLE' AND object_key = @nrole);
    IF @n <> 4 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' ROLE audit rows (expected 4);';
    IF @txt = N'' PRINT 'OK   A4 roles: bad name and duplicate 50440, create / update flags, GeneralViewer 50442, deactivate / reactivate, unknown 50441; audited';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A4' + @txt; END

    /* ---- A5 routes --------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @create, @entity_type = @eq, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_any, @responsible_role = @no_role, @accountable_role = @acc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50450 SET @txt += N' an unknown stage role gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @create, @entity_type = @eq, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_list, @class_codes = @empty, @responsible_role = @resp, @accountable_role = @acc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50451 SET @txt += N' LIST without classes gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @create, @entity_type = @eq, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_any, @class_codes = @classes, @responsible_role = @resp, @accountable_role = @acc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50451 SET @txt += N' ANY with classes gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @create, @entity_type = @bad_ent, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_any, @responsible_role = @resp, @accountable_role = @acc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50453 SET @txt += N' a bad entity gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @create, @entity_type = @eq, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_list, @class_codes = @classes, @responsible_role = @resp, @accountable_role = @acc, @emit_result = @zero;
    SET @rid = (SELECT MAX(route_id) FROM app.approval_route WHERE field_or_characteristic = @field);
    IF (SELECT COUNT(*) FROM app.approval_route_class WHERE route_id = @rid) <> 2 SET @txt += N' the LIST route does not have two classes;';
    EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @update, @route_id = @rid, @entity_type = @eq, @request_action = @upd, @field_or_characteristic = @field, @class_scope = @cs_any, @responsible_role = @resp, @accountable_role = @acc, @emit_result = @zero;
    IF EXISTS (SELECT 1 FROM app.approval_route_class WHERE route_id = @rid) SET @txt += N' UPDATE to ANY kept classes;';
    EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @deact, @route_id = @rid, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.approval_route WHERE route_id = @rid AND is_active = 0) SET @txt += N' not inactive after deactivation;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_route_save @actor_email = @u_admin, @mode = @deact, @route_id = @gone, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50452 SET @txt += N' unknown route gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @n = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'ROUTE');
    IF @n <> 3 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' ROUTE audit rows (expected 3);';
    IF @txt = N'' PRINT 'OK   A5 routes: 50450 / 50451 / 50453 / 50452; a LIST route with two classes, UPDATE to ANY clears them, deactivate; audited';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A5' + @txt; END

    /* ---- A6 read-only lists ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_reference @actor_email = @u_admin, @area = @a_bad; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50470 SET @txt += N' an unknown area gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_reference @actor_email = @u_admin, @area = @a_values; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50471 SET @txt += N' CLASS_VALUES without a class gave ' + CAST(@err AS nvarchar(12)) + N';';
    INSERT INTO @cls EXEC app.usp_admin_reference @actor_email = @u_admin, @area = @a_classes;
    SET @n = (SELECT COUNT(*) FROM app.vw_cfg_column_domain);
    SET @m = (SELECT COUNT(*) FROM app.vw_ref_domain_value);
    SET @k = (SELECT COUNT(*) FROM @cls);
    SET @cfg = CASE WHEN EXISTS (SELECT 1 FROM app.vw_cfg_evolve_field_map WHERE is_active = 1) THEN 1 ELSE 0 END;
    PRINT 'INFO A6 field-to-list rows ' + CAST(@n AS varchar(12)) + ', list values ' + CAST(@m AS varchar(12)) + ', classes ' + CAST(@k AS varchar(12))
        + ', field map configured ' + CAST(@cfg AS varchar(1)) + ' (0 = "not configured by the data engineer yet", GS9)';
    IF @txt = N'' PRINT 'OK   A6 read-only lists: unknown area 50470, CLASS_VALUES without a class 50471, the class list reads';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A6' + @txt; END

    /* ---- A7 lock-out guard through a group -------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    /* Only the test admin may hold the admin right here: A2 made ta.other a member of the admin group, and A3 gave
       ta.other the admin role directly. Both are switched off (inside the transaction, rolled back). */
    UPDATE app.group_membership SET is_active = 0 WHERE group_key = @grp AND user_email <> @u_admin;
    UPDATE app.principal_role_assignment SET is_active = 0 WHERE role_name = @arole AND assignment_id <> @gaid;
    UPDATE app.role SET can_manage_admin = 0 WHERE role_name <> @arole AND can_manage_admin = 1;
    SET @n = (SELECT COUNT(*) FROM app.fn_active_admins());
    IF @n <> 1
    BEGIN
        SET @m = (SELECT COUNT(*) FROM app.fn_active_admins() AS a WHERE a.user_email LIKE N'%@example.test');
        SET @skips += 1;
        PRINT 'SKIP A7 the test admin is not the only admin after clearing the other roles'' flags (' + CAST(@n AS varchar(12)) + ' admins, '
            + CAST(@m AS varchar(12)) + ' of them synthetic test people)';
    END
    ELSE
    BEGIN
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_membership_set @actor_email = @u_admin, @group_key = @grp, @user_email = @u_admin, @is_member = @zero, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50401 SET @txt += N' removing the membership gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_assignment_save @actor_email = @u_admin, @mode = @deact, @assignment_id = @gaid, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50401 SET @txt += N' deactivating the assignment gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @update, @role_name = @arole, @can_view = @one, @can_manage_admin = @zero, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50401 SET @txt += N' clearing the admin flag gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_role_save @actor_email = @u_admin, @mode = @deact, @role_name = @arole, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50401 SET @txt += N' deactivating the role gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF (SELECT COUNT(*) FROM app.fn_active_admins()) <> 1 SET @txt += N' a refused change was not undone;';
        IF @@TRANCOUNT <> 1 SET @txt += N' the test transaction was lost;';
        IF @txt = N'' PRINT 'OK   A7 lock-out guard through a group: membership, assignment, admin flag and role deactivation each refused (50401) and undone';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A7' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- A8 nothing left ----------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other, @u_inv))
       AND NOT EXISTS (SELECT 1 FROM app.security_group WHERE group_key = @grp)
       AND NOT EXISTS (SELECT 1 FROM app.role WHERE role_name IN (@arole, @nrole))
       AND NOT EXISTS (SELECT 1 FROM app.approval_route WHERE field_or_characteristic = @field)
       AND NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin)
        PRINT 'OK   A8 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A8 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_admin_access RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_admin_access error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_admin_access RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
