/* =====================================================================
   t_request_views.sql       The request views on the data engineer's seed (MIG-9; PLAN_3.0/03 section 3.2 "Tests run on
                             the seed", D-93; columns PLAN_3.0/09 section 9.2)
   Objects: app.vw_request_queue, app.vw_request_detail, app.vw_request_event, app.vw_equipment_request,
            app.vw_target_value, app.vw_primary_class.
   V1 reads only metadata. V2 and V3 run in ONE TRANSACTION ROLLED BACK (also on error): synthetic people (@example.test)
   made inside it, a seed heater found at run time (no fixed ids), synthetic values only. Never writes the data engineer's
   schemas. Prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value, a name or an equipment number.
   Final line: `t_request_views RESULT: ...`

   V1  every view can be described, its key is reported not nullable (ISNULL outermost, 03 Appendix B), no column is
       (max), and it has the columns the screens and procedures read (09 section 9.2)
   V2  one request through the views on a seed heater: the queue row while decision-open (stage, status group, Tech ID =
       gold's, heater population, target label, source); an admin approves both stages; the apply answers WAITING while
       BUILD_SOURCE = NONE; the detail row (APPROVED, IN_FLIGHT, creation comment, last decision, no apply outcome, no
       build run, no SAP status) and the event view (CREATED and the two approvals, no APPLIED / APPLY_FAILED event)
   V3  the overlap flag of app.vw_equipment_request: two decision-open requests on the same target (same new value, a
       different old value seen, so two de-duplication keys) count each other; a withdrawn one drops out
   V4  the rollback left nothing behind
   Dropped from the fixture version: the APPLIED queue / detail / event rows and gold's PendingSAP status (no build is
   connected, D-60, D-90); the rule-raised twin of V3 (the rules stand-in holds no rule on the seed, D-97: V3 uses a second
   person's request with a different old value instead).
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_views wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.vw_request_queue', N'V') IS NULL OR OBJECT_ID(N'app.vw_request_detail', N'V') IS NULL
   OR OBJECT_ID(N'app.vw_request_event', N'V') IS NULL OR OBJECT_ID(N'app.vw_equipment_request', N'V') IS NULL
   OR OBJECT_ID(N'app.vw_target_value', N'V') IS NULL OR OBJECT_ID(N'app.vw_primary_class', N'V') IS NULL
   OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL OR OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL
BEGIN
    PRINT 'FAIL t_request_views a view or function is missing: run mig9_1 and mig9_2 first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @n int;

/* ---- V1 shape -------------------------------------------------------------------------------------------------- */
DECLARE @views TABLE (view_name sysname PRIMARY KEY, key_col sysname NOT NULL, must_have nvarchar(1000) NOT NULL);
INSERT INTO @views VALUES
    (N'app.vw_request_queue',     N'request_id',
     N'request_ref,request_status,approval_stage,status_group,entity_type,atlas_entity_id,equipment_number,functional_location,equipment_tag_number,profit_center_name,field_code,target_label,target_table,column_name,class_name,characteristic_name,change_action,target_key,old_value,new_value,source_label,detected_at_utc,responsible_group,accountable_group,age_hours,photo_count,sap_status,in_heater_population,approved_at_utc,closed_at_utc'),
    (N'app.vw_request_detail',    N'request_id',
     N'request_ref,request_status,status_group,target_label,class_code,route_id,creation_comment,last_decision_by,last_decision_at_utc,apply_outcome,applied_at_utc,applied_build_run_id,approved_value,sap_value_current,sap_sync_status,export_batch_id,export_sheet_name,export_excel_row,export_line_status'),
    (N'app.vw_request_event',     N'event_id',
     N'request_id,event_type,approval_stage,actor,actor_group,occurred_at_utc,comments,status_from,status_to,gold_build_run_id,gold_event_id'),
    (N'app.vw_equipment_request', N'request_id',
     N'entity_type,atlas_entity_id,functional_location,field_code,target_label,target_key,request_ref,request_status,is_open,source_label,requested_at_utc,other_open_requests_same_target'),
    (N'app.vw_target_value',      N'target_value_key',
     N'entity_type,atlas_entity_id,target_table,column_name,class_name,characteristic_name,value_seq,current_value,sap_sync_status'),
    (N'app.vw_primary_class',     N'entity_key',
     N'entity_type,atlas_entity_id,primary_class,class_count');

