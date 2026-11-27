/* =====================================================================
   app.usp_admin_route_save     APP-9a; ADM-06 (PLAN_3.0/11 section 5; POC-APP-03); function saveRoute
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   @mode:
     CREATE      a new route
     UPDATE      every field of @route_id, edited in place. Safe for open requests: a request stores the groups it was
                 routed to when it was created (app.change_request.responsible_group / accountable_group), so a
                 changed route applies to new requests only (PLAN_3.0/11 section 5.4)
     DEACTIVATE  is_active = 0 (a route is never deleted: requests point at it)
     REACTIVATE  is_active = 1
   Fields: entity EQUIPMENT / FLOC; action UPDATE / CREATE; field or characteristic (* = any; at most 64, no comma);
   class scope ANY or LIST with at least one class code (@class_codes, comma list, each at most 30); responsible and
   accountable role: a role or a role alias.
   Who: an admin - else 50400. Refusals: 50405 mode unknown; 50450 a stage role is neither a role nor an alias;
   50451 a class list without classes, classes with ANY, or a class code too long; 50452 no such route; 50453 entity,
   action or field not valid.
   One app.admin_audit_log row (area ROUTE) in the same transaction.
   Result (when @emit_result = 1): ONE row (route_id, is_active).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_route_save
    @actor_email             nvarchar(256),
    @mode                    nvarchar(12),
    @route_id                int = NULL,
    @entity_type             nvarchar(10) = NULL,
    @request_action          nvarchar(10) = NULL,
    @field_or_characteristic nvarchar(100) = NULL,
    @class_scope             nvarchar(10) = NULL,
    @class_codes             nvarchar(2000) = NULL,
    @responsible_role        nvarchar(64) = NULL,
    @accountable_role        nvarchar(64) = NULL,
    @emit_result             bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @m nvarchar(12) = UPPER(LTRIM(RTRIM(@mode)));
    DECLARE @ent nvarchar(10) = UPPER(LTRIM(RTRIM(@entity_type)));
    DECLARE @ra nvarchar(10) = UPPER(LTRIM(RTRIM(@request_action)));
    DECLARE @f nvarchar(100) = ISNULL(NULLIF(LTRIM(RTRIM(@field_or_characteristic)), N''), N'*');
    DECLARE @cs nvarchar(10) = UPPER(ISNULL(NULLIF(LTRIM(RTRIM(@class_scope)), N''), N'ANY'));
    DECLARE @resp nvarchar(64) = LTRIM(RTRIM(@responsible_role));
    DECLARE @acc nvarchar(64) = LTRIM(RTRIM(@accountable_role));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change approval routes.', 1;
    IF @m IS NULL OR @m NOT IN (N'CREATE', N'UPDATE', N'DEACTIVATE', N'REACTIVATE')
        THROW 50405, N'The change must be CREATE, UPDATE, DEACTIVATE or REACTIVATE.', 1;

    DECLARE @classes TABLE (class_code nvarchar(30) NOT NULL PRIMARY KEY);
    IF @m IN (N'CREATE', N'UPDATE')
    BEGIN
        IF @ent IS NULL OR @ent NOT IN (N'EQUIPMENT', N'FLOC') OR @ra IS NULL OR @ra NOT IN (N'UPDATE', N'CREATE')
           OR LEN(@f) > 64 OR @f LIKE N'%,%'
            THROW 50453, N'Pick the entity (equipment or FLOC), the action (update or create) and a field of at most 64 characters.', 1;
        IF NOT EXISTS (SELECT 1 FROM app.role AS r WHERE r.role_name = @resp) AND NOT EXISTS (SELECT 1 FROM app.role_alias AS a WHERE a.alias_name = @resp)
           OR NOT EXISTS (SELECT 1 FROM app.role AS r WHERE r.role_name = @acc) AND NOT EXISTS (SELECT 1 FROM app.role_alias AS a WHERE a.alias_name = @acc)
            THROW 50450, N'Each stage must name a role or a role alias.', 1;
        IF @cs NOT IN (N'ANY', N'LIST') OR EXISTS (SELECT 1 FROM STRING_SPLIT(ISNULL(@class_codes, N''), N',') AS s WHERE LEN(LTRIM(RTRIM(s.value))) > 30)
            THROW 50451, N'The class scope must be any class or a list of class codes of at most 30 characters.', 1;
        INSERT INTO @classes (class_code)
        SELECT DISTINCT CAST(UPPER(LTRIM(RTRIM(s.value))) AS nvarchar(30)) FROM STRING_SPLIT(ISNULL(@class_codes, N''), N',') AS s
        WHERE LTRIM(RTRIM(s.value)) <> N'';
        IF (@cs = N'LIST' AND NOT EXISTS (SELECT 1 FROM @classes)) OR (@cs = N'ANY' AND EXISTS (SELECT 1 FROM @classes))
            THROW 50451, N'A class list needs at least one class; any class takes none.', 1;
    END

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @id int = @route_id, @old nvarchar(max), @new nvarchar(max), @act nvarchar(12), @key nvarchar(200), @area nvarchar(20) = N'ROUTE';
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_route_save;

        IF @m = N'CREATE'
        BEGIN
            INSERT INTO app.approval_route (route_key, entity_type, request_action, field_or_characteristic, class_scope, scope_type, responsible_role, accountable_role, is_active)
            VALUES (NULL, @ent, @ra, CAST(@f AS nvarchar(64)), @cs, N'ALL_ORCM', @resp, @acc, 1);
            SET @id = CAST(SCOPE_IDENTITY() AS int);
            INSERT INTO app.approval_route_class (route_id, class_code) SELECT @id, c.class_code FROM @classes AS c;
            SET @act = N'CREATE';
        END
        ELSE
        BEGIN
            SET @old = (SELECT r.entity_type, r.request_action, r.field_or_characteristic, r.class_scope, r.responsible_role, r.accountable_role, r.is_active,
                               (SELECT STRING_AGG(k.class_code, N',') WITHIN GROUP (ORDER BY k.class_code) FROM app.approval_route_class AS k WHERE k.route_id = r.route_id) AS class_codes
                        FROM app.approval_route AS r WITH (UPDLOCK, HOLDLOCK) WHERE r.route_id = @id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
            IF @old IS NULL
                THROW 50452, N'There is no route with that number.', 1;
            IF @m = N'UPDATE'
            BEGIN
                UPDATE app.approval_route
                SET entity_type = @ent, request_action = @ra, field_or_characteristic = CAST(@f AS nvarchar(64)), class_scope = @cs,
                    responsible_role = @resp, accountable_role = @acc
                WHERE route_id = @id;
                DELETE FROM app.approval_route_class WHERE route_id = @id;
                INSERT INTO app.approval_route_class (route_id, class_code) SELECT @id, c.class_code FROM @classes AS c;
                SET @act = N'UPDATE';
            END
            ELSE
            BEGIN
                UPDATE app.approval_route SET is_active = CASE WHEN @m = N'DEACTIVATE' THEN 0 ELSE 1 END WHERE route_id = @id;
                SET @act = @m;
            END
        END

        SELECT @new = (SELECT r.entity_type, r.request_action, r.field_or_characteristic, r.class_scope, r.responsible_role, r.accountable_role, r.is_active,
                              (SELECT STRING_AGG(k.class_code, N',') WITHIN GROUP (ORDER BY k.class_code) FROM app.approval_route_class AS k WHERE k.route_id = r.route_id) AS class_codes
                       FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
               @key = LEFT(CAST(r.route_id AS nvarchar(20)) + N'|' + r.entity_type + N'|' + r.request_action + N'|' + r.field_or_characteristic, 200)
        FROM app.approval_route AS r WHERE r.route_id = @id;
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @act, @old_value_json = @old, @new_value_json = @new;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_route_save;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(r.route_id AS int) AS route_id, r.is_active FROM app.approval_route AS r WHERE r.route_id = @id;
END
