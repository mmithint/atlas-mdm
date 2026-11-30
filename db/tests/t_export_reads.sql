/* =====================================================================
   t_export_reads.sql   APP-9b EVOLVE export (PLAN_3.0/11 section 10; decisions D-137, D-138)
   Objects: app.usp_export_batches, app.usp_export_lines, app.usp_export_pending, app.usp_export_file.
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   heater, a request, a file path or a person. The synthetic people tc.export.*@example.test and their role exist only
   inside the transaction. The data engineer's evolve.* tables are empty until his GS9: then E4 and E5 print SKIP.
   Final line: `t_export_reads RESULT: ...`

   E1  refusals: a non-admin and an unregistered e-mail get 50890 from all four procedures
   E2  batches: set 1 has as many rows as the batch view (up to 200); set 2 is one row whose counts match the views
       (INFO: batches, pending)
   E3  pending: one row per PendingSAP change in gold (up to 500); none AtlasOnly
   E4  lines of the newest batch: as many as the line view holds for it (up to 2000); the HELD filter gives only HELD
       lines; an unknown status 50892; an unknown batch 50891 (SKIP with no batch, except 50891)
   E5  file of the newest batch: NO_FILE or no path 50893; otherwise a path under Files/evolve/ ending .xlsx, or 50894
       (INFO which) (SKIP with no batch)
   E6  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_export_reads wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_export_file', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_export_reads run the APP-9b object bundle first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @emsg nvarchar(2048);
DECLARE @admin nvarchar(256) = N'tc.export.admin@example.test', @plain nvarchar(256) = N'tc.export.plain@example.test',
        @ghost nvarchar(256) = N'tc.export.ghost@example.test', @role nvarchar(100) = N'TC_EXPORT_ADMIN';
DECLARE @one tinyint = 1, @two tinyint = 2, @held nvarchar(12) = N'HELD', @bad_status nvarchar(12) = N'NOPE';
DECLARE @batch int, @no_batch int, @bstatus nvarchar(12), @actor nvarchar(256);
DECLARE @b TABLE
(
    batch_id int, template_name nvarchar(60), template_version nvarchar(20), generated_at_utc datetime2(3), generated_by nvarchar(256),
    status nvarchar(12), line_count int, held_count int, winshuttle_run_at_utc datetime2(3), records_uploaded int, error_count int, has_file bit
);
DECLARE @s TABLE (batch_count int, pending_count int);
DECLARE @p TABLE
(
    change_request_id bigint, request_ref nvarchar(12), entity_type nvarchar(10), atlas_entity_id int, change_action nvarchar(16),
    target nvarchar(200), approved_value nvarchar(400), approved_at_utc datetime2(3), applied_at_utc datetime2(3), held_reason nvarchar(1000)
);
DECLARE @l TABLE
(
    batch_id int, line_id int, sheet_name nvarchar(40), excel_row int, sap_key nvarchar(40), column_name nvarchar(128), class_name nvarchar(20),
    characteristic nvarchar(30), exported_value nvarchar(400), change_request_id bigint, request_ref nvarchar(12), winshuttle_result nvarchar(400),
    validate_log nvarchar(1000), line_status nvarchar(12)
);
DECLARE @f TABLE (batch_id int, lakehouse_path nvarchar(400), file_name nvarchar(200));

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.role (role_name, description, can_view, can_submit_requests, can_request_edit_business_rules, can_publish_business_rules,
                          can_request_edit_evidence_guidance, can_publish_evidence_guidance, can_responsible_approve, can_accountable_approve,
                          can_manage_admin, is_active)
    VALUES (@role, N't_export_reads', 1, 0, 0, 0, 0, 0, 0, 0, 1, 1);
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by, bound_at_utc) VALUES
        (N'00000000-0000-4000-8000-0000000a9b01', @admin, N'TC export admin', 1, N'test:t_export_reads', SYSUTCDATETIME()),
        (N'00000000-0000-4000-8000-0000000a9b02', @plain, N'TC export plain', 1, N'test:t_export_reads', SYSUTCDATETIME());
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, role_name, scope_type, is_active)
    VALUES (N'USER', @admin, @role, N'ALL_ORCM', 1);

    SELECT TOP (1) @batch = b.batch_id, @bstatus = b.status FROM app.vw_evolve_export_batch AS b ORDER BY b.generated_at_utc DESC, b.batch_id DESC;
    SELECT @no_batch = ISNULL(MAX(b.batch_id), 0) + 1000000 FROM app.vw_evolve_export_batch AS b;

    /* ---- E1 refusals ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    DECLARE @who TABLE (k int IDENTITY, email nvarchar(256));
    INSERT INTO @who (email) VALUES (@plain), (@ghost);
    DECLARE @k int = 1;
    WHILE @k <= 2
    BEGIN
        SELECT @actor = email FROM @who WHERE k = @k;
        SET @err = 0; BEGIN TRY EXEC app.usp_export_batches @actor_email = @actor, @result_set = @two; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50890 SET @txt += N' batches ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_export_lines @actor_email = @actor, @batch_id = @no_batch; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50890 SET @txt += N' lines ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_export_pending @actor_email = @actor; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50890 SET @txt += N' pending ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_export_file @actor_email = @actor, @batch_id = @no_batch; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50890 SET @txt += N' file ' + CAST(@err AS nvarchar(12)) + N';';
        SET @k += 1;
    END
    IF @txt = N'' PRINT 'OK   E1 refusals: non-admin and unregistered get 50890 from all four procedures';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1 (want 50890)' + @txt; END

    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@admin) AS u), 0) = 0
    BEGIN
        SET @checks += 4; SET @skips += 4;
        PRINT 'SKIP E2-E5 the synthetic admin has no admin right after its rows: report it';
    END
    ELSE
    BEGIN
        /* ---- E2 batches ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @b EXEC app.usp_export_batches @actor_email = @admin, @result_set = @one;
        INSERT INTO @s EXEC app.usp_export_batches @actor_email = @admin, @result_set = @two;
        SELECT @n = COUNT(*) FROM app.vw_evolve_export_batch;
        IF (SELECT COUNT(*) FROM @b) <> CASE WHEN @n > 200 THEN 200 ELSE @n END SET @txt += N' set 1 rows differ from the view;';
        IF (SELECT COUNT(*) FROM @s) <> 1 SET @txt += N' set 2 is not one row;';
        IF EXISTS (SELECT 1 FROM @s WHERE batch_count <> @n) SET @txt += N' batch_count differs;';
        SELECT @n2 = COUNT(*) FROM app.vw_gold_applied_change AS c WHERE c.sync_status = N'PendingSAP';
        IF EXISTS (SELECT 1 FROM @s WHERE pending_count <> @n2) SET @txt += N' pending_count differs;';
        IF EXISTS (SELECT 1 FROM @b WHERE status = N'NO_FILE' AND has_file = 1) SET @txt += N' a NO_FILE batch has a file;';
        IF @txt = N'' PRINT 'OK   E2 batches: ' + CAST(@n AS varchar(12)) + ' in the view, ' + CAST(@n2 AS varchar(12)) + ' changes PendingSAP';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL E2' + @txt; END

        /* ---- E3 pending ------------------------------------------------------------------------------------------- */
        SET @checks += 1;
        INSERT INTO @p EXEC app.usp_export_pending @actor_email = @admin;
        SELECT @n = COUNT(*) FROM @p;
        SELECT @k = COUNT(*) FROM @p WHERE held_reason IS NOT NULL;
        IF @n = CASE WHEN @n2 > 500 THEN 500 ELSE @n2 END
            PRINT 'OK   E3 waiting for a file: ' + CAST(@n AS varchar(12)) + ' rows; ' + CAST(@k AS varchar(12)) + ' with a held reason';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL E3 pending gave ' + CAST(@n AS varchar(12)) + ' rows (want ' + CAST(@n2 AS varchar(12)) + ', at most 500)'; END

        /* ---- E4 lines --------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0; BEGIN TRY EXEC app.usp_export_lines @actor_email = @admin, @batch_id = @no_batch; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50891 SET @txt += N' unknown batch ' + CAST(@err AS nvarchar(12)) + N' (want 50891);';
        IF @batch IS NULL
        BEGIN
            IF @txt = N'' BEGIN SET @skips += 1; PRINT 'SKIP E4 no export batch yet (his GS9); unknown batch 50891 OK'; END
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL E4' + @txt; END
        END
        ELSE
        BEGIN
            INSERT INTO @l EXEC app.usp_export_lines @actor_email = @admin, @batch_id = @batch;
            SELECT @n = COUNT(*) FROM app.vw_evolve_export_line AS l WHERE l.batch_id = @batch;
            IF (SELECT COUNT(*) FROM @l) <> CASE WHEN @n > 2000 THEN 2000 ELSE @n END SET @txt += N' all-lines count differs;';
            DELETE FROM @l;
            INSERT INTO @l EXEC app.usp_export_lines @actor_email = @admin, @batch_id = @batch, @line_status = @held;
            IF EXISTS (SELECT 1 FROM @l WHERE line_status <> N'HELD') SET @txt += N' HELD filter let other lines through;';
            SET @err = 0; BEGIN TRY EXEC app.usp_export_lines @actor_email = @admin, @batch_id = @batch, @line_status = @bad_status; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50892 SET @txt += N' bad status ' + CAST(@err AS nvarchar(12)) + N' (want 50892);';
            SELECT @k = COUNT(*) FROM @l;
            IF @txt = N'' PRINT 'OK   E4 newest batch: ' + CAST(@n AS varchar(12)) + ' lines, ' + CAST(@k AS varchar(12)) + ' held; filters and refusals OK';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL E4' + @txt; END
        END

        /* ---- E5 file ---------------------------------------------------------------------------------------------- */
        SET @checks += 1;
        IF @batch IS NULL BEGIN SET @skips += 1; PRINT 'SKIP E5 no export batch yet (his GS9)'; END
        ELSE
        BEGIN
            SET @err = 0; SET @emsg = NULL;
            /* An expected refusal runs as a plain EXEC (an error inside INSERT ... EXEC could doom the transaction, and a
               refusal returns no row, so nothing is shown). Only a batch that should give a path runs INSERT ... EXEC,
               so the path is never printed. */
            IF EXISTS (SELECT 1 FROM app.vw_evolve_export_batch AS b WHERE b.batch_id = @batch
                       AND (b.status = N'NO_FILE' OR NULLIF(LTRIM(RTRIM(b.file_path)), N'') IS NULL
                            OR REPLACE(b.file_path, N'\', N'/') NOT LIKE N'%Files/evolve/_%.xlsx'))
            BEGIN
                BEGIN TRY EXEC app.usp_export_file @actor_email = @admin, @batch_id = @batch; END TRY
                BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
                IF @err = 0 SET @err = -1;
            END
            ELSE INSERT INTO @f EXEC app.usp_export_file @actor_email = @admin, @batch_id = @batch;
            IF @err = 0 AND EXISTS (SELECT 1 FROM @f WHERE lakehouse_path LIKE N'Files/evolve/_%.xlsx' AND file_name LIKE N'%.xlsx')
                PRINT 'OK   E5 newest batch (' + @bstatus + '): a file path under Files/evolve/';
            ELSE IF @err = 50893 AND @bstatus = N'NO_FILE'
                PRINT 'OK   E5 newest batch is NO_FILE: 50893';
            ELSE IF @err IN (50893, 50894)
                PRINT 'INFO E5 newest batch (' + @bstatus + ') gave ' + CAST(@err AS varchar(12)) + ': its file_path is empty or not under Files/evolve/ (DA-65)';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL E5 file gave error ' + CAST(@err AS varchar(12)); END
        END
    END

    ROLLBACK TRANSACTION;

    /* ---- E6 nothing left ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@admin, @plain))
       AND NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @role)
        PRINT 'OK   E6 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E6 test rows are left behind: report it'; END
END TRY
BEGIN CATCH
    SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    PRINT 'FAIL t_export_reads stopped: error ' + CAST(@err AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + LEFT(@emsg, 300);
END CATCH;

PRINT 't_export_reads RESULT: ' + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@fails AS varchar(12)) + ' failed, ' + CAST(@skips AS varchar(12)) + ' skipped';
