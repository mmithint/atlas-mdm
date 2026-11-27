/* =====================================================================
   app.usp_admin_assignment_save  APP-9a; ADM-04 (PLAN_3.0/11 section 5, D-52, D-105); function saveRoleAssignment
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   @mode:
     CREATE      a role for a group (@principal_type GROUP, @principal_key = group key) or one person (USER, e-mail)
     UPDATE      the role, the scope and the planner-group text of @assignment_id (the principal stays)
     DEACTIVATE  is_active = 0
     REACTIVATE  is_active = 1 (its role must still be active)
   Scope: ALL_ORCM (no profit centres) or PROFIT_CENTER_LIST with at least one name from app.fn_profit_center_choices
   (@profit_centers, comma list). The role must exist and be active.
   Who: an admin - else 50400. Lock-out guard (D-105): 50401. Refusals: 50405 mode unknown or text too long; 50430 role
   unknown or inactive; 50431 scope not valid (a list without names, names with ALL_ORCM, an unknown profit centre);
   50432 the group is unknown or inactive, or the person is unknown; 50433 no such assignment.
   One app.admin_audit_log row (area ROLE_ASSIGNMENT) in the same transaction.
   Result (when @emit_result = 1): ONE row (assignment_id, is_active).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_assignment_save
    @actor_email               nvarchar(256),
    @mode                      nvarchar(12),
    @assignment_id             int = NULL,
    @principal_type            nvarchar(10) = NULL,
    @principal_key             nvarchar(256) = NULL,
    @role_name                 nvarchar(64) = NULL,
    @scope_type                nvarchar(20) = NULL,
    @profit_centers            nvarchar(2000) = NULL,
    @planner_group_description nvarchar(200) = NULL,
    @emit_result               bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @m nvarchar(12) = UPPER(LTRIM(RTRIM(@mode)));
    DECLARE @pt nvarchar(10) = UPPER(LTRIM(RTRIM(@principal_type)));
    DECLARE @pk nvarchar(256) = LTRIM(RTRIM(@principal_key));
    DECLARE @role nvarchar(64) = LTRIM(RTRIM(@role_name));
    DECLARE @st nvarchar(20) = UPPER(LTRIM(RTRIM(@scope_type)));
    DECLARE @pg nvarchar(200) = NULLIF(LTRIM(RTRIM(@planner_group_description)), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change role assignments.', 1;
    IF @m IS NULL OR @m NOT IN (N'CREATE', N'UPDATE', N'DEACTIVATE', N'REACTIVATE')
        THROW 50405, N'The change must be CREATE, UPDATE, DEACTIVATE or REACTIVATE.', 1;
    IF LEN(@pg) > 100
        THROW 50405, N'The planner group text can be at most 100 characters.', 1;

    DECLARE @pcs TABLE (profit_center_name nvarchar(40) NOT NULL PRIMARY KEY);
    IF @m IN (N'CREATE', N'UPDATE')
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM app.role AS r WHERE r.role_name = @role AND r.is_active = 1)
            THROW 50430, N'The role is unknown or inactive.', 1;
        IF @st IS NULL OR @st NOT IN (N'ALL_ORCM', N'PROFIT_CENTER_LIST')
            THROW 50431, N'The scope must be all ORCM or a list of profit centres.', 1;
        IF EXISTS (SELECT 1 FROM STRING_SPLIT(ISNULL(@profit_centers, N''), N',') AS s WHERE LEN(LTRIM(RTRIM(s.value))) > 40)
            THROW 50431, N'A profit centre name is longer than 40 characters.', 1;
        INSERT INTO @pcs (profit_center_name)
        SELECT DISTINCT CAST(LTRIM(RTRIM(s.value)) AS nvarchar(40)) FROM STRING_SPLIT(ISNULL(@profit_centers, N''), N',') AS s
        WHERE LTRIM(RTRIM(s.value)) <> N'';
        IF @st = N'PROFIT_CENTER_LIST' AND NOT EXISTS (SELECT 1 FROM @pcs)
            THROW 50431, N'Pick at least one profit centre, or choose all ORCM.', 1;
        IF @st = N'ALL_ORCM' AND EXISTS (SELECT 1 FROM @pcs)
            THROW 50431, N'All ORCM takes no profit centres.', 1;
        IF EXISTS (SELECT 1 FROM @pcs AS p WHERE NOT EXISTS (SELECT 1 FROM app.fn_profit_center_choices() AS c WHERE c.profit_center_name = p.profit_center_name))
            THROW 50431, N'A profit centre is not known.', 1;
    END
    IF @m = N'CREATE'
    BEGIN
        IF @pt = N'USER' SET @pk = LOWER(@pk);
        IF @pt IS NULL OR @pt NOT IN (N'GROUP', N'USER')
           OR (@pt = N'GROUP' AND NOT EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @pk AND g.is_active = 1))
           OR (@pt = N'USER' AND NOT EXISTS (SELECT 1 FROM app.principal_identity AS i WHERE i.user_email = @pk))
            THROW 50432, N'Pick an active group or a known person.', 1;
    END

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @id int = @assignment_id, @old nvarchar(max), @new nvarchar(max), @act nvarchar(12), @key nvarchar(200), @area nvarchar(20) = N'ROLE_ASSIGNMENT';
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_assignment_save;

        IF @m = N'CREATE'
        BEGIN
            INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, planner_group_description, is_active)
            VALUES (@pt, @pk, NULL, @role, @st, NULL, CAST(@pg AS nvarchar(100)), 1);
            SET @id = CAST(SCOPE_IDENTITY() AS int);
            INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) SELECT @id, p.profit_center_name FROM @pcs AS p;
            SET @act = N'CREATE';
        END
        ELSE
        BEGIN
            SET @old = (SELECT a.principal_type, a.principal_key, a.role_name, a.scope_type, a.planner_group_description, a.is_active,
                               (SELECT STRING_AGG(s.profit_center_name, N',') WITHIN GROUP (ORDER BY s.profit_center_name)
                                FROM app.principal_role_assignment_scope AS s WHERE s.assignment_id = a.assignment_id) AS profit_centers
                        FROM app.principal_role_assignment AS a WITH (UPDLOCK, HOLDLOCK) WHERE a.assignment_id = @id
                        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
            IF @old IS NULL
                THROW 50433, N'There is no role assignment with that number.', 1;
            IF @m = N'UPDATE'
            BEGIN
                UPDATE app.principal_role_assignment SET role_name = @role, scope_type = @st, planner_group_description = CAST(@pg AS nvarchar(100))
                WHERE assignment_id = @id;
                DELETE FROM app.principal_role_assignment_scope WHERE assignment_id = @id;
                INSERT INTO app.principal_role_assignment_scope (assignment_id, profit_center_name) SELECT @id, p.profit_center_name FROM @pcs AS p;
                SET @act = N'UPDATE';
            END
            ELSE
            BEGIN
                IF @m = N'REACTIVATE' AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment AS a JOIN app.role AS r ON r.role_name = a.role_name AND r.is_active = 1 WHERE a.assignment_id = @id)
                    THROW 50430, N'The assignment''s role is inactive: reactivate the role first.', 1;
                UPDATE app.principal_role_assignment SET is_active = CASE WHEN @m = N'DEACTIVATE' THEN 0 ELSE 1 END WHERE assignment_id = @id;
                SET @act = @m;
            END
        END

        IF NOT EXISTS (SELECT 1 FROM app.fn_active_admins())
            THROW 50401, N'This change would leave no active admin, so it was not made.', 1;

        SELECT @new = (SELECT a.principal_type, a.principal_key, a.role_name, a.scope_type, a.planner_group_description, a.is_active,
                              (SELECT STRING_AGG(s.profit_center_name, N',') WITHIN GROUP (ORDER BY s.profit_center_name)
                               FROM app.principal_role_assignment_scope AS s WHERE s.assignment_id = a.assignment_id) AS profit_centers
                       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
               @key = LEFT(CAST(a.assignment_id AS nvarchar(20)) + N'|' + a.principal_key + N'|' + a.role_name, 200)
        FROM app.principal_role_assignment AS a WHERE a.assignment_id = @id;
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @act, @old_value_json = @old, @new_value_json = @new;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_assignment_save;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(a.assignment_id AS int) AS assignment_id, a.is_active FROM app.principal_role_assignment AS a WHERE a.assignment_id = @id;
END
