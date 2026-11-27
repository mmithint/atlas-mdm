/* =====================================================================
   t_apply_approved.sql      Final approval and the apply step, on the data engineer's seed (PLAN_3.0/03 sections 3.2
                             "Tests run on the seed", 4.3, 4.4, 5, 6.1; decisions D-31, D-60, D-90, D-93, D-95)
   Objects: app.usp_request_decide (final stage), app.approved_change / _value and their append-only triggers,
            app.usp_request_apply_approved, app.usp_request_apply_approved_batch, app.usp_request_bulk_decide (needs_apply),
            app.fn_gold_source (BUILD_SOURCE).
   Rewritten for the seed in Goal 3 (MIG-9; the fixture mode, the build stand-in and the synthetic mirror are gone, D-92).
   Runs on the seed: ONE TRANSACTION ROLLED BACK for A1 to A7; it never writes the data engineer's schemas (F-15); it finds
   its heaters at run time (no fixed ids); it prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   value, a name, a class or an equipment number (hard rule 3). Synthetic people (@example.test) exist only inside the
   rolled-back transactions. BUILD_SOURCE is set to NONE inside the transaction (an app setting; rolled back), so the
   waiting state is tested whatever the stored value is.
   A8 (append-only) needs one short transaction per refused statement, each rolled back: an error raised in a trigger
   ends the caller's transaction, so the four refusals cannot share the main one.
   Final line: `t_apply_approved RESULT: ...`

   A1  the accountable approval writes app.approved_change in the same transaction: the request's target, old value (the
       golden value at creation), new value, approver, time; needs_apply = 1; the event says so. The responsible approval
       writes nothing and answers needs_apply = 0
   A2  apply while BUILD_SOURCE = NONE (no build connected, D-60, D-90): outcome WAITING, new status APPROVED, no sync
       status, no build run, a message; nothing written (no event, no APPLY_FAILED, last_build_run_id and closed_at_utc
       untouched); the request stays APPROVED
   A3  refusals of the apply: blank actor 50180, unknown request 50181, a request that is not APPROVED 50182 (nothing written)
   A4  a class addition (K: target): approved_change has class_name = new_value = the class, old_value NULL (H-05, 03
       section 6.1); apply -> WAITING
   A5  a class replacement (R: target, REPLACE_CLASS, D-75): old_value = the class replaced, class_name = new_value = the
       new class (03 section 6.1); apply -> WAITING
   A6  bulk approve returns needs_apply 0 then 1; the batch with budget 0 -> DEFERRED (still APPROVED); with a budget ->
       WAITING per request (still APPROVED, no APPLY_FAILED); a non-number in the list -> SKIPPED; an empty list -> 50186
   A7  BUILD_SOURCE = DE inside an open transaction: while his build procedure does not exist the request still waits
       (WAITING); once it exists the call is refused (50185) and his build is never called inside a transaction
   A8  append-only: UPDATE and DELETE of app.approved_change and of app.approved_change_value are refused (50901), rows kept
   A9  the rollbacks left nothing behind; BUILD_SOURCE is as it was
   Dropped with the build stand-in (D-92): apply -> APPLIED / ATLAS_ONLY / STALE / NOT_ELIGIBLE and the value in gold. The
   mapping of his answers is tested with typed-in inputs in t_cutover_reads R3 (app.fn_apply_outcome_status).
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_apply_approved wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_request_apply_approved', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_apply_approved_batch', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_request_bulk_decide', N'P') IS NULL OR OBJECT_ID(N'app.approved_change', N'U') IS NULL
   OR OBJECT_ID(N'app.tr_approved_change_append_only', N'TR') IS NULL OR OBJECT_ID(N'app.tr_approved_change_value_append_only', N'TR') IS NULL
   OR OBJECT_ID(N'app.fn_gold_source', N'IF') IS NULL OR OBJECT_ID(N'app.vw_equipment_search', N'V') IS NULL
BEGIN
    PRINT 'FAIL t_apply_approved run the cutover and MIG-9 object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @zero bit = 0, @line nvarchar(4000);
DECLARE @aid int, @aid2 int, @r1 bigint, @r4 bigint, @r5 bigint, @r9a bigint, @r9b bigint, @gone bigint, @rk bigint;
DECLARE @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @ns nvarchar(24), @na bit;
DECLARE @a_out nvarchar(16), @a_sync nvarchar(12), @a_ns nvarchar(24), @a_run int, @a_msg nvarchar(400);
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_apply_approved', @approve nvarchar(10) = N'APPROVE';
DECLARE @code nvarchar(200), @code_a nvarchar(200), @code_b nvarchar(200), @nv nvarchar(400), @nnull nvarchar(400) = NULL, @blank nvarchar(256) = N' ';
DECLARE @cls_add nvarchar(20), @cls_old nvarchar(20), @cls_new nvarchar(20), @oldv nvarchar(400);
DECLARE @u_admin nvarchar(256) = N'ta.admin@example.test', @u_other nvarchar(256) = N'ta.other@example.test';
DECLARE @bs_before nvarchar(400), @bs_row bit = 0, @proc nvarchar(128), @list nvarchar(200), @b0 int = 0, @b120 int = 120, @emptylist nvarchar(10) = N'';
DECLARE @k int, @kept int, @emsg nvarchar(2048);
DECLARE @bulk TABLE (request_id bigint NULL, request_ref nvarchar(12) NULL, outcome nvarchar(10) NULL, new_status nvarchar(24) NULL, needs_apply bit NULL, reason nvarchar(400) NULL);
DECLARE @batch TABLE (request_id bigint NULL, request_ref nvarchar(12) NULL, outcome nvarchar(16) NULL, sync_status nvarchar(12) NULL, new_status nvarchar(24) NULL,
                      build_run_id int NULL, message nvarchar(400) NULL);

SELECT @bs_before = s.setting_value, @bs_row = 1 FROM app.app_setting AS s WHERE s.setting_key = N'BUILD_SOURCE';

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a2101', @u_admin, N'TA admin', 1, N'test:t_apply_approved'),
        (N'00000000-0000-4000-8000-0000000a2102', @u_other, N'TA other', 1, N'test:t_apply_approved');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TA admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* waiting for gold, whatever is stored (rolled back) */
    UPDATE app.app_setting SET setting_value = N'NONE' WHERE setting_key = N'BUILD_SOURCE';
    PRINT 'INFO BUILD_SOURCE stored: ' + ISNULL(@bs_before, N'(missing = NONE)') + '; set to NONE inside the transaction';

    /* two seed heaters without open requests: the first offers F:MANUFACTURER, the second two free-text header fields */
    SELECT TOP (1) @aid = s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t
                  WHERE t.target_code = N'F:MANUFACTURER' AND ISNULL(t.is_ambiguous, 0) = 0)
    ORDER BY s.atlas_equipment_id;
    SELECT TOP (1) @aid2 = s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0 AND s.atlas_equipment_id <> ISNULL(@aid, 0)
      AND (SELECT COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t
           WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
             AND ISNULL(t.is_admin_only, 0) = 0 AND ISNULL(t.is_key_field, 0) = 0 AND ISNULL(t.is_ambiguous, 0) = 0
             AND ISNULL(t.max_length, 40) >= 12) >= 2
    ORDER BY s.atlas_equipment_id;
    SET @line = CASE WHEN @aid IS NULL THEN N'none' ELSE N'found' END + N' / ' + CASE WHEN @aid2 IS NULL THEN N'none' ELSE N'found' END;
    PRINT 'INFO seed heaters without open requests (F:MANUFACTURER / two free-text fields): ' + @line;

    /* ---- A1 the contract row at final approval ------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A1 no seed heater without open requests offers F:MANUFACTURER (A2, A4, A5, A7, A8 are skipped too)';
    END
    ELSE
    BEGIN
        SELECT @code = N'F:MANUFACTURER', @nv = N'SYN TA A1';
        SET @oldv = (SELECT v.current_value FROM app.vw_target_value AS v
                     WHERE v.entity_type = N'EQUIPMENT' AND v.atlas_entity_id = @aid AND v.target_table = N'equipment' AND v.column_name = N'manufacturer');
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @r1 OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'PENDING_ACCOUNTABLE' OR ISNULL(@na, 1) <> 0 OR EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r1)
            SET @txt += N' the responsible approval gave ' + ISNULL(@ns, N'NULL') + N' / needs_apply ' + ISNULL(CAST(@na AS nvarchar(2)), N'NULL') + N' or wrote a contract row;';
        EXEC app.usp_request_decide @request_id = @r1, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' OR ISNULL(@na, 0) <> 1
            SET @txt += N' the final approval gave ' + ISNULL(@ns, N'NULL') + N' / needs_apply ' + ISNULL(CAST(@na AS nvarchar(2)), N'NULL') + N';';
        IF NOT EXISTS (SELECT 1 FROM app.approved_change AS a JOIN app.change_request AS r ON r.request_id = a.change_request_id
                       WHERE a.change_request_id = @r1 AND a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = @aid AND a.target_table = N'equipment'
                         AND a.column_name = N'manufacturer' AND a.class_name IS NULL AND a.characteristic_name IS NULL AND a.change_action = N'SET'
                         AND ISNULL(a.old_value, N'~') = ISNULL(r.old_value, N'~') AND ISNULL(a.old_value, N'~') = ISNULL(@oldv, N'~')
                         AND a.new_value = @nv AND a.approved_by = @u_admin
                         AND a.approved_at_utc = r.approved_at_utc AND r.approved_at_utc IS NOT NULL)
            SET @txt += N' the app.approved_change row is missing or wrong;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @r1 AND event_type = N'ACCOUNTABLE_APPROVED'
                       AND JSON_VALUE(event_details_json, '$.approved_change_written') = N'true')
            SET @txt += N' the ACCOUNTABLE_APPROVED event does not record the contract row;';
        IF @txt = N'' PRINT 'OK   A1 the final approval writes app.approved_change (target, golden old value, new value, approver, time), needs_apply = 1; the first stage writes none';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A1' + @txt; END
    END

    /* ---- A2 apply while no build is connected -------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @r1 IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPROVED')
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A2 no APPROVED request from A1';
    END
    ELSE
    BEGIN
        IF EXISTS (SELECT 1 FROM app.fn_gold_source() AS g WHERE g.build_procedure IS NOT NULL) SET @txt += N' a build is named while BUILD_SOURCE = NONE;';
        SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @r1;
        EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_admin, @emit_result = @zero,
             @o_outcome = @a_out OUTPUT, @o_sync_status = @a_sync OUTPUT, @o_new_status = @a_ns OUTPUT, @o_build_run_id = @a_run OUTPUT, @o_message = @a_msg OUTPUT;
        IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' OR @a_sync IS NOT NULL OR @a_run IS NOT NULL OR @a_msg IS NULL
            SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N' / ' + ISNULL(@a_ns, N'NULL') + N' / sync ' + ISNULL(@a_sync, N'NULL')
                      + N' / run ' + ISNULL(CAST(@a_run AS nvarchar(12)), N'NULL') + N';';
        IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @r1) SET @txt += N' an event was written;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPROVED' AND last_build_run_id IS NULL AND closed_at_utc IS NULL)
            SET @txt += N' the request is no longer APPROVED and open, or has a build run;';
        IF @txt = N'' PRINT 'OK   A2 BUILD_SOURCE = NONE: apply -> WAITING (APPROVED, no sync status, no build run, a message); nothing written; still APPROVED';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A2' + @txt; END
    END

    /* ---- A3 refusals of the apply ---------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @gone = ISNULL((SELECT MAX(request_id) FROM app.change_request), 0) + 1000;
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_apply_approved @request_id = @gone, @actor = @blank, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50180 SET @txt += N' a blank actor gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_request_apply_approved @request_id = @gone, @actor = @u_admin, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50181 SET @txt += N' an unknown request gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @aid2 IS NULL
        SET @line = N' (50182 not tried: no second heater)';
    ELSE
    BEGIN
        SET @line = N'';
        SELECT TOP (1) @code_a = t.target_code
        FROM app.fn_request_targets(N'EQUIPMENT', @aid2) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND ISNULL(t.is_admin_only, 0) = 0 AND ISNULL(t.is_key_field, 0) = 0 AND ISNULL(t.is_ambiguous, 0) = 0 AND ISNULL(t.max_length, 40) >= 12
        ORDER BY t.target_code;
        SELECT TOP (1) @code_b = t.target_code
        FROM app.fn_request_targets(N'EQUIPMENT', @aid2) AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND ISNULL(t.is_admin_only, 0) = 0 AND ISNULL(t.is_key_field, 0) = 0 AND ISNULL(t.is_ambiguous, 0) = 0 AND ISNULL(t.max_length, 40) >= 12
          AND t.target_code > @code_a
        ORDER BY t.target_code;
        SET @nv = N'SYN TA A6 1';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid2, @target_code = @code_a, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @r9a OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @r9a;
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_apply_approved @request_id = @r9a, @actor = @u_admin, @emit_result = @zero; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50182 SET @txt += N' a pending request gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @r9a) SET @txt += N' the refused apply wrote an event;';
    END
    IF @txt = N'' PRINT 'OK   A3 apply refusals: blank actor 50180, unknown request 50181, a request not yet APPROVED 50182 (nothing written)' + @line;
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A3' + @txt; END

    /* ---- A4 class addition ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NOT NULL
        SELECT TOP (1) @code = t.target_code, @cls_add = t.class_name
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL AND ISNULL(t.is_ambiguous, 0) = 0
        ORDER BY t.target_code;
    IF @cls_add IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A4 the seed heater offers no class to add (K: target)';
    END
    ELSE
    BEGIN
        SET @err = 0;
        BEGIN TRY
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nnull,
                 @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @r4 OUTPUT, @o_request_ref = @ref OUTPUT,
                 @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            EXEC app.usp_request_decide @request_id = @r4, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
            EXEC app.usp_request_decide @request_id = @r4, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
            EXEC app.usp_request_apply_approved @request_id = @r4, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 SET @txt += N' create / approve / apply refused with ' + CAST(@err AS nvarchar(12)) + N';';
        ELSE
        BEGIN
            IF NOT EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r4 AND target_table = N'equipment_class' AND change_action = N'ADD_CLASS'
                           AND class_name = @cls_add AND new_value = @cls_add AND old_value IS NULL AND column_name IS NULL AND atlas_entity_id = @aid)
                SET @txt += N' the contract row is not class_name = new_value = the class, old_value NULL;';
            IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N';';
        END
        IF @txt = N'' PRINT 'OK   A4 a class addition: class_name = new_value = the class, old_value NULL (H-05); apply -> WAITING';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A4' + @txt; END
    END

    /* ---- A5 class replacement --------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @code = NULL;
    IF @aid IS NOT NULL
    BEGIN
        SELECT TOP (1) @code = t.target_code, @cls_old = t.class_name
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_kind = N'R' AND t.class_name IS NOT NULL
        ORDER BY t.target_code;
        SELECT TOP (1) @cls_new = t.class_name
        FROM app.fn_request_targets(N'EQUIPMENT', @aid) AS t
        WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL
        ORDER BY CASE WHEN t.class_name = @cls_add THEN 1 ELSE 0 END, t.target_code;
    END
    IF @code IS NULL OR @cls_new IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A5 the seed heater offers no class replacement (R: target) or no other class of its type';
    END
    ELSE
    BEGIN
        SET @err = 0;
        BEGIN TRY
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @cls_new,
                 @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @r5 OUTPUT, @o_request_ref = @ref OUTPUT,
                 @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err = 50121
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP A5 the seed''s class list refused the replacement value (50121): no replacement to approve';
        END
        ELSE
        BEGIN
            IF @err = 0
            BEGIN
                BEGIN TRY
                    EXEC app.usp_request_decide @request_id = @r5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
                    EXEC app.usp_request_decide @request_id = @r5, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
                    EXEC app.usp_request_apply_approved @request_id = @r5, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
                END TRY
                BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            END
            IF @err <> 0 SET @txt += N' create / approve / apply refused with ' + CAST(@err AS nvarchar(12)) + N';';
            ELSE
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @r5 AND target_table = N'equipment_class' AND change_action = N'REPLACE_CLASS'
                               AND old_value = @cls_old AND class_name = @cls_new AND new_value = @cls_new AND atlas_entity_id = @aid)
                    SET @txt += N' the contract row is not old_value = the class replaced, class_name = new_value = the new class;';
                IF ISNULL(@a_out, N'') <> N'WAITING' OR ISNULL(@a_ns, N'') <> N'APPROVED' SET @txt += N' apply gave ' + ISNULL(@a_out, N'NULL') + N';';
            END
            IF @txt = N'' PRINT 'OK   A5 a class replacement: old_value = the class replaced, class_name = new_value = the new class (REPLACE_CLASS); apply -> WAITING';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL A5' + @txt; END
        END
    END

    /* ---- A6 bulk approve and the batch ------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @r9a IS NULL OR @code_b IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A6 no second seed heater with two free-text header fields';
    END
    ELSE
    BEGIN
        SET @nv = N'SYN TA A6 2';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid2, @target_code = @code_b, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @r9b OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        SET @list = CAST(@r9a AS nvarchar(20)) + N',' + CAST(@r9b AS nvarchar(20));
        INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_admin, @decision = @approve;
        IF (SELECT COUNT(*) FROM @bulk WHERE outcome = N'DECIDED' AND new_status = N'PENDING_ACCOUNTABLE' AND needs_apply = 0) <> 2
            SET @txt += N' the first-stage bulk did not give two decisions with needs_apply 0;';
        DELETE FROM @bulk;
        INSERT INTO @bulk EXEC app.usp_request_bulk_decide @request_ids = @list, @actor_email = @u_admin, @decision = @approve;
        IF (SELECT COUNT(*) FROM @bulk WHERE outcome = N'DECIDED' AND new_status = N'APPROVED' AND needs_apply = 1) <> 2
            SET @txt += N' the final bulk did not return needs_apply = 1 for both;';
        INSERT INTO @batch EXEC app.usp_request_apply_approved_batch @request_ids = @list, @actor = @u_admin, @budget_seconds = @b0;
        IF (SELECT COUNT(*) FROM @batch WHERE outcome = N'DEFERRED' AND new_status = N'APPROVED') <> 2
            SET @txt += N' budget 0 did not defer both;';
        DELETE FROM @batch;
        SET @list = @list + N',abc';
        INSERT INTO @batch EXEC app.usp_request_apply_approved_batch @request_ids = @list, @actor = @u_admin, @budget_seconds = @b120;
        IF (SELECT COUNT(*) FROM @batch WHERE outcome = N'WAITING' AND new_status = N'APPROVED' AND build_run_id IS NULL AND request_id IN (@r9a, @r9b)) <> 2
            SET @txt += N' the batch did not answer WAITING for both;';
        IF (SELECT COUNT(*) FROM @batch WHERE outcome = N'SKIPPED' AND request_id IS NULL) <> 1
            SET @txt += N' the non-number was not SKIPPED;';
        IF (SELECT COUNT(*) FROM app.change_request WHERE request_id IN (@r9a, @r9b) AND request_status = N'APPROVED') <> 2
           OR EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id IN (@r9a, @r9b) AND event_type = N'APPLY_FAILED')
            SET @txt += N' a request left APPROVED or got APPLY_FAILED;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_apply_approved_batch @request_ids = @emptylist, @actor = @u_admin; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50186 SET @txt += N' an empty list gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   A6 bulk approve: needs_apply 0 then 1; batch budget 0 -> DEFERRED, with a budget -> WAITING (still APPROVED, no APPLY_FAILED); a non-number SKIPPED; empty list 50186';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A6' + @txt; END
    END

    /* ---- A7 BUILD_SOURCE = DE inside an open transaction ---------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @r1 IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A7 no APPROVED request from A1';
    END
    ELSE
    BEGIN
        IF @bs_row = 1 UPDATE app.app_setting SET setting_value = N'DE' WHERE setting_key = N'BUILD_SOURCE';
        ELSE INSERT INTO app.app_setting (setting_key, setting_value, description) VALUES (N'BUILD_SOURCE', N'DE', N'test:t_apply_approved');
        SET @proc = (SELECT g.build_procedure FROM app.fn_gold_source() AS g);
        SELECT @n = COUNT(*) FROM app.change_request_event WHERE request_id = @r1;
        SELECT @err = 0, @a_out = NULL, @a_ns = NULL;
        BEGIN TRY
            EXEC app.usp_request_apply_approved @request_id = @r1, @actor = @u_admin, @emit_result = @zero, @o_outcome = @a_out OUTPUT, @o_new_status = @a_ns OUTPUT;
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @bs_row = 1 UPDATE app.app_setting SET setting_value = N'NONE' WHERE setting_key = N'BUILD_SOURCE';
        ELSE DELETE FROM app.app_setting WHERE setting_key = N'BUILD_SOURCE';
        IF @proc IS NULL AND (@err <> 0 OR ISNULL(@a_out, N'') <> N'WAITING')
            SET @txt += N' his build does not exist, yet apply gave ' + ISNULL(@a_out, N'NULL') + N' / error ' + CAST(@err AS nvarchar(12)) + N';';
        IF @proc IS NOT NULL AND @err <> 50185
            SET @txt += N' his build exists and apply inside a transaction gave ' + CAST(@err AS nvarchar(12)) + N', expected 50185;';
        IF @n <> (SELECT COUNT(*) FROM app.change_request_event WHERE request_id = @r1)
           OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @r1 AND request_status = N'APPROVED')
            SET @txt += N' the request changed;';
        SET @line = CASE WHEN @proc IS NULL THEN N'his build procedure does not exist yet: still WAITING' ELSE N'his build exists: refused with 50185, not called' END;
        IF @txt = N'' PRINT 'OK   A7 BUILD_SOURCE = DE inside an open transaction: ' + @line + '; the request stays APPROVED';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A7' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- A8 append-only: four refusals, each in its own rolled-back transaction --------------------------------------------
       Each transaction makes one approved request on the seed heater (so app.approved_change has its row), adds one
       app.approved_change_value row, tries one forbidden statement, notes the error and whether both rows are still there,
       and rolls back whatever state the trigger left. */
    SET @checks += 1; SET @txt = N'';
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP A8 no seed heater (see A1)';
    END
    ELSE
    BEGIN
        SELECT @k = 1, @code = N'F:MANUFACTURER', @nv = N'SYN TA A8';
        WHILE @k <= 4
        BEGIN
            SELECT @err = 0, @kept = NULL, @rk = NULL;
            BEGIN TRY
                BEGIN TRANSACTION;
                INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
                VALUES (N'00000000-0000-4000-8000-0000000a2101', @u_admin, N'TA admin', 1, N'test:t_apply_approved');
                INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
                VALUES (N'USER', @u_admin, N'TA admin', N'Admin', N'ALL_ORCM', NULL, 1);
                EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
                     @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @rk OUTPUT, @o_request_ref = @ref OUTPUT,
                     @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
                EXEC app.usp_request_decide @request_id = @rk, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
                EXEC app.usp_request_decide @request_id = @rk, @actor_email = @u_admin, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
                INSERT INTO app.approved_change_value (change_request_id, seq, target_table, column_name, class_name, characteristic_name, change_action, new_value)
                VALUES (@rk, 1, N'equipment', N'manufacturer', NULL, NULL, N'SET', @nv);
                BEGIN TRY
                    IF @k = 1 UPDATE app.approved_change SET new_value = N'TAMPERED' WHERE change_request_id = @rk;
                    IF @k = 2 DELETE FROM app.approved_change_value WHERE change_request_id = @rk;
                    IF @k = 3 UPDATE app.approved_change_value SET new_value = N'TAMPERED' WHERE change_request_id = @rk;
                    IF @k = 4 DELETE FROM app.approved_change WHERE change_request_id = @rk;
                END TRY
                BEGIN CATCH
                    SET @err = ERROR_NUMBER();
                END CATCH;
                IF XACT_STATE() = 1
                    SELECT @kept = (SELECT COUNT(*) FROM app.approved_change WHERE change_request_id = @rk AND new_value = @nv)
                                 + (SELECT COUNT(*) FROM app.approved_change_value WHERE change_request_id = @rk AND new_value = @nv);
                IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            END TRY
            BEGIN CATCH
                IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
                IF @err = 0 SET @err = ERROR_NUMBER();
            END CATCH;
            IF @err <> 50901 OR (@kept IS NOT NULL AND @kept <> 2)
                SET @txt += N' statement ' + CAST(@k AS nvarchar(2)) + N' gave ' + CAST(@err AS nvarchar(12)) + N', rows kept ' + ISNULL(CAST(@kept AS nvarchar(3)), N'(transaction ended)') + N';';
            SET @k += 1;
        END
        IF @txt = N'' PRINT 'OK   A8 app.approved_change and app.approved_change_value refuse UPDATE and DELETE (50901); rows unchanged';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL A8' + @txt; END
    END

    /* ---- A9 nothing left --------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other))
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id IN (ISNULL(@r1, 0), ISNULL(@r4, 0), ISNULL(@r5, 0), ISNULL(@r9a, 0), ISNULL(@r9b, 0), ISNULL(@rk, 0)))
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE reason = @why)
       AND ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'BUILD_SOURCE'), N'~') = ISNULL(@bs_before, N'~')
        PRINT 'OK   A9 the rollbacks left nothing behind; BUILD_SOURCE is as it was';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL A9 rows of the test were left behind, or BUILD_SOURCE changed'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_apply_approved RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_apply_approved error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_apply_approved RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
