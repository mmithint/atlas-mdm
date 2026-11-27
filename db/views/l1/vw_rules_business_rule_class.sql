/* app.vw_rules_business_rule_class: first-level view over rules.business_rule_class (FINAL_PLAN_2.0/03 section 3.1, 09 section 9.1).
   A plain column copy: no join, no filter, no logic. Kept by hand since the read cutover (26 Nov): tools/gen_de_views.py
   does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine lands (D-77, D-92;
   PLAN_3.0 step 2.3). */
CREATE OR ALTER VIEW app.vw_rules_business_rule_class AS
SELECT t.rule_id,
       t.rule_version,
       t.entity_type,
       t.class_code
FROM dev.rules_business_rule_class AS t;
