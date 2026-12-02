/* =====================================================================
   t_field_submission.sql    APP-7a Field view (PLAN_3.0/11 section 8; decisions D-82, D-84, D-107, D-108)
   Objects: app.fn_field_cascade_levels, app.usp_field_locations, app.usp_field_nearest, app.usp_field_equipment,
            app.usp_field_form, app.usp_field_form_lists, app.usp_field_verification_submit, app.usp_field_submission_read,
            app.usp_request_create (the field-visit exception), app.fn_request_targets (ATTRIBUTE rows).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts.
   Synthetic people tf.*@example.test exist only inside the transaction. The heater is found at run time (D-93): a heater
   of the population with a profit centre, a FLOC, a primary class, no request yet on it or its FLOC, and the targets
   F:MANUFACTURER, F:SERIAL_NUMBER and F:NATIONAL_BOARD_NUMBER offered.
   Final line: `t_field_submission RESULT: ...`

   F1  cascade: the setting is read (4 parts); BU list has rows; SUB_ASSET without a parent 50502; unknown part 50501;
       the heater's own sub asset lists at least one facility or well (INFO)
   F2  nearest: from a facility's own coordinates it comes first at distance 0; no position 50503
   F3  equipment under a location: the heater is listed under its own FLOC and under its parent; unknown FLOC 50504
   F4  form: 17 fields (9 CHECKED + 8 ATTRIBUTE); manufacturer offered with gold's value; equipment class shown as the
       primary class; the lists have equipment classes (INFO counts per list)
   F5  refusals: unregistered 50601; bad on-site answer 50606; field not on the form 50610; field twice 50611; unknown
       mark 50612; correction without a value 50613; not on site with marks 50614; equipment not under the location 50605
   F6  a full visit by a NON-admin: 9 checked rows (6 filled in as Did Not Verify) + 1 value; requests created for the serial
       number, the equipment class (REPLACE_CLASS or ADD_CLASS, D-108) and the National Board number, all source FIELD,
       each linked to its row
   F7  D-108 stays narrow: the same person asking the class change through usp_request_create as MANUAL, as FIELD without a
       visit, or as FIELD with another person's visit gets 50113 (only while ADMIN_ONLY_TARGETS holds the token)
   F8  retry: the same visit id again adds nothing; another person using it 50602; reading it as another person 50602
   F9  one open request per change: the same serial correction in a new visit links (DUPLICATE_SUPPRESSED); a different
       one is refused 50625 and that visit leaves nothing (savepoint)
   F10 a value that is not a number for burner count is refused 50620 with nothing kept
   F11 not on site: the visit is stored with no rows and no request
   F12 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_field_submission wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_field_verification_submit', N'P') IS NULL OR COL_LENGTH(N'app.field_verification', N'request_outcome') IS NULL
BEGIN
    PRINT 'FAIL t_field_submission run the APP-7a schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @zero bit = 0, @one bit = 1;
DECLARE @u nvarchar(256) = N'tf.field@example.test', @u2 nvarchar(256) = N'tf.other@example.test', @ghost nvarchar(256) = N'tf.ghost@example.test';
DECLARE @h int, @floc int, @pfloc int, @peq nvarchar(20), @newcls nvarchar(20), @serial nvarchar(400), @manu nvarchar(400), @lat decimal(9,6), @lon decimal(9,6);
DECLARE @s1 uniqueidentifier = NEWID(), @s2 uniqueidentifier = NEWID(), @s3 uniqueidentifier = NEWID(), @s4 uniqueidentifier = NEWID(),
        @s5 uniqueidentifier = NEWID(), @sx uniqueidentifier = NEWID();
DECLARE @yes nvarchar(12) = N'YES', @no_site nvarchar(12) = N'NO', @bad nvarchar(12) = N'MAYBE', @mode nvarchar(20) = N'MANUAL_FACILITY';
DECLARE @marks nvarchar(4000), @vals nvarchar(4000), @empty nvarchar(10) = N'[]';
DECLARE @code nvarchar(200), @manual nvarchar(20) = N'MANUAL', @fieldsrc nvarchar(20) = N'FIELD', @eqt nvarchar(10) = N'EQUIPMENT', @why nvarchar(400) = N't_field_submission';
DECLARE @rid bigint, @rref nvarchar(12), @rout nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @has_token bit;
DECLARE @part nvarchar(20), @bu nvarchar(40), @sa nvarchar(40), @fac_code nvarchar(40), @fac_id int;
DECLARE @locs TABLE (code nvarchar(40), label nvarchar(40), atlas_floc_id int, primary_floc_class nvarchar(20), heater_count int);
DECLARE @near TABLE (code nvarchar(40), label nvarchar(40), atlas_floc_id int, primary_floc_class nvarchar(20), bu_code nvarchar(40), sub_asset_code nvarchar(40),
                     latitude decimal(9,6), longitude decimal(9,6), distance_miles decimal(9,2));
DECLARE @eqs TABLE (atlas_equipment_id int, equipment_number bigint, equipment_tag_number nvarchar(25), equipment_description nvarchar(40),
                    primary_equip_class nvarchar(20), manufacturer nvarchar(30), functional_location nvarchar(40), atlas_floc_id int,
                    in_heater_population bit, verification_pct decimal(5,2));
DECLARE @fields TABLE (field_code nvarchar(64), form_label nvarchar(100), form_section nvarchar(12), entity_type nvarchar(10), data_type nvarchar(10),
                       max_length int, unit nvarchar(20), allows_does_not_exist bit, list_kind nvarchar(20), current_value nvarchar(400),
                       current_label nvarchar(100), is_offered bit, open_request_ref nvarchar(12), display_order int);
DECLARE @lists TABLE (list_kind nvarchar(20), code nvarchar(70), label nvarchar(100), sort_order int);
DECLARE @up TABLE (atlas_floc_id int PRIMARY KEY);

SELECT @has_token = CASE WHEN EXISTS (SELECT 1 FROM app.app_setting AS s CROSS APPLY STRING_SPLIT(s.setting_value, N',') AS a
                                      WHERE s.setting_key = N'ADMIN_ONLY_TARGETS' AND LTRIM(RTRIM(a.value)) IN (N'REPLACE_CLASS', N'ADD_CLASS')) THEN 1 ELSE 0 END;

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a7a01', @u,  N'TF field',  1, N'test:t_field_submission'),
        (N'00000000-0000-4000-8000-0000000a7a02', @u2, N'TF other',  1, N'test:t_field_submission');

    /* ---- setup: the heater --------------------------------------------------------------------------------------- */
    SELECT TOP (1) @h = e.atlas_equipment_id, @floc = e.atlas_floc_id, @peq = e.primary_equip_class
    FROM app.vw_gold_equipment AS e
    JOIN app.vw_gold_population_member AS pm ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = N'POV_HEATER'
    JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id AND f.parent_atlas_floc_id IS NOT NULL
    WHERE NULLIF(e.profit_center_name, N'') IS NOT NULL AND e.primary_equip_class IS NOT NULL
      -- V4-3b (2 Dec): his POV_HEATER definition 1 includes deletion-flagged equipment (handoff v0.4 section 2); the field
      -- form leaves those out (usp_field_equipment), so the test heater must not be one
      AND ISNULL(e.is_deleted, 0) = 0
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r
                      WHERE (r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = e.atlas_equipment_id) OR (r.entity_type = N'FLOC' AND r.atlas_entity_id = e.atlas_floc_id))
      AND NOT EXISTS (SELECT 1 FROM app.field_verification AS v WHERE v.atlas_equipment_id = e.atlas_equipment_id)
      AND (SELECT COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', e.atlas_equipment_id) AS t
           WHERE t.target_code IN (N'F:MANUFACTURER', N'F:SERIAL_NUMBER', N'F:NATIONAL_BOARD_NUMBER')) = 3
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', e.atlas_equipment_id) AS t WHERE t.target_kind = N'K')
    ORDER BY e.atlas_equipment_id;

    IF NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1 AND r.can_submit_requests = 1)
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP F1-F11 a registered person without roles may not submit here (GeneralViewer has no submit right?): report it';
    END
    ELSE IF @h IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP F1-F11 no heater qualifies (population, profit centre, FLOC with a parent, primary class, no request yet, the three targets offered, a class to add)';
    END
    ELSE
    BEGIN
        SELECT @pfloc = f.parent_atlas_floc_id FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @floc;
        SELECT @manu = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:MANUFACTURER';
        SELECT @serial = t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_code = N'F:SERIAL_NUMBER';
        SELECT TOP (1) @newcls = t.class_name FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t WHERE t.target_kind = N'K' ORDER BY t.class_name;

        /* ---- F1 cascade -------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF (SELECT COUNT(*) FROM app.fn_field_cascade_levels()) <> 4 SET @txt += N' the cascade has not 4 parts;';
        SET @part = N'BU';
        INSERT INTO @locs EXEC app.usp_field_locations @part = @part;
        IF NOT EXISTS (SELECT 1 FROM @locs) SET @txt += N' no business unit listed;';
        SET @part = N'SUB_ASSET';
        SET @err = 0; BEGIN TRY INSERT INTO @locs EXEC app.usp_field_locations @part = @part; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50502 SET @txt += N' sub asset without a parent gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @part = N'REGION';
        SET @err = 0; BEGIN TRY INSERT INTO @locs EXEC app.usp_field_locations @part = @part; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50501 SET @txt += N' unknown part gave ' + CAST(@err AS nvarchar(12)) + N';';
        -- the heater's own business unit and sub asset, by the setting's level numbers
        SELECT @bu = CASE WHEN c1.kind = N'P' THEN f.profit_center
                          ELSE CASE c1.n WHEN 1 THEN f.level1_id WHEN 2 THEN f.level2_id WHEN 3 THEN f.level3_id WHEN 4 THEN f.level4_id WHEN 5 THEN f.level5_id END END,
               @sa = CASE WHEN c2.kind = N'P' THEN f.profit_center
                          ELSE CASE c2.n WHEN 1 THEN f.level1_id WHEN 2 THEN f.level2_id WHEN 3 THEN f.level3_id WHEN 4 THEN f.level4_id WHEN 5 THEN f.level5_id END END
        FROM app.vw_gold_floc AS f
        CROSS JOIN (SELECT kind, n FROM app.fn_field_cascade_levels() WHERE part = N'BU') AS c1
        CROSS JOIN (SELECT kind, n FROM app.fn_field_cascade_levels() WHERE part = N'SUB_ASSET') AS c2
        WHERE f.atlas_floc_id = @floc;
        DELETE FROM @locs;
        -- the heaters-only default (D-111): every listed business unit has a heater
        SET @part = N'BU';
        INSERT INTO @locs EXEC app.usp_field_locations @part = @part;
        IF EXISTS (SELECT 1 FROM @locs WHERE heater_count = 0) SET @txt += N' a business unit without heaters is listed by default;';
        SET @n = (SELECT COUNT(*) FROM @locs);
        DELETE FROM @locs;
        INSERT INTO @locs EXEC app.usp_field_locations @part = @part, @all = @one;
        SET @n2 = (SELECT COUNT(*) FROM @locs);
        IF @n2 < @n SET @txt += N' "all" lists fewer business units than the default;';
        PRINT 'INFO F1 business units: ' + CAST(@n AS varchar(12)) + ' with heaters, ' + CAST(@n2 AS varchar(12)) + ' in all';
        DELETE FROM @locs;
        IF @sa IS NOT NULL
        BEGIN
            SET @part = N'SUB_ASSET';
            INSERT INTO @locs EXEC app.usp_field_locations @part = @part, @bu = @bu;
            IF NOT EXISTS (SELECT 1 FROM @locs WHERE code = @sa) SET @txt += N' the heater''s own sub asset is not listed under its business unit;';
            SET @n2 = (SELECT COUNT(*) FROM @locs);
            PRINT 'INFO F1 sub assets under the heater''s business unit: ' + CAST(@n2 AS varchar(12));
            DELETE FROM @locs;
            SET @part = N'FACILITY';
            INSERT INTO @locs EXEC app.usp_field_locations @part = @part, @bu = @bu, @sub_asset = @sa;
            SET @n = (SELECT COUNT(*) FROM @locs);
            DELETE FROM @locs;
            SET @part = N'WELL';
            INSERT INTO @locs EXEC app.usp_field_locations @part = @part, @bu = @bu, @sub_asset = @sa;
            SET @n2 = (SELECT COUNT(*) FROM @locs);
            PRINT 'INFO F1 under the heater''s sub asset: ' + CAST(@n AS varchar(12)) + ' facilities, ' + CAST(@n2 AS varchar(12)) + ' wells';
            IF @n + @n2 = 0 SET @txt += N' the heater''s sub asset lists no facility and no well;';
        END
        ELSE PRINT 'INFO F1 the heater''s FLOC has no sub-asset level value';
        IF @txt = N'' PRINT 'OK   F1 cascade: 4 parts; business units listed; 50502 without a parent; 50501 unknown part';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F1' + @txt; END

        /* ---- F2 nearest -------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT TOP (1) @fac_id = f.atlas_floc_id, @fac_code = f.functional_location, @lat = f.latitude_num, @lon = f.longitude_num
        FROM app.vw_gold_floc AS f
        JOIN app.fn_field_cascade_levels() AS c ON c.part = N'FACILITY' AND f.hierarchy_depth = c.n
        WHERE f.latitude_num IS NOT NULL AND f.longitude_num IS NOT NULL AND ISNULL(f.is_deleted, 0) = 0
        ORDER BY f.atlas_floc_id;
        IF @fac_id IS NULL
        BEGIN SET @skips += 1; PRINT 'SKIP F2 no facility with coordinates'; END
        ELSE
        BEGIN
            SET @part = N'FACILITY';
            INSERT INTO @near EXEC app.usp_field_nearest @part = @part, @latitude = @lat, @longitude = @lon;
            IF NOT EXISTS (SELECT 1 FROM @near WHERE distance_miles = 0 AND atlas_floc_id = @fac_id) SET @txt += N' the facility is not listed at distance 0;';
            IF EXISTS (SELECT 1 FROM @near AS a JOIN @near AS b ON b.distance_miles < a.distance_miles WHERE a.atlas_floc_id = @fac_id)
                SET @txt += N' something is nearer than distance 0;';
            SET @lat = NULL;
            SET @err = 0; BEGIN TRY INSERT INTO @near EXEC app.usp_field_nearest @part = @part, @latitude = @lat, @longitude = @lon; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50503 SET @txt += N' no position gave ' + CAST(@err AS nvarchar(12)) + N';';
            IF @txt = N'' PRINT 'OK   F2 nearest: a facility comes first from its own coordinates; 50503 without a position';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL F2' + @txt; END
        END

        /* ---- F3 equipment under a location ----------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @eqs EXEC app.usp_field_equipment @atlas_floc_id = @floc;
        IF NOT EXISTS (SELECT 1 FROM @eqs WHERE atlas_equipment_id = @h) SET @txt += N' not listed under its own FLOC;';
        DELETE FROM @eqs;
        INSERT INTO @eqs EXEC app.usp_field_equipment @atlas_floc_id = @pfloc, @all = @one;
        IF NOT EXISTS (SELECT 1 FROM @eqs WHERE atlas_equipment_id = @h) SET @txt += N' not listed under the parent FLOC;';
        SET @n = -1;
        SET @err = 0; BEGIN TRY INSERT INTO @eqs EXEC app.usp_field_equipment @atlas_floc_id = @n; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50504 SET @txt += N' unknown FLOC gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   F3 equipment: listed under its FLOC and under the parent; 50504 for an unknown FLOC';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F3' + @txt; END

        /* ---- F4 form and lists ------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @two tinyint = 2;
        INSERT INTO @fields EXEC app.usp_field_form @atlas_equipment_id = @h, @caller = @u, @result_set = @two;
        SELECT @n = SUM(CASE WHEN form_section = N'CHECKED' THEN 1 ELSE 0 END), @n2 = SUM(CASE WHEN form_section = N'ATTRIBUTE' THEN 1 ELSE 0 END) FROM @fields;
        IF ISNULL(@n, 0) <> 9 OR ISNULL(@n2, 0) <> 8 SET @txt += N' ' + CAST(ISNULL(@n, 0) AS nvarchar(12)) + N' checked and ' + CAST(ISNULL(@n2, 0) AS nvarchar(12)) + N' attribute fields (expected 9 and 8);';
        IF NOT EXISTS (SELECT 1 FROM @fields WHERE field_code = N'MANUFACTURER' AND is_offered = 1 AND ISNULL(current_value, N'') = ISNULL(@manu, N''))
            SET @txt += N' manufacturer not offered with gold''s value;';
        IF NOT EXISTS (SELECT 1 FROM @fields WHERE field_code = N'EQUIP_CLASS' AND current_value = @peq AND is_offered = 1)
            SET @txt += N' equipment class not shown as the primary class;';
        INSERT INTO @lists EXEC app.usp_field_form_lists;
        IF NOT EXISTS (SELECT 1 FROM @lists WHERE list_kind = N'EQUIP_CLASS') SET @txt += N' no equipment class list;';
        SELECT @line = STRING_AGG(CAST(x.list_kind + N' ' + CAST(x.n AS nvarchar(12)) AS nvarchar(max)), N', ')
        FROM (SELECT list_kind, COUNT(*) AS n FROM @lists GROUP BY list_kind) AS x;
        PRINT 'INFO F4 list sizes: ' + ISNULL(@line, N'(none)');
        IF @txt = N'' PRINT 'OK   F4 form: 9 checked + 8 attribute fields; manufacturer offered with gold''s value; equipment class = primary class';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F4' + @txt; END

        /* ---- F5 refusals ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @ghost, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50601 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @bad, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50606 SET @txt += N' bad on-site answer gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @marks = N'[{"field_code":"NO_SUCH_FIELD","mark":"VERIFIED_CORRECT"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50610 SET @txt += N' unknown field gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"VERIFIED_CORRECT"},{"field_code":"MANUFACTURER","mark":"DID_NOT_VERIFY"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50611 SET @txt += N' field twice gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"LOOKS_FINE"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50612 SET @txt += N' unknown mark gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @marks = N'[{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50613 SET @txt += N' correction without a value gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"VERIFIED_CORRECT"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @no_site, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50614 SET @txt += N' not on site with marks gave ' + CAST(@err AS nvarchar(12)) + N';';
        -- a location that is not the heater's FLOC or above it
        WITH chain AS
        (
            SELECT f.atlas_floc_id, f.parent_atlas_floc_id, 0 AS lvl FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @floc
            UNION ALL
            SELECT p.atlas_floc_id, p.parent_atlas_floc_id, c.lvl + 1 FROM chain AS c JOIN app.vw_gold_floc AS p ON p.atlas_floc_id = c.parent_atlas_floc_id WHERE c.lvl < 10
        )
        INSERT INTO @up (atlas_floc_id) SELECT DISTINCT chain.atlas_floc_id FROM chain OPTION (MAXRECURSION 12);
        SELECT TOP (1) @n = f.atlas_floc_id FROM app.vw_gold_floc AS f WHERE NOT EXISTS (SELECT 1 FROM @up AS u WHERE u.atlas_floc_id = f.atlas_floc_id) ORDER BY f.atlas_floc_id;
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @sx, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @n, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50605 SET @txt += N' a location not above the equipment gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id = @sx) SET @txt += N' a refused visit was stored;';
        IF @txt = N'' PRINT 'OK   F5 refusals: 50601, 50606, 50610, 50611, 50612, 50613, 50614, 50605; nothing stored';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F5' + @txt; END

        /* ---- F6 a full visit by a non-admin ------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @marks = N'[{"field_code":"MANUFACTURER","mark":"VERIFIED_CORRECT","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@manu, 'json') + N'"', N'null') + N'},'
                   + N'{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@serial, 'json') + N'"', N'null') + N',"new_value":"TF-SN-0001"},'
                   + N'{"field_code":"EQUIP_CLASS","mark":"CORRECTION_REQUIRED","value_shown":"' + STRING_ESCAPE(@peq, 'json') + N'","new_value":"' + STRING_ESCAPE(@newcls, 'json') + N'"}]';
        SET @vals = N'[{"field_code":"NATIONAL_BOARD_NUMBER","new_value":"TF-NB-0001"},{"field_code":"SERVICE","new_value":""}]';
        IF EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) WHERE can_manage_admin = 1) SET @txt += N' the test person is an admin (setup);';
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s1, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @values_json = @vals, @emit_result = @zero;
        IF (SELECT COUNT(*) FROM app.field_submission WHERE submission_id = @s1 AND submission_kind = N'VERIFY' AND existing_equipment = N'FOUND') <> 1
            SET @txt += N' no visit row;';
        SELECT @n = COUNT(*) FROM app.field_verification WHERE submission_id = @s1;
        IF @n <> 10 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' rows (expected 9 checked + 1 value);';
        IF (SELECT COUNT(*) FROM app.field_verification WHERE submission_id = @s1 AND mark = N'DID_NOT_VERIFY') <> 6 SET @txt += N' not 6 Did Not Verify rows;';
        IF (SELECT COUNT(*) FROM app.field_verification AS v JOIN app.change_request AS r ON r.request_id = v.request_id
            WHERE v.submission_id = @s1 AND v.request_outcome = N'CREATED' AND r.source_type = N'FIELD' AND r.requested_by = @u) <> 3
            SET @txt += N' not 3 FIELD requests created and linked;';
        IF NOT EXISTS (SELECT 1 FROM app.field_verification AS v JOIN app.change_request AS r ON r.request_id = v.request_id
                       WHERE v.submission_id = @s1 AND v.field_code = N'EQUIP_CLASS' AND r.target_table = N'equipment_class'
                         AND r.change_action IN (N'REPLACE_CLASS', N'ADD_CLASS') AND r.new_value = @newcls)
            SET @txt += N' the equipment class correction is not a class request;';
        IF NOT EXISTS (SELECT 1 FROM app.field_verification AS v JOIN app.change_request AS r ON r.request_id = v.request_id
                       WHERE v.submission_id = @s1 AND v.field_code = N'NATIONAL_BOARD_NUMBER' AND v.mark = N'VALUE_ENTERED'
                         AND r.target_table = N'equipment_characteristic' AND r.characteristic_name = N'NATIONAL_BOARD_NUMBER' AND r.class_name IS NULL)
            SET @txt += N' the attribute value is not a SET on his attribute with no class;';
        IF EXISTS (SELECT 1 FROM app.field_verification WHERE submission_id = @s1 AND field_code = N'SERVICE') SET @txt += N' a blank value was stored;';
        IF @txt = N'' PRINT 'OK   F6 a full visit by a non-admin: 10 rows (6 Did Not Verify filled in); 3 FIELD requests (serial, class, attribute) linked';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F6' + @txt; END

        /* ---- F7 D-108 stays narrow --------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF @has_token = 0
        BEGIN SET @skips += 1; PRINT 'SKIP F7 ADMIN_ONLY_TARGETS holds neither ADD_CLASS nor REPLACE_CLASS'; END
        ELSE
        BEGIN
            SELECT TOP (1) @code = t.target_code FROM app.fn_request_targets(N'EQUIPMENT', @h) AS t
            WHERE t.target_kind = N'K' AND t.is_admin_only = 1 AND t.class_name <> @newcls ORDER BY t.class_name;
            IF @code IS NULL
            BEGIN SET @skips += 1; PRINT 'SKIP F7 no second admin-only class target'; END
            ELSE
            BEGIN
                SET @err = 0; BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eqt, @atlas_entity_id = @h, @target_code = @code, @reason = @why, @requested_by = @u, @emit_result = @zero, @o_request_id = @rid OUTPUT; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
                IF @err <> 50113 SET @txt += N' MANUAL gave ' + CAST(@err AS nvarchar(12)) + N';';
                SET @err = 0; BEGIN TRY EXEC app.usp_request_create @source_type = @fieldsrc, @entity_type = @eqt, @atlas_entity_id = @h, @target_code = @code, @reason = @why, @requested_by = @u, @emit_result = @zero, @o_request_id = @rid OUTPUT; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
                IF @err <> 50113 SET @txt += N' FIELD without a visit gave ' + CAST(@err AS nvarchar(12)) + N';';
                SET @err = 0; BEGIN TRY EXEC app.usp_request_create @source_type = @fieldsrc, @entity_type = @eqt, @atlas_entity_id = @h, @target_code = @code, @reason = @why, @requested_by = @u2, @emit_result = @zero, @field_submission_id = @s1, @o_request_id = @rid OUTPUT; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
                IF @err <> 50113 SET @txt += N' FIELD with another person''s visit gave ' + CAST(@err AS nvarchar(12)) + N';';
                IF @txt = N'' PRINT 'OK   F7 the class exception needs the person''s own visit: MANUAL, FIELD without a visit, another''s visit all 50113';
                ELSE BEGIN SET @fails += 1; PRINT 'FAIL F7' + @txt; END
            END
        END

        /* ---- F8 retry --------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @n = (SELECT COUNT(*) FROM app.change_request WHERE requested_by = @u);
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s1, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @values_json = @vals, @emit_result = @zero;
        IF (SELECT COUNT(*) FROM app.field_verification WHERE submission_id = @s1) <> 10 OR (SELECT COUNT(*) FROM app.change_request WHERE requested_by = @u) <> @n
            SET @txt += N' the retry added rows;';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u2, @submission_id = @s1, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50602 SET @txt += N' another person with the id gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_submission_read @submission_id = @s1, @caller = @u2; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50602 SET @txt += N' another person reading it gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   F8 retry adds nothing; another person 50602 (send and read)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F8' + @txt; END

        /* ---- F9 one open request per change ----------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @marks = N'[{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@serial, 'json') + N'"', N'null') + N',"new_value":"TF-SN-0001"}]';
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s2, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero;
        IF NOT EXISTS (SELECT 1 FROM app.field_verification AS v2 JOIN app.field_verification AS v1 ON v1.request_id = v2.request_id
                       WHERE v2.submission_id = @s2 AND v2.field_code = N'SERIAL_NUMBER' AND v2.request_outcome = N'DUPLICATE_SUPPRESSED'
                         AND v1.submission_id = @s1 AND v1.field_code = N'SERIAL_NUMBER')
            SET @txt += N' the same correction did not link to the open request;';
        SET @marks = N'[{"field_code":"SERIAL_NUMBER","mark":"CORRECTION_REQUIRED","value_shown":' + ISNULL(N'"' + STRING_ESCAPE(@serial, 'json') + N'"', N'null') + N',"new_value":"TF-SN-0002"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s3, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @marks_json = @marks, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50625 SET @txt += N' a different correction gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id = @s3) OR EXISTS (SELECT 1 FROM app.field_verification WHERE submission_id = @s3)
            SET @txt += N' the refused visit left rows;';
        IF @@TRANCOUNT <> 1 SET @txt += N' the test transaction was lost;';
        IF @txt = N'' PRINT 'OK   F9 the same correction links (DUPLICATE_SUPPRESSED); a different one 50625, its visit undone (savepoint)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F9' + @txt; END

        /* ---- F10 a value that is not a number ---------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @vals = N'[{"field_code":"BURNER_COUNT","new_value":"two"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s4, @atlas_equipment_id = @h, @on_site = @yes, @search_mode = @mode, @final_parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', @h) WHERE target_code = N'F:BURNER_COUNT')
        BEGIN SET @skips += 1; PRINT 'SKIP F10 F:BURNER_COUNT is not offered on the heater'; END
        ELSE
        BEGIN
            IF @err <> 50620 SET @txt += N' "two" for burner count gave ' + CAST(@err AS nvarchar(12)) + N';';
            IF EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id = @s4) SET @txt += N' the refused visit was stored;';
            IF @txt = N'' PRINT 'OK   F10 a word for burner count: 50620, nothing kept';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL F10' + @txt; END
        END

        /* ---- F11 not on site ---------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @n = (SELECT COUNT(*) FROM app.change_request WHERE requested_by = @u);
        EXEC app.usp_field_verification_submit @submitted_by = @u, @submission_id = @s5, @atlas_equipment_id = @h, @on_site = @no_site, @search_mode = @mode,
             @final_parent_atlas_floc_id = @floc, @marks_json = @empty, @emit_result = @zero;
        IF NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id = @s5 AND on_site_verified = N'NO') SET @txt += N' no visit row;';
        IF EXISTS (SELECT 1 FROM app.field_verification WHERE submission_id = @s5) SET @txt += N' rows were stored;';
        IF (SELECT COUNT(*) FROM app.change_request WHERE requested_by = @u) <> @n SET @txt += N' a request was created;';
        IF @txt = N'' PRINT 'OK   F11 not on site: the visit is stored with no rows and no request';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F11' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- F12 nothing left ----------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tf.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submitted_by LIKE N'tf.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tf.%@example.test')
        PRINT 'OK   F12 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL F12 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_field_submission RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_field_submission error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_field_submission RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
