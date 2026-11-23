/* =====================================================================
   app.vw_equipment_request     APP-3; MIG-2 rewrite (FINAL_PLAN_2.0/09 section 9.2); screens S-3, S-5 (related requests)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Read through a read procedure (D-17).

   Requests by object, one row per request, with an overlap flag:
     entity_type, atlas_entity_id   the equipment or FLOC the request is about (NULL for a request without an object yet)
     functional_location            the FLOC the request is about (a FLOC request) or the equipment's FLOC at creation
     is_open                        1 while decision-open (NEEDS_VALUE, PENDING_*, RETURNED; the conflict set, 09 section 4.5)
     other_open_requests_same_target  how many OTHER decision-open requests target the same target of the same object;
                                    0 for a request that is not open. More than 0 is the overlap flag S-3 and S-5 show.
   Screens ask for the rows of one object (entity_type + atlas_entity_id), plus the FLOC requests of its location.
   Key: request_id.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_equipment_request
AS
SELECT
    r.request_id,
    r.entity_type,
    r.atlas_entity_id,
    r.functional_location,
    r.field_code,
    r.target_label,
    r.target_key,
    r.request_ref,
    r.request_status,
    CAST(CASE WHEN r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED') THEN 1 ELSE 0 END AS bit) AS is_open,
    CAST(CASE r.source_type
             WHEN N'BUSINESS_RULE'      THEN N'Rule ' + ISNULL(r.source_rule_id, N'?') + N' v' + ISNULL(CAST(r.source_rule_version AS nvarchar(10)), N'?')
             WHEN N'FIELD'              THEN N'Field submission'
             WHEN N'MANUAL'             THEN N'Manual request'
             WHEN N'CORRECTION_IMPORT'  THEN N'Correction import'
             WHEN N'NEW_CHARACTERISTIC' THEN N'New field request'
             WHEN N'NEW_RECORD'         THEN N'New equipment'
             ELSE r.source_type END AS nvarchar(120))                              AS source_label,
    r.requested_at_utc,
    CAST(CASE WHEN r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
              THEN ISNULL(ov.n, 0) ELSE 0 END AS int)                              AS other_open_requests_same_target
FROM app.change_request AS r
OUTER APPLY
(
    SELECT COUNT(*) AS n
    FROM app.change_request AS o
    WHERE o.request_id <> r.request_id
      AND o.entity_type = r.entity_type AND o.atlas_entity_id = r.atlas_entity_id AND o.target_key = r.target_key
      AND o.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
) AS ov;
