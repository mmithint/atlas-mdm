/* =====================================================================
   app.usp_admin_role_save      APP-9a; ADM-05 (PLAN_3.0/11 section 5, D-78, D-105); function saveRole
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   @mode:
     CREATE      a new role: @role_name (letters, digits, space, _ and -; starts with a letter; at most 64), the
                 description and the nine flags (NULL = 0)
     UPDATE      the description and the nine flags of @role_name (the name never changes: routes and assignments name it)
     DEACTIVATE  is_active = 0. GeneralViewer cannot be deactivated: every registered person holds it (50442)
     REACTIVATE  is_active = 1
   Who: an admin - else 50400. Lock-out guard (D-105): clearing the admin flag or deactivating the role that leaves no
   active admin - 50401. Refusals: 50405 mode unknown or description too long; 50440 name not valid or already used
   (by a role or a role alias); 50441 no such role; 50442 GeneralViewer.
   One app.admin_audit_log row (area ROLE) in the same transaction.
   Result (when @emit_result = 1): ONE row (role_name, is_active).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_role_save
    @actor_email                        nvarchar(256),
    @mode                               nvarchar(12),
    @role_name                          nvarchar(100),
    @description                        nvarchar(1000) = NULL,
    @can_view                           bit = NULL,
    @can_submit_requests                bit = NULL,
    @can_request_edit_business_rules    bit = NULL,
    @can_publish_business_rules         bit = NULL,
    @can_request_edit_evidence_guidance bit = NULL,
    @can_publish_evidence_guidance      bit = NULL,
    @can_responsible_approve            bit = NULL,
    @can_accountable_approve            bit = NULL,
    @can_manage_admin                   bit = NULL,
    @emit_result                        bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @m nvarchar(12) = UPPER(LTRIM(RTRIM(@mode)));
    DECLARE @r nvarchar(100) = LTRIM(RTRIM(@role_name));
    DECLARE @desc nvarchar(1000) = NULLIF(LTRIM(RTRIM(@description)), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change roles.', 1;
    IF @m IS NULL OR @m NOT IN (N'CREATE', N'UPDATE', N'DEACTIVATE', N'REACTIVATE')
        THROW 50405, N'The change must be CREATE, UPDATE, DEACTIVATE or REACTIVATE.', 1;
    IF LEN(@desc) > 400
        THROW 50405, N'The description can be at most 400 characters.', 1;
    IF @m = N'CREATE'
       AND (@r IS NULL OR LEN(@r) > 64 OR @r NOT LIKE N'[A-Za-z]%' OR @r LIKE N'%[^A-Za-z0-9 _-]%'
            OR EXISTS (SELECT 1 FROM app.role AS x WHERE x.role_name = @r)
            OR EXISTS (SELECT 1 FROM app.role_alias AS x WHERE x.alias_name = @r))
        THROW 50440, N'The role name is not valid or is already used.', 1;
    IF @m <> N'CREATE' AND NOT EXISTS (SELECT 1 FROM app.role AS x WHERE x.role_name = @r)
        THROW 50441, N'There is no role with that name.', 1;
    IF @m = N'DEACTIVATE' AND @r = N'GeneralViewer'
        THROW 50442, N'GeneralViewer cannot be deactivated: every registered person holds it.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @old nvarchar(max), @new nvarchar(max), @act nvarchar(12), @area nvarchar(20) = N'ROLE', @key nvarchar(200) = LEFT(@r, 200);
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_role_save;

        SET @old = (SELECT x.description, x.can_view, x.can_submit_requests, x.can_request_edit_business_rules, x.can_publish_business_rules,
                           x.can_request_edit_evidence_guidance, x.can_publish_evidence_guidance, x.can_responsible_approve,
                           x.can_accountable_approve, x.can_manage_admin, x.is_active
                    FROM app.role AS x WITH (UPDLOCK, HOLDLOCK) WHERE x.role_name = @r FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);

        IF @m = N'CREATE'
        BEGIN
            INSERT INTO app.role (role_name, description, can_view, can_submit_requests, can_request_edit_business_rules, can_publish_business_rules,
                                  can_request_edit_evidence_guidance, can_publish_evidence_guidance, can_responsible_approve,
                                  can_accountable_approve, can_manage_admin, is_active)
            VALUES (CAST(@r AS nvarchar(64)), CAST(@desc AS nvarchar(400)), ISNULL(@can_view, 0), ISNULL(@can_submit_requests, 0),
                    ISNULL(@can_request_edit_business_rules, 0), ISNULL(@can_publish_business_rules, 0),
                    ISNULL(@can_request_edit_evidence_guidance, 0), ISNULL(@can_publish_evidence_guidance, 0),
                    ISNULL(@can_responsible_approve, 0), ISNULL(@can_accountable_approve, 0), ISNULL(@can_manage_admin, 0), 1);
            SET @act = N'CREATE';
        END
        ELSE IF @m = N'UPDATE'
        BEGIN
            UPDATE app.role
            SET description = CAST(@desc AS nvarchar(400)),
                can_view = ISNULL(@can_view, 0), can_submit_requests = ISNULL(@can_submit_requests, 0),
                can_request_edit_business_rules = ISNULL(@can_request_edit_business_rules, 0),
                can_publish_business_rules = ISNULL(@can_publish_business_rules, 0),
                can_request_edit_evidence_guidance = ISNULL(@can_request_edit_evidence_guidance, 0),
                can_publish_evidence_guidance = ISNULL(@can_publish_evidence_guidance, 0),
                can_responsible_approve = ISNULL(@can_responsible_approve, 0),
                can_accountable_approve = ISNULL(@can_accountable_approve, 0),
                can_manage_admin = ISNULL(@can_manage_admin, 0)
            WHERE role_name = @r;
            SET @act = N'UPDATE';
        END
        ELSE
        BEGIN
            UPDATE app.role SET is_active = CASE WHEN @m = N'DEACTIVATE' THEN 0 ELSE 1 END WHERE role_name = @r;
            SET @act = @m;
        END

        IF NOT EXISTS (SELECT 1 FROM app.fn_active_admins())
            THROW 50401, N'This change would leave no active admin, so it was not made.', 1;

        SET @new = (SELECT x.description, x.can_view, x.can_submit_requests, x.can_request_edit_business_rules, x.can_publish_business_rules,
                           x.can_request_edit_evidence_guidance, x.can_publish_evidence_guidance, x.can_responsible_approve,
                           x.can_accountable_approve, x.can_manage_admin, x.is_active
                    FROM app.role AS x WHERE x.role_name = @r FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @act, @old_value_json = @old, @new_value_json = @new;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_role_save;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(x.role_name AS nvarchar(64)) AS role_name, x.is_active FROM app.role AS x WHERE x.role_name = @r;
END
