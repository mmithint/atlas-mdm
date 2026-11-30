/* =====================================================================
   app.usp_characteristic_request_read   APP-12: the proposed definition of a new field request, for the request page
                                (NFR-05) and for the form that corrects a returned one (D-125)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_characteristic_request.sql

   Three result sets (none when the request is not a new field request; the function then answers "not found"):
     1 one row: request_id, request_ref, request_status, object_type, field_kind, proposed_name, description, data_type,
       input_type, unit, requirement, justification (full, D-128), notes, sample_data, requested_by, requested_at_utc,
       can_resend (RETURNED and the caller may pick it up, app.fn_return_rights: "Correct and send again", D-125),
       is_sent_to_governance (approved by both stages: "Approved, sent to SAP governance", D-81)
     2 one row per class: class_code, class_description (NULL when the class is no longer in SAP's class list), in_list
     3 one row per allowed value in order: seq, allowed_value
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_characteristic_request_read
    @request_id  bigint,
    @actor_email nvarchar(256) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @crid int, @status nvarchar(24), @obj nvarchar(10);
    SELECT @crid = c.characteristic_request_id, @status = r.request_status, @obj = c.object_type
    FROM app.change_request AS r
    JOIN app.characteristic_request AS c ON c.request_id = r.request_id
    WHERE r.request_id = @request_id AND r.source_type = N'NEW_CHARACTERISTIC';
    IF @crid IS NULL RETURN;

    DECLARE @can bit = 0;
    IF @status = N'RETURNED' AND @actor IS NOT NULL
       AND EXISTS (SELECT 1 FROM app.fn_return_rights(@request_id, @actor) AS rr WHERE rr.can_resubmit = 1)
        SET @can = 1;

    SELECT r.request_id, r.request_ref, r.request_status, c.object_type, c.field_kind, c.proposed_name, c.description,
           c.data_type, c.input_type, c.unit, c.requirement, c.justification, c.notes, c.sample_data, r.requested_by,
           r.requested_at_utc, @can AS can_resend,
           CAST(CASE WHEN r.request_status = N'APPROVED' THEN 1 ELSE 0 END AS bit) AS is_sent_to_governance
    FROM app.change_request AS r
    JOIN app.characteristic_request AS c ON c.request_id = r.request_id
    WHERE r.request_id = @request_id;

    SELECT k.class_code, l.class_description, CAST(CASE WHEN l.class_code IS NULL THEN 0 ELSE 1 END AS bit) AS in_list
    FROM app.characteristic_request_class AS k
    LEFT JOIN app.fn_characteristic_class_list(@obj) AS l ON l.class_code = k.class_code
    WHERE k.characteristic_request_id = @crid
    ORDER BY k.class_code;

    SELECT v.seq, v.allowed_value
    FROM app.characteristic_request_value AS v
    WHERE v.characteristic_request_id = @crid
    ORDER BY v.seq;
END