DECLARE @v sysname, @key sysname, @must nvarchar(1000), @q nvarchar(400);
DECLARE @d TABLE (name sysname NULL, system_type_name nvarchar(256) NULL, is_nullable bit NULL, error_message nvarchar(4000) NULL);
DECLARE vc CURSOR LOCAL FAST_FORWARD FOR SELECT view_name, key_col, must_have FROM @views ORDER BY view_name;
OPEN vc;
FETCH NEXT FROM vc INTO @v, @key, @must;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @checks += 1; SET @txt = N'';
    DELETE FROM @d;
    SET @q = N'SELECT * FROM ' + @v;
    BEGIN TRY
        INSERT INTO @d (name, system_type_name, is_nullable, error_message)
        SELECT name, system_type_name, is_nullable, error_message FROM sys.dm_exec_describe_first_result_set(@q, NULL, 0);
        IF EXISTS (SELECT 1 FROM @d WHERE error_message IS NOT NULL)
            SELECT TOP (1) @txt = N' cannot be described: ' + LEFT(error_message, 300) FROM @d WHERE error_message IS NOT NULL;
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM @d WHERE name = @key AND is_nullable = 0) SET @txt += N' key ' + @key + N' missing or nullable;';
            SELECT @n = COUNT(*) FROM @d WHERE system_type_name LIKE N'%(max)%';
            IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' (max) column(s);';
            SELECT @txt += N' missing ' + LTRIM(RTRIM(s.value)) + N';'
            FROM STRING_SPLIT(@must, N',') AS s
            WHERE NOT EXISTS (SELECT 1 FROM @d WHERE name = LTRIM(RTRIM(s.value)));
        END
    END TRY
    BEGIN CATCH
        SET @txt = N' error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N' (metadata): ' + ERROR_MESSAGE();
    END CATCH;
    IF @txt = N'' PRINT 'OK   V1 ' + @v + ': key ' + @key + ' not nullable, no (max) column, the 09 columns present';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V1 ' + @v + ':' + LEFT(@txt, 1500); END
    FETCH NEXT FROM vc INTO @v, @key, @must;
END
CLOSE vc;
DEALLOCATE vc;

/* ---- V2 / V3 rows, on the seed, rolled back ---------------------------------------------------------------------- */
DECLARE @id bigint, @id2 bigint, @v2 bigint, @ref nvarchar(12), @out nvarchar(24), @out2 nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64),
        @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @build nvarchar(128);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_views', @approve nvarchar(10) = N'APPROVE';
