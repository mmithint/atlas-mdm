/* =====================================================================
   t_gold_admin.sql          The admin procedures behind getGoldStatus and retryApply, and the Retry-apply button's
                             answer, on the data engineer's seed (PLAN_3.0/03 sections 3.2, 4.4 "What the screens show while
                             waiting", 6.2; decisions D-60, D-90, D-92, D-93, D-95)
   Objects: app.usp_gold_status, app.usp_request_retry_apply, app.usp_request_detail set 7 (app.fn_request_actions:
            can_retry_apply, retry_apply_blocked_reason), app.usp_gold_simulate_event (always refuses since D-92; removed in
            the Goal 3 UI pass).
   Rewritten for the seed in Goal 3 (MIG-9). Runs on the seed: ONE TRANSACTION ROLLED BACK; never writes his schemas (F-15);
   data found at run time; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value (hard rule 3).
   Synthetic people (@example.test) exist only inside the rolled-back transaction. BUILD_SOURCE is set to NONE inside the
   transaction (an app setting; rolled back). Final line: `t_gold_admin RESULT: ...`

   G1  gold status: a blank actor and a person who is not an admin -> 50250; an admin gets GOLD, the first-level views on
       his tables (at least 34) and on the rules stand-in, pending events = events after the GOLD watermark, approved and
       not applied = the APPROVED requests (counts)
   G2  gold status result 1 has the columns getGoldStatus reads, build_source and rules_source among them (described, not
       run: the procedure returns three result sets); INFO the two settings as the functions read them
   G3  retry apply: a blank actor and a non-admin -> 50250; an admin on a request not yet approved -> 50182, on an unknown
       request -> 50181, on an APPROVED request while BUILD_SOURCE = NONE -> WAITING, still APPROVED, nothing written
   G4  request detail set 7 (the S-3 buttons): for an admin on an APPROVED request while BUILD_SOURCE = NONE,
       can_retry_apply = 0 with a retry_apply_blocked_reason (D-95); for a non-admin can_retry_apply = 0; with
       BUILD_SOURCE = DE the button follows whether his build procedure exists
   G5  the Simulate SAP event procedure: gone, or it refuses (a non-admin 50250, an admin 50251)
   G6  the rollback left nothing behind; BUILD_SOURCE is as it was
   Dropped with the build stand-in and the simulate procedure (D-92): retry apply -> APPLIED, and simulated SUBMITTED /
   SAP_DATA_CHANGED events.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_gold_admin wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_gold_status', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_retry_apply', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_request_detail', N'P') IS NULL OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL
BEGIN
    PRINT 'FAIL t_gold_admin run the cutover and MIG-9 object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @zero bit = 0, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @u_admin nvarchar(256) = N'tg.admin@example.test', @u_other nvarchar(256) = N'tg.other@example.test', @blank nvarchar(256) = N' ';
DECLARE @aid int, @rid bigint, @gone bigint, @sim bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_gold_admin', @approve nvarchar(10) = N'APPROVE',
        @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'SYN TG VALUE', @et nvarchar(24) = N'SUBMITTED';
DECLARE @src nvarchar(4), @mir int, @gold int, @pend int, @wait int, @mark bigint;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400);
DECLARE @bs_before nvarchar(400), @bs_row bit = 0, @proc nvarchar(128);
DECLARE @must nvarchar(1000) = N'gold_source,gold_source_setting,l1_views,l1_on_mirror,l1_on_gold,pending_events,approved_not_applied,last_ingest_at_utc,build_source,rules_source';
DECLARE @d TABLE (column_ordinal int NULL, name sysname NULL, system_type_name nvarchar(256) NULL, error_number int NULL, error_message nvarchar(4000) NULL);
DECLARE @v TABLE (can_decide bit NULL, decide_blocked_reason nvarchar(400) NULL, can_approve bit NULL, approve_blocked_reason nvarchar(400) NULL,
                  can_resubmit bit NULL, can_provide_value bit NULL, can_cancel bit NULL, can_retry_apply bit NULL,
                  retry_apply_blocked_reason nvarchar(400) NULL, return_to_type nvarchar(10) NULL, return_to nvarchar(256) NULL,
                  return_to_label nvarchar(256) NULL, stage nvarchar(20) NULL, decided_as nvarchar(12) NULL);

SELECT @bs_before = s.setting_value, @bs_row = 1 FROM app.app_setting AS s WHERE s.setting_key = N'BUILD_SOURCE';

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a6101', @u_admin, N'TG admin', 1, N'test:t_gold_admin'),
        (N'00000000-0000-4000-8000-0000000a6102', @u_other, N'TG other', 1, N'test:t_gold_admin');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TG admin', N'Admin', N'ALL_ORCM', NULL, 1);
    UPDATE app.app_setting SET setting_value = N'NONE' WHERE setting_key = N'BUILD_SOURCE';

    /* an APPROVED request on a seed heater (G1 counts it, G3 and G4 use it) */
    SELECT TOP (1) @aid = s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t WHERE t.target_code = @code AND ISNULL(t.is_ambiguous, 0) = 0)
    ORDER BY s.atlas_equipment_id;
    SET @gone = ISNULL((SELECT MAX(request_id) FROM app.change_request), 0) + 1000;
    IF @aid IS NOT NULL
    BEGIN
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    END

    /* ---- G1 gold status ---------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_status @actor_email = @blank, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50250 SET @txt += N' a blank actor got ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_gold_status @actor_email = @u_other, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_gold_status @actor_email = @u_admin, @emit_result = @zero, @o_gold_source = @src OUTPUT, @o_l1_on_mirror = @mir OUTPUT,
         @o_l1_on_gold = @gold OUTPUT, @o_pending_events = @pend OUTPUT, @o_approved_not_applied = @wait OUTPUT;
    SET @mark = ISNULL((SELECT w.last_event_id FROM app.gold_event_watermark AS w WHERE w.source_key = N'GOLD'), 0);
    SELECT @n = COUNT(*) FROM app.vw_gold_sync_event AS e WHERE e.event_id > @mark;
    SELECT @m = COUNT(*) FROM app.change_request AS r WHERE r.request_status = N'APPROVED' AND r.change_action IS NOT NULL;
    IF ISNULL(@src, N'') <> N'GOLD' SET @txt += N' source ' + ISNULL(@src, N'NULL') + N';';
    IF ISNULL(@gold, 0) < 34 SET @txt += N' views on his tables ' + ISNULL(CAST(@gold AS nvarchar(12)), N'NULL') + N' (at least 34);';
    IF @mir IS NULL OR @mir > 5 SET @txt += N' views on the rules stand-in ' + ISNULL(CAST(@mir AS nvarchar(12)), N'NULL') + N' (at most 5);';
    IF ISNULL(@pend, -1) <> @n SET @txt += N' pending events ' + ISNULL(CAST(@pend AS nvarchar(12)), N'NULL') + N', counted ' + CAST(@n AS nvarchar(12)) + N';';
    IF ISNULL(@wait, -1) <> @m SET @txt += N' approved not applied ' + ISNULL(CAST(@wait AS nvarchar(12)), N'NULL') + N', counted ' + CAST(@m AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   G1 gold status: blank actor and non-admin 50250; an admin gets GOLD, views on his tables ' + CAST(@gold AS varchar(12))
                      + ', on the rules stand-in ' + CAST(@mir AS varchar(12)) + '; pending events ' + CAST(@pend AS varchar(12))
                      + '; approved, not applied ' + CAST(@wait AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G1' + @txt; END

    /* ---- G2 the shape of result 1 ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @d (column_ordinal, name, system_type_name, error_number, error_message)
    SELECT d.column_ordinal, d.name, d.system_type_name, d.error_number, d.error_message
    FROM sys.dm_exec_describe_first_result_set_for_object(OBJECT_ID(N'app.usp_gold_status'), 0) AS d;
    IF EXISTS (SELECT 1 FROM @d WHERE error_number IS NOT NULL)
    BEGIN
        SET @n = (SELECT TOP (1) error_number FROM @d WHERE error_number IS NOT NULL);
        SET @txt += N' the result cannot be described (error ' + CAST(@n AS nvarchar(12)) + N');';
    END
    ELSE
    BEGIN
        SELECT @txt += N' missing ' + LTRIM(RTRIM(s.value)) + N';'
        FROM STRING_SPLIT(@must, N',') AS s
        WHERE NOT EXISTS (SELECT 1 FROM @d WHERE name = LTRIM(RTRIM(s.value)));
        IF EXISTS (SELECT 1 FROM @d WHERE system_type_name LIKE N'%(max)%') SET @txt += N' a (max) column;';
        SET @n = (SELECT MAX(column_ordinal) FROM @d);
        IF NOT EXISTS (SELECT 1 FROM @d WHERE name = N'rules_source' AND column_ordinal = @n)
           OR NOT EXISTS (SELECT 1 FROM @d WHERE name = N'build_source' AND column_ordinal = @n - 1)
            SET @txt += N' build_source and rules_source are not the last two columns (the function reads the others by name, they were appended);';
    END
    SET @line = (SELECT N'BUILD_SOURCE ' + g.build_source + N' (inside the test: NONE), RULES_SOURCE ' + r.rules_source
                 FROM app.fn_gold_source() AS g CROSS JOIN app.fn_rules_source() AS r);
    PRINT 'INFO ' + ISNULL(@line, N'settings not readable') + '; stored BUILD_SOURCE ' + ISNULL(@bs_before, N'(missing = NONE)');
    IF @txt = N'' PRINT 'OK   G2 gold status result 1 has the columns getGoldStatus reads, build_source and rules_source among them; no (max) column';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G2' + @txt; END

    /* ---- G3 retry apply ----------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @rid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP G3 no seed heater without open requests offers F:MANUFACTURER (G4 is skipped too)';
    END
    ELSE
    BEGIN
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @u_admin, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50182 SET @txt += N' a request not yet approved gave ' + CAST(@err AS nvarchar(12)) + N';';
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' setup: after two approvals the request is ' + ISNULL(@ns, N'NULL') + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @blank, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50250 SET @txt += N' a blank actor gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @u_other, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50250 SET @txt += N' a non-admin gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_retry_apply @request_id = @gone, @actor_email = @u_admin, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50181 SET @txt += N' an unknown request gave ' + CAST(@err AS nvarchar(12)) + N';';
        SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @rid;
        EXEC app.usp_request_retry_apply @request_id = @rid, @actor_email = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT,
             @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
        IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' OR @a_run IS NOT NULL OR @a_msg IS NULL
            SET @txt += N' the admin''s retry gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N';';
        IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @rid)
           OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid AND request_status = N'APPROVED')
            SET @txt += N' the retry wrote an event or moved the request;';
        IF @txt = N'' PRINT 'OK   G3 retry apply: blank actor and non-admin 50250; not yet approved 50182; unknown 50181; an admin on an APPROVED request -> WAITING, nothing written';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL G3' + @txt; END
    END

    /* ---- G4 the Retry-apply button (request detail set 7) ------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid AND request_status = N'APPROVED')
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP G4 no APPROVED request (see G3)';
    END
    ELSE
    BEGIN
        INSERT INTO @v EXEC app.usp_request_detail @request_id = @rid, @actor_email = @u_admin, @only_set = 7;
        IF (SELECT COUNT(*) FROM @v) <> 1 SET @txt += N' set 7 has ' + CAST((SELECT COUNT(*) FROM @v) AS nvarchar(12)) + N' rows for the admin;';
        IF NOT EXISTS (SELECT 1 FROM @v WHERE can_retry_apply = 0 AND retry_apply_blocked_reason IS NOT NULL)
            SET @txt += N' the admin may retry, or no reason is given, while BUILD_SOURCE = NONE;';
        DELETE FROM @v;
        INSERT INTO @v EXEC app.usp_request_detail @request_id = @rid, @actor_email = @u_other, @only_set = 7;
        IF NOT EXISTS (SELECT 1 FROM @v WHERE can_retry_apply = 0) SET @txt += N' a non-admin may retry;';
        DELETE FROM @v;
        IF @bs_row = 1 UPDATE app.app_setting SET setting_value = N'DE' WHERE setting_key = N'BUILD_SOURCE';
        ELSE INSERT INTO app.app_setting (setting_key, setting_value, description) VALUES (N'BUILD_SOURCE', N'DE', N'test:t_gold_admin');
        SET @proc = (SELECT g.build_procedure FROM app.fn_gold_source() AS g);
        INSERT INTO @v EXEC app.usp_request_detail @request_id = @rid, @actor_email = @u_admin, @only_set = 7;
        IF @proc IS NULL AND NOT EXISTS (SELECT 1 FROM @v WHERE can_retry_apply = 0 AND retry_apply_blocked_reason IS NOT NULL)
            SET @txt += N' BUILD_SOURCE = DE without his build: the button is not greyed out;';
        IF @proc IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @v WHERE can_retry_apply = 1 AND retry_apply_blocked_reason IS NULL)
            SET @txt += N' BUILD_SOURCE = DE with his build: the button is not offered;';
        IF @bs_row = 1 UPDATE app.app_setting SET setting_value = N'NONE' WHERE setting_key = N'BUILD_SOURCE';
        ELSE DELETE FROM app.app_setting WHERE setting_key = N'BUILD_SOURCE';
        SET @line = CASE WHEN @proc IS NULL THEN N'his build does not exist yet, so DE still greys it out' ELSE N'with DE and his build it is offered' END;
        IF @txt = N'' PRINT 'OK   G4 set 7: an admin on an APPROVED request while BUILD_SOURCE = NONE: can_retry_apply 0 with a reason (D-95); a non-admin 0; ' + @line;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL G4' + @txt; END
    END

    /* ---- G5 the Simulate SAP event procedure ------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF OBJECT_ID(N'app.usp_gold_simulate_event', N'P') IS NULL
        PRINT 'OK   G5 app.usp_gold_simulate_event is gone (D-92)';
    ELSE
    BEGIN
        SET @sim = ISNULL(@rid, @gone);
        SET @err = 0;
        BEGIN TRY EXEC app.usp_gold_simulate_event @actor_email = @u_other, @request_id = @sim, @event_type = @et, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50250 SET @txt += N' a non-admin got ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_gold_simulate_event @actor_email = @u_admin, @request_id = @sim, @event_type = @et, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50251 SET @txt += N' an admin got ' + CAST(@err AS nvarchar(12)) + N', expected 50251;';
        IF @txt = N'' PRINT 'OK   G5 app.usp_gold_simulate_event still exists and always refuses (non-admin 50250, admin 50251); it is removed in the Goal 3 UI pass';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL G5' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- G6 nothing left -------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other))
       AND (@rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid))
       AND ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'BUILD_SOURCE'), N'~') = ISNULL(@bs_before, N'~')
        PRINT 'OK   G6 the rollback left nothing behind; BUILD_SOURCE is as it was';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL G6 rows of the test were left behind, or BUILD_SOURCE changed'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_gold_admin RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_gold_admin error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_gold_admin RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
