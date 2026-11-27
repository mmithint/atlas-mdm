/* =====================================================================
   app.usp_admin_assignments    APP-9a; ADM-04 (PLAN_3.0/11 section 5, D-52); function getAdminAssignments
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Who: an admin - else 50400.
   Result set 1, one row per role assignment: assignment_id, principal_type (GROUP / USER), principal_key (group key or
     e-mail), principal_display_name, role_name, scope_type (ALL_ORCM / PROFIT_CENTER_LIST), profit_centers (comma
     list, sorted), planner_group_description, is_active
   Result set 2, the profit centres a scope may name (app.fn_profit_center_choices): profit_center_name
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_assignments
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    SELECT
        CAST(a.assignment_id AS int)               AS assignment_id,
        CAST(a.principal_type AS nvarchar(10))     AS principal_type,
        CAST(a.principal_key AS nvarchar(256))     AS principal_key,
        CAST(COALESCE(a.principal_display_name, g.display_name, i.display_name) AS nvarchar(100)) AS principal_display_name,
        CAST(a.role_name AS nvarchar(64))          AS role_name,
        CAST(a.scope_type AS nvarchar(20))         AS scope_type,
        CAST(ISNULL(pc.list, N'') AS nvarchar(1000)) AS profit_centers,
        CAST(a.planner_group_description AS nvarchar(100)) AS planner_group_description,
        a.is_active
    FROM app.principal_role_assignment AS a
    LEFT JOIN app.security_group AS g ON a.principal_type = N'GROUP' AND g.group_key = a.principal_key
    LEFT JOIN app.principal_identity AS i ON a.principal_type = N'USER' AND i.user_email = a.principal_key
    OUTER APPLY (SELECT STRING_AGG(s.profit_center_name, N',') WITHIN GROUP (ORDER BY s.profit_center_name) AS list
                 FROM app.principal_role_assignment_scope AS s WHERE s.assignment_id = a.assignment_id) AS pc
    ORDER BY a.is_active DESC, a.role_name, a.principal_type, a.principal_key, a.assignment_id;

    SELECT c.profit_center_name FROM app.fn_profit_center_choices() AS c ORDER BY c.profit_center_name;
END
