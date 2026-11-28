/* =====================================================================
   app.usp_equipment_verification   APP-7a, DET-11 (the Verification card on Equipment detail; decision D-84)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_verification_score.sql

   Result set 1 (one row, also when never visited): key_fields_total, key_fields_verified, verification_pct,
     last_verified_at_utc (app.vw_verification_score; zeros for an equipment the view has no row for), visits (field
     visits to it), last_visit_at_utc.
   Result set 2, one row per key verification field (the nine): field_code, form_label, the latest deciding mark
     (VERIFIED_CORRECT or CORRECTION_REQUIRED) with when and by whom, its request (reference and status), and is_counted
     (1 when the field counts as verified, by the rule of app.vw_verification_score). Fields never checked have NULLs.
   Refusal: 50505 the equipment is not in gold.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_equipment_verification
    @atlas_equipment_id int
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_equipment_id)
        THROW 50505, N'That equipment is not in gold.', 1;

    DECLARE @total int = (SELECT COUNT(*) FROM app.field_catalog AS c
                          WHERE c.is_active = 1 AND c.is_key_verification_field = 1 AND c.form_section = N'CHECKED');

    SELECT CAST(ISNULL(vs.key_fields_total, @total) AS int)  AS key_fields_total,
           CAST(ISNULL(vs.key_fields_verified, 0) AS int)    AS key_fields_verified,
           CAST(ISNULL(vs.verification_pct, 0) AS decimal(5,2)) AS verification_pct,
           vs.last_verified_at_utc,
           CAST(ISNULL(sv.n, 0) AS int)                      AS visits,
           sv.last_at                                        AS last_visit_at_utc
    FROM (SELECT 1 AS one) AS d
    LEFT JOIN app.vw_verification_score AS vs ON vs.atlas_equipment_id = @atlas_equipment_id
    OUTER APPLY (SELECT COUNT(*) AS n, MAX(s.submitted_at_utc) AS last_at
                 FROM app.field_submission AS s WHERE s.atlas_equipment_id = @atlas_equipment_id) AS sv;

    SELECT CAST(c.field_code AS nvarchar(64))                     AS field_code,
           CAST(ISNULL(c.form_label, c.label) AS nvarchar(100))   AS form_label,
           l.mark, l.verified_at_utc, l.verified_by,
           CAST(r.request_ref AS nvarchar(12))                    AS request_ref,
           CAST(r.request_status AS nvarchar(24))                 AS request_status,
           CAST(CASE WHEN l.mark = N'VERIFIED_CORRECT'
                       OR r.request_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED', N'SAP_VERIFIED', N'ATLAS_ONLY') THEN 1 ELSE 0 END AS bit) AS is_counted
    FROM app.field_catalog AS c
    OUTER APPLY (SELECT TOP (1) v.mark, v.verified_at_utc, v.verified_by, v.request_id
                 FROM app.field_verification AS v
                 WHERE v.atlas_equipment_id = @atlas_equipment_id AND v.field_code = c.field_code
                   AND v.mark IN (N'VERIFIED_CORRECT', N'CORRECTION_REQUIRED')
                 ORDER BY v.verified_at_utc DESC, v.verification_id DESC) AS l
    LEFT JOIN app.change_request AS r ON r.request_id = l.request_id
    WHERE c.is_active = 1 AND c.is_key_verification_field = 1 AND c.form_section = N'CHECKED'
    ORDER BY c.display_order;
END;
