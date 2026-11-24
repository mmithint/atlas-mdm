/* =====================================================================
   app.fn_rule_rights           MIG-7 helper (FINAL_PLAN_2.0/03 section 4.5; V-23 "owner group = editor group"; AC-9)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_requester_rights, app.group_membership, app.vw_rules_business_rule.
   Used by: the rule wrappers (app.usp_rule_save_draft, _test, _preview, _publish, _retire) and app.usp_rule_get.

   Input : a person's e-mail and a rule id (NULL or unknown = a new rule).
   Output: exactly one row
     rule_exists, owner_group, resolution_group   the rule's highest version (the open draft or the newest one)
     is_registered, is_admin, can_edit_rules, can_publish_rules   app.fn_requester_rights
     in_owner_group, in_resolution_group           an active member of that group (app.group_membership)
     may_edit     admin, or can_edit_rules and a member of the owner group (a new rule: checked by the save wrapper
                  against the owner group it names)
     may_preview  may_edit, or can_publish_rules, or a member of the resolution group (AC-11: the data owner sees the
                  preview before publication)
     may_publish  can_publish_rules (the role flag of Admin and SAPBusinessSupport, REF-46)
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_rule_rights
(
    @actor_email nvarchar(256),
    @rule_id     nvarchar(64)
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        CAST(CASE WHEN r.owner_group IS NOT NULL THEN 1 ELSE 0 END AS bit)                      AS rule_exists,
        r.owner_group,
        r.resolution_group,
        CAST(ISNULL(u.is_registered, 0) AS bit)                                                   AS is_registered,
        CAST(ISNULL(u.can_manage_admin, 0) AS bit)                                                AS is_admin,
        CAST(ISNULL(u.can_edit_rules, 0) AS bit)                                                  AS can_edit_rules,
        CAST(ISNULL(u.can_publish_rules, 0) AS bit)                                               AS can_publish_rules,
        CAST(m.in_owner AS bit)                                                                    AS in_owner_group,
        CAST(m.in_resolution AS bit)                                                               AS in_resolution_group,
        CAST(CASE WHEN ISNULL(u.can_manage_admin, 0) = 1 OR (ISNULL(u.can_edit_rules, 0) = 1 AND m.in_owner = 1) THEN 1 ELSE 0 END AS bit) AS may_edit,
        CAST(CASE WHEN ISNULL(u.can_manage_admin, 0) = 1 OR (ISNULL(u.can_edit_rules, 0) = 1 AND m.in_owner = 1)
                    OR ISNULL(u.can_publish_rules, 0) = 1 OR (ISNULL(u.is_registered, 0) = 1 AND m.in_resolution = 1) THEN 1 ELSE 0 END AS bit) AS may_preview,
        CAST(ISNULL(u.can_publish_rules, 0) AS bit)                                               AS may_publish
    FROM (SELECT LOWER(LTRIM(RTRIM(@actor_email))) AS e, UPPER(LTRIM(RTRIM(@rule_id))) AS id) AS x
    OUTER APPLY app.fn_requester_rights(x.e) AS u
    OUTER APPLY (SELECT TOP (1) b.owner_group, b.resolution_group
                 FROM app.vw_rules_business_rule AS b WHERE b.rule_id = x.id
                 ORDER BY b.rule_version DESC) AS r
    CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM app.group_membership AS g
                                          WHERE g.is_active = 1 AND g.user_email = x.e AND g.group_key = r.owner_group) THEN 1 ELSE 0 END AS in_owner,
                        CASE WHEN EXISTS (SELECT 1 FROM app.group_membership AS g
                                          WHERE g.is_active = 1 AND g.user_email = x.e AND g.group_key = r.resolution_group) THEN 1 ELSE 0 END AS in_resolution) AS m
);
