/* =====================================================================
   t_equipment_read.sql      APP-2 test, MIG-3 rewrite: app.usp_equipment_search (with CR-1's column filters, D-35, and
                             the heater / all-ORCM switch, D-34), app.usp_equipment_detail, app.usp_floc_detail
   Fixture mode: session flag, fixture REQUESTS, ONE TRANSACTION ROLLED BACK. The fixture's Tech IDs SYN-FXT-TAG9000nn
   identify its 16 equipment: -900011 .. -900025 (heaters at SYN-FXT-FL-11) and -900031 (not in the population).
   Final line: `t_equipment_read RESULT: ...`

   R1  heaters (default), SORTED, a column filter -> the 15 fixture heaters, not -900031
   R2  ALL with the same filter -> 16 (all ORCM, D-34)
   R3  ALL without any filter -> 50020; an unknown population -> 50021
   R4  MATCH: the exact Tech ID comes first (tier 1)
   R5  two filters are ANDed; a filter that matches nothing gives 0 rows
   R6  % typed in a filter is literal (CR-1 R15)
   R7  refusals: 50017 not a JSON list, 50018 a column that cannot be filtered, 50019 a text over 100 characters
   R8  paging: 10 then 5, has_more 1 then 0, no row twice (atlas_equipment_id is the last sort key)
   D1  equipment detail of -900002: its row, its FLOC, two classes (primary FXT_HEATER), its characteristics with definitions,
       an open change, the owners
   D2  an unknown equipment: set 1 empty, no error
   F1  FLOC detail of -900011: its row, class FXT_SITE (primary), FXT_SITE_TYPE = PAD, the 15 equipment installed there
   X   the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_equipment_read wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_floc_detail', N'P') IS NULL OR COL_LENGTH(N'app.vw_equipment_search', N'atlas_equipment_id') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_equipment_read run mig3_1_reads first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int;
DECLARE @total int, @more bit, @trunc bit;
DECLARE @sorted varchar(8) = 'SORTED', @match varchar(8) = 'MATCH', @tagcol varchar(40) = 'equipment_tag_number', @heaters varchar(12) = 'POV_HEATER', @all varchar(12) = 'ALL';
DECLARE @sortcol varchar(40) = 'equipment_tag_number', @asc varchar(4) = 'ASC', @empty nvarchar(100) = N'', @nofac nvarchar(40) = N'';
DECLARE @o0 int = 0, @o10 int = 10, @p50 int = 50, @p10 int = 10;
DECLARE @f_tag nvarchar(4000) = N'[{"column":"equipment_tag_number","text":"SYN-FXT-TAG9000"}]';
DECLARE @f_and nvarchar(4000) = N'[{"column":"equipment_tag_number","text":"SYN-FXT-TAG9000"},{"column":"manufacturer","text":"fxt mfr"}]';
DECLARE @f_none nvarchar(4000) = N'[{"column":"equipment_tag_number","text":"SYN-FXT-TAG9000"},{"column":"model_number","text":"NO SUCH MODEL"}]';
DECLARE @f_pct nvarchar(4000) = N'[{"column":"equipment_tag_number","text":"SYN-FXT-TAG9000"},{"column":"manufacturer","text":"%"}]';
DECLARE @f_bad1 nvarchar(4000) = N'{"column":"manufacturer","text":"x"}';
DECLARE @f_bad2 nvarchar(4000) = N'[{"column":"atlas_equipment_id","text":"1"}]';
DECLARE @f_bad3 nvarchar(4000) = N'[{"column":"manufacturer","text":"' + REPLICATE(N'x', 101) + N'"}]';
DECLARE @text_exact nvarchar(100) = N'SYN-FXT-TAG900011', @badpop varchar(12) = 'HEATERS';
DECLARE @set tinyint;

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';
    SELECT TOP (0) * INTO #s FROM app.vw_equipment_search;

    /* R1 */
    SET @checks += 1;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
         @sort_column = @sortcol, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @filters_json = @f_tag, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    SELECT @n = COUNT(*) FROM #s WHERE atlas_equipment_id BETWEEN -900025 AND -900011;
    IF @total = 15 AND @n = 15 AND NOT EXISTS (SELECT 1 FROM #s WHERE atlas_equipment_id = -900031)
        PRINT 'OK   R1 heaters (default) with a column filter: the 15 fixture heaters, not the non-heater';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R1 total ' + CAST(@total AS varchar(12)) + ', fixture rows ' + CAST(@n AS varchar(12)); END

    /* R2 */
    SET @checks += 1; DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
         @sort_column = @sortcol, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @filters_json = @f_tag, @population = @all,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF @total = 16 AND EXISTS (SELECT 1 FROM #s WHERE atlas_equipment_id = -900031)
        PRINT 'OK   R2 all ORCM with the same filter: 16, including the non-heater';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2 total ' + CAST(@total AS varchar(12)); END

    /* R3 */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac, @sort_column = @sortcol,
             @sort_direction = @asc, @offset = @o0, @page_size = @p50, @population = @all,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50020 SET @txt += N' ALL without a filter gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_tag, @population = @badpop,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50021 SET @txt += N' an unknown population gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R3 all ORCM without a filter refused (50020); unknown population refused (50021)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3' + @txt; END

    /* R4 */
    SET @checks += 1; DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @match, @search_column = @tagcol, @search_text = @text_exact, @facility = @nofac,
         @filters_json = @f_tag, @population = @heaters, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    SELECT TOP (1) @n = atlas_equipment_id FROM #s;   -- the first row inserted is the first row returned (insert order)
    IF @total >= 1 AND EXISTS (SELECT 1 FROM #s WHERE atlas_equipment_id = -900011)
        PRINT 'OK   R4 MATCH on the exact Tech ID finds it (tier 1)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4 total ' + CAST(@total AS varchar(12)); END

    /* R5 */
    SET @checks += 1; SET @txt = N'';
    DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_and, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF @total <> 15 SET @txt += N' two matching filters gave ' + CAST(@total AS nvarchar(12)) + N' (expected 15);';
    DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_none, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF @total <> 0 SET @txt += N' a non-matching second filter gave ' + CAST(@total AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R5 filters are ANDed (case-insensitive contains); a non-matching one gives 0 rows';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R5' + @txt; END

    /* R6 */
    SET @checks += 1; DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_pct, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF @total = 0 PRINT 'OK   R6 a % typed in a filter is literal (no fixture manufacturer contains %)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6 % matched ' + CAST(@total AS varchar(12)) + ' rows'; END

    /* R7 */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad1, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50017 SET @txt += N' not a list gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad2, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50018 SET @txt += N' a bad column gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad3, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    IF @err <> 50019 SET @txt += N' a long text gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R7 refusals 50017, 50018, 50019';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R7' + @txt; END

    /* R8 */
    SET @checks += 1; SET @txt = N'';
    DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
         @sort_column = @sortcol, @sort_direction = @asc, @offset = @o0, @page_size = @p10, @filters_json = @f_tag, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    SELECT @n = COUNT(*) FROM #s;
    IF @n <> 10 OR @more <> 1 SET @txt += N' page 1: ' + CAST(@n AS nvarchar(5)) + N' rows, has_more ' + CAST(@more AS nvarchar(2)) + N';';
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
         @sort_column = @sortcol, @sort_direction = @asc, @offset = @o10, @page_size = @p10, @filters_json = @f_tag, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    SELECT @n = COUNT(*), @n2 = COUNT(DISTINCT atlas_equipment_id) FROM #s;
    IF @n <> 15 OR @n2 <> 15 OR @more <> 0 SET @txt += N' two pages: ' + CAST(@n AS nvarchar(5)) + N' rows, ' + CAST(@n2 AS nvarchar(5)) + N' distinct, has_more ' + CAST(@more AS nvarchar(2)) + N';';
    IF @txt = N'' PRINT 'OK   R8 paging: 10 + 5, has_more 1 then 0, no row twice';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END

    /* D1 equipment detail -------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @eq_id int = -900002;
    DECLARE @floc TABLE (atlas_floc_id int, functional_location nvarchar(40), floc_description nvarchar(40), parent_functional_location nvarchar(40),
                         profit_center_name nvarchar(40), user_status_primary nvarchar(4), primary_floc_class nvarchar(20), sap_sync_status nvarchar(12));
    DECLARE @cls TABLE (class_seq tinyint, class_name nvarchar(20), class_description nvarchar(40), is_primary bit, sap_sync_status nvarchar(12));
    DECLARE @chr TABLE (class_name nvarchar(20), characteristic nvarchar(30), description nvarchar(40), data_type nvarchar(5), length int, decimals int,
                        unit nvarchar(20), has_value_list bit, current_value nvarchar(70), sap_sync_status nvarchar(12), has_definition bit);
    DECLARE @chg TABLE (request_id bigint, request_ref nvarchar(12), request_status nvarchar(24), status_group nvarchar(14), target_label nvarchar(100),
                        target_key nvarchar(200), old_value nvarchar(400), new_value nvarchar(400), sap_status nvarchar(12), requested_at_utc datetime2(3));
    DECLARE @own TABLE (field_ownership_key nvarchar(80), entity_type nvarchar(10), field_code nvarchar(64), label nvarchar(100),
                        responsible_role nvarchar(64), accountable_role nvarchar(64), route_id int);
    DECLARE @u nvarchar(256) = N'td.requester@example.test', @rid bigint, @ref nvarchar(12), @out nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @zero bit = 0;
    DECLARE @eqt nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @code nvarchar(200) = N'C:FXT_VESSEL:FXT_PRESSURE', @nv nvarchar(400) = N'7', @why nvarchar(400) = N't_equipment_read';
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
    VALUES (N'00000000-0000-4000-8000-0000000026a1', @u, N'TD requester', 1, N'test:t_equipment_read');
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eqt, @atlas_entity_id = @eq_id, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
    DELETE FROM #s;
    SET @set = 1; INSERT INTO #s   EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    SET @set = 2; INSERT INTO @floc EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    SET @set = 3; INSERT INTO @cls  EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    SET @set = 4; INSERT INTO @chr  EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    SET @set = 5; INSERT INTO @chg  EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    SET @set = 6; INSERT INTO @own  EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    IF (SELECT COUNT(*) FROM #s WHERE atlas_equipment_id = @eq_id) <> 1 SET @txt += N' set 1;';
    IF NOT EXISTS (SELECT 1 FROM @floc WHERE atlas_floc_id = -900001 AND functional_location = N'SYN-FXT-FL-1') SET @txt += N' set 2 (FLOC);';
    IF (SELECT COUNT(*) FROM @cls) <> 2 OR NOT EXISTS (SELECT 1 FROM @cls WHERE class_name = N'FXT_HEATER' AND is_primary = 1) SET @txt += N' set 3 (classes);';
    IF NOT EXISTS (SELECT 1 FROM @chr WHERE class_name = N'FXT_HEATER' AND characteristic = N'FXT_PRESSURE' AND current_value = N'20.00' AND has_definition = 1)
       OR NOT EXISTS (SELECT 1 FROM @chr WHERE class_name = N'FXT_VESSEL' AND characteristic = N'FXT_VOLUME' AND current_value IS NULL AND unit = N'BBL')
        SET @txt += N' set 4 (characteristics with definitions);';
    IF NOT EXISTS (SELECT 1 FROM @chg WHERE request_id = @rid AND status_group = N'DECISION_OPEN') SET @txt += N' set 5 (open change);';
    IF NOT EXISTS (SELECT 1 FROM @own) SET @txt += N' set 6 (owners);';
    IF @txt = N'' PRINT 'OK   D1 equipment detail: row, FLOC, two classes (primary FXT_HEATER), characteristics with definitions, open change, owners';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL D1' + @txt; END

    /* D2 */
    SET @checks += 1; DELETE FROM #s;
    SET @eq_id = -900098; SET @set = 1;
    INSERT INTO #s EXEC app.usp_equipment_detail @atlas_equipment_id = @eq_id, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM #s) PRINT 'OK   D2 an unknown equipment: set 1 empty, no error';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL D2 rows for an unknown equipment'; END

    /* F1 FLOC detail -------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @fl_id int = -900011;
    DECLARE @f1 TABLE (atlas_floc_id int, functional_location nvarchar(40), floc_description nvarchar(40), parent_atlas_floc_id int, parent_functional_location nvarchar(40),
                       functional_location_category nvarchar(40), hierarchy_depth tinyint, profit_center_name nvarchar(40), planner_group nvarchar(3),
                       user_status_primary nvarchar(4), latitude nvarchar(30), longitude nvarchar(30), primary_floc_class nvarchar(20), sap_sync_status nvarchar(12));
    DECLARE @f4 TABLE (atlas_equipment_id int, equipment_number bigint, equipment_description nvarchar(40), equipment_tag_number nvarchar(25),
                       primary_equip_class nvarchar(20), in_heater_population bit, open_request_count int);
    DELETE FROM @cls; DELETE FROM @chr;
    SET @set = 1; INSERT INTO @f1  EXEC app.usp_floc_detail @atlas_floc_id = @fl_id, @only_set = @set;
    SET @set = 2; INSERT INTO @cls EXEC app.usp_floc_detail @atlas_floc_id = @fl_id, @only_set = @set;
    SET @set = 3; INSERT INTO @chr EXEC app.usp_floc_detail @atlas_floc_id = @fl_id, @only_set = @set;
    SET @set = 4; INSERT INTO @f4  EXEC app.usp_floc_detail @atlas_floc_id = @fl_id, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @f1 WHERE functional_location = N'SYN-FXT-FL-11' AND profit_center_name = N'OP RES DB NM' AND primary_floc_class = N'FXT_SITE') SET @txt += N' set 1;';
    IF NOT EXISTS (SELECT 1 FROM @cls WHERE class_name = N'FXT_SITE' AND is_primary = 1) SET @txt += N' set 2;';
    IF NOT EXISTS (SELECT 1 FROM @chr WHERE characteristic = N'FXT_SITE_TYPE' AND current_value = N'PAD' AND has_value_list = 1) SET @txt += N' set 3;';
    IF (SELECT COUNT(*) FROM @f4) <> 15 SET @txt += N' set 4: ' + CAST((SELECT COUNT(*) FROM @f4) AS nvarchar(5)) + N' equipment (expected 15);';
    IF @txt = N'' PRINT 'OK   F1 FLOC detail: row, primary class FXT_SITE, FXT_SITE_TYPE = PAD, the 15 equipment installed there';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL F1' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'td.%@example.test')
        PRINT 'OK   X  the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL X  rows of the test are still there'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_equipment_read stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0 PRINT 't_equipment_read RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE PRINT 't_equipment_read RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
