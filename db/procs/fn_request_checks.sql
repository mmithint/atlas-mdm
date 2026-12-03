/* =====================================================================
   app.fn_request_checks        APP-3; MIG-2 rewrite on targets (FINAL_PLAN_2.0/04 MIG-2 item 4), REF-52 [L0189-L0190]
                                (used by app.usp_request_checks and app.usp_request_decide)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_gold_equipment, app.vw_gold_floc, app.fn_target_current_value, app.fn_value_check,
   app.fn_stage_eligibility.

   The approval checks of one request, live, as the approver would see them. Seven rows, always in this order, each
   with PASS, FAIL or NOT_CHECKED, a plain-English message and the time:

     1 ASSOCIATION_MATCH            the equipment is still at the functional location (FLOC) the request was raised
                                    at (a FLOC request: the FLOC still exists)
     2 OLD_VALUE_CURRENT            the golden value is still the value the requester saw. Compared as the gold build
                                    compares (handoff section 6, the STALE rule): outer spaces trimmed, letter case
                                    ignored, numbers as numbers, blank equals blank. So a FAIL here predicts a STALE
                                    answer from the build. ADD_CLASS: the class is not assigned yet. REPLACE_CLASS
                                    (MIG-9): the class being replaced (old_value) is still assigned and the new
                                    class is not
     3 VALUE_ALLOWED                the proposed value is still acceptable (app.fn_value_check on the stored target)
     4 UNITS_EXPLICIT               a DECIMAL target must carry its unit (the SAP definition or the catalogue)
                                    [INFERRED reading of "units explicit"]. D-163 (2 Dec): where SAP's characteristic
                                    definition (ref.class_characteristic_def), or his EVOLVE map (H: target), decides the
                                    type and defines no unit, the
                                    value is unitless and the check PASSes. It FAILs only for a target whose unit the
                                    app's catalogue owns (a catalogue header field, or an ATLAS_ONLY / ATTRIBUTE field)
     5 NO_CONFLICTING_OPEN_REQUEST  no other decision-open request proposes a different value for the same target of
                                    the same object (09 section 4.5, the conflict set)
     6 USER_ELIGIBLE_FOR_STAGE      the person in @actor_email may decide this stage (app.fn_stage_eligibility)
     7 BUILD_WILL_ACCEPT            the gold build will not refuse the change as NOT_ELIGIBLE (handoff v0.4 section 6.1)
                                    for a reason the app can see: the object is a synthetic row (id <= 0), its gold
                                    row is NotInSAP, or the characteristic holds more than one value on the object
                                    (value_seq > 1, any class) [INFERRED reading of "a multi-value characteristic"].
                                    D-157, 2 Dec. His other NOT_ELIGIBLE reasons are prevented by the allow-list
                                    (app.fn_request_targets) or caught by check 3

   Only PENDING_RESPONSIBLE and PENDING_ACCOUNTABLE are checked; any other status gets NOT_CHECKED on every row (the
   checks mean something only while a person is about to decide). A blank @actor_email gives NOT_CHECKED on row 6.
   A NEW_CHARACTERISTIC or NEW_RECORD request (no object yet) gets NOT_CHECKED on rows 1 to 4 and 7.
   An unknown request id returns no rows.
   The approval procedure blocks on FAIL of every row except 6 (row 6 it enforces itself). NOT_CHECKED never blocks.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_request_checks
(
    @request_id  bigint,
    @actor_email nvarchar(256)
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        r.request_id,
        r.request_status,
        c.check_order,
        CAST(c.check_code   AS nvarchar(40))  AS check_code,
        CAST(c.check_status AS nvarchar(12))  AS check_status,
        CAST(c.message      AS nvarchar(400)) AS message,
        SYSUTCDATETIME() AS checked_at_utc
    FROM app.change_request AS r
    CROSS APPLY (SELECT CASE WHEN r.atlas_entity_id IS NULL OR r.source_type IN (N'NEW_CHARACTERISTIC', N'NEW_RECORD') THEN 0 ELSE 1 END AS has_object) AS ob
    OUTER APPLY (SELECT TOP (1) 1 AS ok, e.functional_location AS floc, e.sap_sync_status AS sync
                 FROM app.vw_gold_equipment AS e
                 WHERE r.entity_type = N'EQUIPMENT' AND e.atlas_equipment_id = r.atlas_entity_id) AS ge
    OUTER APPLY (SELECT TOP (1) 1 AS ok, l.sap_sync_status AS sync
                 FROM app.vw_gold_floc AS l
                 WHERE r.entity_type = N'FLOC' AND l.atlas_floc_id = r.atlas_entity_id) AS gl
    /* REPLACE_CLASS: the target is found by the class being replaced (old_value), MIG-9 */
    CROSS APPLY (SELECT CASE WHEN r.change_action = N'REPLACE_CLASS' THEN r.old_value ELSE r.class_name END AS target_class) AS tc
    OUTER APPLY app.fn_target_current_value(r.entity_type, r.atlas_entity_id, r.field_code, r.target_table, r.column_name,
                                            tc.target_class, r.characteristic_name, r.change_action) AS tg
    CROSS APPLY (SELECT CASE r.request_status WHEN N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE'
                                              WHEN N'PENDING_ACCOUNTABLE' THEN N'ACCOUNTABLE'
                                              ELSE NULL END AS stage) AS st
    CROSS APPLY (SELECT CASE st.stage WHEN N'RESPONSIBLE' THEN r.responsible_group
                                      WHEN N'ACCOUNTABLE' THEN r.accountable_group
                                      ELSE NULL END AS grp) AS sg
    CROSS APPLY (SELECT LOWER(LTRIM(RTRIM(@actor_email))) AS a) AS ac
    CROSS APPLY (SELECT CASE WHEN r.entity_type = N'EQUIPMENT' THEN ge.ok ELSE gl.ok END AS known,
                        NULLIF(UPPER(LTRIM(RTRIM(r.old_value))), N'')  AS oldv,
                        NULLIF(UPPER(LTRIM(RTRIM(tg.current_value))), N'') AS curv) AS k
    CROSS APPLY (SELECT CASE WHEN k.oldv IS NULL AND k.curv IS NULL THEN 1
                             WHEN k.oldv IS NULL OR k.curv IS NULL THEN 0
                             WHEN tg.data_type IN (N'DECIMAL', N'INTEGER')
                                  AND TRY_CONVERT(decimal(38, 10), k.oldv) IS NOT NULL AND TRY_CONVERT(decimal(38, 10), k.curv) IS NOT NULL
                                 THEN CASE WHEN TRY_CONVERT(decimal(38, 10), k.oldv) = TRY_CONVERT(decimal(38, 10), k.curv) THEN 1 ELSE 0 END
                             WHEN k.oldv = k.curv THEN 1 ELSE 0 END AS eq) AS q
    /* check 4 (D-163): does the app's catalogue own the unit of this target? */
    OUTER APPLY (SELECT TOP (1) fc.class_rule FROM app.field_catalog AS fc WHERE fc.field_code = r.field_code) AS fcat
    CROSS APPLY (SELECT CASE WHEN tg.target_kind = N'F'
                              AND (r.characteristic_name IS NULL OR fcat.class_rule IN (N'ATLAS_ONLY', N'ATTRIBUTE'))
                             THEN 1 ELSE 0 END AS app_unit) AS au
    OUTER APPLY app.fn_value_check(r.entity_type, r.atlas_entity_id, r.field_code, r.target_table, r.column_name,
                                   tc.target_class, r.characteristic_name, r.change_action, r.new_value) AS vc
    OUTER APPLY (SELECT TOP (1) o.request_ref AS ref
                 FROM app.change_request AS o
                 WHERE o.request_id <> r.request_id
                   AND o.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
                   AND o.entity_type = r.entity_type AND o.atlas_entity_id = r.atlas_entity_id AND o.target_key = r.target_key
                   AND ISNULL(o.new_value, N'') COLLATE Latin1_General_BIN2 <> ISNULL(r.new_value, N'') COLLATE Latin1_General_BIN2
                 ORDER BY o.request_id) AS cf
    OUTER APPLY app.fn_stage_eligibility(ac.a, st.stage, sg.grp, r.profit_center_name) AS el
    /* check 7: the characteristic holds more than one value on the object (any class) */
    OUTER APPLY (SELECT TOP (1) 1 AS yes
                 FROM (SELECT c.characteristic, c.value_seq FROM app.vw_gold_equipment_characteristic AS c
                       WHERE r.entity_type = N'EQUIPMENT' AND c.atlas_equipment_id = r.atlas_entity_id
                       UNION ALL
                       SELECT c.characteristic, c.value_seq FROM app.vw_gold_floc_characteristic AS c
                       WHERE r.entity_type = N'FLOC' AND c.atlas_floc_id = r.atlas_entity_id) AS v
                 WHERE r.change_action = N'SET' AND r.characteristic_name IS NOT NULL
                   AND v.characteristic = r.characteristic_name AND v.value_seq > 1) AS mv
    CROSS APPLY (SELECT CASE WHEN r.entity_type = N'EQUIPMENT' THEN ge.sync ELSE gl.sync END AS sync) AS sy
    CROSS APPLY
    (
        SELECT
            N'the request is ' + r.request_status + N': checks apply only while it waits for a decision' AS notpending,

            -- 1 ASSOCIATION_MATCH
            CASE WHEN st.stage IS NULL OR ob.has_object = 0 THEN N'NOT_CHECKED'
                 WHEN k.known IS NULL THEN N'FAIL'
                 WHEN r.entity_type = N'EQUIPMENT' AND r.functional_location IS NULL THEN N'NOT_CHECKED'
                 WHEN r.entity_type = N'EQUIPMENT'
                      AND ISNULL(ge.floc, N'') COLLATE Latin1_General_BIN2 <> r.functional_location COLLATE Latin1_General_BIN2 THEN N'FAIL'
                 ELSE N'PASS' END AS c1s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ob.has_object = 0 THEN N'the request does not name an object in gold yet'
                 WHEN k.known IS NULL THEN N'the ' + CASE WHEN r.entity_type = N'FLOC' THEN N'functional location' ELSE N'equipment' END + N' is no longer in gold'
                 WHEN r.entity_type = N'EQUIPMENT' AND r.functional_location IS NULL THEN N'no location was stored with the request'
                 WHEN r.entity_type = N'EQUIPMENT'
                      AND ISNULL(ge.floc, N'') COLLATE Latin1_General_BIN2 <> r.functional_location COLLATE Latin1_General_BIN2
                      THEN N'the equipment is now at ' + LEFT(ISNULL(ge.floc, N'(none)'), 60) + N', the request was raised at ' + LEFT(r.functional_location, 60)
                 WHEN r.entity_type = N'EQUIPMENT' THEN N'the equipment is still at the location the request was raised at'
                 ELSE N'the functional location still exists' END AS c1m,

            -- 2 OLD_VALUE_CURRENT
            CASE WHEN st.stage IS NULL OR ob.has_object = 0 THEN N'NOT_CHECKED'
                 WHEN k.known IS NULL OR tg.target_code IS NULL THEN N'FAIL'
                 WHEN r.change_action IN (N'ADD_CLASS', N'REPLACE_CLASS') THEN CASE WHEN vc.problem LIKE N'%already assigned%' THEN N'FAIL' ELSE N'PASS' END
                 WHEN q.eq = 1 THEN N'PASS'
                 ELSE N'FAIL' END AS c2s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ob.has_object = 0 THEN N'no current value to compare: the object is not in gold yet'
                 WHEN k.known IS NULL THEN N'the object is no longer in gold'
                 WHEN tg.target_code IS NULL AND r.change_action = N'REPLACE_CLASS'
                      THEN N'class ' + LEFT(ISNULL(r.old_value, N''), 20) + N' is no longer assigned, so there is nothing to replace'
                 WHEN tg.target_code IS NULL THEN N'the target is no longer offered for this object (class removed or field switched off)'
                 WHEN r.change_action IN (N'ADD_CLASS', N'REPLACE_CLASS') AND vc.problem LIKE N'%already assigned%' THEN N'the new class has been assigned in the meantime'
                 WHEN r.change_action = N'ADD_CLASS' THEN N'the class is not assigned yet'
                 WHEN r.change_action = N'REPLACE_CLASS' THEN N'class ' + LEFT(ISNULL(r.old_value, N''), 20) + N' is still assigned and the new class is not'
                 WHEN q.eq = 1 THEN N'the current value is still the one the request expected'
                 ELSE N'the current value is "' + LEFT(ISNULL(tg.current_value, N''), 100) + N'", the request expected "' + LEFT(ISNULL(r.old_value, N''), 100)
                      + N'" (the build would answer STALE)' END AS c2m,

            -- 3 VALUE_ALLOWED
            CASE WHEN st.stage IS NULL OR ob.has_object = 0 THEN N'NOT_CHECKED'
                 WHEN vc.problem IS NULL THEN N'PASS'
                 ELSE N'FAIL' END AS c3s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ob.has_object = 0 THEN N'checked when the record exists'
                 WHEN vc.problem IS NULL THEN N'the proposed value is allowed'
                 ELSE vc.problem END AS c3m,

            -- 4 UNITS_EXPLICIT
            CASE WHEN st.stage IS NULL OR ob.has_object = 0 THEN N'NOT_CHECKED'
                 WHEN tg.data_type = N'DECIMAL' AND NULLIF(tg.unit, N'') IS NULL AND au.app_unit = 1 THEN N'FAIL'
                 ELSE N'PASS' END AS c4s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ob.has_object = 0 THEN N'checked when the record exists'
                 WHEN tg.data_type = N'DECIMAL' AND NULLIF(tg.unit, N'') IS NULL AND au.app_unit = 1
                      THEN N'this numeric field of the app''s catalogue has no unit, so the unit is not explicit'
                 WHEN tg.data_type = N'DECIMAL' AND NULLIF(tg.unit, N'') IS NULL THEN N'SAP defines no unit for this target: the value is unitless'
                 WHEN tg.data_type = N'DECIMAL' THEN N'the unit is ' + tg.unit
                 ELSE N'no unit applies to this target' END AS c4m,

            -- 5 NO_CONFLICTING_OPEN_REQUEST
            CASE WHEN st.stage IS NULL THEN N'NOT_CHECKED'
                 WHEN cf.ref IS NOT NULL THEN N'FAIL'
                 ELSE N'PASS' END AS c5s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN cf.ref IS NOT NULL THEN N'request ' + cf.ref + N' is also open on this target with a different value'
                 ELSE N'no other open request proposes a different value' END AS c5m,

            -- 6 USER_ELIGIBLE_FOR_STAGE
            CASE WHEN st.stage IS NULL THEN N'NOT_CHECKED'
                 WHEN ac.a IS NULL OR ac.a = N'' THEN N'NOT_CHECKED'
                 WHEN el.is_eligible = 1 THEN N'PASS'
                 ELSE N'FAIL' END AS c6s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ac.a IS NULL OR ac.a = N'' THEN N'no approver was named, so eligibility was not checked'
                 WHEN el.is_group_member = 1 AND el.has_flag_in_scope = 1 THEN N'allowed to decide the ' + st.stage + N' stage'
                 WHEN el.is_admin = 1 THEN N'allowed to decide the ' + st.stage + N' stage as an admin (not a member of ' + ISNULL(sg.grp, N'the group') + N')'
                 WHEN el.is_group_member = 0 THEN N'not an active member of the group for this stage (' + ISNULL(sg.grp, N'none') + N')'
                 ELSE N'no role of this person allows the ' + st.stage + N' stage for ' + LEFT(r.profit_center_name, 40) END AS c6m,

            -- 7 BUILD_WILL_ACCEPT (D-157)
            CASE WHEN st.stage IS NULL OR ob.has_object = 0 THEN N'NOT_CHECKED'
                 WHEN r.atlas_entity_id <= 0 OR k.known IS NULL OR sy.sync = N'NotInSAP' OR mv.yes = 1 THEN N'FAIL'
                 ELSE N'PASS' END AS c7s,
            CASE WHEN st.stage IS NULL THEN NULL
                 WHEN ob.has_object = 0 THEN N'checked when the record exists'
                 WHEN r.atlas_entity_id <= 0 THEN N'a synthetic object: the gold build never applies a change to it (NOT_ELIGIBLE)'
                 WHEN k.known IS NULL THEN N'the object is no longer in gold, so the gold build would refuse the change (NOT_ELIGIBLE)'
                 WHEN sy.sync = N'NotInSAP' THEN N'the object is no longer in SAP (NotInSAP), so the gold build would refuse the change (NOT_ELIGIBLE)'
                 WHEN mv.yes = 1 THEN N'this characteristic holds more than one value on the object, so the gold build would refuse the change (NOT_ELIGIBLE)'
                 ELSE N'nothing the app can see would make the gold build refuse this change' END AS c7m
    ) AS x
    CROSS APPLY (VALUES
        (1, N'ASSOCIATION_MATCH',           x.c1s, ISNULL(x.c1m, x.notpending)),
        (2, N'OLD_VALUE_CURRENT',           x.c2s, ISNULL(x.c2m, x.notpending)),
        (3, N'VALUE_ALLOWED',               x.c3s, ISNULL(x.c3m, x.notpending)),
        (4, N'UNITS_EXPLICIT',              x.c4s, ISNULL(x.c4m, x.notpending)),
        (5, N'NO_CONFLICTING_OPEN_REQUEST', x.c5s, ISNULL(x.c5m, x.notpending)),
        (6, N'USER_ELIGIBLE_FOR_STAGE',     x.c6s, ISNULL(x.c6m, x.notpending)),
        (7, N'BUILD_WILL_ACCEPT',           x.c7s, ISNULL(x.c7m, x.notpending))
    ) AS c (check_order, check_code, check_status, message)
    WHERE r.request_id = @request_id
);
