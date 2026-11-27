/* app.vw_rules_rule_fixture: first-level view over rules.rule_fixture (PLAN_3.0/03 sections 3.1 and 4.5, 09 sections 9.1
   and 12.8; DL-22, DA-57). A plain column copy with his v0.3 names: no join, no filter, no logic. Kept by hand:
   tools/gen_de_views.py does not write the rules-engine views. Reads the rules stand-in's storage in dev until his engine
   lands (D-77, D-92). Key: rule_id, rule_version, entity_type, atlas_entity_id. New in MIG-9. */
CREATE OR ALTER VIEW app.vw_rules_rule_fixture AS
SELECT t.rule_id,
       t.rule_version,
       t.entity_type,
       t.atlas_entity_id,
       t.expected_outcome,
       t.note,
       t.created_by,
       t.created_at_utc
FROM dev.rules_rule_fixture AS t;
