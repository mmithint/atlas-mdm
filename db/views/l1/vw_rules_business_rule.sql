/* app.vw_rules_business_rule: first-level view over rules.business_rule (FINAL_PLAN_2.0/03 section 3.1, 09 section 9.1).
   A plain column copy: no join, no filter, no logic. Kept by hand since the read cutover (26 Nov): tools/gen_de_views.py
   does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine lands (D-77, D-92;
   PLAN_3.0 step 2.3). */
CREATE OR ALTER VIEW app.vw_rules_business_rule AS
SELECT t.rule_id,
       t.rule_version,
       t.rule_name,
       t.description,
       t.entity_type,
       t.severity,
       t.request_mode,
       t.query_text,
       t.query_hash,
       t.status,
       t.tested_hash,
       t.test_row_count,
       t.tested_by,
       t.tested_at_utc,
       t.effective_from_utc,
       t.effective_to_utc,
       t.owner_group,
       t.resolution_group,
       t.change_reason,
       t.created_by,
       t.created_at_utc,
       t.updated_by,
       t.updated_at_utc,
       t.published_by,
       t.published_at_utc
FROM dev.rules_business_rule AS t;
