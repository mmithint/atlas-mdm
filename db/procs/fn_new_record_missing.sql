/* =====================================================================
   app.fn_new_record_missing    APP-7b: the "Details for SAP" still empty on a new heater request (NEW-05, NEW-07; D-113,
                                D-119)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   One row per field of app.fn_new_record_fields with is_required_final = 1 that has no non-blank value in
   app.new_record_value for @request_id. Empty = complete. Read by app.usp_request_decide (the final approval is refused
   while a row is here, 50145), by app.usp_new_record_read (the request page greys out Approve and lists them) and by the
   tests.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_new_record_missing
(
    @request_id bigint
)
RETURNS TABLE
AS
RETURN
(
    SELECT f.field_code, f.label, f.display_order
    FROM app.fn_new_record_fields() AS f
    WHERE f.is_required_final = 1
      AND NOT EXISTS (SELECT 1 FROM app.new_record_value AS v
                      WHERE v.request_id = @request_id AND v.field_code = f.field_code AND NULLIF(LTRIM(RTRIM(v.value)), N'') IS NOT NULL)
);
