/* =====================================================================
   app.usp_admin_groups         APP-9a; ADM-02, ADM-03 (PLAN_3.0/11 section 5, D-74); function getAdminGroups
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Who: an admin - else 50400. The group list is read-only (not linked to Microsoft Entra, D-74).
   Result set 1, one row per group: group_key, display_name, group_source, is_active, roles (active GROUP assignments,
     comma list), active_member_count (active memberships), registered_member_count (of those, people who can sign
     in: active with a linked user id - what the route check counts, D-105)
   Result set 2, one row per membership (active or removed): group_key, user_email, display_name, is_active,
     person_status (INVITED, ACTIVE, INACTIVE, or UNKNOWN when the e-mail is not in app.principal_identity), added_by,
     added_at_utc
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_groups
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    SELECT
        CAST(g.group_key AS nvarchar(64))     AS group_key,
        CAST(g.display_name AS nvarchar(100)) AS display_name,
        CAST(g.group_source AS nvarchar(30))  AS group_source,
        g.is_active,
        CAST(ISNULL(ro.roles, N'') AS nvarchar(400)) AS roles,
        CAST(mc.active_n AS int) AS active_member_count,
        CAST(mc.reg_n AS int)    AS registered_member_count
    FROM app.security_group AS g
    OUTER APPLY (SELECT STRING_AGG(x.role_name, N', ') WITHIN GROUP (ORDER BY x.role_name) AS roles
                 FROM (SELECT DISTINCT a.role_name FROM app.principal_role_assignment AS a
                       WHERE a.principal_type = N'GROUP' AND a.principal_key = g.group_key AND a.is_active = 1) AS x) AS ro
    /* registered = the person is active with a linked user id; a LEFT JOIN, because an aggregate may not hold a
       subquery (Msg 130). user_email is unique (D-105), so the join adds no rows. */
    CROSS APPLY (SELECT COUNT(*) AS active_n,
                        ISNULL(SUM(CASE WHEN i.identity_id IS NOT NULL THEN 1 ELSE 0 END), 0) AS reg_n
                 FROM app.group_membership AS m
                 LEFT JOIN app.principal_identity AS i
                        ON i.user_email = m.user_email AND i.is_active = 1 AND i.external_id IS NOT NULL
                 WHERE m.group_key = g.group_key AND m.is_active = 1) AS mc
    ORDER BY g.display_name, g.group_key;

    SELECT
        CAST(m.group_key AS nvarchar(64))   AS group_key,
        CAST(m.user_email AS nvarchar(256)) AS user_email,
        CAST(i.display_name AS nvarchar(100)) AS display_name,
        m.is_active,
        CAST(CASE WHEN i.identity_id IS NULL THEN N'UNKNOWN' WHEN i.is_active = 0 THEN N'INACTIVE'
                  WHEN i.external_id IS NULL THEN N'INVITED' ELSE N'ACTIVE' END AS nvarchar(10)) AS person_status,
        CAST(m.added_by AS nvarchar(256)) AS added_by,
        m.added_at_utc
    FROM app.group_membership AS m
    LEFT JOIN app.principal_identity AS i ON i.user_email = m.user_email
    ORDER BY m.group_key, m.is_active DESC, m.user_email;
END
