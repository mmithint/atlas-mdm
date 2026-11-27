/* =====================================================================
   app.fn_apply_outcome_status  Read cutover (PLAN_3.0 step 2.2, 26 Nov; decision D-93): the decision part of
                                app.usp_request_apply_approved, moved into a function so that it is tested with typed-in
                                inputs (db/tests/t_cutover_reads.sql) while the data engineer's build does not exist yet.
   Single statement per file; CREATE OR ALTER, safe to run again. No data read.

   Input : @outcome      the build's answer (handoff v0.3 section 5.3): APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE, ERROR
                         (or NULL = the call failed, counted as ERROR)
           @sync_status  its sync status with APPLIED / ALREADY_APPLIED: PendingSAP, AtlasOnly, Submitted, InSync, Mismatch,
                         Rejected, Superseded, Stale (PLAN_3.0/03 section 5)
   Output: one row
     new_status   the request's next status: APPLIED, ATLAS_ONLY, SUBMITTED, SAP_VERIFIED, SAP_MISMATCH, SAP_REJECTED,
                  SUPERSEDED, STALE; APPROVED when nothing was applied (NOT_ELIGIBLE, ERROR: the nightly FULL build retries)
     event_type   the request event to write: APPLIED, STALE or APPLY_FAILED
     is_closed    1 for ATLAS_ONLY, SAP_VERIFIED, SUPERSEDED, STALE
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_apply_outcome_status
(
    @outcome     nvarchar(16),
    @sync_status nvarchar(12)
)
RETURNS TABLE
AS
RETURN
SELECT CAST(s.new_status AS nvarchar(24)) AS new_status,
       CAST(CASE WHEN o.outcome IN (N'APPLIED', N'ALREADY_APPLIED') THEN N'APPLIED'
                 WHEN o.outcome = N'STALE' THEN N'STALE'
                 ELSE N'APPLY_FAILED' END AS nvarchar(24)) AS event_type,
       CAST(CASE WHEN s.new_status IN (N'ATLAS_ONLY', N'SAP_VERIFIED', N'SUPERSEDED', N'STALE') THEN 1 ELSE 0 END AS bit) AS is_closed
FROM (SELECT ISNULL(@outcome, N'ERROR') AS outcome) AS o
CROSS APPLY (SELECT CASE
                 WHEN o.outcome IN (N'APPLIED', N'ALREADY_APPLIED') THEN
                     CASE @sync_status WHEN N'PendingSAP' THEN N'APPLIED'      WHEN N'AtlasOnly'  THEN N'ATLAS_ONLY'
                                       WHEN N'Submitted'  THEN N'SUBMITTED'    WHEN N'InSync'     THEN N'SAP_VERIFIED'
                                       WHEN N'Mismatch'   THEN N'SAP_MISMATCH' WHEN N'Rejected'   THEN N'SAP_REJECTED'
                                       WHEN N'Superseded' THEN N'SUPERSEDED'   WHEN N'Stale'      THEN N'STALE'
                                       ELSE N'APPLIED' END
                 WHEN o.outcome = N'STALE' THEN N'STALE'
                 ELSE N'APPROVED' END AS new_status) AS s;
