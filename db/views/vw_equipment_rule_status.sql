/* =====================================================================
   app.vw_equipment_rule_status APP-5 (FINAL_PLAN_2.0/09 section 9.2; 04 section 4 APP-5); screen S-5 (Valid / Invalid
                                badges, "Fix"). Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads first-level views, app.vw_rule_current, app.fn_rule_target_code, app.fn_rules_source (result label, D-90) and
   app.rule_result_request. Read through app.usp_equipment_detail (set 7).

   One row per equipment x rule in force that applies to it. A rule applies when its version in force names, for
   EQUIPMENT, the class '*' or a class the equipment has (rules.business_rule_class), or when its latest successful run
   has a result for the equipment anyway (the result proves it ran on it). Key: equipment_rule_key
   ("<atlas_equipment_id>|<rule_id>"), reported not nullable.
     rule_status       INVALID  the rule's latest successful DETECT run has a result for the equipment
                       VALID    that run has none
                       NOT_RUN  the rule has no successful run yet (never shown as valid)
     run_id, checked_at_utc   that run and when it finished
     result_count      results of that run for the equipment (a rule may flag several targets of one object)
     result_id ... proposed_value   the first of them (lowest result_id)
     target_code, request_value     app.fn_rule_target_code: the request target the result names, and the value a
                                    request would propose (NULL target = nothing a request can change)
     request_id, request_outcome    app.rule_result_request for that result (this copy of gold: DEV or GOLD): the
                                    request created from it, or the one that suppressed it; NULL = not turned into a
                                    request (REPORT_ONLY rules never are)
   FLOC rules are not shown here; no FLOC screen needs badges yet.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_equipment_rule_status
AS
SELECT
    ISNULL(CAST(CONCAT(e.atlas_equipment_id, N'|', rc.rule_id) AS nvarchar(80)), N'') AS equipment_rule_key,
    e.atlas_equipment_id,
    rc.rule_id,
    rc.rule_version,
    rc.rule_name,
    rc.severity,
    rc.request_mode,
    CAST(CASE WHEN rc.last_run_id IS NULL THEN N'NOT_RUN'
              WHEN ISNULL(agg.n, 0) > 0 THEN N'INVALID'
              ELSE N'VALID' END AS nvarchar(8))                       AS rule_status,
    rc.last_run_id                                                    AS run_id,
    rc.last_run_at_utc                                                AS checked_at_utc,
    CAST(ISNULL(agg.n, 0) AS int)                                     AS result_count,
    fr.result_id,
    fr.violation_description,
    fr.note,
    fr.target_table,
    fr.column_name,
    fr.class_name,
    fr.characteristic_name,
    fr.current_value,
    fr.proposed_value,
    tc.target_code,
    tc.request_value,
    p.request_id,
    p.outcome                                                         AS request_outcome
FROM app.vw_gold_equipment AS e
JOIN app.vw_rule_current AS rc ON rc.entity_type = N'EQUIPMENT'
CROSS JOIN app.fn_rules_source() AS g
OUTER APPLY
(
    SELECT COUNT(*) AS n, MIN(rr.result_id) AS first_id
    FROM app.vw_rules_rule_result AS rr
    WHERE rr.run_id = rc.last_run_id AND rr.rule_id = rc.rule_id
      AND rr.entity_type = N'EQUIPMENT' AND rr.atlas_entity_id = e.atlas_equipment_id
) AS agg
LEFT JOIN app.vw_rules_rule_result AS fr ON fr.result_id = agg.first_id
OUTER APPLY app.fn_rule_target_code(fr.entity_type, fr.target_table, fr.column_name, fr.characteristic_name, fr.class_name,
                                     fr.change_action, fr.proposed_value, fr.current_value) AS tc
LEFT JOIN app.rule_result_request AS p ON p.source_key = g.result_source_key AND p.result_id = fr.result_id
WHERE ISNULL(agg.n, 0) > 0
   OR EXISTS (SELECT 1
              FROM app.vw_rules_business_rule_class AS bc
              WHERE bc.rule_id = rc.rule_id AND bc.rule_version = rc.rule_version AND bc.entity_type = N'EQUIPMENT'
                AND (bc.class_code = N'*'
                     OR EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c
                                WHERE c.atlas_equipment_id = e.atlas_equipment_id AND c.equip_class = bc.class_code)));
