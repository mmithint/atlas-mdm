/* =====================================================================
   app.fn_request_actions       APP-4 helper; MIG-2 rewrite for the version-2 statuses (FINAL_PLAN_2.0/04 MIG-2 item 4)
                                (used by app.usp_request_queue and app.usp_request_detail, so the screens' buttons and the
                                procedures' refusals agree)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_stage_eligibility, app.fn_return_rights, app.fn_requester_rights, app.vw_rules_business_rule,
   app.fn_gold_source. Reads only.
   Tests: db/tests/t_request_approval_rules.sql (every flag below against what the procedures really do).

   What may this person do with this request, and why not? The screens show these answers; the procedures still
   enforce every rule themselves, so a wrong answer here could mislead a person but never let anything through.

   Input : @request_id, @actor_email (the signed-in person; blank or system:... gives "no" to everything).
   Output: one row per existing request (none for an unknown id):

     stage                   RESPONSIBLE or ACCOUNTABLE while the request waits for a decision, else NULL
     can_decide              waits for a decision AND the person is eligible for the stage (app.fn_stage_eligibility)
     decide_blocked_reason   why not (the words of app.usp_request_decide's refusals), NULL when allowed; a new field
                             request and the person is not an admin: "Only an admin may decide a new field request." (APP-12)
     can_approve             the same as can_decide (one person may approve both stages, Q-479)
     approve_blocked_reason  the decide reason
     decided_as              GROUP_MEMBER or ADMIN when can_decide, else NULL
     can_resubmit            RETURNED or NEEDS_VALUE and app.fn_return_rights allows it (Resubmit / Provide value)
     can_provide_value       can_resubmit on a NEEDS_VALUE request (the screen shows "Provide value")
     can_cancel              decision-open (NEEDS_VALUE, PENDING_*, RETURNED; 09 section 4.5 conflict set) and the person
                             raised it, is an admin, or (held by a GROUP) is a member of that group. Never once approved:
                             an APPROVED or APPLIED request cannot be withdrawn (the v1 rule would have allowed it)
     can_retry_apply         APPROVED (approved but not yet in gold: a failed or deferred apply), the person is an admin,
                             and a build is connected (app.fn_gold_source().build_procedure; D-95, MIG-9)
     retry_apply_blocked_reason  for that admin while no build is connected (BUILD_SOURCE = NONE): "Applied when the data
                             engineer's build is connected." (the screen greys Retry apply out with it), else NULL
     return_to_type/return_to  where a RETURN goes by default, or, once RETURNED / NEEDS_VALUE, who holds it: the submitter
                             for a field or manual request, the rule's resolution group for a rule request (else the
                             responsible group), the responsible group for another system request; NULL otherwise
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_request_actions
(
    @request_id  bigint,
    @actor_email nvarchar(256)
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        r.request_id,
        st.stage,
        CAST(CASE WHEN z.decide_reason IS NULL THEN 1 ELSE 0 END AS bit)                         AS can_decide,
        CAST(z.decide_reason AS nvarchar(400))                                                   AS decide_blocked_reason,
        CAST(CASE WHEN z.decide_reason IS NULL THEN 1 ELSE 0 END AS bit)                         AS can_approve,
        CAST(z.decide_reason AS nvarchar(400))                                                   AS approve_blocked_reason,
        CAST(CASE WHEN z.decide_reason IS NOT NULL THEN NULL
                  WHEN el.is_group_member = 1 AND el.has_flag_in_scope = 1 THEN N'GROUP_MEMBER'
                  ELSE N'ADMIN' END AS nvarchar(12))                                             AS decided_as,
        CAST(ISNULL(rr.can_resubmit, 0) AS bit)                                                  AS can_resubmit,
        CAST(CASE WHEN r.request_status = N'NEEDS_VALUE' AND ISNULL(rr.can_resubmit, 0) = 1 THEN 1 ELSE 0 END AS bit) AS can_provide_value,
        CAST(CASE WHEN ac.is_person = 1
                   AND r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
                   AND (   LOWER(r.requested_by) = ac.a
                        OR ISNULL(me.can_manage_admin, 0) = 1
                        OR (r.request_status IN (N'RETURNED', N'NEEDS_VALUE') AND r.return_recipient_type = N'GROUP'
                            AND EXISTS (SELECT 1 FROM app.group_membership AS m2
                                        WHERE m2.group_key = r.return_recipient AND m2.is_active = 1 AND m2.user_email = ac.a)))
                  THEN 1 ELSE 0 END AS bit)                                                      AS can_cancel,
        CAST(CASE WHEN ac.is_person = 1 AND r.request_status = N'APPROVED' AND r.source_type <> N'NEW_CHARACTERISTIC'
                   AND ISNULL(me.can_manage_admin, 0) = 1 AND gs.build_procedure IS NOT NULL THEN 1 ELSE 0 END AS bit) AS can_retry_apply,
        CAST(CASE WHEN ac.is_person = 1 AND r.request_status = N'APPROVED' AND r.source_type <> N'NEW_CHARACTERISTIC'
                   AND ISNULL(me.can_manage_admin, 0) = 1 AND gs.build_procedure IS NULL
                  THEN N'Applied when the data engineer''s build is connected.' END AS nvarchar(200)) AS retry_apply_blocked_reason,
        CAST(rt.rtype AS nvarchar(10))                                                           AS return_to_type,
        CAST(rt.rrec  AS nvarchar(256))                                                          AS return_to
    FROM app.change_request AS r
    OUTER APPLY (SELECT TOP (1) g.build_procedure FROM app.fn_gold_source() AS g) AS gs
    CROSS APPLY (SELECT CASE r.request_status WHEN N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE'
                                              WHEN N'PENDING_ACCOUNTABLE' THEN N'ACCOUNTABLE'
                                              ELSE NULL END AS stage) AS st
    CROSS APPLY (SELECT LOWER(LTRIM(RTRIM(@actor_email))) AS a) AS a0
    CROSS APPLY (SELECT a0.a AS a,
                        CASE WHEN a0.a IS NOT NULL AND CHARINDEX(N'@', a0.a) > 1 AND LEFT(a0.a, 7) <> N'system:' THEN 1 ELSE 0 END AS is_person,
                        CASE st.stage WHEN N'RESPONSIBLE' THEN r.responsible_group
                                      WHEN N'ACCOUNTABLE' THEN r.accountable_group
                                      ELSE NULL END AS grp) AS ac
    OUTER APPLY app.fn_stage_eligibility(ac.a, st.stage, ac.grp, r.profit_center_name) AS el
    OUTER APPLY app.fn_requester_rights(ac.a) AS me
    OUTER APPLY app.fn_return_rights(r.request_id, ac.a) AS rr
    CROSS APPLY (SELECT CASE
                     WHEN ac.is_person = 0
                         THEN N'Sign in as a person to decide.'
                     WHEN st.stage IS NULL
                         THEN N'The request is ' + r.request_status + N'; only a request that waits for a decision can be decided.'
                     WHEN r.source_type = N'NEW_CHARACTERISTIC' AND ISNULL(el.is_admin, 0) = 0
                         THEN N'Only an admin may decide a new field request.'
                     WHEN el.is_eligible = 1
                         THEN NULL
                     WHEN el.is_group_member = 0
                         THEN N'You are not an active member of the group for this stage (' + ISNULL(ac.grp, N'none') + N').'
                     ELSE N'No role of yours allows the ' + st.stage + N' stage for ' + ISNULL(r.profit_center_name, N'this profit centre') + N'.'
                     END AS decide_reason) AS z
    OUTER APPLY (SELECT TOP (1) b.resolution_group AS grp
                 FROM app.vw_rules_business_rule AS b
                 WHERE b.rule_id = r.source_rule_id AND b.rule_version = r.source_rule_version) AS br
    CROSS APPLY (SELECT CASE WHEN r.request_status IN (N'RETURNED', N'NEEDS_VALUE') THEN r.return_recipient_type
                             WHEN st.stage IS NULL                       THEN NULL
                             WHEN r.source_type = N'BUSINESS_RULE'       THEN N'GROUP'
                             WHEN LEFT(r.requested_by, 7) <> N'system:'  THEN N'USER'
                             ELSE N'GROUP' END AS rtype,
                        CASE WHEN r.request_status IN (N'RETURNED', N'NEEDS_VALUE') THEN r.return_recipient
                             WHEN st.stage IS NULL                       THEN NULL
                             WHEN r.source_type = N'BUSINESS_RULE'       THEN ISNULL(br.grp, r.responsible_group)
                             WHEN LEFT(r.requested_by, 7) <> N'system:'  THEN r.requested_by
                             ELSE r.responsible_group END AS rrec) AS rt
    WHERE r.request_id = @request_id
);
