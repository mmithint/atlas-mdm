/* =====================================================================
   t_admin_people.sql        APP-9a: people, registration and the admin log (PLAN_3.0/11 section 5 ADM-01, ADM-12;
                             PLAN_3.0/09 sections 3.9, 3.10, 3.12; decisions D-78, D-105)
   Objects: app.usp_admin_people, app.usp_admin_person_save, app.usp_access_request_create, app.usp_access_request_mine,
            app.usp_access_request_decide, app.usp_admin_audit, app.fn_active_admins, app.fn_requester_rights,
            app.usp_identity_resolve, the append-only trigger of app.admin_audit_log.
   Runs on the seed: ONE TRANSACTION ROLLED BACK; never writes the data engineer's schemas; prints only OK / FAIL / SKIP /
   INFO lines with codes and counts, never a value (hard rule 3). Synthetic people (@example.test) and the role
   TA_PEOPLE_ADMIN exist only inside the transaction. For P8 the admin flag of every other role is cleared inside the
   transaction (rolled back), so the test's admin is the only admin. Final line: `t_admin_people RESULT: ...`

   P1  who: a blank actor and a non-admin get 50400 from the people read, the person save and the decision
   P2  invite: an e-mail that is not valid 50402; an unknown group 50420 and nothing written; a good invite writes the
       person (lower case, no user id, invited_by), its membership, and audit rows PERSON CREATE and MEMBERSHIP CREATE;
       the same e-mail in capitals 50403
   P3  an invited person is not registered (fn_requester_rights, usp_identity_resolve) and is listed as INVITED
   P4  request access: a user id that is not a GUID 50410; a bad e-mail 50402; a good request is PENDING and matched to
       the invited person; a second call returns the same request (is_new 0); the person is listed as REQUESTED;
       usp_access_request_mine returns PENDING
   P5  confirm: a non-admin 50400; an admin links the user id: registered, usp_identity_resolve returns the person,
       request CONFIRMED, audit ACCESS_REQUEST CONFIRM; confirming again 50413; the linked user id asking again 50411
   P6  a request that matches nobody: CONFIRM without a person 50414; REJECT closes it; the people list shows it
   P7  deactivate and reactivate: memberships stay; an inactive person is not resolved and not registered
   P8  lock-out guard: the only admin deactivating themself 50401; the person is still active and no audit row was
       added for it
   P9  the admin log read: usp_admin_audit filters by area; page 0 refused 50480
   P9b the admin log is append-only: UPDATE and DELETE refused (50901), each in its own rolled-back transaction
   P10 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_admin_people wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.access_request', N'U') IS NULL OR OBJECT_ID(N'app.usp_admin_person_save', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_access_request_decide', N'P') IS NULL OR OBJECT_ID(N'app.fn_active_admins', N'IF') IS NULL
BEGIN
    PRINT 'FAIL t_admin_people run the APP-9a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0, @one bit = 1, @one_set tinyint = 1, @k int;
DECLARE @u_admin nvarchar(256) = N'tp.admin@example.test', @u_other nvarchar(256) = N'tp.other@example.test',
        @u_new nvarchar(256) = N'tp.new@example.test', @u_new_caps nvarchar(256) = N'TP.New@Example.TEST',
        @u_stranger nvarchar(256) = N'tp.stranger@example.test', @blank nvarchar(256) = N' ', @bad_mail nvarchar(256) = N'not-an-email';
DECLARE @x_admin nvarchar(64) = N'00000000-0000-4000-8000-0000000a9101', @x_other nvarchar(64) = N'00000000-0000-4000-8000-0000000a9102',
        @x_new nvarchar(64) = N'00000000-0000-4000-8000-0000000a9103', @x_stranger nvarchar(64) = N'00000000-0000-4000-8000-0000000a9104',
        @x_bad nvarchar(64) = N'not-a-guid';
DECLARE @role nvarchar(64) = N'TA_PEOPLE_ADMIN', @grp nvarchar(64), @bad_grp nvarchar(64) = N'TA-NO-SUCH-GROUP';
DECLARE @invite nvarchar(12) = N'INVITE', @deact nvarchar(12) = N'DEACTIVATE', @react nvarchar(12) = N'REACTIVATE',
        @confirm nvarchar(10) = N'CONFIRM', @reject nvarchar(10) = N'REJECT', @name nvarchar(200) = N'TP New Person',
        @area_person nvarchar(20) = N'PERSON';
DECLARE @qid int, @qid2 int, @qid3 int, @isnew bit, @st nvarchar(10), @pid int, @audit_before int, @audit_after int, @reg bit, @who nvarchar(256);
DECLARE @people TABLE (identity_id int, user_email nvarchar(256), display_name nvarchar(100), status nvarchar(10), is_linked bit, is_admin bit,
                       invited_by nvarchar(256), invited_at_utc datetime2(3), bound_by nvarchar(256), bound_at_utc datetime2(3),
                       group_keys nvarchar(1000), direct_roles nvarchar(1000));
DECLARE @r1 TABLE (access_request_id int, status nvarchar(10), requested_at_utc datetime2(3), is_new bit);
DECLARE @r2 TABLE (access_request_id int, status nvarchar(10), requested_at_utc datetime2(3), decided_at_utc datetime2(3), decision_note nvarchar(400));
DECLARE @res TABLE (user_email nvarchar(256), display_name nvarchar(100));
DECLARE @aud TABLE (audit_id bigint, changed_at_utc datetime2(3), changed_by nvarchar(256), area nvarchar(20), object_key nvarchar(200),
                    action nvarchar(12), old_value_json nvarchar(4000), new_value_json nvarchar(4000));
DECLARE @audn TABLE (total_count int);

BEGIN TRY
    BEGIN TRANSACTION;

    /* setup: an admin (own role, assigned to the person) and a plain registered person */
    INSERT INTO app.role (role_name, description, can_view, can_submit_requests, can_request_edit_business_rules, can_publish_business_rules,
                          can_request_edit_evidence_guidance, can_publish_evidence_guidance, can_responsible_approve, can_accountable_approve,
                          can_manage_admin, is_active)
    VALUES (@role, N't_admin_people', 1, 1, 0, 0, 0, 0, 0, 0, 1, 1);
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by, bound_at_utc) VALUES
        (@x_admin, @u_admin, N'TP admin', 1, N'test:t_admin_people', SYSUTCDATETIME()),
        (@x_other, @u_other, N'TP other', 1, N'test:t_admin_people', SYSUTCDATETIME());
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, role_name, scope_type, is_active)
    VALUES (N'USER', @u_admin, @role, N'ALL_ORCM', 1);
    SELECT TOP (1) @grp = g.group_key FROM app.security_group AS g WHERE g.is_active = 1 ORDER BY g.group_key;

    /* ---- P1 who --------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_people @actor_email = @blank; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' people read, blank actor ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_people @actor_email = @u_other; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' people read, non-admin ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_person_save @actor_email = @u_other, @mode = @invite, @user_email = @u_new, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' person save, non-admin ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_access_request_decide @actor_email = @u_other, @access_request_id = 1, @decision = @reject, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' decision, non-admin ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   P1 a blank actor and a non-admin get 50400 (people read, person save, access decision)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P1' + @txt; END

    /* ---- P2 invite ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @invite, @user_email = @bad_mail, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50402 SET @txt += N' a bad e-mail gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @invite, @user_email = @u_new, @group_keys = @bad_grp, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50420 SET @txt += N' an unknown group gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u_new) SET @txt += N' the refused invite wrote the person;';
    SET @audit_before = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin);
    EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @invite, @user_email = @u_new_caps, @display_name = @name, @group_keys = @grp, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u_new AND external_id IS NULL AND is_active = 1 AND invited_by = @u_admin AND invited_at_utc IS NOT NULL AND bound_at_utc IS NULL)
        SET @txt += N' the invited person is not stored as invited (lower case, no user id, invited_by);';
    IF @grp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.group_membership WHERE group_key = @grp AND user_email = @u_new AND is_active = 1)
        SET @txt += N' the invite''s membership is missing;';
    IF NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'PERSON' AND action = N'CREATE' AND object_key = @u_new)
        SET @txt += N' no PERSON CREATE audit row;';
    IF @grp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'MEMBERSHIP' AND action = N'CREATE')
        SET @txt += N' no MEMBERSHIP CREATE audit row;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @invite, @user_email = @u_new_caps, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50403 SET @txt += N' the same e-mail again gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   P2 invite: bad e-mail 50402, unknown group 50420 (nothing written), invite stored without a user id with its membership and audit rows, duplicate 50403';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P2' + @txt; END

    /* ---- P3 an invited person is not registered ------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @reg = (SELECT u.is_registered FROM app.fn_requester_rights(@u_new) AS u);
    IF ISNULL(@reg, 1) <> 0 SET @txt += N' fn_requester_rights says registered;';
    INSERT INTO @people EXEC app.usp_admin_people @actor_email = @u_admin, @result_set = @one_set;
    IF NOT EXISTS (SELECT 1 FROM @people WHERE user_email = @u_new AND status = N'INVITED' AND is_linked = 0) SET @txt += N' not listed as INVITED;';
    IF NOT EXISTS (SELECT 1 FROM @people WHERE user_email = @u_admin AND status = N'ACTIVE' AND is_admin = 1) SET @txt += N' the admin is not listed as ACTIVE admin;';
    IF @txt = N'' PRINT 'OK   P3 an invited person is not registered and is listed as INVITED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P3' + @txt; END

    /* ---- P4 request access ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_access_request_create @external_id = @x_bad, @reported_email = @u_new; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50410 SET @txt += N' a user id that is not a GUID gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_access_request_create @external_id = @x_new, @reported_email = @bad_mail; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50402 SET @txt += N' a bad e-mail gave ' + CAST(@err AS nvarchar(12)) + N';';
    INSERT INTO @r1 EXEC app.usp_access_request_create @external_id = @x_new, @reported_email = @u_new_caps, @reported_name = @name;
    SELECT @qid = access_request_id, @isnew = is_new, @st = status FROM @r1;
    SET @pid = (SELECT identity_id FROM app.principal_identity WHERE user_email = @u_new);
    IF @qid IS NULL OR @st <> N'PENDING' OR @isnew <> 1 SET @txt += N' the first request is not a new PENDING one;';
    IF NOT EXISTS (SELECT 1 FROM app.access_request WHERE access_request_id = @qid AND matched_identity_id = @pid AND reported_email = @u_new)
        SET @txt += N' not matched to the invited person (or the e-mail not lower-cased);';
    DELETE FROM @r1;
    INSERT INTO @r1 EXEC app.usp_access_request_create @external_id = @x_new, @reported_email = @u_new;
    IF NOT EXISTS (SELECT 1 FROM @r1 WHERE access_request_id = @qid AND is_new = 0) SET @txt += N' a second call did not return the same request;';
    IF (SELECT COUNT(*) FROM app.access_request WHERE external_id = @x_new) <> 1 SET @txt += N' more than one request was stored;';
    DELETE FROM @people;
    INSERT INTO @people EXEC app.usp_admin_people @actor_email = @u_admin, @result_set = @one_set;
    IF NOT EXISTS (SELECT 1 FROM @people WHERE user_email = @u_new AND status = N'REQUESTED') SET @txt += N' not listed as REQUESTED;';
    INSERT INTO @r2 EXEC app.usp_access_request_mine @external_id = @x_new;
    IF NOT EXISTS (SELECT 1 FROM @r2 WHERE access_request_id = @qid AND status = N'PENDING') SET @txt += N' usp_access_request_mine does not return PENDING;';
    IF @txt = N'' PRINT 'OK   P4 request access: bad id 50410, bad e-mail 50402, one PENDING request matched to the invite, repeat returns it, listed REQUESTED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P4' + @txt; END

    /* ---- P5 confirm -------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @qid IS NULL
    BEGIN SET @skips += 1; PRINT 'SKIP P5 no access request from P4'; END
    ELSE
    BEGIN
        EXEC app.usp_access_request_decide @actor_email = @u_admin, @access_request_id = @qid, @decision = @confirm, @emit_result = @zero;
        IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE identity_id = @pid AND external_id = @x_new AND bound_by = @u_admin AND bound_at_utc IS NOT NULL)
            SET @txt += N' the user id was not linked;';
        IF ISNULL((SELECT u.is_registered FROM app.fn_requester_rights(@u_new) AS u), 0) <> 1 SET @txt += N' not registered after confirm;';
        INSERT INTO @res EXEC app.usp_identity_resolve @external_id = @x_new;
        SET @who = (SELECT TOP (1) user_email FROM @res);
        IF ISNULL(@who, N'') <> @u_new SET @txt += N' usp_identity_resolve does not return the person;';
        IF NOT EXISTS (SELECT 1 FROM app.access_request WHERE access_request_id = @qid AND status = N'CONFIRMED' AND decided_by = @u_admin)
            SET @txt += N' the request is not CONFIRMED;';
        IF NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'ACCESS_REQUEST' AND action = N'CONFIRM')
            SET @txt += N' no ACCESS_REQUEST CONFIRM audit row;';
        SET @err = 0; BEGIN TRY EXEC app.usp_access_request_decide @actor_email = @u_admin, @access_request_id = @qid, @decision = @confirm, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50413 SET @txt += N' confirming again gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_access_request_create @external_id = @x_new, @reported_email = @u_new; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50411 SET @txt += N' the linked user id asking again gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   P5 confirm links the user id (registered, resolved, CONFIRMED, audited); again 50413; asking again 50411';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P5' + @txt; END
    END

    /* ---- P6 a request that matches nobody ------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DELETE FROM @r1;
    INSERT INTO @r1 EXEC app.usp_access_request_create @external_id = @x_stranger, @reported_email = @u_stranger;
    SET @qid2 = (SELECT access_request_id FROM @r1);
    IF NOT EXISTS (SELECT 1 FROM app.access_request WHERE access_request_id = @qid2 AND matched_identity_id IS NULL) SET @txt += N' matched someone;';
    SET @err = 0; BEGIN TRY EXEC app.usp_access_request_decide @actor_email = @u_admin, @access_request_id = @qid2, @decision = @confirm, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50414 SET @txt += N' confirm without a person gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_access_request_decide @actor_email = @u_admin, @access_request_id = @qid2, @decision = @reject, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.access_request WHERE access_request_id = @qid2 AND status = N'REJECTED') SET @txt += N' not REJECTED;';
    IF EXISTS (SELECT 1 FROM app.principal_identity WHERE external_id = @x_stranger) SET @txt += N' the rejected user id was linked;';
    IF @txt = N'' PRINT 'OK   P6 a request matching nobody: confirm without a person 50414, reject closes it, nothing linked';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P6' + @txt; END

    /* ---- P7 deactivate and reactivate --------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @n = (SELECT COUNT(*) FROM app.group_membership WHERE user_email = @u_new AND is_active = 1);
    EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @deact, @user_email = @u_new, @emit_result = @zero;
    IF ISNULL((SELECT u.is_registered FROM app.fn_requester_rights(@u_new) AS u), 1) <> 0 SET @txt += N' still registered when inactive;';
    DELETE FROM @res;
    INSERT INTO @res EXEC app.usp_identity_resolve @external_id = @x_new;
    IF EXISTS (SELECT 1 FROM @res) SET @txt += N' an inactive person is still resolved;';
    IF (SELECT COUNT(*) FROM app.group_membership WHERE user_email = @u_new AND is_active = 1) <> @n SET @txt += N' memberships changed (D-105: they stay);';
    EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @react, @user_email = @u_new, @emit_result = @zero;
    IF ISNULL((SELECT u.is_registered FROM app.fn_requester_rights(@u_new) AS u), 0) <> 1 SET @txt += N' not registered after reactivation;';
    IF NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'PERSON' AND action = N'DEACTIVATE')
       OR NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'PERSON' AND action = N'REACTIVATE')
        SET @txt += N' DEACTIVATE / REACTIVATE not audited;';
    IF @txt = N'' PRINT 'OK   P7 deactivate: not resolved, not registered, memberships kept (' + CAST(@n AS varchar(12)) + '); reactivate restores; both audited';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P7' + @txt; END

    /* ---- P8 lock-out guard -------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    UPDATE app.role SET can_manage_admin = 0 WHERE role_name <> @role AND can_manage_admin = 1;
    SET @n = (SELECT COUNT(*) FROM app.fn_active_admins());
    IF @n <> 1
    BEGIN SET @skips += 1; PRINT 'SKIP P8 the test admin is not the only admin after clearing the other roles'' flags (' + CAST(@n AS varchar(12)) + ')'; END
    ELSE
    BEGIN
        SET @audit_before = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin);
        SET @err = 0; BEGIN TRY EXEC app.usp_admin_person_save @actor_email = @u_admin, @mode = @deact, @user_email = @u_admin, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50401 SET @txt += N' deactivating the last admin gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u_admin AND is_active = 1) SET @txt += N' the refused change was not undone;';
        SET @audit_after = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin);
        IF @audit_after <> @audit_before SET @txt += N' the refused change left an audit row;';
        IF @@TRANCOUNT <> 1 SET @txt += N' the test transaction was lost;';
        IF @txt = N'' PRINT 'OK   P8 lock-out guard: the last admin cannot deactivate themself (50401); undone, not audited';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P8' + @txt; END
    END

    /* ---- P9 the admin log read (the trigger is checked after the rollback, P9b) ------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @aud EXEC app.usp_admin_audit @actor_email = @u_admin, @area = @area_person, @changed_by = @u_admin, @result_set = @one_set;
    SET @n = (SELECT COUNT(*) FROM @aud); SET @m = (SELECT COUNT(*) FROM @aud WHERE area <> N'PERSON');
    IF @n < 3 OR @m <> 0 SET @txt += N' the PERSON filter returned ' + CAST(@n AS nvarchar(12)) + N' rows, ' + CAST(@m AS nvarchar(12)) + N' of other areas;';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_audit @actor_email = @u_admin, @page = 0; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50480 SET @txt += N' page 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   P9 the audit read filters by area (' + CAST(@n AS varchar(12)) + ' PERSON rows); page 0 50480';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P9' + @txt; END

    ROLLBACK TRANSACTION;

    /* ---- P9b the admin log is append-only. An error raised in a trigger dooms the transaction it runs in, so each
       statement gets its own small transaction, rolled back (as t_apply_approved A8). */
    SET @checks += 1; SET @txt = N'';
    SET @k = 1;
    WHILE @k <= 2
    BEGIN
        SET @err = 0;
        BEGIN TRY
            BEGIN TRANSACTION;
            INSERT INTO app.admin_audit_log (changed_by, area, object_key, action) VALUES (@u_admin, N'PERSON', N'test:t_admin_people', N'UPDATE');
            BEGIN TRY
                IF @k = 1 UPDATE app.admin_audit_log SET object_key = N'x' WHERE changed_by = @u_admin;
                IF @k = 2 DELETE FROM app.admin_audit_log WHERE changed_by = @u_admin;
            END TRY
            BEGIN CATCH
                SET @err = ERROR_NUMBER();
            END CATCH;
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            IF @err = 0 SET @err = ERROR_NUMBER();
        END CATCH;
        IF @err <> 50901 SET @txt += CASE WHEN @k = 1 THEN N' UPDATE' ELSE N' DELETE' END + N' gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @k += 1;
    END
    IF @txt = N'' PRINT 'OK   P9b the admin log refuses UPDATE and DELETE (50901)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P9b' + @txt; END

    /* ---- P10 nothing left ----------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other, @u_new, @u_stranger))
       AND NOT EXISTS (SELECT 1 FROM app.access_request WHERE external_id IN (@x_new, @x_stranger))
       AND NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin)
       AND NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @role)
        PRINT 'OK   P10 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P10 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_admin_people RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_admin_people error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_admin_people RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
