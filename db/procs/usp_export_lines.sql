/* =====================================================================
   app.usp_export_lines         APP-9b; EXP-03, EXP-04 (PLAN_3.0/11 section 10; D-137); function getExportLines
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_export_reads.sql

   The lines of ONE export batch (app.vw_evolve_export_line over the data engineer's evolve.export_line), held lines
   first, then by sheet and Excel row; at most 2000. Each line links to its change request (request_ref from
   app.change_request; NULL when the request is not in app, e.g. purged).
   @line_status: NULL or '' = all; else one of EXPORTED, HELD, POSTED, REJECTED (handoff 13.3).
   Who: an admin - else 50890. Refusals: 50891 unknown batch; 50892 unknown line status.
   One result set: batch_id, line_id, sheet_name, excel_row, sap_key, column_name, class_name, characteristic,
                   exported_value, change_request_id, request_ref, winshuttle_result, validate_log, line_status
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_export_lines
    @actor_email nvarchar(256),
    @batch_id    int,
    @line_status nvarchar(12) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @st nvarchar(12) = NULLIF(UPPER(LTRIM(RTRIM(@line_status))), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50890, N'Only an admin can open EVOLVE export.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.vw_evolve_export_batch AS b WHERE b.batch_id = @batch_id)
        THROW 50891, N'That export batch does not exist.', 1;
    IF @st IS NOT NULL AND @st NOT IN (N'EXPORTED', N'HELD', N'POSTED', N'REJECTED')
        THROW 50892, N'The line status must be EXPORTED, HELD, POSTED or REJECTED.', 1;

    SELECT TOP (2000)
        l.batch_id,
        l.line_id,
        CAST(l.sheet_name AS nvarchar(40))          AS sheet_name,
        l.excel_row,
        CAST(l.sap_key AS nvarchar(40))             AS sap_key,
        CAST(l.column_name AS nvarchar(128))        AS column_name,
        CAST(l.class_name AS nvarchar(20))          AS class_name,
        CAST(l.characteristic AS nvarchar(30))      AS characteristic,
        CAST(l.exported_value AS nvarchar(400))     AS exported_value,
        l.change_request_id,
        CAST(r.request_ref AS nvarchar(12))         AS request_ref,
        CAST(l.winshuttle_result AS nvarchar(400))  AS winshuttle_result,
        CAST(l.validate_log AS nvarchar(1000))      AS validate_log,
        CAST(l.line_status AS nvarchar(12))         AS line_status
    FROM app.vw_evolve_export_line AS l
    LEFT JOIN app.change_request AS r ON r.request_id = l.change_request_id
    WHERE l.batch_id = @batch_id
      AND (@st IS NULL OR l.line_status = @st)
    ORDER BY CASE l.line_status WHEN N'HELD' THEN 0 WHEN N'REJECTED' THEN 1 ELSE 2 END, l.sheet_name, l.excel_row, l.line_id;
END
