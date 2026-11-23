/* =====================================================================
   app.vw_request_detail        APP-3; MIG-2 rewrite (FINAL_PLAN_2.0/09 section 9.2); screen S-3 (request detail)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs app.vw_request_queue (create it first). Read through app.usp_request_detail (D-17).

   One row per request: every column of app.vw_request_queue (q.*, the same names, types and order) plus:
     class_code, route_id         as stored on the request
     creation_comment             the comment of the CREATED event
     last_decision_by / _at_utc   the latest decision event (RESPONSIBLE_APPROVED, ACCOUNTABLE_APPROVED, REJECTED, RETURNED)
     apply_outcome                the build's answer of the latest APPLIED, STALE or APPLY_FAILED event (APPLIED,
                                  ALREADY_APPLIED, STALE, NOT_ELIGIBLE, ERROR; from its JSON); NULL before an apply
     applied_at_utc, applied_build_run_id   the latest APPLIED event
     approved_value, sap_value_current, sap_sync_status   gold's record of the change (gold.applied_change): the value
                                  approved, the SAP value now (shown beside the approved value), and its sync status
     export_batch_id, export_sheet_name, export_excel_row, export_line_status   the EVOLVE line that carried it
                                  (evolve.export_line, the latest batch), NULL until it was in a file
   Key: request_id. No nvarchar(max) column (JSON is read with JSON_VALUE inside the view).
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_request_detail
AS
SELECT
    q.*,
    r.class_code,
    r.route_id,
    cr.comments                                                              AS creation_comment,
    dc.actor                                                                 AS last_decision_by,
    dc.occurred_at_utc                                                       AS last_decision_at_utc,
    CAST(JSON_VALUE(ap.event_details_json, '$.outcome') AS nvarchar(16))     AS apply_outcome,
    ad.occurred_at_utc                                                       AS applied_at_utc,
    ad.gold_build_run_id                                                     AS applied_build_run_id,
    ac.approved_value,
    ac.sap_value_current,
    CAST(ac.sync_status AS nvarchar(12))                                     AS sap_sync_status,
    xl.batch_id                                                              AS export_batch_id,
    xl.sheet_name                                                            AS export_sheet_name,
    xl.excel_row                                                             AS export_excel_row,
    xl.line_status                                                           AS export_line_status
FROM app.vw_request_queue AS q
JOIN app.change_request AS r ON r.request_id = q.request_id
LEFT JOIN app.vw_gold_applied_change AS ac ON ac.change_request_id = r.request_id
OUTER APPLY (SELECT TOP (1) e.comments
             FROM app.change_request_event AS e
             WHERE e.request_id = r.request_id AND e.event_type = N'CREATED'
             ORDER BY e.event_id) AS cr
OUTER APPLY (SELECT TOP (1) e.actor, e.occurred_at_utc
             FROM app.change_request_event AS e
             WHERE e.request_id = r.request_id
               AND e.event_type IN (N'RESPONSIBLE_APPROVED', N'ACCOUNTABLE_APPROVED', N'REJECTED', N'RETURNED')
             ORDER BY e.event_id DESC) AS dc
OUTER APPLY (SELECT TOP (1) e.event_details_json
             FROM app.change_request_event AS e
             WHERE e.request_id = r.request_id AND e.event_type IN (N'APPLIED', N'STALE', N'APPLY_FAILED')
             ORDER BY e.event_id DESC) AS ap
OUTER APPLY (SELECT TOP (1) e.occurred_at_utc, e.gold_build_run_id
             FROM app.change_request_event AS e
             WHERE e.request_id = r.request_id AND e.event_type = N'APPLIED'
             ORDER BY e.event_id DESC) AS ad
OUTER APPLY (SELECT TOP (1) l.batch_id, l.sheet_name, l.excel_row, l.line_status
             FROM app.vw_evolve_export_line AS l
             WHERE l.change_request_id = r.request_id
             ORDER BY l.batch_id DESC, l.line_id DESC) AS xl;
