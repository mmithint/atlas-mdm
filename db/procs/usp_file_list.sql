/* =====================================================================
   app.usp_file_list            APP-7a, FV-16 (photos elsewhere: Equipment detail's Evidence card, the request page's
                                Evidence tab; POC-APP-20; decision D-110)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_file_register.sql

   The active photos of ONE equipment (@atlas_equipment_id) or of ONE request (@request_id); give exactly one.
     equipment   every photo indexed on the equipment (from any visit)
     request     the photos indexed on the request, and the photos of every field visit that created or linked it
                 (app.field_verification.request_id)
   Each row: file_id, photo_slot, file_name, content_type, size_bytes, captured_at_utc, uploaded_at_utc, uploaded_by,
   submission_id. The picture itself is read through the function getPhoto (app.usp_file_get), never by a storage URL.
   Viewing is open to every signed-in person, like the equipment and the requests (POC-APP-04). Newest first; at most 200.
   Refusal: 50709 give the equipment or the request, not both.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_file_list
    @atlas_equipment_id int    = NULL,
    @request_id         bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    IF (@atlas_equipment_id IS NULL AND @request_id IS NULL) OR (@atlas_equipment_id IS NOT NULL AND @request_id IS NOT NULL)
        THROW 50709, N'Name the equipment or the request (one of them).', 1;

    SELECT TOP (200) f.file_id, f.photo_slot, f.file_name, f.content_type, f.size_bytes, f.captured_at_utc, f.uploaded_at_utc,
           f.uploaded_by, f.submission_id
    FROM app.file_index AS f
    WHERE f.is_active = 1 AND f.file_type = N'PHOTO'
      AND (   (@atlas_equipment_id IS NOT NULL AND f.atlas_equipment_id = @atlas_equipment_id)
           OR (@request_id IS NOT NULL
               AND (   f.request_id = @request_id
                    OR f.submission_id IN (SELECT v.submission_id FROM app.field_verification AS v WHERE v.request_id = @request_id))))
    ORDER BY f.uploaded_at_utc DESC, f.file_id DESC;
END;
