/* =====================================================================
   t_file_register.sql       APP-7a photos (PLAN_3.0/11 FV-12, FV-16; decisions D-09, D-110; 09 section 5.2)
   Objects: app.usp_file_register, app.usp_file_list, app.usp_file_get (and app.usp_field_verification_submit for the visit).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts. No file
   is written to OneLake: only the index rows are tested (the upload itself is checked in the app, run list step 5).
   Synthetic people tp.*@example.test exist only inside the transaction. The heater is found at run time (D-93).
   Final line: `t_file_register RESULT: ...`

   P1  refusals: unregistered 50701; unknown visit 50702; another person's visit 50702; slot 50703; type 50704; size 0 and
       above PHOTO_MAX_BYTES 50705; a path outside the visit's folder 50706
   P2  a good photo: indexed with the visit, the equipment, its FLOC and Tech ID; the same path again 50708
   P3  lists: by equipment and by the request the visit created (photo found through the visit); both or neither 50709
   P4  get: the stored path comes back; a withdrawn photo 50710
   P5  at most 20 photos per visit: the 21st 50707
   P6  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_file_register wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_file_register', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_file_register run the APP-7a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0, @u nvarchar(256) = N'tp.field@example.test', @u2 nvarchar(256) = N'tp.other@example.test', @ghost nvarchar(256) = N'tp.ghost@example.test';
DECLARE @yes nvarchar(12) = N'YES', @mode nvarchar(20) = N'MANUAL_FACILITY';
DECLARE @h int, @floc int, @serial nvarchar(400), @marks nvarchar(4000), @rid bigint, @fid bigint, @fid2 bigint;
DECLARE @s1 uniqueidentifier = NEWID(), @sx uniqueidentifier = NEWID();
DECLARE @slot nvarchar(20) = N'VESSEL_NAMEPLATE', @badslot nvarchar(20) = N'SELFIE', @jpg nvarchar(100) = N'image/jpeg', @gif nvarchar(100) = N'image/gif';
DECLARE @path nvarchar(400), @path2 nvarchar(400), @badpath nvarchar(400) = N'Files/other/x.jpg', @fname nvarchar(200) = N'tp-photo.jpg';
DECLARE @size bigint = 250000, @size0 bigint = 0, @big bigint, @i int;
DECLARE @reg TABLE (file_id bigint, photo_slot nvarchar(20), file_name nvarchar(200), size_bytes bigint);
DECLARE @list TABLE (file_id bigint, photo_slot nvarchar(20), file_name nvarchar(200), content_type nvarchar(100), size_bytes bigint,
                     captured_at_utc datetime2(3), uploaded_at_utc datetime2(3), uploaded_by nvarchar(256), submission_id uniqueidentifier);
DECLARE @get TABLE (file_id bigint, file_path nvarchar(400), file_name nvarchar(200), content_type nvarchar(100), size_bytes bigint);

SET @big = ISNULL(TRY_CAST((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'PHOTO_MAX_BYTES') AS bigint), 10485760) + 1;
SET @path = N'Files/App/images/' + CAST(@s1 AS nvarchar(36)) + N'/VESSEL_NAMEPLATE-1.jpg';
SET @path2 = N'Files/App/images/' + CAST(@sx AS nvarchar(36)) + N'/VESSEL_NAMEPLATE-1.jpg';

BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a7c01', @u,  N'TP field', 1, N'test:t_file_register'),
        (N'00000000-0000-4000-8000-0000000a7c02', @u2, N'TP other', 1, N'test:t_file_register');

    SELECT TOP (1) @h = e.atlas_equipment_id, @floc = e.atlas_floc_id
    FROM app.vw_gold_equipment AS e
    JOIN app.vw_gold_population_member AS pm ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = N'POV_HEATER'
    WHERE NULLIF(e.profit_center_name, N'') IS NOT NULL AND e.atlas_floc_id IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = e.atlas_equipment_id)
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', e.atlas_equipment_id) AS t WHERE t.target_code = N'F:SERIAL_NUMBER')
    ORDER BY e.atlas_equipment_id;

    IF @h IS NULL OR NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1 AND r.can_submit_requests = 1)
    BEGIN SET @skips += 1; PRINT 'SKIP P1-P5 no heater qualifies, or a registered person may not submit'; END
    ELSE
    BEGIN
        SELECT @serial = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:SERIAL_NUMBER';
        SET @marks = N'[{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@serial, 'json') + N'"', N'null') + N',"new_value":"TP-SN-0001"}]';
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s1, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero;
        SELECT @rid = v.request_id FROM app.field_verification AS v WHERE v.submission_id = @s1 AND v.field_code = N'SERIAL_NUMBER';

        /* ---- P1 refusals --------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @ghost, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50701 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @sx, @photo_slot = @slot, @file_path = @path2, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50702 SET @txt += N' unknown visit gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u2, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50702 SET @txt += N' another person''s visit gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @badslot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50703 SET @txt += N' bad slot gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @gif, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50704 SET @txt += N' a GIF gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size0; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50705 SET @txt += N' size 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @big; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50705 SET @txt += N' too large gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @badpath, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50706 SET @txt += N' a path outside the folder gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF EXISTS (SELECT 1 FROM app.file_index WHERE submission_id IN (@s1, @sx)) SET @txt += N' a refused photo was indexed;';
        IF @txt = N'' PRINT 'OK   P1 refusals: 50701, 50702 (unknown, another''s), 50703, 50704, 50705 (0, too large), 50706; nothing indexed';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P1' + @txt; END

        /* ---- P2 a good photo ----------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size;
        SELECT @fid = file_id FROM @reg;
        IF NOT EXISTS (SELECT 1 FROM app.file_index AS f JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = f.atlas_equipment_id
                       WHERE f.file_id = @fid AND f.submission_id = @s1 AND f.atlas_equipment_id = @h AND f.photo_slot = @slot AND f.file_type = N'PHOTO'
                         AND f.storage_area = N'LAKEHOUSE_FILES' AND f.is_active = 1 AND f.uploaded_by = @u
                         AND ISNULL(f.atlas_floc_id, -1) = ISNULL(e.atlas_floc_id, -1) AND ISNULL(f.equipment_tag_number, N'') = ISNULL(e.equipment_tag_number, N''))
            SET @txt += N' the index row is not linked as expected;';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50708 SET @txt += N' the same path again gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   P2 a photo is indexed with the visit, equipment, FLOC and Tech ID; the same path again 50708';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P2' + @txt; END

        /* ---- P3 lists ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @list EXEC app.usp_file_list @atlas_equipment_id = @h;
        IF NOT EXISTS (SELECT 1 FROM @list WHERE file_id = @fid) SET @txt += N' not listed on the equipment;';
        DELETE FROM @list;
        IF @rid IS NULL SET @txt += N' the visit created no request (setup);';
        INSERT INTO @list EXEC app.usp_file_list @request_id = @rid;
        IF NOT EXISTS (SELECT 1 FROM @list WHERE file_id = @fid) SET @txt += N' not listed on the request;';
        SET @err = 0; BEGIN TRY INSERT INTO @list EXEC app.usp_file_list; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50709 SET @txt += N' neither gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY INSERT INTO @list EXEC app.usp_file_list @atlas_equipment_id = @h, @request_id = @rid; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50709 SET @txt += N' both gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   P3 listed on the equipment and on the request (through the visit); 50709 for neither or both';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P3' + @txt; END

        /* ---- P4 get ---------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @get EXEC app.usp_file_get @file_id = @fid;
        IF NOT EXISTS (SELECT 1 FROM @get WHERE file_id = @fid AND file_path = @path AND content_type = @jpg) SET @txt += N' the path did not come back;';
        UPDATE app.file_index SET is_active = 0 WHERE file_id = @fid;
        SET @err = 0; BEGIN TRY INSERT INTO @get EXEC app.usp_file_get @file_id = @fid; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50710 SET @txt += N' a withdrawn photo gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   P4 get returns the stored path; a withdrawn photo 50710';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P4' + @txt; END

        /* ---- P5 at most 20 per visit ------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @i = 1;
        WHILE @i <= 20
        BEGIN
            SET @path = N'Files/App/images/' + CAST(@s1 AS nvarchar(36)) + N'/WIDE_VIEW-' + CAST(@i AS nvarchar(12)) + N'.jpg';
            SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = N'WIDE_VIEW', @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            SET @i += 1;
        END
        SET @path = N'Files/App/images/' + CAST(@s1 AS nvarchar(36)) + N'/WIDE_VIEW-21.jpg';
        SET @err = 0; BEGIN TRY INSERT INTO @reg EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = N'WIDE_VIEW', @file_path = @path, @file_name = @fname, @content_type = @jpg, @size_bytes = @size; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50707 SET @txt += N' the 21st photo gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @n = (SELECT COUNT(*) FROM app.file_index WHERE submission_id = @s1 AND is_active = 1);
        IF @n <> 20 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' active photos (expected 20);';
        IF @txt = N'' PRINT 'OK   P5 20 active photos per visit at most: the 21st 50707';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL P5' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- P6 nothing left ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tp.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.file_index WHERE uploaded_by LIKE N'tp.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submitted_by LIKE N'tp.%@example.test')
        PRINT 'OK   P6 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL P6 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_file_register RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_file_register error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_file_register RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
