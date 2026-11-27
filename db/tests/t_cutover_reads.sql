/* =====================================================================
   t_cutover_reads.sql       Read cutover test (PLAN_3.0 step 2.2, 26 Nov; PLAN_3.0/03 sections 3.2, 3.3; decision D-93)
   Runs on the data engineer's seed: ONE TRANSACTION ROLLED BACK; it never writes his schemas (F-15); it finds its heater
   at run time (no fixed ids); it prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value, a name or
   an equipment number (hard rule 3). Synthetic test people (@example.test) exist only inside the rolled-back transaction.
   Final line: `t_cutover_reads RESULT: ...`

   R1  settings: BUILD_SOURCE exists, GOLD_SOURCE is gone; app.fn_gold_source() reads GOLD and names no build while
       BUILD_SOURCE = NONE (D-90, D-92)
   R2  app.fn_rules_source() labels rule results DEV (stand-in) or GOLD (his engine) (D-90)
   R3  app.fn_apply_outcome_status: every build answer maps to the right status, event and closed flag (typed-in inputs)
   R4  the heater list: POV_HEATER members exist in the search view (count)
   R5  primary class: app.vw_primary_class equals his primary_equip_class for every equipment (DL-03)
   R6  app.vw_equipment_attribute: one row per equipment and attribute; counts per attribute and source on the heaters (INFO)
   R7  the search's fired_unfired / heat_duty agree with the attribute view (counts)
   R8  request targets on a seed heater: targets exist, F:MANUFACTURER among them, no technical column (_...) offered;
       no H target while his field map has no active rows (D-88)
   R9  the write path on that heater: create, approve twice (an admin), app.approved_change written, apply -> WAITING,
       the request stays APPROVED, no APPLY_FAILED event; Retry apply -> WAITING too (D-60, D-90)
   R10 gold status as an admin: GOLD; first-level views on his tables and on the rules stand-in (counts); a non-admin -> 50250
   R11 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_cutover_reads wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.fn_apply_outcome_status', N'IF') IS NULL OR OBJECT_ID(N'app.vw_equipment_attribute', N'V') IS NULL
BEGIN
    PRINT 'FAIL t_cutover_reads run cutover_1_objects first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @n int, @m int, @err int, @zero bit = 0, @line nvarchar(4000);
DECLARE @aid int, @rid bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit;
DECLARE @a_out nvarchar(16), @a_ns nvarchar(24), @src nvarchar(4), @mir int, @gold int, @pend int, @wait int;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_cutover_reads',
        @approve nvarchar(10) = N'APPROVE', @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'SYN CUTOVER TEST VALUE';
DECLARE @u_admin nvarchar(256) = N'tc.admin@example.test', @u_other nvarchar(256) = N'tc.other@example.test';

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- R1 settings --------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'BUILD_SOURCE') SET @txt += N' BUILD_SOURCE missing (run seed 0115);';
    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'GOLD_SOURCE') SET @txt += N' GOLD_SOURCE still there;';
    IF EXISTS (SELECT 1 FROM app.fn_gold_source() AS g WHERE g.gold_source <> N'GOLD') SET @txt += N' fn_gold_source does not read GOLD;';
    IF EXISTS (SELECT 1 FROM app.fn_gold_source() AS g WHERE g.build_source = N'NONE' AND g.build_procedure IS NOT NULL)
        SET @txt += N' a build is named while BUILD_SOURCE = NONE;';
    SET @line = (SELECT N'BUILD_SOURCE = ' + g.build_source + N', build ' + CASE WHEN g.build_procedure IS NULL THEN N'none (waiting for gold)' ELSE N'connected' END
                 FROM app.fn_gold_source() AS g);
    IF @txt = N'' PRINT 'OK   R1 settings: ' + @line + '; GOLD_SOURCE gone; the views read GOLD';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R1' + @txt; END

    /* ---- R2 rule result label ----------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.fn_rules_source() AS r
    WHERE r.result_source_key <> CASE r.rules_source WHEN N'RULES' THEN N'GOLD' ELSE N'DEV' END;
    SET @line = (SELECT r.rules_source + N' -> ' + r.result_source_key FROM app.fn_rules_source() AS r);
    IF @n = 0 PRINT 'OK   R2 rule results are labelled by RULES_SOURCE: ' + @line;
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2 the rule result label does not follow RULES_SOURCE: ' + @line; END

    /* ---- R3 the apply mapping, typed-in inputs ------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @cases TABLE (outcome nvarchar(16) NULL, sync nvarchar(12) NULL, new_status nvarchar(24), event_type nvarchar(24), is_closed bit);
    INSERT INTO @cases VALUES
        (N'APPLIED', N'PendingSAP', N'APPLIED', N'APPLIED', 0),       (N'APPLIED', N'AtlasOnly', N'ATLAS_ONLY', N'APPLIED', 1),
        (N'APPLIED', N'Submitted', N'SUBMITTED', N'APPLIED', 0),       (N'ALREADY_APPLIED', N'InSync', N'SAP_VERIFIED', N'APPLIED', 1),
        (N'APPLIED', N'Mismatch', N'SAP_MISMATCH', N'APPLIED', 0),     (N'APPLIED', N'Rejected', N'SAP_REJECTED', N'APPLIED', 0),
        (N'ALREADY_APPLIED', N'Superseded', N'SUPERSEDED', N'APPLIED', 1), (N'APPLIED', N'Stale', N'STALE', N'APPLIED', 1),
        (N'APPLIED', NULL, N'APPLIED', N'APPLIED', 0),                 (N'STALE', NULL, N'STALE', N'STALE', 1),
        (N'NOT_ELIGIBLE', NULL, N'APPROVED', N'APPLY_FAILED', 0),      (N'ERROR', NULL, N'APPROVED', N'APPLY_FAILED', 0),
        (NULL, NULL, N'APPROVED', N'APPLY_FAILED', 0);
    SELECT @n = COUNT(*) FROM @cases AS c CROSS APPLY app.fn_apply_outcome_status(c.outcome, c.sync) AS f
    WHERE f.new_status <> c.new_status OR f.event_type <> c.event_type OR f.is_closed <> c.is_closed;
    IF @n = 0 PRINT 'OK   R3 fn_apply_outcome_status: all 13 build answers map to the right status, event and closed flag';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3 ' + CAST(@n AS varchar(12)) + ' of 13 build answers map wrongly'; END

    /* ---- R4 the heater list ---------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1;
    SELECT @m = COUNT(*) FROM app.vw_gold_equipment;
    IF @n > 0 PRINT 'OK   R4 heater list: ' + CAST(@n AS varchar(12)) + ' heaters of ' + CAST(@m AS varchar(12)) + ' equipment in his gold';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4 no heater in the search view (' + CAST(@m AS varchar(12)) + ' equipment in his gold)'; END

    /* ---- R5 primary class -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.vw_gold_equipment AS e
    JOIN app.vw_primary_class AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id
    WHERE ISNULL(p.primary_class, N'') <> ISNULL(e.primary_equip_class, N'');
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.primary_equip_class IS NOT NULL;
    IF @n = 0 PRINT 'OK   R5 primary class is his column for every equipment; heaters with a primary class: ' + CAST(@m AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R5 ' + CAST(@n AS varchar(12)) + ' equipment show a primary class other than his'; END

    /* ---- R6 the attribute view on the heaters ------------------------------------------------------------------------------ */
    SET @checks += 1;
    DECLARE @attr TABLE (attribute_code nvarchar(30), value_source nvarchar(10), n int);
    INSERT INTO @attr (attribute_code, value_source, n)
    SELECT a.attribute_code, a.value_source, COUNT(*)
    FROM app.vw_equipment_attribute AS a
    JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = a.atlas_equipment_id AND p.population_code = N'POV_HEATER'
    GROUP BY a.attribute_code, a.value_source;
    SELECT @n = COUNT(*) - COUNT(DISTINCT a.attribute_key)
    FROM app.vw_equipment_attribute AS a
    JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = a.atlas_equipment_id AND p.population_code = N'POV_HEATER';
    SET @line = ISNULL((SELECT STRING_AGG(CAST(attribute_code + N' ' + value_source + N' ' + CAST(n AS nvarchar(12)) AS nvarchar(max)), N'; ')
                        WITHIN GROUP (ORDER BY attribute_code, value_source) FROM @attr), N'none');
    IF @n = 0 PRINT 'OK   R6 attribute view: one row per heater and attribute. Heaters with a value, by attribute and source: ' + @line;
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6 the attribute view has ' + CAST(@n AS varchar(12)) + ' duplicate heater/attribute rows'; END

    /* ---- R7 search columns agree with the attribute view ------------------------------------------------------------------ */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM app.vw_equipment_search AS s
    LEFT JOIN app.vw_equipment_attribute AS a ON a.atlas_equipment_id = s.atlas_equipment_id AND a.attribute_code = N'FIRED_UNFIRED'
    LEFT JOIN app.vw_equipment_attribute AS h ON h.atlas_equipment_id = s.atlas_equipment_id AND h.attribute_code = N'HEAT_DUTY'
    WHERE s.in_heater_population = 1
      AND (ISNULL(s.fired_unfired, N'~') <> ISNULL(a.attribute_value, N'~') OR ISNULL(s.heat_duty, N'~') <> ISNULL(h.attribute_value, N'~'));
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.fired_unfired IS NOT NULL;
    SET @line = CAST(@m AS nvarchar(12));
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.heat_duty IS NOT NULL;
    IF @n = 0 PRINT 'OK   R7 search columns agree with the attribute view; heaters with fired / unfired: ' + @line + ', with heat duty: ' + CAST(@m AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R7 ' + CAST(@n AS varchar(12)) + ' heaters show other fired / unfired or heat duty than the attribute view'; END

    /* ---- R8 request targets on a seed heater ------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SELECT TOP (1) @aid = s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t WHERE t.target_code = N'F:MANUFACTURER')
    ORDER BY s.atlas_equipment_id;
    IF @aid IS NULL
        PRINT 'SKIP R8 no heater without open requests offers F:MANUFACTURER (R9 is skipped too)';
    ELSE
    BEGIN
        SELECT @n = COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t;
        IF @n = 0 SET @txt += N' no targets;';
        IF EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t WHERE LEFT(t.column_name, 1) = N'_'
                   OR t.column_name IN (N'primary_equip_class', N'primary_floc_class'))
            SET @txt += N' a technical or primary-class column is offered;';
        SELECT @m = COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t WHERE t.target_kind = N'H';
        IF NOT EXISTS (SELECT 1 FROM app.vw_cfg_evolve_field_map AS f WHERE f.entity_type = N'EQUIPMENT' AND f.is_active = 1 AND f.is_key = 0)
           AND @m > 0
            SET @txt += N' H targets offered although his field map has no active rows;';
        IF @txt = N'' PRINT 'OK   R8 a seed heater offers ' + CAST(@n AS varchar(12)) + ' targets, F:MANUFACTURER among them, no technical column, H targets: ' + CAST(@m AS varchar(12));
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END
    END

    /* ---- R9 the write path waits for gold --------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NULL
        PRINT 'SKIP R9 no heater found in R8';
    ELSE
    BEGIN
        INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
            (N'00000000-0000-4000-8000-0000000c0701', @u_admin, N'TC admin', 1, N'test:t_cutover_reads'),
            (N'00000000-0000-4000-8000-0000000c0702', @u_other, N'TC other', 1, N'test:t_cutover_reads');
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_admin, N'TC admin', N'Admin', N'ALL_ORCM', NULL, 1);

        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' after two approvals the request is ' + ISNULL(@ns, N'NULL') + N' (create outcome ' + ISNULL(@out, N'NULL') + N');';
        IF NOT EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @rid) SET @txt += N' no app.approved_change row;';
        EXEC app.usp_request_apply_approved @request_id = @rid, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
        IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N';';
        IF EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid AND event_type = N'APPLY_FAILED') SET @txt += N' an APPLY_FAILED event was written;';
        IF (SELECT request_status FROM app.change_request WHERE request_id = @rid) <> N'APPROVED' SET @txt += N' the request left APPROVED;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50250 SET @txt += N' a non-admin retry gave ' + CAST(@err AS nvarchar(12)) + N';';
        EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
        IF ISNULL(@a_out, N'') <> N'WAITING' SET @txt += N' retry apply gave ' + ISNULL(@a_out, N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   R9 create, approve twice, approved_change written; apply and retry -> WAITING; still APPROVED; no APPLY_FAILED';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R9' + @txt; END
    END

    /* ---- R10 gold status ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u_admin)
    BEGIN
        INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
            (N'00000000-0000-4000-8000-0000000c0701', @u_admin, N'TC admin', 1, N'test:t_cutover_reads'),
            (N'00000000-0000-4000-8000-0000000c0702', @u_other, N'TC other', 1, N'test:t_cutover_reads');
        INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
        VALUES (N'USER', @u_admin, N'TC admin', N'Admin', N'ALL_ORCM', NULL, 1);
    END
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_status @actor_email = @u_other, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_gold_status @actor_email = @u_admin, @emit_result = @zero, @o_gold_source = @src OUTPUT, @o_l1_on_mirror = @mir OUTPUT,
         @o_l1_on_gold = @gold OUTPUT, @o_pending_events = @pend OUTPUT, @o_approved_not_applied = @wait OUTPUT;
    IF ISNULL(@src, N'') <> N'GOLD' OR ISNULL(@gold, 0) < 34 SET @txt += N' source ' + ISNULL(@src, N'NULL') + N', views on his tables ' + ISNULL(CAST(@gold AS nvarchar(12)), N'NULL') + N';';
    IF @txt = N'' PRINT 'OK   R10 gold status: GOLD; first-level views on his tables ' + CAST(@gold AS varchar(12)) + ', on the rules stand-in ' + CAST(@mir AS varchar(12))
                      + '; pending events ' + CAST(@pend AS varchar(12)) + '; a non-admin -> 50250';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R10' + @txt; END

    ROLLBACK TRANSACTION;

    /* ---- R11 nothing left behind ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other))
       AND (@rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid))
        PRINT 'OK   R11 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R11 rows of the test were left behind'; END

    PRINT 't_cutover_reads RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL t_cutover_reads error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
    PRINT 't_cutover_reads RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
