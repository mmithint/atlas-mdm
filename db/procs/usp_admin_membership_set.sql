/* =====================================================================
   app.usp_admin_membership_set APP-9a; ADM-02 (PLAN_3.0/11 section 5, D-74); function setGroupMembership
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Adds a person to a group (@is_member = 1: a new row, or the old row made active again) or removes them
   (@is_member = 0: is_active = 0; the row is kept, so its history stays). Only active groups (11 section 5.4); the
   person must be known in app.principal_identity (invited or registered).
   Who: an admin - else 50400. Lock-out guard (D-105): 50401. Refusals: 50420 group unknown or inactive; 50421 no such
   person; 50422 nothing to change (already a member / not a member).
   One app.admin_audit_log row (area MEMBERSHIP) in the same transaction.
   Result (when @emit_result = 1): ONE row (group_key, user_email, is_active).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_membership_set
    @actor_email nvarchar(256),
    @group_key   nvarchar(64),
    @user_email  nvarchar(256),
    @is_member   bit,
    @emit_result bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @g nvarchar(64) = LTRIM(RTRIM(@group_key));
    DECLARE @e nvarchar(256) = LOWER(LTRIM(RTRIM(@user_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change group membership.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.security_group AS sg WHERE sg.group_key = @g AND sg.is_active = 1)
        THROW 50420, N'The group is unknown or inactive.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity AS i WHERE i.user_email = @e)
        THROW 50421, N'There is no person with this e-mail. Invite them first.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @old nvarchar(max), @new nvarchar(max), @cur bit, @act nvarchar(12), @key nvarchar(200) = @g + N'|' + @e, @area nvarchar(20) = N'MEMBERSHIP';
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_membership_set;

        SELECT @cur = m.is_active,
               @old = (SELECT m.group_key, m.user_email, m.is_active FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM app.group_membership AS m WITH (UPDLOCK, HOLDLOCK)
        WHERE m.group_key = @g AND m.user_email = @e;

        IF ISNULL(@cur, 0) = ISNULL(@is_member, 0)
            THROW 50422, N'Nothing to change: the membership is already as asked.', 1;

        IF @cur IS NULL
        BEGIN
            INSERT INTO app.group_membership (group_key, user_email, is_active, added_by, added_at_utc) VALUES (@g, @e, 1, @by, SYSUTCDATETIME());
            SET @act = N'CREATE';
        END
        ELSE
        BEGIN
            UPDATE app.group_membership
            SET is_active = @is_member,
                added_by = CASE WHEN @is_member = 1 THEN @by ELSE added_by END,
                added_at_utc = CASE WHEN @is_member = 1 THEN SYSUTCDATETIME() ELSE added_at_utc END
            WHERE group_key = @g AND user_email = @e;
            SET @act = CASE WHEN @is_member = 1 THEN N'REACTIVATE' ELSE N'DEACTIVATE' END;
        END

        IF NOT EXISTS (SELECT 1 FROM app.fn_active_admins())
            THROW 50401, N'This change would leave no active admin, so it was not made.', 1;

        SET @new = (SELECT m.group_key, m.user_email, m.is_active FROM app.group_membership AS m
                    WHERE m.group_key = @g AND m.user_email = @e FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @act, @old_value_json = @old, @new_value_json = @new;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_membership_set;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(m.group_key AS nvarchar(64)) AS group_key, CAST(m.user_email AS nvarchar(256)) AS user_email, m.is_active
        FROM app.group_membership AS m WHERE m.group_key = @g AND m.user_email = @e;
END
