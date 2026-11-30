/* =====================================================================
   app.usp_export_batches       APP-9b; EXP-01, EXP-02, EXP-06 (PLAN_3.0/11 section 10; D-137, D-140); function getExportBatches
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_export_reads.sql

   The EVOLVE export runs written by the data engineer's export notebook (app.vw_evolve_export_batch over his
   evolve.export_batch), newest first, at most 200. His table is empty until his GS9 runs: the page then shows its
   waiting state (D-60, EXP-06).
   Who: an admin (the page is admin-only, handoff L122) - else 50890.
   Result set 1: batch_id, template_name, template_version, generated_at_utc, generated_by, status, line_count, held_count,
                 winshuttle_run_at_utc, records_uploaded, error_count, has_file (1 when the batch has a file path and its
                 status is not NO_FILE; the path itself never leaves the database, D-138)
   Result set 2: batch_count, pending_count (approved changes in gold waiting for a file: sync status PendingSAP)
   @result_set: NULL = both sets (the function); 1 or 2 = only that set (tests).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_export_batches
    @actor_email nvarchar(256),
    @result_set  tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50890, N'Only an admin can open EVOLVE export.', 1;

    IF @result_set IS NULL OR @result_set = 1
    SELECT TOP (200)
        b.batch_id,
        CAST(b.template_name AS nvarchar(60))    AS template_name,
        CAST(b.template_version AS nvarchar(20)) AS template_version,
        b.generated_at_utc,
        CAST(b.generated_by AS nvarchar(256))    AS generated_by,
        CAST(b.status AS nvarchar(12))           AS status,
        b.line_count,
        b.held_count,
        b.winshuttle_run_at_utc,
        b.records_uploaded,
        b.error_count,
        CAST(CASE WHEN NULLIF(LTRIM(RTRIM(b.file_path)), N'') IS NOT NULL AND b.status <> N'NO_FILE' THEN 1 ELSE 0 END AS bit) AS has_file
    FROM app.vw_evolve_export_batch AS b
    ORDER BY b.generated_at_utc DESC, b.batch_id DESC;

    IF @result_set IS NULL OR @result_set = 2
    SELECT
        CAST((SELECT COUNT(*) FROM app.vw_evolve_export_batch) AS int) AS batch_count,
        CAST((SELECT COUNT(*) FROM app.vw_gold_applied_change AS c WHERE c.sync_status = N'PendingSAP') AS int) AS pending_count;
END
