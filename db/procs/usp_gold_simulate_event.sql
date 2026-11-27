/* =====================================================================
   app.usp_gold_simulate_event  MIG-4 item 2a (moved from MIG-3 item 5); FINAL_PLAN_2.0/03 section 4.4
                                Tests: db/tests/t_gold_admin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_requester_rights, app.app_setting, app.change_request, app.vw_gold_applied_change,
   dev.usp_simulate_gold_event (MIG-1).
   SPIKE SUPPORT: called only by the spike page's "Simulate SAP event" card (function simulateGoldEvent). APP-10
   removes the card and the function, and drops this procedure.

   Writes ONE gold event into the dev mirror for an app request, as the data engineer's export and nightly SAP load
   would, so the SAP lifecycle can be shown before his notebooks exist. It changes only the mirror: the request moves
   when the app reads the event (app.usp_ingest_gold_events, "Refresh SAP status").
     - admin only (50250); since the read cutover (D-92) always refused (50251); removed with the Goal 3 UI pass
     - @event_type SUBMITTED, SAP_VERIFIED, SAP_MISMATCH (needs @sap_value), SAP_REJECTED: the request must have been
       applied in the mirror (dev.usp_simulate_gold_event refuses otherwise, 50711 / 50712)
     - SAP_DATA_CHANGED: SAP changed the value of the request's target. For a request not yet applied, the target is
       taken from the request itself, so an open request can be flagged
     - an unknown request: 50252
   Result: ONE row (event_id, build_run_id, event_type, request_id) when @emit_result = 1; always the OUTPUT parameters.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_gold_simulate_event
    @actor_email     nvarchar(256),
    @request_id      bigint,
    @event_type      nvarchar(24),
    @sap_value       nvarchar(400) = NULL,
    @emit_result     bit           = 1,
    @o_event_id      bigint        = NULL OUTPUT,
    @o_build_run_id  int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50250, N'Only an admin may simulate a SAP event.', 1;
    /* Read cutover (PLAN_3.0 step 2.2, D-92): the app reads real gold and the dev test copy is removed, so this card always
       refuses. The card and this procedure are removed with the Goal 3 UI pass. */
    THROW 50251, N'The app reads real gold now: SAP events come from the data engineer''s pipeline, not from this card.', 1;

    DECLARE @etype nvarchar(10), @aid int, @ttable nvarchar(64), @col nvarchar(128), @cls nvarchar(20), @chr nvarchar(30), @found bit = 0;
    SELECT @found = 1, @etype = r.entity_type, @aid = r.atlas_entity_id, @ttable = r.target_table, @col = r.column_name,
           @cls = r.class_name, @chr = r.characteristic_name
    FROM app.change_request AS r WHERE r.request_id = @request_id;
    IF @found = 0
        THROW 50252, N'That request does not exist.', 1;

    DECLARE @value nvarchar(400) = NULLIF(LTRIM(RTRIM(@sap_value)), N'');
    DECLARE @event bigint, @run int, @none bigint = NULL;
    IF @event_type = N'SAP_DATA_CHANGED'
       AND NOT EXISTS (SELECT 1 FROM app.vw_gold_applied_change AS a WHERE a.change_request_id = @request_id)
        EXEC dev.usp_simulate_gold_event @event_type = @event_type, @change_request_id = @none, @sap_value = @value,
             @entity_type = @etype, @atlas_entity_id = @aid, @target_table = @ttable, @column_name = @col, @class_name = @cls,
             @characteristic_name = @chr, @actor = @by, @o_event_id = @event OUTPUT, @o_build_run_id = @run OUTPUT;
    ELSE
        EXEC dev.usp_simulate_gold_event @event_type = @event_type, @change_request_id = @request_id, @sap_value = @value,
             @actor = @by, @o_event_id = @event OUTPUT, @o_build_run_id = @run OUTPUT;

    SELECT @o_event_id = @event, @o_build_run_id = @run;
    IF @emit_result = 1
        SELECT @event AS event_id, @run AS build_run_id, @event_type AS event_type, @request_id AS request_id;
END