DECLARE @nv nvarchar(400), @oldv nvarchar(400), @cmt nvarchar(1000) = N'creation comment V2';
DECLARE @u_req nvarchar(256) = N'tv.requester@example.test', @u_admin nvarchar(256) = N'tv.admin@example.test';
DECLARE @aid int, @c1 nvarchar(200), @c1_label nvarchar(100), @c2 nvarchar(200);
DECLARE @pre TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);
SELECT @build = g.build_procedure FROM app.fn_gold_source() AS g;

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000023a1', @u_req,   N'TV requester', 1, N'test:t_request_views'),
        (N'00000000-0000-4000-8000-0000000023a2', @u_admin, N'TV admin',     1, N'test:t_request_views');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TV admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* a seed heater: in the heater population, with a profit centre, no request of any kind yet, and two plain text
       targets (catalogued header fields, free text, not admin-only) */
    INSERT INTO @pre (aid)
    SELECT TOP (50) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND NULLIF(e.profit_center_name, N'') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = s.atlas_equipment_id)
    ORDER BY s.atlas_equipment_id;
    SELECT TOP (1) @aid = p.aid
    FROM @pre AS p
    WHERE (SELECT COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', p.aid) AS t
           WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
             AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10) >= 2
    ORDER BY p.seq;
    IF @aid IS NOT NULL
    BEGIN
        SELECT TOP (1) @c1 = t.target_code, @c1_label = t.label
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
        ORDER BY t.display_order, t.target_code;
        SELECT TOP (1) @c2 = t.target_code
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
          AND t.target_code <> @c1
        ORDER BY t.display_order, t.target_code;
    END

    /* ---- V2 one request through the views ---------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP V2 no heater without requests offers two plain text targets (V3 is skipped too)';
    END
    ELSE
    BEGIN
        SET @nv = N'SYN-V2';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @comment = @cmt, @emit_result = @zero, @o_request_id = @v2 OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @v2 IS NOT NULL INSERT INTO @mine VALUES (@v2);
        IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' create gave ' + ISNULL(@out, N'NULL') + N';';
        IF NOT EXISTS (SELECT 1 FROM app.vw_request_queue AS q
                       JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = q.atlas_entity_id
                       WHERE q.request_id = @v2 AND q.approval_stage = N'RESPONSIBLE' AND q.status_group = N'DECISION_OPEN'
                         AND ISNULL(q.equipment_tag_number, N'~') = ISNULL(CAST(e.equipment_tag_number AS nvarchar(25)), N'~')
                         AND q.in_heater_population = 1 AND q.target_label = @c1_label
                         AND q.source_label = N'Manual request' AND q.age_hours IS NOT NULL AND q.photo_count = 0 AND q.sap_status IS NULL)
            SET @txt += N' the open queue row is wrong;';
        EXEC app.usp_request_decide @request_id = @v2, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @v2, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' two admin approvals gave ' + ISNULL(@ns, N'NULL') + N';';
        IF @build IS NULL
        BEGIN
            EXEC app.usp_request_apply_approved @request_id = @v2, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
            IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED'
                SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' (expected WAITING / APPROVED);';
        END
        ELSE
            PRINT 'INFO V2 a build is connected (BUILD_SOURCE = DE): the apply is not called inside the test transaction';
        IF NOT EXISTS (SELECT 1 FROM app.vw_request_detail
                       WHERE request_id = @v2 AND request_status = N'APPROVED' AND status_group = N'IN_FLIGHT' AND creation_comment = @cmt
                         AND last_decision_by = @u_admin AND apply_outcome IS NULL AND applied_at_utc IS NULL AND applied_build_run_id IS NULL
                         AND sap_sync_status IS NULL AND sap_status IS NULL AND approved_value IS NULL AND export_batch_id IS NULL
                         AND approved_at_utc IS NOT NULL AND closed_at_utc IS NULL)
            SET @txt += N' the detail row of the approved request is wrong;';
        SELECT @n = COUNT(*) FROM app.vw_request_event WHERE request_id = @v2;
        IF @n <> 3
           OR NOT EXISTS (SELECT 1 FROM app.vw_request_event WHERE request_id = @v2 AND event_type = N'CREATED' AND status_from IS NULL AND status_to = N'PENDING_RESPONSIBLE')
           OR NOT EXISTS (SELECT 1 FROM app.vw_request_event WHERE request_id = @v2 AND event_type = N'RESPONSIBLE_APPROVED' AND approval_stage = N'RESPONSIBLE')
           OR NOT EXISTS (SELECT 1 FROM app.vw_request_event WHERE request_id = @v2 AND event_type = N'ACCOUNTABLE_APPROVED' AND status_to = N'APPROVED' AND gold_build_run_id IS NULL)
           OR EXISTS (SELECT 1 FROM app.vw_request_event WHERE request_id = @v2 AND event_type IN (N'APPLIED', N'APPLY_FAILED'))
            SET @txt += N' the event view does not hold exactly CREATED and the two approvals (' + CAST(@n AS nvarchar(5)) + N' events);';
        IF @txt = N'' PRINT 'OK   V2 one request through the views: open queue row (stage, Tech ID, population, label, source); approved, waiting for gold: detail row and three events';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V2' + @txt; END
    END

    /* ---- V3 overlap ----------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP V3 no heater found in V2';
    END
    ELSE
    BEGIN
        SET @nv = N'SYN-V3'; SET @oldv = N'SYN-V3-OLD';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL INSERT INTO @mine VALUES (@id);
        -- the same new value, but the person saw another old value: a second de-duplication key, not a conflict
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @c2, @new_value = @nv,
             @old_value = @oldv, @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id2 OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out2 OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id2 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id2) INSERT INTO @mine VALUES (@id2);
        IF ISNULL(@out, N'') <> N'CREATED' OR ISNULL(@out2, N'') <> N'CREATED'
            SET @txt += N' the two creates gave ' + ISNULL(@out, N'NULL') + N' / ' + ISNULL(@out2, N'NULL') + N';';
        SELECT @n = COUNT(*) FROM app.vw_equipment_request WHERE request_id IN (@id, @id2) AND is_open = 1 AND other_open_requests_same_target = 1;
        IF @n <> 2 SET @txt += N' the two open requests do not count each other (' + CAST(@n AS nvarchar(5)) + N' of 2);';
        EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_req, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_request WHERE request_id = @id2 AND other_open_requests_same_target = 0)
           OR NOT EXISTS (SELECT 1 FROM app.vw_equipment_request WHERE request_id = @id AND is_open = 0 AND other_open_requests_same_target = 0)
            SET @txt += N' the withdrawn request still counts;';
        IF @txt = N'' PRINT 'OK   V3 two decision-open requests on the same target count each other; a withdrawn one drops out';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V3' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- V4 nothing left ------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN @mine AS m ON m.request_id = r.request_id)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tv.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE principal_key LIKE N'tv.%@example.test')
        PRINT 'OK   V4 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V4 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the message is not printed: a refusal can quote a value of the seed (hard rule 3)
    PRINT 'FAIL t_request_views stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' in ' + ISNULL(ERROR_PROCEDURE(), 'the test')
          + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ' (message withheld; everything was rolled back)';
END CATCH;

PRINT 't_request_views RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of '
      + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@skips AS varchar(12)) + ' skipped)';
