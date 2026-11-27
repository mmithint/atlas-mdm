/* =====================================================================
   app.usp_admin_people         APP-9a; ADM-01, ADM-02 (PLAN_3.0/11 section 5); function getAdminPeople
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   Who: an admin (can_manage_admin) - else 50400.
   Result set 1, one row per person in app.principal_identity:
     identity_id, user_email, display_name, status, is_linked, is_admin, invited_by, invited_at_utc, bound_by,
     bound_at_utc, group_keys (active memberships, comma list), direct_roles (active USER assignments, comma list)
     status is derived (PLAN_3.0/09 section 3.9): INACTIVE (is_active = 0), ACTIVE (user id linked), REQUESTED (an open
     access request names this person), INVITED (none of these).
   Result set 2, the access requests: every PENDING one, and the 50 most recent decided ones:
     access_request_id, external_id, reported_email, reported_name, requested_at_utc, status, matched_identity_id,
     matched_email (the invited person whose e-mail matches; NULL = "matches nobody"), decided_by, decided_at_utc,
     decision_note
   @result_set: NULL = both sets (the function); 1 or 2 = only that set (tests capture one set with INSERT ... EXEC).
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_people
    @actor_email nvarchar(256),
    @result_set  tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    IF @result_set IS NULL OR @result_set = 1
    SELECT
        CAST(i.identity_id AS int)                 AS identity_id,
        CAST(i.user_email AS nvarchar(256))        AS user_email,
        CAST(i.display_name AS nvarchar(100))      AS display_name,
        CAST(CASE WHEN i.is_active = 0 THEN N'INACTIVE'
                  WHEN i.external_id IS NOT NULL THEN N'ACTIVE'
                  WHEN EXISTS (SELECT 1 FROM app.access_request AS q WHERE q.status = N'PENDING' AND q.reported_email = i.user_email) THEN N'REQUESTED'
                  ELSE N'INVITED' END AS nvarchar(10)) AS status,
        CAST(CASE WHEN i.external_id IS NOT NULL THEN 1 ELSE 0 END AS bit) AS is_linked,
        CAST(CASE WHEN EXISTS (SELECT 1 FROM app.fn_active_admins() AS ad WHERE ad.user_email = i.user_email) THEN 1 ELSE 0 END AS bit) AS is_admin,
        CAST(i.invited_by AS nvarchar(256))        AS invited_by,
        i.invited_at_utc,
        CAST(i.bound_by AS nvarchar(256))          AS bound_by,
        i.bound_at_utc,
        CAST(ISNULL(gm.keys, N'') AS nvarchar(1000)) AS group_keys,
        CAST(ISNULL(dr.roles, N'') AS nvarchar(1000)) AS direct_roles
    FROM app.principal_identity AS i
    OUTER APPLY (SELECT STRING_AGG(m.group_key, N',') WITHIN GROUP (ORDER BY m.group_key) AS keys
                 FROM app.group_membership AS m WHERE m.user_email = i.user_email AND m.is_active = 1) AS gm
    OUTER APPLY (SELECT STRING_AGG(x.role_name, N',') WITHIN GROUP (ORDER BY x.role_name) AS roles
                 FROM (SELECT DISTINCT a.role_name FROM app.principal_role_assignment AS a
                       WHERE a.principal_type = N'USER' AND a.principal_key = i.user_email AND a.is_active = 1) AS x) AS dr
    ORDER BY i.user_email;

    IF @result_set IS NULL OR @result_set = 2
    SELECT
        CAST(q.access_request_id AS int)        AS access_request_id,
        CAST(q.external_id AS nvarchar(64))     AS external_id,
        CAST(q.reported_email AS nvarchar(256)) AS reported_email,
        CAST(q.reported_name AS nvarchar(100))  AS reported_name,
        q.requested_at_utc,
        CAST(q.status AS nvarchar(10))          AS status,
        CAST(ISNULL(q.matched_identity_id, mi.identity_id) AS int) AS matched_identity_id,
        CAST(COALESCE(dm.user_email, mi.user_email) AS nvarchar(256)) AS matched_email,
        CAST(q.decided_by AS nvarchar(256))     AS decided_by,
        q.decided_at_utc,
        CAST(q.decision_note AS nvarchar(400))  AS decision_note
    FROM (SELECT r.*, ROW_NUMBER() OVER (PARTITION BY CASE WHEN r.status = N'PENDING' THEN 0 ELSE 1 END
                                         ORDER BY r.requested_at_utc DESC, r.access_request_id DESC) AS rn
          FROM app.access_request AS r) AS q
    LEFT JOIN app.principal_identity AS dm ON dm.identity_id = q.matched_identity_id
    OUTER APPLY (SELECT TOP (1) p.identity_id, p.user_email FROM app.principal_identity AS p
                 WHERE q.status = N'PENDING' AND p.user_email = q.reported_email AND p.external_id IS NULL) AS mi
    WHERE q.status = N'PENDING' OR q.rn <= 50
    ORDER BY CASE WHEN q.status = N'PENDING' THEN 0 ELSE 1 END, q.requested_at_utc DESC, q.access_request_id DESC;
END
