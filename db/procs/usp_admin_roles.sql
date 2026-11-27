/* =====================================================================
   app.usp_admin_roles          APP-9a; ADM-05 (PLAN_3.0/11 section 5, D-78); function getAdminRoles
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Who: an admin - else 50400.
   Result set 1, one row per role: role_name, description, the nine permission flags (can_view ... can_manage_admin),
     is_active, assignment_count (active assignments naming it)
   Result set 2, the role aliases (read-only: names used in routes that are not roles): alias_name, role_name,
     is_assumption, related_question, note
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_roles
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    SELECT
        CAST(r.role_name AS nvarchar(64))    AS role_name,
        CAST(r.description AS nvarchar(400)) AS description,
        r.can_view, r.can_submit_requests, r.can_request_edit_business_rules, r.can_publish_business_rules,
        r.can_request_edit_evidence_guidance, r.can_publish_evidence_guidance, r.can_responsible_approve,
        r.can_accountable_approve, r.can_manage_admin, r.is_active,
        CAST((SELECT COUNT(*) FROM app.principal_role_assignment AS a WHERE a.role_name = r.role_name AND a.is_active = 1) AS int) AS assignment_count
    FROM app.role AS r
    ORDER BY r.is_active DESC, r.role_name;

    SELECT
        CAST(a.alias_name AS nvarchar(64))       AS alias_name,
        CAST(a.role_name AS nvarchar(64))        AS role_name,
        a.is_assumption,
        CAST(a.related_question AS nvarchar(40)) AS related_question,
        CAST(a.note AS nvarchar(400))            AS note
    FROM app.role_alias AS a
    ORDER BY a.alias_name;
END
