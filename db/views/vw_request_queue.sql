/* =====================================================================
   app.vw_request_queue         APP-3; MIG-2 rewrite (FINAL_PLAN_2.0/09 section 9.2); screens S-1 (home counts), S-2 (queues)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Second-level view: reads app tables and first-level views only. Read through app.usp_request_queue (D-17).

   One row per change request, with everything a queue row shows. No nvarchar(max) column. Key: request_id.

     approval_stage      RESPONSIBLE or ACCOUNTABLE while the request waits for a decision, NULL otherwise
     status_group        DECISION_OPEN (NEEDS_VALUE, PENDING_*, RETURNED), IN_FLIGHT (APPROVED, APPLIED, SUBMITTED),
                         ATTENTION (SAP_MISMATCH, SAP_REJECTED), CLOSED (the rest) - 09 section 4.5; an APPROVED new field
                         request is CLOSED ("Approved, sent to SAP governance", D-81; APP-12)
     target_label        the label stored at creation; target_* the explicit target (handoff 5.2)
     equipment_tag_number the equipment's Tech ID now (V-09, D-51); NULL for a FLOC request
     source_label        "Rule <id> v<version>", "Field submission", "Manual request", "Correction import",
                         "New field request", "New equipment"
     age_hours           whole hours since requested while not closed; NULL once closed
     photo_count         active PHOTO files linked to the request
     sap_status          gold's sync status of the change (gold.applied_change: PendingSAP, Submitted, InSync, Mismatch,
                         Rejected, AtlasOnly, Stale, Superseded); NULL until gold has it
     in_heater_population 1 when the object is in the heater population (setting HEATER_POPULATION_CODE, D-34)
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_request_queue
AS
SELECT
    r.request_id,
    r.request_ref,
    r.request_status,
    CAST(CASE r.request_status WHEN N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE'
                               WHEN N'PENDING_ACCOUNTABLE' THEN N'ACCOUNTABLE'
                               ELSE NULL END AS nvarchar(12))                         AS approval_stage,
    CAST(CASE WHEN r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED') THEN N'DECISION_OPEN'
              WHEN r.request_status = N'APPROVED' AND r.source_type = N'NEW_CHARACTERISTIC' THEN N'CLOSED'
              WHEN r.request_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED') THEN N'IN_FLIGHT'
              WHEN r.request_status IN (N'SAP_MISMATCH', N'SAP_REJECTED') THEN N'ATTENTION'
              ELSE N'CLOSED' END AS nvarchar(14))                                     AS status_group,
    r.entity_type,
    r.atlas_entity_id,
    r.equipment_number,
    r.functional_location,
    CAST(e.equipment_tag_number AS nvarchar(25))                                      AS equipment_tag_number,
    r.profit_center_name,
    r.field_code,
    r.target_label,
    r.target_table,
    r.column_name,
    r.class_name,
    r.characteristic_name,
    r.change_action,
    r.target_key,
    r.old_value,
    r.new_value,
    r.reason,
    r.note,
    r.source_type,
    r.source_rule_id,
    r.source_rule_version,
    CAST(CASE r.source_type
             WHEN N'BUSINESS_RULE'      THEN N'Rule ' + ISNULL(r.source_rule_id, N'?') + N' v' + ISNULL(CAST(r.source_rule_version AS nvarchar(10)), N'?')
             WHEN N'FIELD'              THEN N'Field submission'
             WHEN N'MANUAL'             THEN N'Manual request'
             WHEN N'CORRECTION_IMPORT'  THEN N'Correction import'
             WHEN N'NEW_CHARACTERISTIC' THEN N'New field request'
             WHEN N'NEW_RECORD'         THEN N'New equipment'
             ELSE r.source_type END AS nvarchar(120))                                 AS source_label,
    r.requested_by,
    r.requested_at_utc,
    r.detected_at_utc,
    r.responsible_group,
    r.accountable_group,
    r.return_recipient_type,
    r.return_recipient,
    CAST(CASE WHEN r.closed_at_utc IS NOT NULL THEN NULL
              ELSE DATEDIFF(hour, r.requested_at_utc, SYSUTCDATETIME()) END AS int)   AS age_hours,
    CAST(ISNULL(ph.n, 0) AS int)                                                      AS photo_count,
    CAST(ac.sync_status AS nvarchar(12))                                              AS sap_status,
    CAST(CASE WHEN pm.n IS NULL THEN 0 ELSE 1 END AS bit)                             AS in_heater_population,
    r.approved_at_utc,
    r.closed_at_utc,
    r.last_build_run_id,
    r.updated_at_utc
FROM app.change_request AS r
LEFT JOIN app.vw_gold_equipment AS e ON r.entity_type = N'EQUIPMENT' AND e.atlas_equipment_id = r.atlas_entity_id
LEFT JOIN app.vw_gold_applied_change AS ac ON ac.change_request_id = r.request_id
OUTER APPLY (SELECT TOP (1) 1 AS n
             FROM app.vw_gold_population_member AS p
             WHERE p.entity_type = r.entity_type AND p.atlas_entity_id = r.atlas_entity_id
               AND p.population_code = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER')) AS pm
OUTER APPLY
(
    SELECT COUNT(*) AS n
    FROM app.file_index AS f
    WHERE f.request_id = r.request_id AND f.file_type = N'PHOTO' AND f.is_active = 1
) AS ph;
