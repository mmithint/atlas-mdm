/* =====================================================================
   t_request_views.sql       APP-3 test, MIG-2 rewrite: the version-2 request views and the two target views
                             (FINAL_PLAN_2.0/09 section 9.2)
   Objects: app.vw_request_queue, app.vw_request_detail, app.vw_request_event, app.vw_equipment_request,
            app.vw_target_value, app.vw_primary_class.
   V1 reads only. V2 is in fixture mode: session flag, fixture REQUESTS, own people and requests, ONE TRANSACTION ROLLED
   BACK; the flag is reset at the end and on error.
   Final line: `t_request_views RESULT: ...`

   V1  every view can be described, its key is reported not nullable (ISNULL outermost, FINAL PLAN/01 section 5 rule 4),
       no column is (max), and it has the columns the screens and procedures read (09 section 9.2)
   V2  one request through the views: the queue row while decision-open (stage, status group, Tech ID, heater population,
       target label, source); after the apply, the detail row (apply outcome, build run, gold's approved value and sync
       status) and the APPLIED event with its build run in the event view; the queue row IN_FLIGHT with sap_status
   V3  the overlap flag of app.vw_equipment_request: two decision-open requests on the same target count each other; a
       withdrawn one drops out
   V4  the rollback left nothing behind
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
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_request_views a view is missing: run mig2_2_objects first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @n int;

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
        SET @txt = N' error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N': ' + ERROR_MESSAGE();
    END CATCH;
    IF @txt = N'' PRINT 'OK   V1 ' + @v + ': key ' + @key + ' not nullable, no (max) column, the 09 columns present';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V1 ' + @v + ':' + LEFT(@txt, 1500); END
    FETCH NEXT FROM vc INTO @v, @key, @must;
END
CLOSE vc;
DEALLOCATE vc;

/* ---- V2 / V3 rows, in fixture mode -------------------------------------------------------------------------------- */
DECLARE @id bigint, @id2 bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit, @zero bit = 0;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_views', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200), @nv nvarchar(400), @cmt nvarchar(1000) = N'creation comment V2', @sysrule nvarchar(256) = N'system:rule-run', @rulesrc nvarchar(20) = N'BUSINESS_RULE';
DECLARE @rid_rule nvarchar(64) = N'FXT_RULE_V', @rver int = 1;
DECLARE @u_req nvarchar(256) = N'tv.requester@example.test', @u_admin nvarchar(256) = N'tv.admin@example.test';

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000023a1', @u_req,   N'TV requester', 1, N'test:t_request_views'),
        (N'00000000-0000-4000-8000-0000000023a2', @u_admin, N'TV admin',     1, N'test:t_request_views');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TV admin', N'Admin', N'ALL_ORCM', NULL, 1);
    INSERT INTO dev.rules_business_rule (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
                                         owner_group, resolution_group, change_reason, created_by, created_at_utc, updated_by, updated_at_utc)
    VALUES (@rid_rule, @rver, N'SYN FXT rule V', N'Synthetic rule for t_request_views', N'EQUIPMENT', N'WARN', N'CREATE_REQUEST', N'SELECT 1',
            REPLICATE('0', 64), N'PUBLISHED', N'UNROUTED', NULL, N'test', N'test:t_request_views', SYSUTCDATETIME(), N'test:t_request_views', SYSUTCDATETIME());

    /* V2 */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'TV MFR';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @comment = @cmt, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.vw_request_queue WHERE request_id = @id AND approval_stage = N'RESPONSIBLE' AND status_group = N'DECISION_OPEN'
                   AND equipment_tag_number = N'SYN-FXT-TAG900011' AND in_heater_population = 1 AND target_label = N'Manufacturer'
                   AND source_label = N'Manual request' AND age_hours IS NOT NULL AND photo_count = 0 AND sap_status IS NULL)
        SET @txt += N' the open queue row is wrong;';
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_decide @request_id = @id, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
    EXEC app.usp_request_apply_approved @request_id = @id, @actor = @u_admin, @emit_result = @zero,
         @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.vw_request_detail WHERE request_id = @id AND creation_comment = @cmt AND last_decision_by = @u_admin
                   AND apply_outcome = N'APPLIED' AND applied_build_run_id = @a_run AND approved_value = N'TV MFR' AND sap_sync_status = N'PendingSAP'
                   AND status_group = N'IN_FLIGHT' AND sap_status = N'PendingSAP' AND export_batch_id IS NULL)
        SET @txt += N' the detail row after the apply is wrong;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_request_event WHERE request_id = @id AND event_type = N'APPLIED' AND gold_build_run_id = @a_run AND status_to = N'APPLIED')
        SET @txt += N' the event view has no APPLIED event with its build run;';
    IF @txt = N'' PRINT 'OK   V2 one request through the views: open queue row (stage, Tech ID, population), detail after the apply, APPLIED event';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V2' + @txt; END

    /* V3 overlap: a person and a rule propose the same value on the same target (different keys, both decision-open) */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:MODEL_NUMBER'; SET @nv = N'TV MODEL';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    SET @code = N'H:equipment.model_number';
    EXEC app.usp_request_create @source_type = @rulesrc, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @sysrule, @source_rule_id = @rid_rule, @source_rule_version = @rver, @emit_result = @zero,
         @o_request_id = @id2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @out <> N'CREATED' SET @txt += N' the rule request gave ' + ISNULL(@out, N'NULL') + N';';
    SELECT @n = COUNT(*) FROM app.vw_equipment_request WHERE request_id IN (@id, @id2) AND is_open = 1 AND other_open_requests_same_target = 1;
    IF @n <> 2 SET @txt += N' the two open requests do not count each other (' + CAST(@n AS nvarchar(5)) + N' of 2);';
    EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_req, @emit_result = @zero, @o_new_status = @ns OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_request WHERE request_id = @id2 AND other_open_requests_same_target = 0)
       OR NOT EXISTS (SELECT 1 FROM app.vw_equipment_request WHERE request_id = @id AND is_open = 0 AND other_open_requests_same_target = 0)
        SET @txt += N' the withdrawn request still counts;';
    IF @txt = N'' PRINT 'OK   V3 two decision-open requests on the same target count each other; a withdrawn one drops out';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V3' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tv.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
        PRINT 'OK   V4 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V4 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_request_views stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_request_views RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_request_views RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
