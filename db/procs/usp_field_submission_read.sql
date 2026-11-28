/* =====================================================================
   app.usp_field_submission_read    APP-7a Field view, FV-14 (the Summary, B17) and FV-12 (the visit's photos)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql

   One field visit, read-only. Called at the end of app.usp_field_verification_submit (no @caller) and by the screen
   to show the Summary again (with @caller: only the person who sent it, or an admin; a visit holds who made it).
   Result set 1, the visit (one row): ids, the equipment, the answers, the location, who and when, and counts
     (checked fields marked Verified Correct / Correction Required / Did Not Verify, values entered, requests created,
     requests linked to an open one).
   Result set 2, its rows: field, label, section, mark, the value shown, the corrected or entered value, and the request
     (id, reference, outcome, status) where one was created or linked.
   Result set 3, its photos (app.file_index, active): id, slot, file name, type, size, when.
   Refusals: 50602 not this person's visit, 50607 unknown visit.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_submission_read
    @submission_id uniqueidentifier,
    @caller        nvarchar(256) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@caller)));
    DECLARE @owner nvarchar(256) = (SELECT LOWER(s.submitted_by) FROM app.field_submission AS s WHERE s.submission_id = @submission_id);
    IF @owner IS NULL
        THROW 50607, N'Unknown field visit.', 1;
    IF @by IS NOT NULL AND @by <> @owner
       AND NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@by) AS u WHERE u.is_registered = 1 AND u.can_manage_admin = 1)
        THROW 50602, N'That visit belongs to another person.', 1;

    /* 1 the visit */
    SELECT s.submission_id, s.atlas_equipment_id, e.equipment_number,
           CAST(e.equipment_tag_number AS nvarchar(25))  AS equipment_tag_number,
           CAST(e.equipment_description AS nvarchar(40)) AS equipment_description,
           s.on_site_verified, s.existing_equipment, s.search_mode, s.final_parent_location, s.final_parent_atlas_floc_id,
           s.business_unit, s.sub_asset, s.facility, s.well, s.form_version, s.submitted_by, s.submitted_at_utc,
           CAST(ISNULL(c.verified, 0) AS int)    AS marked_verified,
           CAST(ISNULL(c.corrections, 0) AS int) AS marked_correction,
           CAST(ISNULL(c.not_verified, 0) AS int) AS marked_not_verified,
           CAST(ISNULL(c.vals, 0) AS int)        AS values_entered,
           CAST(ISNULL(c.created, 0) AS int)     AS requests_created,
           CAST(ISNULL(c.linked, 0) AS int)      AS requests_linked
    FROM app.field_submission AS s
    LEFT JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    OUTER APPLY (SELECT SUM(CASE WHEN v.mark = N'VERIFIED_CORRECT' THEN 1 ELSE 0 END) AS verified,
                        SUM(CASE WHEN v.mark = N'CORRECTION_REQUIRED' THEN 1 ELSE 0 END) AS corrections,
                        SUM(CASE WHEN v.mark = N'DID_NOT_VERIFY' THEN 1 ELSE 0 END) AS not_verified,
                        SUM(CASE WHEN v.mark = N'VALUE_ENTERED' THEN 1 ELSE 0 END) AS vals,
                        SUM(CASE WHEN v.request_outcome = N'CREATED' THEN 1 ELSE 0 END) AS created,
                        SUM(CASE WHEN v.request_outcome = N'DUPLICATE_SUPPRESSED' THEN 1 ELSE 0 END) AS linked
                 FROM app.field_verification AS v WHERE v.submission_id = s.submission_id) AS c
    WHERE s.submission_id = @submission_id;

    /* 2 its rows */
    SELECT CAST(v.field_code AS nvarchar(64))                       AS field_code,
           CAST(ISNULL(fc.form_label, fc.label) AS nvarchar(100))   AS form_label,
           CAST(fc.form_section AS nvarchar(12))                    AS form_section,
           v.mark, v.value_shown, v.observed_value, v.request_id,
           CAST(r.request_ref AS nvarchar(12))                      AS request_ref,
           v.request_outcome,
           CAST(r.request_status AS nvarchar(24))                   AS request_status
    FROM app.field_verification AS v
    LEFT JOIN app.field_catalog AS fc ON fc.field_code = v.field_code
    LEFT JOIN app.change_request AS r ON r.request_id = v.request_id
    WHERE v.submission_id = @submission_id
    ORDER BY CASE fc.form_section WHEN N'CHECKED' THEN 0 ELSE 1 END, fc.display_order, v.field_code;

    /* 3 its photos */
    SELECT f.file_id, f.photo_slot, f.file_name, f.content_type, f.size_bytes, f.captured_at_utc, f.uploaded_at_utc
    FROM app.file_index AS f
    WHERE f.submission_id = @submission_id AND f.is_active = 1
    ORDER BY f.photo_slot, f.file_id;
END;
