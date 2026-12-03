/* =====================================================================
   t_equipment_search.sql    app.vw_equipment_search on the data engineer's seed (PLAN_3.0/03 sections 3.2 "Tests run on
                             the seed" and 3.3; 09 section 9.2; decisions D-34, D-80, D-89, D-93)
   Rewritten for the seed in Goal 3 (MIG-9; the fixture heaters are gone, D-92). Every check compares the view with the
   first-level views it reads, over all rows, and prints counts only.
   Runs on the seed: ONE TRANSACTION ROLLED BACK (E7 makes one request); never writes his schemas (F-15); data found at run
   time; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a value (hard rule 3). The synthetic person
   (@example.test) exists only inside the rolled-back transaction. Final line: `t_equipment_search RESULT: ...`

   E1  the view: key atlas_equipment_id not nullable, no (max) column, the 09 columns present, no technical column (his
       names start with '_', D-89; _rebuilt_at_utc is exposed renamed as rebuilt_at_utc)
   E2  one row per equipment of his gold (heaters or not, D-34); equipment_number_text is the number as text;
       rebuilt_at_utc is his _rebuilt_at_utc
   E3  location: atlas_floc_id and functional_location are his; floc_description and parent_functional_location come from
       the FLOC and its parent (the facility drill-down, V-25)
   E4  classes: primary_equip_class and primary_floc_class are his columns (DL-03); class_count counts the assigned classes
   E5  population: in_heater_population = 1 exactly for the members of HEATER_POPULATION_CODE, with their subgroup; INFO
       how many equipment are outside it (all ORCM, D-34)
   E6  fired_unfired and heat_duty equal app.vw_equipment_attribute (D-80) for every equipment; the attribute view has one
       row per equipment and attribute, a non-blank value and a known source (MAP, ATLAS_ONLY; FALLBACK removed by D-158)
   E7  open_request_count counts a decision-open request on a seed heater (pending_sap_count 0); once approved it moves to
       pending_sap_count (APPROVED waits for gold)
   E8  invalid_rule_count is NULL only while no rule in force has run, never negative; verification_pct is set for every
       population heater and within 0-100 (APP-7a, app.vw_verification_score)
   E9  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_equipment_search wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF COL_LENGTH(N'app.vw_equipment_search', N'atlas_equipment_id') IS NULL OR OBJECT_ID(N'app.vw_equipment_attribute', N'V') IS NULL
BEGIN
    PRINT 'FAIL t_equipment_search run the cutover object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @n int, @m int, @k int, @zero bit = 0, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @d TABLE (name sysname NULL, system_type_name nvarchar(256) NULL, is_nullable bit NULL, error_message nvarchar(4000) NULL);
DECLARE @must nvarchar(2000) = N'equipment_number,equipment_number_text,equipment_description,equipment_tag_number,functional_location,atlas_floc_id,floc_description,parent_functional_location,primary_equip_class,class_count,class_type,object_type,primary_floc_class,manufacturer,model_number,manufacturer_serial_number,equipment_user_status,user_status_primary,profit_center_name,planner_group,planning_plant,criticality,record_origin,sap_sync_status,is_deleted,is_inactive,in_heater_population,population_subgroup,fired_unfired,heat_duty,open_request_count,pending_sap_count,invalid_rule_count,verification_pct,rebuilt_at_utc';
DECLARE @pop nvarchar(400) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');
DECLARE @u nvarchar(256) = N'te.requester@example.test', @aid int, @rid bigint, @ref nvarchar(12), @out nvarchar(24), @rg nvarchar(64), @ag nvarchar(64),
        @ns nvarchar(24), @na bit;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'SYN TE VALUE',
        @why nvarchar(400) = N't_equipment_search', @approve nvarchar(10) = N'APPROVE';

BEGIN TRY
    /* ---- E1 the view's shape -------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    INSERT INTO @d SELECT name, system_type_name, is_nullable, error_message FROM sys.dm_exec_describe_first_result_set(N'SELECT * FROM app.vw_equipment_search', NULL, 0);
    IF EXISTS (SELECT 1 FROM @d WHERE error_message IS NOT NULL) SET @txt += N' cannot be described;';
    IF NOT EXISTS (SELECT 1 FROM @d WHERE name = N'atlas_equipment_id' AND is_nullable = 0) SET @txt += N' key nullable or missing;';
    IF EXISTS (SELECT 1 FROM @d WHERE system_type_name LIKE N'%(max)%') SET @txt += N' a (max) column;';
    IF EXISTS (SELECT 1 FROM @d WHERE LEFT(name, 1) = N'_') SET @txt += N' a technical column (_...) is exposed;';
    SELECT @txt += N' missing ' + LTRIM(RTRIM(s.value)) + N';' FROM STRING_SPLIT(@must, N',') AS s WHERE NOT EXISTS (SELECT 1 FROM @d WHERE name = LTRIM(RTRIM(s.value)));
    SELECT @n = COUNT(*) FROM @d;
    IF @txt = N'' PRINT 'OK   E1 vw_equipment_search: key not nullable, no (max) column, the 09 columns present, no technical column; columns: ' + CAST(@n AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + LEFT(@txt, 1500); END

    BEGIN TRANSACTION;
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
    VALUES (N'00000000-0000-4000-8000-0000000a2501', @u, N'TE requester', 1, N'test:t_equipment_search');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u, N'TE requester', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- E2 one row per equipment ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*), @m = COUNT(DISTINCT s.atlas_equipment_id) FROM app.vw_equipment_search AS s;
    SELECT @k = COUNT(*) FROM app.vw_gold_equipment;
    IF @n <> @k OR @m <> @n SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' rows, ' + CAST(@m AS nvarchar(12)) + N' distinct, ' + CAST(@k AS nvarchar(12)) + N' equipment in his gold;';
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE ISNULL(s.equipment_number_text, N'~') <> ISNULL(CONVERT(nvarchar(20), e.equipment_number), N'~')
       OR ISNULL(s.equipment_number, -1) <> ISNULL(e.equipment_number, -1)
       OR ISNULL(CONVERT(nvarchar(30), s.rebuilt_at_utc, 126), N'~') <> ISNULL(CONVERT(nvarchar(30), e._rebuilt_at_utc, 126), N'~');
    IF @m > 0 SET @txt += N' ' + CAST(@m AS nvarchar(12)) + N' rows differ from his number or _rebuilt_at_utc;';
    IF @txt = N'' PRINT 'OK   E2 one row per equipment of his gold (' + CAST(@n AS varchar(12)) + '); the number as text and rebuilt_at_utc are his';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E2' + @txt; END

    /* ---- E3 location ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
    LEFT JOIN app.vw_gold_floc AS pf ON pf.atlas_floc_id = f.parent_atlas_floc_id
    WHERE ISNULL(s.atlas_floc_id, -1) <> ISNULL(e.atlas_floc_id, -1)
       OR ISNULL(s.functional_location, N'~') <> ISNULL(e.functional_location, N'~')
       OR ISNULL(s.floc_description, N'~') <> ISNULL(f.functional_location_description, N'~')
       OR ISNULL(s.parent_functional_location, N'~') <> ISNULL(pf.functional_location, N'~');
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.parent_functional_location IS NOT NULL;
    IF @n = 0 PRINT 'OK   E3 location: FLOC, its description and its parent agree with his FLOCs for every row; heaters with a parent FLOC: ' + CAST(@m AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E3 ' + CAST(@n AS varchar(12)) + ' rows disagree with his FLOCs'; END

    /* ---- E4 classes -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
    OUTER APPLY (SELECT COUNT(*) AS n FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = e.atlas_equipment_id AND c.equip_class IS NOT NULL) AS c
    WHERE ISNULL(s.primary_equip_class, N'~') <> ISNULL(e.primary_equip_class, N'~')
       OR ISNULL(s.primary_floc_class, N'~') <> ISNULL(f.primary_floc_class, N'~')
       OR s.class_count <> c.n;
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.class_count >= 2;
    IF @n = 0 PRINT 'OK   E4 primary classes are his columns and class_count counts the assigned classes, for every row; heaters with two or more classes: ' + CAST(@m AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E4 ' + CAST(@n AS varchar(12)) + ' rows show another primary class or class count'; END

    /* ---- E5 population ------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*)
    FROM app.vw_equipment_search AS s
    LEFT JOIN app.vw_gold_population_member AS p
           ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = s.atlas_equipment_id AND p.population_code = @pop
    WHERE s.in_heater_population <> CASE WHEN p.atlas_entity_id IS NULL THEN 0 ELSE 1 END
       OR ISNULL(s.population_subgroup, N'~') <> ISNULL(p.subgroup, N'~');
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' rows disagree with the population members;';
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1;
    SELECT @k = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 0;
    IF @m = 0 SET @txt += N' no heater at all;';
    IF @txt = N'' PRINT 'OK   E5 population: in_heater_population and the subgroup follow the members of the setting''s population; heaters '
                      + CAST(@m AS varchar(12)) + ', other ORCM equipment ' + CAST(@k AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E5' + @txt; END

    /* ---- E6 the ATLAS attributes ----------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*) FROM app.vw_equipment_search AS s
    LEFT JOIN app.vw_equipment_attribute AS a ON a.atlas_equipment_id = s.atlas_equipment_id AND a.attribute_code = N'FIRED_UNFIRED'
    LEFT JOIN app.vw_equipment_attribute AS h ON h.atlas_equipment_id = s.atlas_equipment_id AND h.attribute_code = N'HEAT_DUTY'
    WHERE ISNULL(s.fired_unfired, N'~') <> ISNULL(a.attribute_value, N'~') OR ISNULL(s.heat_duty, N'~') <> ISNULL(h.attribute_value, N'~');
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' rows show other fired / unfired or heat duty than the attribute view;';
    SELECT @n = COUNT(*) - COUNT(DISTINCT CAST(a.atlas_equipment_id AS nvarchar(12)) + N'|' + a.attribute_code) FROM app.vw_equipment_attribute AS a;
    IF @n > 0 SET @txt += N' the attribute view has ' + CAST(@n AS nvarchar(12)) + N' duplicate equipment/attribute rows;';
    SELECT @n = COUNT(*) FROM app.vw_equipment_attribute AS a
    WHERE NULLIF(LTRIM(RTRIM(a.attribute_value)), N'') IS NULL OR ISNULL(a.value_source, N'') NOT IN (N'MAP', N'ATLAS_ONLY')
       OR a.attribute_key <> CAST(a.atlas_equipment_id AS nvarchar(12)) + N'|' + a.attribute_code;
    IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' attribute rows have a blank value, an unknown source or a wrong key;';
    SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.fired_unfired IS NOT NULL;
    SELECT @k = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.heat_duty IS NOT NULL;
    IF @txt = N'' PRINT 'OK   E6 fired_unfired and heat_duty equal the attribute view for every row (D-80); the view is one row per equipment and attribute; heaters with fired / unfired '
                      + CAST(@m AS varchar(12)) + ', with heat duty ' + CAST(@k AS varchar(12));
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E6' + @txt; END

    /* ---- E7 the request counters follow a request -------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT TOP (1) @aid = s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t WHERE t.target_code = @code AND ISNULL(t.is_ambiguous, 0) = 0)
    ORDER BY s.atlas_equipment_id;
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP E7 no seed heater without open requests offers F:MANUFACTURER';
    END
    ELSE
    BEGIN
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u, @notify = @zero, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
        IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = @aid AND open_request_count = 1 AND pending_sap_count = 0)
            SET @txt += N' the open request is not counted (open 1, pending SAP 0);';
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' setup: after two approvals the request is ' + ISNULL(@ns, N'NULL') + N';';
        ELSE IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = @aid AND open_request_count = 0 AND pending_sap_count = 1)
            SET @txt += N' the approved request is not counted as pending SAP (open 0, pending SAP 1);';
        IF @txt = N'' PRINT 'OK   E7 open_request_count counts the decision-open request; once APPROVED (waiting for gold) it counts in pending_sap_count';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL E7' + @txt; END
    END

    /* ---- E8 rule and verification columns ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @any_run bit = CASE WHEN EXISTS (SELECT 1 FROM app.vw_rule_current WHERE entity_type = N'EQUIPMENT' AND last_run_id IS NOT NULL) THEN 1 ELSE 0 END;
    SELECT @n = COUNT(*) FROM app.vw_equipment_search
    -- APP-7a: verification_pct is set for every heater of the population (0 when never visited), within 0-100
    WHERE (in_heater_population = 1 AND verification_pct IS NULL) OR verification_pct < 0 OR verification_pct > 100
       OR invalid_rule_count < 0
       OR (@any_run = 1 AND invalid_rule_count IS NULL) OR (@any_run = 0 AND invalid_rule_count IS NOT NULL);
    SELECT @m = COUNT(*) FROM app.vw_equipment_search WHERE in_heater_population = 1 AND invalid_rule_count > 0;
    SET @line = CASE WHEN @any_run = 1 THEN N'a rule in force has run; heaters with an invalid rule: ' + CAST(@m AS nvarchar(12)) ELSE N'no rule in force has run: all NULL' END;
    IF @n = 0 PRINT 'OK   E8 invalid_rule_count (' + @line + '); verification_pct set for every heater, within 0-100 (APP-7a)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E8 ' + CAST(@n AS varchar(12)) + ' rows have a wrong invalid_rule_count or a verification_pct'; END

    ROLLBACK TRANSACTION;

    /* ---- E9 nothing left -------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u)
       AND (@rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid))
        PRINT 'OK   E9 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E9 rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_equipment_search RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_equipment_search error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_equipment_search RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
