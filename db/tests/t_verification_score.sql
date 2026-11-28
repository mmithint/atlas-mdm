/* =====================================================================
   t_verification_score.sql  APP-7a verification % (PLAN_3.0/11 FV-15, DET-11, SRCH-13; decision D-84; 09 section 5.5)
   Objects: app.vw_verification_score, app.vw_equipment_search.verification_pct, app.usp_equipment_verification,
            app.usp_field_verification_submit (to make the marks).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts.
   Synthetic person tv.field@example.test exists only inside the transaction. The heater is found at run time (D-93): in
   the population, with a profit centre and a FLOC, no field mark and no request yet, and the targets F:MANUFACTURER,
   F:MODEL_NUMBER and F:SERIAL_NUMBER offered.
   Final line: `t_verification_score RESULT: ...`

   V1  the view: one row per population heater at least; total 9 everywhere; 0 <= % <= 100 (INFO: heaters with any %)
   V2  a visit: manufacturer and model Verified Correct, serial Correction Required (request pending) -> 2 of 9, 22.22
   V3  a later visit: manufacturer Did Not Verify (does not undo), model Correction Required (now pending) -> 1 of 9
   V4  the serial request reaches APPROVED (set inside the test) -> 2 of 9; REJECTED -> 1 of 9
   V5  Equipment search shows the same %; usp_equipment_verification refuses an unknown equipment 50505
   V6  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_verification_score wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.vw_verification_score', N'V') IS NULL OR OBJECT_ID(N'app.usp_field_verification_submit', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_verification_score run the APP-7a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0, @u nvarchar(256) = N'tv.field@example.test', @yes nvarchar(12) = N'YES', @mode nvarchar(20) = N'MANUAL_FACILITY';
DECLARE @h int, @floc int, @manu nvarchar(400), @model nvarchar(400), @serial nvarchar(400), @marks nvarchar(4000), @rid bigint;
DECLARE @s1 uniqueidentifier = NEWID(), @s2 uniqueidentifier = NEWID();
DECLARE @got int, @pct decimal(5,2), @tot int, @spct decimal(5,2);

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a7b01', @u, N'TV field', 1, N'test:t_verification_score');

    /* ---- V1 the view ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*) FROM app.vw_gold_population_member AS pm
    WHERE pm.entity_type = N'EQUIPMENT' AND pm.population_code = N'POV_HEATER'
      AND NOT EXISTS (SELECT 1 FROM app.vw_verification_score AS v WHERE v.atlas_equipment_id = pm.atlas_entity_id);
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' population heaters have no row;';
    IF EXISTS (SELECT 1 FROM app.vw_verification_score WHERE key_fields_total <> 9 OR verification_pct < 0 OR verification_pct > 100)
        SET @txt += N' a row with a total other than 9 or a % outside 0-100;';
    SELECT @n = COUNT(*) FROM app.vw_verification_score WHERE verification_pct > 0;
    PRINT 'INFO V1 equipment with a verification % above 0: ' + CAST(@n AS varchar(12));
    IF @txt = N'' PRINT 'OK   V1 every population heater has a row; total 9; % within 0-100';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V1' + @txt; END

    /* ---- setup: the heater ---------------------------------------------------------------------------------------- */
    SELECT TOP (1) @h = e.atlas_equipment_id, @floc = e.atlas_floc_id
    FROM app.vw_gold_equipment AS e
    JOIN app.vw_gold_population_member AS pm ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = N'POV_HEATER'
    WHERE NULLIF(e.profit_center_name, N'') IS NOT NULL AND e.atlas_floc_id IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = e.atlas_equipment_id)
      AND NOT EXISTS (SELECT 1 FROM app.field_verification AS v WHERE v.atlas_equipment_id = e.atlas_equipment_id)
      AND (SELECT COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', e.atlas_equipment_id) AS t
           WHERE t.target_code IN (N'F:MANUFACTURER', N'F:MODEL_NUMBER', N'F:SERIAL_NUMBER')) = 3
    ORDER BY e.atlas_equipment_id DESC;

    IF @h IS NULL OR NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1 AND r.can_submit_requests = 1)
    BEGIN SET @skips += 1; PRINT 'SKIP V2-V5 no heater qualifies, or a registered person may not submit'; END
    ELSE
    BEGIN
        SELECT @manu = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:MANUFACTURER';
        SELECT @model = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:MODEL_NUMBER';
        SELECT @serial = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:SERIAL_NUMBER';

        /* ---- V2 a visit ------------------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"VERIFIED_CORRECT","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@manu, 'json') + N'"', N'null') + N'},'
                   + N'{"field_code":"MODEL_NUMBER","mark":"VERIFIED_CORRECT","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@model, 'json') + N'"', N'null') + N'},'
                   + N'{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@serial, 'json') + N'"', N'null') + N',"new_value":"TV-SN-0001"}]';
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s1, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero;
        SELECT @got = key_fields_verified, @pct = verification_pct, @tot = key_fields_total FROM app.vw_verification_score WHERE atlas_equipment_id = @h;
        IF @got <> 2 OR @pct <> 22.22 OR @tot <> 9 SET @txt += N' got ' + CAST(@got AS nvarchar(12)) + N' of ' + CAST(@tot AS nvarchar(12)) + N', ' + CAST(@pct AS nvarchar(12)) + N'% (expected 2 of 9, 22.22);';
        IF @txt = N'' PRINT 'OK   V2 two Verified Correct + one pending correction = 2 of 9 (22.22%)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V2' + @txt; END

        /* ---- V3 a later visit ------------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"DID_NOT_VERIFY"},'
                   + N'{"field_code":"MODEL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@model, 'json') + N'"', N'null') + N',"new_value":"TV-MODEL-1"}]';
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s2, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero;
        SELECT @got = key_fields_verified FROM app.vw_verification_score WHERE atlas_equipment_id = @h;
        IF @got <> 1 SET @txt += N' got ' + CAST(@got AS nvarchar(12)) + N' (expected 1: manufacturer still counts, model now pending);';
        IF @txt = N'' PRINT 'OK   V3 Did Not Verify does not undo; a newer pending correction stops the field counting (1 of 9)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V3' + @txt; END

        /* ---- V4 the serial request is decided --------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT @rid = v.request_id FROM app.field_verification AS v WHERE v.submission_id = @s1 AND v.field_code = N'SERIAL_NUMBER';
        UPDATE app.change_request SET request_status = N'APPROVED' WHERE request_id = @rid;
        SELECT @got = key_fields_verified FROM app.vw_verification_score WHERE atlas_equipment_id = @h;
        IF @got <> 2 SET @txt += N' approved: ' + CAST(@got AS nvarchar(12)) + N' (expected 2);';
        UPDATE app.change_request SET request_status = N'REJECTED' WHERE request_id = @rid;
        SELECT @got = key_fields_verified FROM app.vw_verification_score WHERE atlas_equipment_id = @h;
        IF @got <> 1 SET @txt += N' rejected: ' + CAST(@got AS nvarchar(12)) + N' (expected 1);';
        IF @txt = N'' PRINT 'OK   V4 an approved correction counts (2 of 9); a rejected one does not (1 of 9)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V4' + @txt; END

        /* ---- V5 search and the detail read ----------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT @pct = verification_pct FROM app.vw_verification_score WHERE atlas_equipment_id = @h;
        SELECT @spct = s.verification_pct FROM app.vw_equipment_search AS s WHERE s.atlas_equipment_id = @h;
        IF ISNULL(@spct, -1) <> ISNULL(@pct, -2) SET @txt += N' search shows another %;';
        SET @n = -1;
        SET @err = 0; BEGIN TRY EXEC app.usp_equipment_verification @atlas_equipment_id = @n; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50505 SET @txt += N' unknown equipment gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   V5 Equipment search shows the same %; the detail read refuses an unknown equipment (50505)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL V5' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- V6 nothing left ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tv.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submitted_by LIKE N'tv.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tv.%@example.test')
        PRINT 'OK   V6 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V6 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_verification_score RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_verification_score error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_verification_score RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
