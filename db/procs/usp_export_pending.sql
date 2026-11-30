/* =====================================================================
   app.usp_export_pending       APP-9b; EXP-05 (PLAN_3.0/11 section 10; D-137); function getExportPending
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_export_reads.sql

   Approved changes applied in gold and waiting for an EVOLVE file: the data engineer's gold.applied_change (through
   app.vw_gold_applied_change) with sync status PendingSAP, oldest approval first, at most 500. AtlasOnly changes are
   never exported (handoff L518), so they are not listed. A line already HELD by the export shows its last held reason
   (validate_log of the latest line for the request) so the admin sees why it is still waiting.
   Who: an admin - else 50890.
   One result set: change_request_id, request_ref, entity_type, atlas_entity_id, change_action, target (column, or
                   class / characteristic), approved_value, approved_at_utc, applied_at_utc, held_reason
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_export_pending
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50890, N'Only an admin can open EVOLVE export.', 1;

    SELECT TOP (500)
        c.change_request_id,
        CAST(r.request_ref AS nvarchar(12))      AS request_ref,
        CAST(c.entity_type AS nvarchar(10))      AS entity_type,
        c.atlas_entity_id,
        CAST(c.change_action AS nvarchar(16))    AS change_action,
        CAST(COALESCE(c.column_name,
                      c.class_name + CASE WHEN c.characteristic_name IS NULL THEN N'' ELSE N' / ' + c.characteristic_name END)
             AS nvarchar(200))                   AS target,
        CAST(c.approved_value AS nvarchar(400))  AS approved_value,
        c.approved_at_utc,
        c.applied_at_utc,
        CAST(h.validate_log AS nvarchar(1000))   AS held_reason
    FROM app.vw_gold_applied_change AS c
    LEFT JOIN app.change_request AS r ON r.request_id = c.change_request_id
    OUTER APPLY (SELECT TOP (1) l.validate_log
                 FROM app.vw_evolve_export_line AS l
                 WHERE l.change_request_id = c.change_request_id AND l.line_status = N'HELD'
                 ORDER BY l.batch_id DESC, l.line_id DESC) AS h
    WHERE c.sync_status = N'PendingSAP'
    ORDER BY c.approved_at_utc, c.change_request_id;
END
