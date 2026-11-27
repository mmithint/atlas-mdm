/* app.vw_rules_business_rule: first-level view over rules.business_rule (PLAN_3.0/03 sections 3.1 and 4.5, 09 sections 9.1
   and 12.8). A plain column copy with his v0.3 names, in his column order: no join, no filter, no logic. Kept by hand:
   tools/gen_de_views.py does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine
   lands (D-77, D-92); MIG-9 adds test_check_status, test_check_message and fixture_status (DL-09). */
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
       t.test_check_status,
       t.test_check_message,
       t.fixture_status,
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
