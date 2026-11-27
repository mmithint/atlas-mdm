/* =====================================================================
   app.usp_admin_routes         APP-9a; ADM-06, ADM-07 (PLAN_3.0/11 section 5; POC-APP-02, POC-APP-03, POC-DE-27);
                                function getAdminRoutes
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Who: an admin - else 50400.
   Result set 1, one row per approval route (active and inactive): route_id, route_key, entity_type, request_action,
     field_or_characteristic, class_scope, class_codes (comma list), responsible_role, accountable_role, is_active
   Result set 2, field governance (app.vw_field_ownership, the view Equipment detail uses): field_ownership_key,
     entity_type, field_code, label, responsible_role, accountable_role, route_id
   Result set 3, the route check (app.vw_route_check: every active route x profit centre, the groups it reaches and
     their registered members, D-105): every column of the view
   Result set 4, the names a route may use as a stage role: name, kind (ROLE / ALIAS), role_name (an alias's role),
     is_active
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_routes
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    SELECT
        CAST(r.route_id AS int)                       AS route_id,
        CAST(r.route_key AS nvarchar(64))             AS route_key,
        CAST(r.entity_type AS nvarchar(10))           AS entity_type,
        CAST(r.request_action AS nvarchar(10))        AS request_action,
        CAST(r.field_or_characteristic AS nvarchar(64)) AS field_or_characteristic,
        CAST(r.class_scope AS nvarchar(10))           AS class_scope,
        CAST(ISNULL(c.list, N'') AS nvarchar(1000))   AS class_codes,
        CAST(r.responsible_role AS nvarchar(64))      AS responsible_role,
        CAST(r.accountable_role AS nvarchar(64))      AS accountable_role,
        r.is_active
    FROM app.approval_route AS r
    OUTER APPLY (SELECT STRING_AGG(k.class_code, N',') WITHIN GROUP (ORDER BY k.class_code) AS list
                 FROM app.approval_route_class AS k WHERE k.route_id = r.route_id) AS c
    ORDER BY r.is_active DESC, r.entity_type, r.request_action, r.field_or_characteristic, r.route_id;

    SELECT o.field_ownership_key, o.entity_type, o.field_code, o.label, o.responsible_role, o.accountable_role, o.route_id
    FROM app.vw_field_ownership AS o
    ORDER BY o.entity_type, o.label, o.field_code;

    SELECT v.*
    FROM app.vw_route_check AS v
    ORDER BY v.route_id, v.profit_center_name;

    SELECT CAST(x.name AS nvarchar(64)) AS name, CAST(x.kind AS nvarchar(5)) AS kind, CAST(x.role_name AS nvarchar(64)) AS role_name, x.is_active
    FROM (SELECT ro.role_name AS name, N'ROLE' AS kind, ro.role_name, ro.is_active FROM app.role AS ro
          UNION ALL
          SELECT a.alias_name, N'ALIAS', a.role_name, ro.is_active FROM app.role_alias AS a JOIN app.role AS ro ON ro.role_name = a.role_name) AS x
    ORDER BY x.kind DESC, x.name;
END
