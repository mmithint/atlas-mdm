/* =====================================================================
   app.fn_gold_event_status     MIG-9 (PLAN_3.0/03 section 3.2 "logic that waits on Devansh's pieces moves into small
                                functions", section 5 the status model; decisions D-93, D-98)
   Single statement per file; CREATE OR ALTER, safe to run again. No data read.
   The decision part of app.usp_ingest_gold_events: what one gold event (gold.sync_event, handoff v0.3 section 13.3) does
   to the request it names. Tested with typed-in inputs (db/tests/t_ingest_gold_events.sql), because the seed has no
   events and the app never writes his tables.

   Input : @event_type     the gold event type (all of handoff 13.3 except SAP_DATA_CHANGED, which the procedure handles
                           itself: it names a target, not a request)
           @from_status    the request's status now
           @change_action  the request's change action (CREATE_EQUIPMENT matters for CREATED and MATCH_CANDIDATE)
           @sync_status    gold.applied_change.sync_status of the request (only AtlasOnly matters, with APPLIED / CREATED)
   Output: one row
     new_status    the request's next status, or NULL = unchanged
     event_type    the request event to write: the gold event type, except CREATED -> APPLIED (the app's own CREATED
                   means "request created", D-98) and anything ignored -> GOLD_ERROR
     outcome       STATUS_CHANGED, RECORDED (EXPORT_HELD, MATCH_CANDIDATE: an event, status unchanged) or IGNORED_TRANSITION
     is_closed     1 when new_status is ATLAS_ONLY, STALE, SAP_VERIFIED or SUPERSEDED
     writes_event  0 only for an ignored event that would lead to the status the request already has (a repeated
                   event is not an error); else 1

   Transitions (03 section 5):
     APPLIED                       APPROVED -> APPLIED, or ATLAS_ONLY (closed) when the sync status is AtlasOnly
     CREATED                       APPROVED -> as APPLIED, only on a CREATE_EQUIPMENT request (D-98)
     STALE                         APPROVED -> STALE (closed)
     SUBMITTED                     APPLIED, SAP_REJECTED -> SUBMITTED
     SAP_VERIFIED                  APPLIED, SUBMITTED, SAP_MISMATCH, SAP_REJECTED -> SAP_VERIFIED (closed)
     SAP_MISMATCH                  APPLIED, SUBMITTED -> SAP_MISMATCH
     SAP_REJECTED                  SUBMITTED -> SAP_REJECTED
     SUPERSEDED                    APPROVED, APPLIED, SUBMITTED, SAP_MISMATCH, SAP_REJECTED -> SUPERSEDED (closed)
     EXPORT_HELD                   APPLIED, SUBMITTED: recorded, status unchanged (D-98)
     MATCH_CANDIDATE               a CREATE_EQUIPMENT request in any status: recorded, status unchanged (D-98)
     ERROR, or any other move      ignored: a GOLD_ERROR event, status unchanged
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_gold_event_status
(
    @event_type    nvarchar(24),
    @from_status   nvarchar(24),
    @change_action nvarchar(16),
    @sync_status   nvarchar(12)
)
RETURNS TABLE
AS
RETURN
SELECT CAST(m.new_status AS nvarchar(24)) AS new_status,
       CAST(CASE WHEN m.outcome = N'IGNORED_TRANSITION' THEN N'GOLD_ERROR'
                 WHEN @event_type = N'CREATED' THEN N'APPLIED'
                 ELSE @event_type END AS nvarchar(24)) AS event_type,
       CAST(m.outcome AS nvarchar(20)) AS outcome,
       CAST(CASE WHEN m.new_status IN (N'ATLAS_ONLY', N'STALE', N'SAP_VERIFIED', N'SUPERSEDED') THEN 1 ELSE 0 END AS bit) AS is_closed,
       CAST(CASE WHEN m.outcome <> N'IGNORED_TRANSITION' THEN 1
                 WHEN l.lands IS NOT NULL AND l.lands = @from_status THEN 0
                 ELSE 1 END AS bit) AS writes_event
FROM (SELECT CASE WHEN @event_type IN (N'APPLIED', N'CREATED')
                       THEN CASE WHEN @sync_status = N'AtlasOnly' THEN N'ATLAS_ONLY' ELSE N'APPLIED' END
                  WHEN @event_type IN (N'STALE', N'SUBMITTED', N'SAP_VERIFIED', N'SAP_MISMATCH', N'SAP_REJECTED', N'SUPERSEDED')
                       THEN @event_type
             END AS lands) AS l
CROSS APPLY (SELECT CASE
                 WHEN @event_type = N'APPLIED' AND @from_status = N'APPROVED' THEN l.lands
                 WHEN @event_type = N'CREATED' AND @from_status = N'APPROVED' AND @change_action = N'CREATE_EQUIPMENT' THEN l.lands
                 WHEN @event_type = N'STALE' AND @from_status = N'APPROVED' THEN N'STALE'
                 WHEN @event_type = N'SUBMITTED' AND @from_status IN (N'APPLIED', N'SAP_REJECTED') THEN N'SUBMITTED'
                 WHEN @event_type = N'SAP_VERIFIED' AND @from_status IN (N'APPLIED', N'SUBMITTED', N'SAP_MISMATCH', N'SAP_REJECTED') THEN N'SAP_VERIFIED'
                 WHEN @event_type = N'SAP_MISMATCH' AND @from_status IN (N'APPLIED', N'SUBMITTED') THEN N'SAP_MISMATCH'
                 WHEN @event_type = N'SAP_REJECTED' AND @from_status = N'SUBMITTED' THEN N'SAP_REJECTED'
                 WHEN @event_type = N'SUPERSEDED' AND @from_status IN (N'APPROVED', N'APPLIED', N'SUBMITTED', N'SAP_MISMATCH', N'SAP_REJECTED') THEN N'SUPERSEDED'
             END AS to_status) AS t
CROSS APPLY (SELECT CASE
                 WHEN t.to_status IS NOT NULL THEN t.to_status
             END AS new_status,
             CASE
                 WHEN t.to_status IS NOT NULL THEN N'STATUS_CHANGED'
                 WHEN @event_type = N'EXPORT_HELD' AND @from_status IN (N'APPLIED', N'SUBMITTED') THEN N'RECORDED'
                 WHEN @event_type = N'MATCH_CANDIDATE' AND @change_action = N'CREATE_EQUIPMENT' THEN N'RECORDED'
                 ELSE N'IGNORED_TRANSITION'
             END AS outcome) AS m;
