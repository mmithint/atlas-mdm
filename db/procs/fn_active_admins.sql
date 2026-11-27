/* =====================================================================
   app.fn_active_admins         APP-9a; PLAN_3.0/11 section 5.4 (lock-out guard), decision D-105
   Single statement per file; CREATE OR ALTER, safe to run again.

   One row per ACTIVE ADMIN (D-105): an active person whose user id is linked (external_id filled, so not only
   invited) and who holds an active role with can_manage_admin, either assigned to them (USER) or assigned to an
   active group they are an active member of (GROUP). The implicit GeneralViewer role never carries the flag.

   The Admin write procedures make their change, then refuse it (roll back, 50401) when this returns no row: that one
   check covers deactivating a person, removing a membership, editing or deactivating an assignment, clearing the admin
   flag and deactivating a role. Reads only.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_active_admins()
RETURNS TABLE
AS
RETURN
(
    SELECT i.user_email
    FROM app.principal_identity AS i
    WHERE i.is_active = 1
      AND i.external_id IS NOT NULL
      AND EXISTS (SELECT 1
                  FROM app.principal_role_assignment AS a
                  JOIN app.role AS ro ON ro.role_name = a.role_name AND ro.is_active = 1 AND ro.can_manage_admin = 1
                  WHERE a.is_active = 1
                    AND (   (a.principal_type = N'USER' AND a.principal_key = i.user_email)
                         OR (a.principal_type = N'GROUP'
                             AND EXISTS (SELECT 1
                                         FROM app.group_membership AS m
                                         JOIN app.security_group AS g ON g.group_key = m.group_key AND g.is_active = 1
                                         WHERE m.is_active = 1 AND m.user_email = i.user_email AND m.group_key = a.principal_key))))
);
