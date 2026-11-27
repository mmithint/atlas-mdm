/* =====================================================================
   app.usp_request_detail       APP-4; MIG-3 rewrite on targets and the SAP lifecycle (FINAL_PLAN_2.0/04 MIG-3 item 1)
                                read path C (D-17); screen S-3; function getRequestDetail
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_request_detail, app.vw_request_event, app.vw_equipment_request, app.fn_target_current_value,
   app.fn_request_checks, app.fn_request_actions, app.fn_return_candidates. Test: db/tests/t_request_reads.sql

   Everything the request screen needs for ONE request, in one call. Eight result sets, always in this order:
     1  request   app.vw_request_detail, one row (queue columns + apply outcome, build run, approved value, the SAP value
                  now, the EVOLVE line)
     2  events    the history, oldest first, decisions and gold events (APPLIED, SUBMITTED, SAP_VERIFIED, ...; with the
                  build run and gold event id), plus decided_as, same_person_both_stages, returned_to read from the JSON
     3  related   other requests on the same object (and, for an equipment, on its FLOC), open first, at most 50; with
                  change_action, old_value, new_value (MIG-9: "Replace class: old -> new")
     4  route     the approval route that was applied (0 rows when none matched)
     5  gold      the object now: entity_type, atlas_entity_id, equipment_number, description, Tech ID, functional_location,
                  profit centre, primary class, sap_sync_status, and the target now: target_current_value (golden), unit,
                  sap_value_current (gold.applied_change: the SAP value beside the approved value)
     6  checks    the six live approval checks (app.fn_request_checks)
     7  viewer    what the person may do (app.fn_request_actions): can_decide, decide_blocked_reason, can_approve,
                  approve_blocked_reason, can_resubmit, can_provide_value, can_cancel, can_retry_apply,
                  retry_apply_blocked_reason (MIG-9, D-95: greyed out while no build is connected), return_to_type,
                  return_to, return_to_label, stage, decided_as
     8  return_to who the person may pick in the Return dialog (empty unless they may decide now)
   @only_set (testing aid, NULL = all). Refusal (THROW): 50301 no such request.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_detail
    @request_id  bigint,
    @actor_email nvarchar(256),
    @only_set    tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @etype nvarchar(10), @aid int, @field nvarchar(64), @tt nvarchar(64), @col nvarchar(128), @cls nvarchar(20),
            @chr nvarchar(30), @act nvarchar(16), @floc int = NULL;
    DECLARE @tcls nvarchar(20);   -- the class the target is found by: for REPLACE_CLASS the class replaced (old_value), MIG-9
    SELECT @etype = r.entity_type, @aid = r.atlas_entity_id, @field = r.field_code, @tt = r.target_table, @col = r.column_name,
           @cls = r.class_name, @chr = r.characteristic_name, @act = r.change_action,
           @tcls = CASE WHEN r.change_action = N'REPLACE_CLASS' THEN CAST(r.old_value AS nvarchar(20)) ELSE r.class_name END
    FROM app.change_request AS r
    WHERE r.request_id = @request_id;
    IF @etype IS NULL
        THROW 50301, N'That request does not exist.', 1;
    IF @etype = N'EQUIPMENT'
        SET @floc = (SELECT TOP (1) e.atlas_floc_id FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @aid);

    /* 1 */
    IF @only_set IS NULL OR @only_set = 1
    SELECT d.* FROM app.vw_request_detail AS d WHERE d.request_id = @request_id;

    /* 2 */
    IF @only_set IS NULL OR @only_set = 2
    SELECT e.event_id, e.event_type, e.approval_stage, e.actor, e.actor_group, e.occurred_at_utc, e.comments, e.status_from, e.status_to,
           e.gold_build_run_id, e.gold_event_id,
           CAST(JSON_VALUE(x.event_details_json, '$.decided_as') AS nvarchar(12)) AS decided_as,
           CAST(CASE WHEN JSON_VALUE(x.event_details_json, '$.same_person_both_stages') = N'true' THEN 1 ELSE 0 END AS bit) AS same_person_both_stages,
           CAST(CASE WHEN e.event_type = N'RETURNED' THEN JSON_VALUE(x.event_details_json, '$.return_recipient') END AS nvarchar(256)) AS returned_to
    FROM app.vw_request_event AS e
    JOIN app.change_request_event AS x ON x.event_id = e.event_id
    WHERE e.request_id = @request_id
    ORDER BY e.occurred_at_utc, e.event_id;

    /* 3 */
    IF @only_set IS NULL OR @only_set = 3
    SELECT TOP (50)
        q.request_id, q.request_ref, q.request_status, q.is_open, q.entity_type, q.atlas_entity_id, q.functional_location,
        q.field_code, q.target_label, q.target_key, q.source_label, q.requested_at_utc, q.other_open_requests_same_target,
        cr.change_action, cr.old_value, cr.new_value
    FROM app.vw_equipment_request AS q
    JOIN app.change_request AS cr ON cr.request_id = q.request_id
    WHERE q.request_id <> @request_id
      AND (   (q.entity_type = @etype AND q.atlas_entity_id = @aid)
           OR (@floc IS NOT NULL AND q.entity_type = N'FLOC' AND q.atlas_entity_id = @floc))
    ORDER BY q.is_open DESC, q.requested_at_utc DESC, q.request_id DESC;

    /* 4 */
    IF @only_set IS NULL OR @only_set = 4
    SELECT ro.route_id, ro.entity_type, ro.request_action, ro.field_or_characteristic, ro.class_scope, ro.responsible_role, ro.accountable_role
    FROM app.approval_route AS ro
    WHERE ro.route_id = (SELECT r.route_id FROM app.change_request AS r WHERE r.request_id = @request_id);

    /* 5 */
    IF @only_set IS NULL OR @only_set = 5
    SELECT CAST(@etype AS nvarchar(10)) AS entity_type, @aid AS atlas_entity_id,
           s.equipment_number, ISNULL(s.equipment_description, f.functional_location_description) AS description,
           s.equipment_tag_number, ISNULL(s.functional_location, f.functional_location) AS functional_location,
           ISNULL(s.profit_center_name, f.profit_center_name) AS profit_center_name,
           ISNULL(s.primary_equip_class, pc.primary_class) AS primary_class,
           ISNULL(s.sap_sync_status, f.sap_sync_status) AS sap_sync_status,
           CAST(tv.current_value AS nvarchar(400)) AS target_current_value,
           CAST(tv.unit AS nvarchar(20)) AS target_unit,
           CAST(ac.sap_value_current AS nvarchar(400)) AS sap_value_current
    FROM (SELECT 1 AS one) AS o
    LEFT JOIN app.vw_equipment_search AS s ON @etype = N'EQUIPMENT' AND s.atlas_equipment_id = @aid
    LEFT JOIN app.vw_gold_floc AS f ON @etype = N'FLOC' AND f.atlas_floc_id = @aid
    LEFT JOIN app.vw_primary_class AS pc ON pc.entity_type = @etype AND pc.atlas_entity_id = @aid
    LEFT JOIN app.vw_gold_applied_change AS ac ON ac.change_request_id = @request_id
    OUTER APPLY app.fn_target_current_value(@etype, @aid, @field, @tt, @col, @tcls, @chr, @act) AS tv
    WHERE @aid IS NOT NULL;

    /* 6 */
    IF @only_set IS NULL OR @only_set = 6
    SELECT c.check_order, c.check_code, c.check_status, c.message, c.checked_at_utc
    FROM app.fn_request_checks(@request_id, @actor) AS c
    ORDER BY c.check_order;

    /* 7 */
    IF @only_set IS NULL OR @only_set = 7
    SELECT
        a.can_decide, a.decide_blocked_reason, a.can_approve, a.approve_blocked_reason, a.can_resubmit, a.can_provide_value,
        a.can_cancel, a.can_retry_apply, a.retry_apply_blocked_reason, a.return_to_type, a.return_to,
        CAST(CASE WHEN a.return_to_type = N'USER' THEN ISNULL(i.display_name, a.return_to)
                  WHEN a.return_to_type = N'GROUP' THEN ISNULL(g.display_name, a.return_to)
                  ELSE a.return_to END AS nvarchar(256)) AS return_to_label,
        a.stage,
        a.decided_as
    FROM app.fn_request_actions(@request_id, @actor) AS a
    OUTER APPLY (SELECT TOP (1) p.display_name FROM app.principal_identity AS p WHERE p.user_email = a.return_to AND p.is_active = 1) AS i
    OUTER APPLY (SELECT TOP (1) sg.display_name FROM app.security_group AS sg WHERE sg.group_key = a.return_to) AS g;

    /* 8 */
    IF @only_set IS NULL OR @only_set = 8
    SELECT c.user_email, c.display_name, c.relation, c.is_you
    FROM app.fn_return_candidates(@request_id, @actor) AS c
    WHERE EXISTS (SELECT 1 FROM app.fn_request_actions(@request_id, @actor) AS a WHERE a.can_decide = 1)
    ORDER BY c.sort_order, c.display_name, c.user_email;
END
