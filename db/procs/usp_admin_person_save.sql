/* =====================================================================
   app.usp_admin_person_save    APP-9a; ADM-01 (PLAN_3.0/11 section 5); function saveAdminPerson
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   @mode:
     INVITE      a new person: e-mail (lower-cased, unique, D-105) and name; no user id yet (it is filled when an admin
                 confirms their access request, usp_access_request_decide). @group_keys (comma list, optional) adds
                 active memberships of active groups in the same transaction. Roles are given in Role assignments
                 (ADM-04), because a role needs a scope.
     UPDATE      the display name
     DEACTIVATE  is_active = 0; memberships and assignments stay as they are (D-105)
     REACTIVATE  is_active = 1
   Who: an admin - else 50400. Lock-out guard (D-105): a change that leaves no active admin is rolled back - 50401.
   Refusals: 50402 e-mail not valid; 50403 e-mail already known; 50404 no such person; 50405 name too long or the mode
   unknown; 50420 a group key unknown or inactive.
   Every change writes one app.admin_audit_log row (area PERSON; MEMBERSHIP rows for the invite's groups) in the same
   transaction (its own, or a savepoint inside the caller's). Result (when @emit_result = 1): ONE row (identity_id, user_email, is_active).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_person_save
    @actor_email  nvarchar(256),
    @mode         nvarchar(12),
    @user_email   nvarchar(256),
    @display_name nvarchar(200) = NULL,
    @group_keys   nvarchar(2000) = NULL,
    @emit_result  bit = 1
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @m nvarchar(12) = UPPER(LTRIM(RTRIM(@mode)));
    DECLARE @e nvarchar(256) = LOWER(LTRIM(RTRIM(@user_email)));
    DECLARE @name nvarchar(200) = NULLIF(LTRIM(RTRIM(@display_name)), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change people.', 1;
    IF @m IS NULL OR @m NOT IN (N'INVITE', N'UPDATE', N'DEACTIVATE', N'REACTIVATE')
        THROW 50405, N'The change must be INVITE, UPDATE, DEACTIVATE or REACTIVATE.', 1;
    IF @e IS NULL OR LEN(@e) < 6 OR @e NOT LIKE N'%_@_%._%' OR @e LIKE N'% %' OR @e LIKE N'%@%@%'
        THROW 50402, N'Enter a valid e-mail address.', 1;
    IF LEN(@name) > 100
        THROW 50405, N'The name can be at most 100 characters.', 1;

    DECLARE @id int, @old nvarchar(max), @new nvarchar(max), @act nvarchar(12), @area nvarchar(20) = N'PERSON';
    DECLARE @groups TABLE (group_key nvarchar(64) NOT NULL PRIMARY KEY);
    IF @m = N'INVITE' AND NULLIF(LTRIM(RTRIM(@group_keys)), N'') IS NOT NULL
    BEGIN
        INSERT INTO @groups (group_key)
        SELECT DISTINCT LTRIM(RTRIM(s.value)) FROM STRING_SPLIT(@group_keys, N',') AS s WHERE LTRIM(RTRIM(s.value)) <> N'';
        IF EXISTS (SELECT 1 FROM @groups AS g WHERE NOT EXISTS (SELECT 1 FROM app.security_group AS sg WHERE sg.group_key = g.group_key AND sg.is_active = 1))
            THROW 50420, N'A group is unknown or inactive.', 1;
    END

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
    IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_person_save;

    SELECT @id = i.identity_id,
           @old = (SELECT i.user_email, i.display_name, i.is_active, CAST(CASE WHEN i.external_id IS NULL THEN 0 ELSE 1 END AS bit) AS is_linked
                   FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM app.principal_identity AS i WITH (UPDLOCK, HOLDLOCK)
    WHERE i.user_email = @e;

    IF @m = N'INVITE'
    BEGIN
        IF @id IS NOT NULL
            THROW 50403, N'A person with this e-mail is already known.', 1;
        INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by, bound_at_utc, invited_by, invited_at_utc)
        VALUES (NULL, @e, CAST(@name AS nvarchar(100)), 1, NULL, NULL, @by, SYSUTCDATETIME());
        SET @id = CAST(SCOPE_IDENTITY() AS int);
        SET @act = N'CREATE';
    END
    ELSE
    BEGIN
        IF @id IS NULL
            THROW 50404, N'There is no person with this e-mail.', 1;
        IF @m = N'UPDATE'
        BEGIN
            UPDATE app.principal_identity SET display_name = CAST(@name AS nvarchar(100)) WHERE identity_id = @id;
            SET @act = N'UPDATE';
        END
        ELSE
        BEGIN
            UPDATE app.principal_identity SET is_active = CASE WHEN @m = N'DEACTIVATE' THEN 0 ELSE 1 END WHERE identity_id = @id;
            SET @act = @m;
        END
    END

    IF NOT EXISTS (SELECT 1 FROM app.fn_active_admins())
        THROW 50401, N'This change would leave no active admin, so it was not made.', 1;

    SET @new = (SELECT i.user_email, i.display_name, i.is_active, CAST(CASE WHEN i.external_id IS NULL THEN 0 ELSE 1 END AS bit) AS is_linked
                FROM app.principal_identity AS i WHERE i.identity_id = @id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @e, @action = @act, @old_value_json = @old, @new_value_json = @new;

    /* the invite's groups: one MEMBERSHIP row each (a removed membership is re-activated) */
    DECLARE @g nvarchar(64), @mk nvarchar(200), @mnew nvarchar(max), @mold nvarchar(max), @marea nvarchar(20) = N'MEMBERSHIP', @mact nvarchar(12);
    DECLARE gc CURSOR LOCAL FAST_FORWARD FOR SELECT g.group_key FROM @groups AS g ORDER BY g.group_key;
    OPEN gc;
    FETCH NEXT FROM gc INTO @g;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @mold = (SELECT m.group_key, m.user_email, m.is_active FROM app.group_membership AS m WHERE m.group_key = @g AND m.user_email = @e FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        IF @mold IS NULL
        BEGIN
            INSERT INTO app.group_membership (group_key, user_email, is_active, added_by, added_at_utc) VALUES (@g, @e, 1, @by, SYSUTCDATETIME());
            SET @mact = N'CREATE';
        END
        ELSE
        BEGIN
            UPDATE app.group_membership SET is_active = 1, added_by = @by, added_at_utc = SYSUTCDATETIME() WHERE group_key = @g AND user_email = @e;
            SET @mact = N'REACTIVATE';
        END
        SET @mnew = (SELECT m.group_key, m.user_email, m.is_active FROM app.group_membership AS m WHERE m.group_key = @g AND m.user_email = @e FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        SET @mk = @g + N'|' + @e;
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @marea, @object_key = @mk, @action = @mact, @old_value_json = @mold, @new_value_json = @mnew;
        FETCH NEXT FROM gc INTO @g;
    END
    CLOSE gc;
    DEALLOCATE gc;

    IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_person_save;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(i.identity_id AS int) AS identity_id, CAST(i.user_email AS nvarchar(256)) AS user_email, i.is_active
        FROM app.principal_identity AS i WHERE i.identity_id = @id;
END
