/* =====================================================================
   app.vw_request_event         APP-3; MIG-2 small rewrite (FINAL_PLAN_2.0/09 section 9.2); screens S-3 (history), S-5
   Single statement per file; CREATE OR ALTER, safe to run again.
   Read through a read procedure (D-17).

   One row per event of app.change_request_event: decisions and, from version 2, the gold events (APPLIED, STALE,
   SUBMITTED, SAP_VERIFIED, ...) with the build run and the gold event id they came from. The long JSON column
   (event_details_json, nvarchar(max)) is left out on purpose: it is read through a procedure when a screen needs it
   (getRequestEvidence). Key: event_id.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_request_event
AS
SELECT
    ev.event_id,
    ev.request_id,
    ev.event_type,
    ev.approval_stage,
    ev.actor,
    ev.actor_group,
    ev.occurred_at_utc,
    ev.comments,
    ev.status_from,
    ev.status_to,
    ev.gold_build_run_id,
    ev.gold_event_id
FROM app.change_request_event AS ev;
