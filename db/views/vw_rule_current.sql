/* =====================================================================
   app.vw_rule_current          APP-5 (FINAL_PLAN_2.0/09 section 9.2; 04 section 4 APP-5)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads first-level views only. Read by vw_equipment_rule_status, vw_rule_catalog and
   vw_equipment_search (invalid_rule_count).

   One row per rule that has a version IN FORCE: status PUBLISHED and effective_to_utc empty or later than now (the
   highest such version if, against the handoff's rule, two overlap). Key: rule_id, reported not nullable.
     rule_version ... published_at_utc   the version in force
     last_run_id, last_run_version, last_run_at_utc
                                         its latest SUCCESSFUL DETECT run, of any version (a run of an earlier version
                                         still says what the rule found until the new version runs); NULL = never run.
                                         Latest = the latest start, then the highest run id (stand-in run ids are
                                         positive since MIG-9).
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_rule_current
AS
SELECT
    ISNULL(v.rule_id, N'')                                   AS rule_id,
    v.rule_version,
    v.rule_name,
    v.entity_type,
    v.severity,
    v.request_mode,
    v.owner_group,
    v.resolution_group,
    v.published_at_utc,
    lr.run_id                                                AS last_run_id,
    lr.rule_version                                          AS last_run_version,
    lr.completed_at_utc                                      AS last_run_at_utc
FROM
(
    SELECT b.rule_id, b.rule_version, b.rule_name, b.entity_type, b.severity, b.request_mode, b.owner_group, b.resolution_group,
           b.published_at_utc,
           ROW_NUMBER() OVER (PARTITION BY b.rule_id ORDER BY b.rule_version DESC) AS rn
    FROM app.vw_rules_business_rule AS b
    WHERE b.status = N'PUBLISHED'
      AND (b.effective_to_utc IS NULL OR b.effective_to_utc > SYSUTCDATETIME())
) AS v
OUTER APPLY
(
    SELECT TOP (1) r.run_id, r.rule_version, r.completed_at_utc
    FROM app.vw_rules_rule_run AS r
    WHERE r.rule_id = v.rule_id AND r.mode = N'DETECT' AND r.status = N'SUCCEEDED'
    ORDER BY r.started_at_utc DESC, r.run_id DESC
) AS lr
WHERE v.rn = 1;
