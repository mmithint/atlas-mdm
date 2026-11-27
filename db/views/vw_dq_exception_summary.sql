/* =====================================================================
   app.vw_dq_exception_summary  APP-5 (FINAL_PLAN_2.0/09 section 9.2; R-11; decision D-37: an app view); screens S-9, S-1
                                Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads first-level views, app.fn_rules_source (result label, D-90), app.app_setting and app.rule_result_request.

   One row per rule run x rule (rules.rule_run). Key: run_rule_key ("<run_id>|<rule_id>|<rule_version>"), reported
   not nullable.
     rule_name, severity, request_mode   of the rule version that ran
     mode, trigger_source, run_status, started_at_utc, completed_at_utc, duration_ms, error_message (first 400 characters)
     result_count        result rows of the run for the rule
     object_count        distinct objects (entity type + ATLAS id) among them
     in_population, outside_population   of those objects, how many are / are not members of the heater population
                         (setting HEATER_POPULATION_CODE, default POV_HEATER), R-11
     requests_created    results turned into a request: CREATED, NEEDS_VALUE_CREATED
     requests_suppressed DUPLICATE_SUPPRESSED, REJECTION_MEMORY, BLOCKED_INCOMPATIBLE
     not_turned          INVALID_TARGET, ERROR
     not_processed       CREATE_REQUEST results with no app.rule_result_request row yet (app.usp_request_from_rule_results
                         has not run for this run)
     sample_atlas_ids    up to five ATLAS ids of flagged objects, lowest absolute id first, comma separated
   The outcomes are those of the rules engine in use (label DEV or GOLD, app.fn_rules_source; D-90).
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_dq_exception_summary
AS
SELECT
    ISNULL(CAST(CONCAT(r.run_id, N'|', r.rule_id, N'|', r.rule_version) AS nvarchar(100)), N'') AS run_rule_key,
    r.run_id,
    r.rule_id,
    r.rule_version,
    b.rule_name,
    b.severity,
    b.request_mode,
    r.mode,
    r.trigger_source,
    r.status                                                           AS run_status,
    r.started_at_utc,
    r.completed_at_utc,
    r.duration_ms,
    CAST(LEFT(r.error_message, 400) AS nvarchar(400))                  AS error_message,
    CAST(ISNULL(c.result_count, 0) AS int)                             AS result_count,
    CAST(ISNULL(o.object_count, 0) AS int)                             AS object_count,
    CAST(ISNULL(o.in_population, 0) AS int)                            AS in_population,
    CAST(ISNULL(o.object_count, 0) - ISNULL(o.in_population, 0) AS int) AS outside_population,
    CAST(ISNULL(q.created, 0) AS int)                                  AS requests_created,
    CAST(ISNULL(q.suppressed, 0) AS int)                               AS requests_suppressed,
    CAST(ISNULL(q.not_turned, 0) AS int)                               AS not_turned,
    CAST(ISNULL(q.not_processed, 0) AS int)                            AS not_processed,
    CAST(sm.ids AS nvarchar(200))                                      AS sample_atlas_ids
FROM app.vw_rules_rule_run AS r
CROSS JOIN app.fn_rules_source() AS g
LEFT JOIN app.vw_rules_business_rule AS b ON b.rule_id = r.rule_id AND b.rule_version = r.rule_version
OUTER APPLY
(
    SELECT COUNT(*) AS result_count
    FROM app.vw_rules_rule_result AS x
    WHERE x.run_id = r.run_id AND x.rule_id = r.rule_id AND x.rule_version = r.rule_version
) AS c
OUTER APPLY
(
    SELECT COUNT(*) AS object_count, SUM(CASE WHEN pm.atlas_entity_id IS NULL THEN 0 ELSE 1 END) AS in_population
    FROM (SELECT DISTINCT x.entity_type, x.atlas_entity_id
          FROM app.vw_rules_rule_result AS x
          WHERE x.run_id = r.run_id AND x.rule_id = r.rule_id AND x.rule_version = r.rule_version) AS d
    LEFT JOIN app.vw_gold_population_member AS pm
           ON pm.entity_type = d.entity_type AND pm.atlas_entity_id = d.atlas_entity_id
          AND pm.population_code = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER')
) AS o
OUTER APPLY
(
    SELECT SUM(CASE WHEN p.outcome IN (N'CREATED', N'NEEDS_VALUE_CREATED') THEN 1 ELSE 0 END)                                       AS created,
           SUM(CASE WHEN p.outcome IN (N'DUPLICATE_SUPPRESSED', N'REJECTION_MEMORY', N'BLOCKED_INCOMPATIBLE') THEN 1 ELSE 0 END) AS suppressed,
           SUM(CASE WHEN p.outcome IN (N'INVALID_TARGET', N'ERROR') THEN 1 ELSE 0 END)                                              AS not_turned,
           SUM(CASE WHEN p.result_id IS NULL AND x.request_mode = N'CREATE_REQUEST' THEN 1 ELSE 0 END)                               AS not_processed
    FROM app.vw_rules_rule_result AS x
    LEFT JOIN app.rule_result_request AS p ON p.source_key = g.result_source_key AND p.result_id = x.result_id
    WHERE x.run_id = r.run_id AND x.rule_id = r.rule_id AND x.rule_version = r.rule_version
) AS q
OUTER APPLY
(
    SELECT STRING_AGG(CAST(t.atlas_entity_id AS nvarchar(12)), N', ') WITHIN GROUP (ORDER BY t.a, t.atlas_entity_id) AS ids
    FROM (SELECT DISTINCT TOP (5) ABS(x.atlas_entity_id) AS a, x.atlas_entity_id
          FROM app.vw_rules_rule_result AS x
          WHERE x.run_id = r.run_id AND x.rule_id = r.rule_id AND x.rule_version = r.rule_version
          ORDER BY a, atlas_entity_id) AS t
) AS sm;
