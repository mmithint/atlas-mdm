/* =====================================================================
   app.vw_rule_catalog          APP-5 (FINAL_PLAN_2.0/09 section 9.2; POC-APP-15 catalogue, read by everyone); screen S-9
                                Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads first-level views, app.vw_rule_current and app.vw_dq_exception_summary.

   One row per rule, whatever its status. Key: rule_id, reported not nullable.
     catalog_status    PUBLISHED  a version is in force (app.vw_rule_current)
                       RETIRED    none in force, and some version is RETIRED
                       DRAFT      otherwise (only DRAFT / TESTED versions, or a published one whose period has ended)
     shown_version     the version in force, else the highest version: the columns rule_name ... published_by are its
     current_version   the version in force (NULL when none); latest_version: the highest version
     has_draft         1 = a DRAFT or TESTED version above the one in force (or any, when none is in force)
     classes           the shown version's EQUIPMENT / FLOC class codes, comma separated ('*' = every class)
     last_run_*        the latest DETECT run of the rule of ANY status (a failure shows here; TEST and VALIDATE runs
                       from the editor are left out)
     valid_run_*, result_count ... requests_suppressed   its latest SUCCESSFUL DETECT run (app.vw_dq_exception_summary)
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_rule_catalog
AS
SELECT
    ISNULL(k.rule_id, N'')                                                       AS rule_id,
    CAST(CASE WHEN rc.rule_id IS NOT NULL THEN N'PUBLISHED'
              WHEN k.any_retired = 1 THEN N'RETIRED'
              ELSE N'DRAFT' END AS nvarchar(10))                                 AS catalog_status,
    sv.rule_version                                                              AS shown_version,
    rc.rule_version                                                              AS current_version,
    k.latest_version,
    CAST(CASE WHEN EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS d
                           WHERE d.rule_id = k.rule_id AND d.status IN (N'DRAFT', N'TESTED')
                             AND d.rule_version > ISNULL(rc.rule_version, 0))
              THEN 1 ELSE 0 END AS bit)                                          AS has_draft,
    sv.rule_name,
    CAST(sv.description AS nvarchar(2000))                                       AS description,
    sv.entity_type,
    sv.severity,
    sv.request_mode,
    sv.owner_group,
    sv.resolution_group,
    CAST(cl.classes AS nvarchar(400))                                            AS classes,
    sv.tested_at_utc,
    sv.tested_by,
    sv.published_at_utc,
    sv.published_by,
    la.run_id                                                                    AS last_run_id,
    la.status                                                                    AS last_run_status,
    la.started_at_utc                                                            AS last_run_at_utc,
    CAST(LEFT(la.error_message, 400) AS nvarchar(400))                           AS last_run_error,
    rc.last_run_id                                                               AS valid_run_id,
    rc.last_run_at_utc                                                           AS valid_run_at_utc,
    sm.result_count,
    sm.object_count,
    sm.requests_created,
    sm.requests_suppressed
FROM
(
    SELECT b.rule_id, MAX(b.rule_version) AS latest_version,
           MAX(CASE WHEN b.status = N'RETIRED' THEN 1 ELSE 0 END) AS any_retired
    FROM app.vw_rules_business_rule AS b
    GROUP BY b.rule_id
) AS k
LEFT JOIN app.vw_rule_current AS rc ON rc.rule_id = k.rule_id
JOIN app.vw_rules_business_rule AS sv ON sv.rule_id = k.rule_id AND sv.rule_version = ISNULL(rc.rule_version, k.latest_version)
OUTER APPLY
(
    SELECT STRING_AGG(c.class_code, N', ') WITHIN GROUP (ORDER BY c.class_code) AS classes
    FROM app.vw_rules_business_rule_class AS c
    WHERE c.rule_id = sv.rule_id AND c.rule_version = sv.rule_version
) AS cl
OUTER APPLY
(
    SELECT TOP (1) r.run_id, r.status, r.started_at_utc, r.error_message
    FROM app.vw_rules_rule_run AS r
    WHERE r.rule_id = k.rule_id AND r.mode = N'DETECT'
    ORDER BY r.started_at_utc DESC, r.run_id DESC
) AS la
LEFT JOIN app.vw_dq_exception_summary AS sm
       ON sm.run_id = rc.last_run_id AND sm.rule_id = rc.rule_id AND sm.rule_version = rc.last_run_version;
