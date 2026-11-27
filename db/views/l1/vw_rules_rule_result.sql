/* app.vw_rules_rule_result: first-level view over rules.rule_result (FINAL_PLAN_2.0/03 section 3.1, 09 section 9.1).
   A plain column copy: no join, no filter, no logic. Kept by hand since the read cutover (26 Nov): tools/gen_de_views.py
   does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine lands (D-77, D-92;
   PLAN_3.0 step 2.3). */
CREATE OR ALTER VIEW app.vw_rules_rule_result AS
SELECT t.result_id,
       t.run_id,
       t.rule_id,
       t.rule_version,
       t.entity_type,
       t.atlas_entity_id,
       t.target_table,
       t.column_name,
       t.characteristic_name,
       t.current_value,
       t.proposed_value,
       t.violation_description,
       t.severity,
       t.request_mode,
       t.profit_center_name,
       t.class_code,
       t.class_type,
       t.functional_location,
       t.result_hash,
       t.detected_at_utc,
       t.note,
       t.evidence_json,
       t.class_name,
       t.change_action
FROM dev.rules_rule_result AS t;
