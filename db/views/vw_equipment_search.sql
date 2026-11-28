/* =====================================================================
   app.vw_equipment_search      MIG-3 rewrite (FINAL_PLAN_2.0/09 section 9.2; decision D-34); screens S-4, S-6
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads first-level views and app tables only. Read through app.usp_equipment_search (D-17).

   One row per gold equipment (every equipment of ORCM, heaters or not; in_heater_population marks the heater
   population, the search's default, D-34). Key: atlas_equipment_id, reported not nullable.
     equipment_number_text      the SAP number as text, so it can be searched and filtered like the other columns
     equipment_tag_number       the Tech ID (V-09, D-51)
     atlas_floc_id, functional_location, floc_description   the FLOC the equipment is installed at
     parent_functional_location the FLOC above it (gold.floc.parent_atlas_floc_id, V-25): the facility drill-down
     primary_equip_class, class_count   app.vw_primary_class (his primary class since the read cutover, DL-03);
                                primary_floc_class: the FLOC's primary class
     in_heater_population, population_subgroup   membership of the population in setting HEATER_POPULATION_CODE
     fired_unfired, heat_duty   his ATLAS attributes FIRED_UNFIRED and HEAT_DUTY (D-80): app.vw_equipment_attribute
                                (his map, else handoff section 8's list, else AtlasOnly; read cutover, DL-24)
     open_request_count         decision-open requests on the equipment or on its FLOC
     pending_sap_count          its approved requests not yet verified in SAP (APPROVED, APPLIED, SUBMITTED, SAP_MISMATCH,
                                SAP_REJECTED)
     invalid_rule_count         APP-5: the rules in force (app.vw_rule_current) whose latest successful run has a result
                                for the equipment; NULL while no rule in force has run (not computed, shown as a dash,
                                never as zero). The same count as the INVALID rows of app.vw_equipment_rule_status
     verification_pct           APP-7a: app.vw_verification_score (D-84): the heater population and any equipment with a
                                field mark; NULL for other equipment
     rebuilt_at_utc             his technical column _rebuilt_at_utc, renamed here (first-level views keep his names, D-89)
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_equipment_search
AS
SELECT
    ISNULL(e.atlas_equipment_id, 0)                                   AS atlas_equipment_id,
    e.equipment_number,
    CAST(CONVERT(nvarchar(20), e.equipment_number) AS nvarchar(20))   AS equipment_number_text,
    e.equipment_description,
    e.equipment_tag_number,
    e.functional_location,
    e.atlas_floc_id,
    f.functional_location_description                                 AS floc_description,
    pf.functional_location                                            AS parent_functional_location,
    pe.primary_class                                                  AS primary_equip_class,
    CAST(ISNULL(pe.class_count, 0) AS int)                            AS class_count,
    e.class_type,
    e.object_type,
    pfl.primary_class                                                 AS primary_floc_class,
    e.manufacturer,
    e.model_number,
    e.manufacturer_serial_number,
    e.equipment_user_status,
    e.user_status_primary,
    e.profit_center_name,
    e.planner_group,
    e.planning_plant,
    e.criticality,
    e.record_origin,
    e.sap_sync_status,
    e.is_deleted,
    e.is_inactive,
    CAST(CASE WHEN pm.atlas_entity_id IS NULL THEN 0 ELSE 1 END AS bit) AS in_heater_population,
    pm.subgroup                                                       AS population_subgroup,
    CAST(fu.attribute_value AS nvarchar(70))                          AS fired_unfired,
    CAST(hd.attribute_value AS nvarchar(70))                          AS heat_duty,
    CAST(ISNULL(oc.n, 0) AS int)                                      AS open_request_count,
    CAST(ISNULL(ps.n, 0) AS int)                                      AS pending_sap_count,
    CAST(CASE WHEN rr.any_run = 1 THEN ISNULL(ir.n, 0) END AS int)   AS invalid_rule_count,
    vs.verification_pct                                               AS verification_pct,
    e._rebuilt_at_utc                                                 AS rebuilt_at_utc
FROM app.vw_gold_equipment AS e
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
LEFT JOIN app.vw_gold_floc AS pf ON pf.atlas_floc_id = f.parent_atlas_floc_id
LEFT JOIN app.vw_primary_class AS pe ON pe.entity_type = N'EQUIPMENT' AND pe.atlas_entity_id = e.atlas_equipment_id
LEFT JOIN app.vw_primary_class AS pfl ON pfl.entity_type = N'FLOC' AND pfl.atlas_entity_id = e.atlas_floc_id
LEFT JOIN app.vw_gold_population_member AS pm
       ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id
      AND pm.population_code = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER')
LEFT JOIN app.vw_equipment_attribute AS fu ON fu.atlas_equipment_id = e.atlas_equipment_id AND fu.attribute_code = N'FIRED_UNFIRED'
LEFT JOIN app.vw_equipment_attribute AS hd ON hd.atlas_equipment_id = e.atlas_equipment_id AND hd.attribute_code = N'HEAT_DUTY'
LEFT JOIN app.vw_verification_score AS vs ON vs.atlas_equipment_id = e.atlas_equipment_id
OUTER APPLY (SELECT COUNT(*) AS n
             FROM app.change_request AS r
             WHERE r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
               AND (   (r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = e.atlas_equipment_id)
                    OR (r.entity_type = N'FLOC' AND r.atlas_entity_id = e.atlas_floc_id))) AS oc
OUTER APPLY (SELECT COUNT(*) AS n
             FROM app.change_request AS r
             WHERE r.request_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED', N'SAP_MISMATCH', N'SAP_REJECTED')
               AND r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = e.atlas_equipment_id) AS ps
OUTER APPLY (SELECT COUNT(DISTINCT rc.rule_id) AS n
             FROM app.vw_rule_current AS rc
             JOIN app.vw_rules_rule_result AS x ON x.run_id = rc.last_run_id AND x.rule_id = rc.rule_id
             WHERE rc.entity_type = N'EQUIPMENT' AND x.entity_type = N'EQUIPMENT' AND x.atlas_entity_id = e.atlas_equipment_id) AS ir
CROSS JOIN (SELECT CASE WHEN EXISTS (SELECT 1 FROM app.vw_rule_current AS rc
                                     WHERE rc.entity_type = N'EQUIPMENT' AND rc.last_run_id IS NOT NULL)
                        THEN 1 ELSE 0 END AS any_run) AS rr;
