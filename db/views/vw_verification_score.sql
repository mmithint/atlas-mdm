/* =====================================================================
   app.vw_verification_score    APP-7a (09 section 5.5 / 12.6; decisions D-84, D-99; PLAN_3.0/11 FV-15, DET-11, SRCH-13)
   Single statement per file; CREATE OR ALTER, safe to run again. Second-level view: app tables and first-level views.

   One row per equipment that is in the heater population (setting HEATER_POPULATION_CODE) or has a field mark.
     key_fields_total      the active key verification fields of the field form (app.field_catalog: form_section CHECKED,
                           is_key_verification_field = 1): nine (D-84)
     key_fields_verified   of those, the fields whose LATEST DECIDING mark (VERIFIED_CORRECT or CORRECTION_REQUIRED, from
                           any visit) is VERIFIED_CORRECT, or is CORRECTION_REQUIRED with its request APPROVED, APPLIED,
                           SUBMITTED, SAP_VERIFIED or ATLAS_ONLY (the correction was accepted)
     verification_pct      verified / total x 100, two decimals; 0 for a heater never visited
     last_verified_at_utc  the latest VERIFIED_CORRECT or accepted correction among the counted fields; NULL if none
   DID_NOT_VERIFY never counts and never undoes an earlier check [INFERRED: "did not look" is not "wrong"; to confirm in
   review]; a rejected, withdrawn, stale or superseded correction does not count. VALUE_ENTERED rows (the eight attributes)
   are not key fields.
   Key: atlas_equipment_id.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_verification_score
AS
WITH keyf AS
(
    SELECT fc.field_code FROM app.field_catalog AS fc
    WHERE fc.is_active = 1 AND fc.is_key_verification_field = 1 AND fc.form_section = N'CHECKED'
),
latest AS
(
    SELECT v.atlas_equipment_id, v.field_code, v.mark, v.request_id, v.verified_at_utc,
           ROW_NUMBER() OVER (PARTITION BY v.atlas_equipment_id, v.field_code ORDER BY v.verified_at_utc DESC, v.verification_id DESC) AS rn
    FROM app.field_verification AS v
    JOIN keyf AS k ON k.field_code = v.field_code
    WHERE v.mark IN (N'VERIFIED_CORRECT', N'CORRECTION_REQUIRED')
),
counted AS
(
    SELECT l.atlas_equipment_id,
           SUM(CASE WHEN l.mark = N'VERIFIED_CORRECT'
                     OR r.request_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED', N'SAP_VERIFIED', N'ATLAS_ONLY') THEN 1 ELSE 0 END) AS verified,
           MAX(CASE WHEN l.mark = N'VERIFIED_CORRECT'
                     OR r.request_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED', N'SAP_VERIFIED', N'ATLAS_ONLY') THEN l.verified_at_utc END) AS last_at
    FROM latest AS l
    LEFT JOIN app.change_request AS r ON r.request_id = l.request_id
    WHERE l.rn = 1
    GROUP BY l.atlas_equipment_id
),
objs AS
(
    SELECT pm.atlas_entity_id AS atlas_equipment_id
    FROM app.vw_gold_population_member AS pm
    WHERE pm.entity_type = N'EQUIPMENT'
      AND pm.population_code = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER')
    UNION
    SELECT DISTINCT v.atlas_equipment_id FROM app.field_verification AS v
)
SELECT ISNULL(o.atlas_equipment_id, 0)                                         AS atlas_equipment_id,
       CAST(t.n AS int)                                                        AS key_fields_total,
       CAST(ISNULL(c.verified, 0) AS int)                                      AS key_fields_verified,
       CAST(CASE WHEN t.n > 0 THEN ROUND(ISNULL(c.verified, 0) * 100.0 / t.n, 2) END AS decimal(5,2)) AS verification_pct,
       CAST(c.last_at AS datetime2(3))                                         AS last_verified_at_utc
FROM objs AS o
CROSS JOIN (SELECT COUNT(*) AS n FROM keyf) AS t
LEFT JOIN counted AS c ON c.atlas_equipment_id = o.atlas_equipment_id;
