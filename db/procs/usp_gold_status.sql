/* =====================================================================
   app.usp_gold_status          MIG-4; FINAL_PLAN_2.0/04 MIG-4 item 2 (getGoldStatus, admin); 03 sections 3.2 and 6.2
                                Tests: db/tests/t_gold_admin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.fn_requester_rights, app.fn_gold_source, app.gold_event_watermark, app.vw_gold_sync_event,
   app.vw_gold_build_run, app.change_request.

   Read cutover (PLAN_3.0 step 2.2, 26 Nov; D-90, D-92): the views read his tables directly and GOLD_SOURCE is gone.
   The result keeps its shape (the function getGoldStatus reads it); gold_source and gold_source_setting are now always
   GOLD, and two columns are added at the end: build_source (BUILD_SOURCE) and rules_source (RULES_SOURCE).

   What an admin needs to see whether the app and gold are in step (the Admin page's Gold status card, ADM-11):
     result 1, one row: gold_source (always GOLD), gold_source_setting (always GOLD),
              l1_views (the first-level views app.vw_<schema>_<table>), l1_on_mirror (those reading dev.*: only the
              rules-engine views of the rules stand-in, D-77), l1_on_gold (the others), pending_events (gold events after
              the GOLD watermark), approved_not_applied (requests APPROVED, waiting for gold or for a retry),
              last_ingest_at_utc, build_source, rules_source
     result 2, the watermarks: source_key, last_event_id, events_ingested, updated_by, updated_at_utc
     result 3, the last 10 build runs: build_run_id, mode, change_request_id, status, started_at_utc, completed_at_utc,
              changes_applied, changes_stale, error_message
   The three results come only when @emit_result = 1; the OUTPUT parameters always.
   Refusal (THROW): 50250 not an admin.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_gold_status
    @actor_email          nvarchar(256),
    @emit_result          bit          = 1,
    @o_gold_source        nvarchar(4)  = NULL OUTPUT,
    @o_l1_on_mirror       int          = NULL OUTPUT,
    @o_l1_on_gold         int          = NULL OUTPUT,
    @o_pending_events     int          = NULL OUTPUT,
    @o_approved_not_applied int        = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50250, N'Only an admin may see the gold status.', 1;

    DECLARE @src nvarchar(4) = (SELECT g.gold_source FROM app.fn_gold_source() AS g);
    DECLARE @setting nvarchar(400) = @src;   -- GOLD_SOURCE no longer exists (D-92)
    DECLARE @build nvarchar(10) = (SELECT g.build_source FROM app.fn_gold_source() AS g);
    DECLARE @rules nvarchar(10) = (SELECT CAST(r.rules_source AS nvarchar(10)) FROM app.fn_rules_source() AS r);
    DECLARE @mark bigint = ISNULL((SELECT w.last_event_id FROM app.gold_event_watermark AS w WHERE w.source_key = @src), 0);
    DECLARE @last_ingest datetime2(3) = (SELECT w.updated_at_utc FROM app.gold_event_watermark AS w WHERE w.source_key = @src);

    DECLARE @l1 TABLE (view_name sysname NOT NULL PRIMARY KEY, on_mirror bit NOT NULL);
    INSERT INTO @l1 (view_name, on_mirror)
    SELECT v.name, CASE WHEN m.definition LIKE N'%FROM dev.%' THEN 1 ELSE 0 END
    FROM sys.views AS v
    JOIN sys.schemas AS s ON s.schema_id = v.schema_id AND s.name = N'app'
    JOIN sys.sql_modules AS m ON m.object_id = v.object_id
    WHERE v.name LIKE N'vw[_]gold[_]%' OR v.name LIKE N'vw[_]ref[_]%' OR v.name LIKE N'vw[_]rules[_]%'
       OR v.name LIKE N'vw[_]evolve[_]%' OR v.name LIKE N'vw[_]cfg[_]%' OR v.name LIKE N'vw[_]sap[_]%';

    DECLARE @views int = (SELECT COUNT(*) FROM @l1);
    DECLARE @mirror int = (SELECT COUNT(*) FROM @l1 WHERE on_mirror = 1);
    DECLARE @pending int = (SELECT COUNT(*) FROM app.vw_gold_sync_event AS e WHERE e.event_id > @mark);
    DECLARE @waiting int = (SELECT COUNT(*) FROM app.change_request AS r WHERE r.request_status = N'APPROVED' AND r.change_action IS NOT NULL);

    SELECT @o_gold_source = @src, @o_l1_on_mirror = @mirror, @o_l1_on_gold = @views - @mirror, @o_pending_events = @pending,
           @o_approved_not_applied = @waiting;

    IF @emit_result = 1
    BEGIN
        SELECT @src AS gold_source, CAST(@setting AS nvarchar(10)) AS gold_source_setting, @views AS l1_views, @mirror AS l1_on_mirror,
               @views - @mirror AS l1_on_gold, @pending AS pending_events, @waiting AS approved_not_applied, @last_ingest AS last_ingest_at_utc,
               @build AS build_source, @rules AS rules_source;

        SELECT w.source_key, w.last_event_id, w.events_ingested, w.updated_by, w.updated_at_utc
        FROM app.gold_event_watermark AS w
        ORDER BY w.source_key;

        SELECT TOP (10) b.build_run_id, b.mode, b.change_request_id, b.status, b.started_at_utc, b.completed_at_utc,
               b.changes_applied, b.changes_stale, b.error_message
        FROM app.vw_gold_build_run AS b
        ORDER BY b.build_run_id DESC;
    END
END
