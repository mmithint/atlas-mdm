/* app.vw_rules_rule_run: first-level view over rules.rule_run (FINAL_PLAN_2.0/03 section 3.1, 09 section 9.1).
   A plain column copy: no join, no filter, no logic. Kept by hand since the read cutover (26 Nov): tools/gen_de_views.py
   does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine lands (D-77, D-92;
   PLAN_3.0 step 2.3). */
CREATE OR ALTER VIEW app.vw_rules_rule_run AS
SELECT t.run_id,
       t.rule_id,
       t.rule_version,
       t.mode,
       t.trigger_source,
       t.build_run_id,
       t.started_by,
       t.started_at_utc,
       t.completed_at_utc,
       t.status,
       t.row_count,
       t.duration_ms,
       t.error_message
FROM dev.rules_rule_run AS t;
