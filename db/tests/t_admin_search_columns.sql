/* =====================================================================
   t_admin_search_columns.sql  APP-9a: Equipment search columns by role (PLAN_3.0/11 SRCH-10, ADM-10; PLAN_3.0/09 section
                               3.11; decision D-73)
   Objects: app.usp_admin_search_columns, app.usp_admin_search_columns_save, app.usp_search_default_columns.
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts.
   Synthetic people (@example.test) and the roles TS_ROLE_A, TS_ROLE_B, TS_ADMIN exist only inside the transaction; the
   existing mapping rows are removed inside the transaction (rolled back) so the results are known.
   Final line: `t_admin_search_columns RESULT: ...`

   S1  who: a non-admin gets 50400 from the read and the save
   S2  save: unknown role 50461; not a JSON array, a repeated name, an unknown column 50460; a good list stores
       positions 1..n and one SEARCH_COLUMNS CREATE audit row; saving the same list again adds no audit row; an empty list
       removes the mapping (DELETE audit row)
   S3  combined roles: a person with roles A and B sees every mapped column once at its smallest position, in order;
       an unregistered e-mail sees nothing
   S4  GeneralViewer: its mapping applies to every registered person, also one without other roles
   S5  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_admin_search_columns wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.role_search_column', N'U') IS NULL OR OBJECT_ID(N'app.usp_search_default_columns', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_admin_search_columns run the APP-9a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0;
DECLARE @u_admin nvarchar(256) = N'ts.admin@example.test', @u_ab nvarchar(256) = N'ts.ab@example.test', @u_plain nvarchar(256) = N'ts.plain@example.test',
        @u_ghost nvarchar(256) = N'ts.ghost@example.test';
DECLARE @ra nvarchar(64) = N'TS_ROLE_A', @rb nvarchar(64) = N'TS_ROLE_B', @radm nvarchar(64) = N'TS_ADMIN', @gv nvarchar(64) = N'GeneralViewer', @no_role nvarchar(64) = N'TS_NO_SUCH_ROLE';
DECLARE @j_a nvarchar(4000) = N'["manufacturer_serial_number","manufacturer"]',
        @j_b nvarchar(4000) = N'["manufacturer","equipment_description","model_number"]',
        @j_gv nvarchar(4000) = N'["equipment_tag_number"]',
        @j_obj nvarchar(4000) = N'{"a":1}', @j_dup nvarchar(4000) = N'["manufacturer","manufacturer"]',
        @j_bad nvarchar(4000) = N'["no_such_column"]', @j_empty nvarchar(4000) = N'[]';
DECLARE @got TABLE (column_key nvarchar(64), position smallint);
DECLARE @audit int;

BEGIN TRY
    BEGIN TRANSACTION;

    DELETE FROM app.role_search_column;
    INSERT INTO app.role (role_name, description, can_view, can_submit_requests, can_request_edit_business_rules, can_publish_business_rules,
                          can_request_edit_evidence_guidance, can_publish_evidence_guidance, can_responsible_approve, can_accountable_approve,
                          can_manage_admin, is_active)
    VALUES (@ra, N't_admin_search_columns', 1, 1, 0, 0, 0, 0, 0, 0, 0, 1),
           (@rb, N't_admin_search_columns', 1, 1, 0, 0, 0, 0, 0, 0, 0, 1),
           (@radm, N't_admin_search_columns', 1, 1, 0, 0, 0, 0, 0, 0, 1, 1);
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by, bound_at_utc) VALUES
        (N'00000000-0000-4000-8000-0000000a9301', @u_admin, N'TS admin', 1, N'test:t_admin_search_columns', SYSUTCDATETIME()),
        (N'00000000-0000-4000-8000-0000000a9302', @u_ab, N'TS ab', 1, N'test:t_admin_search_columns', SYSUTCDATETIME()),
        (N'00000000-0000-4000-8000-0000000a9303', @u_plain, N'TS plain', 1, N'test:t_admin_search_columns', SYSUTCDATETIME());
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, role_name, scope_type, is_active) VALUES
        (N'USER', @u_admin, @radm, N'ALL_ORCM', 1), (N'USER', @u_ab, @ra, N'ALL_ORCM', 1), (N'USER', @u_ab, @rb, N'ALL_ORCM', 1);

    /* ---- S1 who -------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns @actor_email = @u_plain; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' read ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns_save @actor_email = @u_plain, @role_name = @ra, @column_keys_json = @j_a, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50400 SET @txt += N' save ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   S1 a non-admin gets 50400 from the read and the save';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S1' + @txt; END

    /* ---- S2 save ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @no_role, @column_keys_json = @j_a, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50461 SET @txt += N' unknown role gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @ra, @column_keys_json = @j_obj, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50460 SET @txt += N' not an array gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @ra, @column_keys_json = @j_dup, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50460 SET @txt += N' a repeated name gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0; BEGIN TRY EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @ra, @column_keys_json = @j_bad, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50460 SET @txt += N' an unknown column gave ' + CAST(@err AS nvarchar(12)) + N';';
    EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @ra, @column_keys_json = @j_a, @emit_result = @zero;
    IF NOT EXISTS (SELECT 1 FROM app.role_search_column WHERE role_name = @ra AND column_key = N'manufacturer_serial_number' AND position = 1)
       OR NOT EXISTS (SELECT 1 FROM app.role_search_column WHERE role_name = @ra AND column_key = N'manufacturer' AND position = 2)
        SET @txt += N' positions are not 1, 2 in list order;';
    SET @audit = (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'SEARCH_COLUMNS');
    IF @audit <> 1 SET @txt += N' ' + CAST(@audit AS nvarchar(12)) + N' audit rows after the first save (expected 1);';
    EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @ra, @column_keys_json = @j_a, @emit_result = @zero;
    IF (SELECT COUNT(*) FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'SEARCH_COLUMNS') <> 1 SET @txt += N' an unchanged save was audited;';
    EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @rb, @column_keys_json = @j_b, @emit_result = @zero;
    EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @radm, @column_keys_json = @j_a, @emit_result = @zero;
    EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @radm, @column_keys_json = @j_empty, @emit_result = @zero;
    IF EXISTS (SELECT 1 FROM app.role_search_column WHERE role_name = @radm) SET @txt += N' an empty list did not remove the mapping;';
    IF NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin AND area = N'SEARCH_COLUMNS' AND action = N'DELETE' AND object_key = @radm)
        SET @txt += N' no DELETE audit row;';
    IF @txt = N'' PRINT 'OK   S2 save: 50461 / 50460 refusals; positions in list order; audited once; unchanged save not audited; empty list removes (DELETE)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S2' + @txt; END

    /* ---- S3 combined roles ---------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @got EXEC app.usp_search_default_columns @actor_email = @u_ab;
    /* A: serial 1, manufacturer 2; B: manufacturer 1, description 2, model 3 -> serial 1, manufacturer 1, description 2, model 3 */
    IF (SELECT COUNT(*) FROM @got) <> 4 SET @txt += N' ' + CAST((SELECT COUNT(*) FROM @got) AS nvarchar(12)) + N' columns (expected 4);';
    IF NOT EXISTS (SELECT 1 FROM @got WHERE column_key = N'manufacturer' AND position = 1) SET @txt += N' manufacturer does not take its smallest position;';
    IF NOT EXISTS (SELECT 1 FROM @got WHERE column_key = N'manufacturer_serial_number' AND position = 1)
       OR NOT EXISTS (SELECT 1 FROM @got WHERE column_key = N'equipment_description' AND position = 2)
       OR NOT EXISTS (SELECT 1 FROM @got WHERE column_key = N'model_number' AND position = 3)
        SET @txt += N' the combined positions are wrong;';
    DELETE FROM @got;
    INSERT INTO @got EXEC app.usp_search_default_columns @actor_email = @u_ghost;
    IF EXISTS (SELECT 1 FROM @got) SET @txt += N' an unregistered e-mail got columns;';
    DELETE FROM @got;
    INSERT INTO @got EXEC app.usp_search_default_columns @actor_email = @u_plain;
    IF EXISTS (SELECT 1 FROM @got) SET @txt += N' a person with no mapped role got columns;';
    IF @txt = N'' PRINT 'OK   S3 combined roles: each column once at its smallest position; unregistered and unmapped people get none';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S3' + @txt; END

    /* ---- S4 GeneralViewer ---------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM app.role WHERE role_name = @gv AND is_active = 1)
    BEGIN SET @skips += 1; PRINT 'SKIP S4 the role GeneralViewer is missing or inactive'; END
    ELSE
    BEGIN
        EXEC app.usp_admin_search_columns_save @actor_email = @u_admin, @role_name = @gv, @column_keys_json = @j_gv, @emit_result = @zero;
        DELETE FROM @got;
        INSERT INTO @got EXEC app.usp_search_default_columns @actor_email = @u_plain;
        IF NOT EXISTS (SELECT 1 FROM @got WHERE column_key = N'equipment_tag_number' AND position = 1) OR (SELECT COUNT(*) FROM @got) <> 1
            SET @txt += N' a registered person without roles does not get the GeneralViewer columns;';
        IF @txt = N'' PRINT 'OK   S4 the GeneralViewer mapping applies to every registered person';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL S4' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- S5 nothing left ----------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_ab, @u_plain))
       AND NOT EXISTS (SELECT 1 FROM app.role WHERE role_name IN (@ra, @rb, @radm))
       AND NOT EXISTS (SELECT 1 FROM app.admin_audit_log WHERE changed_by = @u_admin)
        PRINT 'OK   S5 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL S5 rows of the test were left behind'; END

    SET @n = (SELECT COUNT(*) FROM app.role_search_column);
    PRINT 'INFO search-column mapping rows in the database: ' + CAST(@n AS varchar(12));
    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_admin_search_columns RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_admin_search_columns error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_admin_search_columns RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
