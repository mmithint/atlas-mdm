/* =====================================================================
   t_equipment_read.sql      app.usp_equipment_search (column filters, D-35; heaters / all ORCM, D-34), app.usp_equipment_detail
                             and app.usp_floc_detail, on the data engineer's seed (PLAN_3.0/03 sections 3.2 "Tests run on the
                             seed" and 3.3; decision D-93)
   Rewritten for the seed in Goal 3 (MIG-9; the fixture heaters SYN-FXT-... are gone, D-92). The filter texts are taken from
   seed heaters at run time (a profit centre, a manufacturer, a Tech ID, a parent FLOC) and every expected count is computed
   from app.vw_equipment_search with the procedure's own escaping, so the checks hold whatever the seed holds.
   Runs on the seed: ONE TRANSACTION ROLLED BACK (D1 makes one request); never writes his schemas (F-15); prints only OK /
   FAIL / SKIP / INFO lines with codes and counts, never a value, a name, a class, a FLOC or a profit centre (hard rule 3).
   The synthetic person (@example.test) exists only inside the rolled-back transaction. Final line: `t_equipment_read RESULT: ...`

   R1  heaters (default), SORTED, a column filter on a seed heater's profit centre -> every matching heater (total), only
       heaters, only matches; the same text as a SORTED search text on that column gives the same total
   R2  ALL with the same filter -> every matching equipment of ORCM (D-34), at least the heaters
   R3  refusals: 50011 mode, 50012 direction, 50013 offset / page size, 50014 column not searchable, 50015 MATCH without
       text, 50016 sort column, 50020 ALL without any filter, 50021 unknown population
   R4  MATCH on a seed heater's exact Tech ID: closest first (the exact match is the first row, tier 1 before the rest), the
       total is the capped tier count
   R5  two filters are ANDed (profit centre and a manufacturer of that group); a filter that matches nothing gives 0
   R6  % and _ typed in a filter are literal (CR-1 R15)
   R7  refusals: 50017 not a JSON list / an entry without text, 50018 a column that cannot be filtered, 50019 a text over
       100 characters / more than 20 filters
   R8  paging: page 1 and 2 hold no row twice, has_more 1 then as expected; the last row alone has has_more 0
   R9  sort: a SORTED page by equipment_number ASC and DESC holds exactly the first rows of that order (atlas_equipment_id
       breaks ties)
   R10 facility drill-down: @facility = a seed parent FLOC gives its heaters; ALL with only a facility is allowed
   D1  equipment detail of a seed heater: the seven result sets (row, FLOC, classes with one primary, characteristics with
       definitions, open changes incl. a new request, owners, rule status)
   D2  an unknown equipment: set 1 and set 3 empty, no error
   F1  FLOC detail of that heater's FLOC: the six result sets (row, classes, characteristics, installed equipment incl. the
       heater, children, open changes)
   F2  an unknown FLOC: set 1 empty, no error
   X   the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_equipment_read wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_equipment_search', N'P') IS NULL OR OBJECT_ID(N'app.usp_equipment_detail', N'P') IS NULL
   OR OBJECT_ID(N'app.usp_floc_detail', N'P') IS NULL OR COL_LENGTH(N'app.vw_equipment_search', N'atlas_equipment_id') IS NULL
BEGIN
    PRINT 'FAIL t_equipment_read run the cutover object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @m int, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @total int, @more bit, @trunc bit, @set tinyint, @zero bit = 0;
DECLARE @sorted varchar(8) = 'SORTED', @match varchar(8) = 'MATCH', @badmode varchar(8) = 'FUZZY', @heaters varchar(12) = 'POV_HEATER', @all varchar(12) = 'ALL',
        @badpop varchar(12) = 'HEATERS', @asc varchar(4) = 'ASC', @desc varchar(4) = 'DESC', @baddir varchar(4) = 'UP';
DECLARE @tagcol varchar(40) = 'equipment_tag_number', @pccol varchar(40) = 'profit_center_name', @nocol varchar(40) = 'model_number',
        @sortnum varchar(40) = 'equipment_number', @badsort varchar(40) = 'no_such_column';
DECLARE @empty nvarchar(100) = N'', @nofac nvarchar(40) = N'', @o0 int = 0, @om1 int = -1, @p0 int = 0, @p50 int = 50, @p101 int = 101, @p int, @off int;
DECLARE @pc nvarchar(100), @pat nvarchar(400), @mfr nvarchar(100), @pat2 nvarchar(400), @tag nvarchar(100), @tesc nvarchar(400), @fac nvarchar(40);
DECLARE @exp_h int, @exp_all int, @exp int, @t1 int, @t2 int, @t3 int;
DECLARE @f_pc nvarchar(4000), @f_and nvarchar(4000), @f_none nvarchar(4000), @f_pct nvarchar(4000), @f_us nvarchar(4000);
DECLARE @f_bad1 nvarchar(4000) = N'{"column":"manufacturer","text":"x"}', @f_bad1b nvarchar(4000) = N'[{"column":"manufacturer"}]',
        @f_bad2 nvarchar(4000) = N'[{"column":"atlas_equipment_id","text":"1"}]',
        @f_bad3 nvarchar(4000) = N'[{"column":"manufacturer","text":"' + REPLICATE(N'x', 101) + N'"}]', @f_bad4 nvarchar(4000);
DECLARE @cols nvarchar(max), @sql nvarchar(max);
DECLARE @h int, @hf int, @gone int, @flgone int, @rid bigint, @ref nvarchar(12), @out nvarchar(24), @rg nvarchar(64), @ag nvarchar(64);
DECLARE @u nvarchar(256) = N'td.requester@example.test', @eqt nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL',
        @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'SYN TD VALUE', @why nvarchar(400) = N't_equipment_read';
DECLARE @floc TABLE (atlas_floc_id int NULL, functional_location nvarchar(400) NULL, floc_description nvarchar(400) NULL, parent_functional_location nvarchar(400) NULL,
                     profit_center_name nvarchar(400) NULL, user_status_primary nvarchar(400) NULL, primary_floc_class nvarchar(400) NULL, sap_sync_status nvarchar(400) NULL);
DECLARE @cls TABLE (class_seq int NULL, class_name nvarchar(400) NULL, class_description nvarchar(400) NULL, is_primary bit NULL, sap_sync_status nvarchar(400) NULL);
DECLARE @chr TABLE (class_name nvarchar(400) NULL, characteristic nvarchar(400) NULL, description nvarchar(400) NULL, data_type nvarchar(400) NULL, length int NULL,
                    decimals int NULL, unit nvarchar(400) NULL, has_value_list bit NULL, current_value nvarchar(400) NULL, sap_sync_status nvarchar(400) NULL,
                    has_definition bit NULL);
DECLARE @chg TABLE (request_id bigint NULL, request_ref nvarchar(12) NULL, request_status nvarchar(24) NULL, status_group nvarchar(14) NULL, target_label nvarchar(400) NULL,
                    target_key nvarchar(400) NULL, old_value nvarchar(400) NULL, new_value nvarchar(400) NULL, sap_status nvarchar(400) NULL, requested_at_utc datetime2(3) NULL);
DECLARE @own TABLE (field_ownership_key nvarchar(80) NULL, entity_type nvarchar(10) NULL, field_code nvarchar(64) NULL, label nvarchar(100) NULL,
                    responsible_role nvarchar(64) NULL, accountable_role nvarchar(64) NULL, route_id int NULL);
DECLARE @badge TABLE (rule_id nvarchar(64) NULL, rule_version int NULL, rule_name nvarchar(400) NULL, severity nvarchar(20) NULL, request_mode nvarchar(20) NULL,
                      rule_status nvarchar(20) NULL, run_id bigint NULL, checked_at_utc datetime2(3) NULL, result_count int NULL, result_id bigint NULL,
                      violation_description nvarchar(400) NULL, note nvarchar(400) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
                      fix_target_code nvarchar(200) NULL, fix_target_label nvarchar(200) NULL, fix_value nvarchar(400) NULL, request_id bigint NULL,
                      request_ref nvarchar(12) NULL, request_status nvarchar(24) NULL, request_outcome nvarchar(24) NULL);
DECLARE @f1 TABLE (atlas_floc_id int NULL, functional_location nvarchar(400) NULL, floc_description nvarchar(400) NULL, parent_atlas_floc_id int NULL,
                   parent_functional_location nvarchar(400) NULL, functional_location_category nvarchar(400) NULL, hierarchy_depth int NULL,
                   profit_center_name nvarchar(400) NULL, planner_group nvarchar(400) NULL, user_status_primary nvarchar(400) NULL, latitude nvarchar(400) NULL,
                   longitude nvarchar(400) NULL, primary_floc_class nvarchar(400) NULL, sap_sync_status nvarchar(400) NULL);
DECLARE @f4 TABLE (atlas_equipment_id int NULL, equipment_number bigint NULL, equipment_description nvarchar(400) NULL, equipment_tag_number nvarchar(400) NULL,
                   primary_equip_class nvarchar(400) NULL, in_heater_population bit NULL, open_request_count int NULL);
DECLARE @f5 TABLE (atlas_floc_id int NULL, functional_location nvarchar(400) NULL, floc_description nvarchar(400) NULL);

BEGIN TRY
/* ---- what the seed offers (read only; nothing printed but counts) --------------------------------------------------------- */
SELECT TOP (1) @pc = LTRIM(RTRIM(s.profit_center_name))
FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND LEN(LTRIM(RTRIM(s.profit_center_name))) BETWEEN 1 AND 100
GROUP BY LTRIM(RTRIM(s.profit_center_name))
ORDER BY COUNT(*) DESC, LTRIM(RTRIM(s.profit_center_name));
SET @pat = N'%' + REPLACE(REPLACE(REPLACE(REPLACE(@pc, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[') + N'%';
SELECT @exp_h = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\';
SELECT @exp_all = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\';
SET @f_pc = (SELECT N'profit_center_name' AS [column], @pc AS [text] FOR JSON PATH);
SELECT TOP (1) @mfr = LTRIM(RTRIM(s.manufacturer))
FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\' AND LEN(LTRIM(RTRIM(s.manufacturer))) BETWEEN 1 AND 100
ORDER BY s.atlas_equipment_id;
SET @pat2 = N'%' + REPLACE(REPLACE(REPLACE(REPLACE(@mfr, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[') + N'%';
SET @f_and = (SELECT v.[column], v.[text] FROM (VALUES (1, N'profit_center_name', @pc), (2, N'manufacturer', @mfr)) AS v (k, [column], [text]) ORDER BY v.k FOR JSON PATH);
SET @f_none = (SELECT v.[column], v.[text] FROM (VALUES (1, N'profit_center_name', @pc), (2, N'manufacturer', N'SYN~NO~SUCH~MAKER~0')) AS v (k, [column], [text]) ORDER BY v.k FOR JSON PATH);
SET @f_pct = N'[{"column":"manufacturer","text":"%"}]';
SET @f_us = N'[{"column":"manufacturer","text":"_"}]';
SET @f_bad4 = (SELECT TOP (21) N'manufacturer' AS [column], N'x' AS [text] FROM sys.all_objects FOR JSON PATH);
SELECT TOP (1) @tag = s.equipment_tag_number
FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND LEN(s.equipment_tag_number) BETWEEN 1 AND 100 AND s.equipment_tag_number = LTRIM(RTRIM(s.equipment_tag_number))
ORDER BY s.atlas_equipment_id;
SET @tesc = REPLACE(REPLACE(REPLACE(REPLACE(@tag, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[');
SELECT TOP (1) @fac = s.parent_functional_location
FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND s.parent_functional_location IS NOT NULL AND LEN(s.parent_functional_location) <= 40
  AND s.parent_functional_location = LTRIM(RTRIM(s.parent_functional_location))
GROUP BY s.parent_functional_location
ORDER BY COUNT(*) DESC, s.parent_functional_location;
SELECT TOP (1) @h = s.atlas_equipment_id, @hf = s.atlas_floc_id
FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND s.class_count >= 1 AND s.atlas_floc_id IS NOT NULL AND s.open_request_count = 0 AND s.pending_sap_count = 0
  AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t WHERE t.target_code = @code AND ISNULL(t.is_ambiguous, 0) = 0)
ORDER BY CASE WHEN s.class_count >= 2 THEN 0 ELSE 1 END, s.atlas_equipment_id;
SET @gone = ISNULL((SELECT MAX(e.atlas_equipment_id) FROM app.vw_gold_equipment AS e), 0) + 1000;
SET @flgone = ISNULL((SELECT MAX(f.atlas_floc_id) FROM app.vw_gold_floc AS f), 0) + 1000;
SELECT @cols = STRING_AGG(CAST(QUOTENAME(c.name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY c.column_id)
FROM sys.columns AS c WHERE c.object_id = OBJECT_ID(N'app.vw_equipment_search');

    BEGIN TRANSACTION;
    SELECT TOP (0) * INTO #s FROM app.vw_equipment_search;
    SELECT TOP (0) * INTO #m FROM app.vw_equipment_search;
    ALTER TABLE #m ADD rn int IDENTITY(1, 1) NOT NULL;
    PRINT 'INFO heaters in the busiest profit centre: ' + CAST(ISNULL(@exp_h, 0) AS varchar(12)) + ' (all ORCM equipment there: ' + CAST(ISNULL(@exp_all, 0) AS varchar(12))
        + '); a Tech ID ' + CASE WHEN @tag IS NULL THEN 'not found' ELSE 'found' END + '; a parent FLOC ' + CASE WHEN @fac IS NULL THEN 'not found' ELSE 'found' END
        + '; a detail heater ' + CASE WHEN @h IS NULL THEN 'not found' ELSE 'found' END;

    /* ---- R1 heaters, a column filter -------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF ISNULL(@exp_h, 0) = 0
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R1 no heater has a profit centre (R2, R5, R8, R9 are skipped too)';
    END
    ELSE
    BEGIN
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        SELECT @n = COUNT(*) FROM #s;
        IF ISNULL(@total, -1) <> @exp_h SET @txt += N' total ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N', expected ' + CAST(@exp_h AS nvarchar(12)) + N';';
        IF @n <> CASE WHEN @exp_h > 50 THEN 50 ELSE @exp_h END SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' rows on page 1;';
        IF EXISTS (SELECT 1 FROM #s WHERE in_heater_population = 0 OR NOT (profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\'))
            SET @txt += N' a row is not a heater or does not match;';
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @pccol, @search_text = @pc, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        IF ISNULL(@total, -1) <> @exp_h SET @txt += N' the same text as a search text gave ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   R1 heaters (default) with a column filter: ' + CAST(@exp_h AS varchar(12)) + ' matches, all heaters and matching; the same text as a search text agrees';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R1' + @txt; END
    END

    /* ---- R2 all ORCM ----------------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF ISNULL(@exp_h, 0) = 0
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R2 see R1';
    END
    ELSE
    BEGIN
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @filters_json = @f_pc, @population = @all,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        IF ISNULL(@total, -1) = @exp_all AND @exp_all >= @exp_h
            PRINT 'OK   R2 all ORCM with the same filter: ' + CAST(@exp_all AS varchar(12)) + ' matches, heaters or not';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R2 total ' + CAST(ISNULL(@total, -1) AS varchar(12)) + ', expected ' + CAST(@exp_all AS varchar(12)); END
    END

    /* ---- R3 refusals of the call ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @badmode, @search_column = @tagcol, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50011 SET @txt += N' a bad mode gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @sort_direction = @baddir, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50012 SET @txt += N' a bad direction gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @offset = @om1, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50013 SET @txt += N' offset -1 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @page_size = @p0, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50013 SET @txt += N' page size 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @page_size = @p101, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50013 SET @txt += N' page size 101 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @nocol, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50014 SET @txt += N' a column that cannot be searched gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @match, @search_column = @tagcol, @search_text = @empty, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50015 SET @txt += N' MATCH without text gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @sort_column = @badsort, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50016 SET @txt += N' an unknown sort column gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac, @population = @all,
                   @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50020 SET @txt += N' ALL without a filter gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_pct, @population = @badpop,
                   @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50021 SET @txt += N' an unknown population gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R3 refusals 50011, 50012, 50013 (offset, page size 0 and 101), 50014, 50015, 50016, 50020 (all ORCM without a filter), 50021';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R3' + @txt; END

    /* ---- R4 MATCH: closest first ------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @tag IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R4 no seed heater has a Tech ID';
    END
    ELSE
    BEGIN
        SELECT @t1 = SUM(CASE WHEN s.equipment_tag_number = @tag THEN 1 ELSE 0 END),
               @t2 = SUM(CASE WHEN s.equipment_tag_number <> @tag AND s.equipment_tag_number LIKE @tesc + N'%' ESCAPE N'\' THEN 1 ELSE 0 END),
               @t3 = SUM(CASE WHEN s.equipment_tag_number <> @tag AND NOT (s.equipment_tag_number LIKE @tesc + N'%' ESCAPE N'\') THEN 1 ELSE 0 END)
        FROM app.vw_equipment_search AS s
        WHERE s.in_heater_population = 1 AND s.equipment_tag_number LIKE N'%' + @tesc + N'%' ESCAPE N'\';
        SET @exp = CASE WHEN @t1 > 200 THEN 200 ELSE ISNULL(@t1, 0) END + CASE WHEN @t2 > 500 THEN 500 ELSE ISNULL(@t2, 0) END
                 + CASE WHEN @t3 > 500 THEN 500 ELSE ISNULL(@t3, 0) END;
        /* the rows in the order they arrive (rn), through dynamic SQL so the identity column can be left out */
        SET @sql = N'INSERT INTO #m (' + @cols + N') EXEC app.usp_equipment_search @mode = @p_mode, @search_column = @p_col, @search_text = @p_text, '
                 + N'@population = @p_pop, @total_matches = @p_total OUTPUT, @has_more = @p_more OUTPUT, @truncated = @p_trunc OUTPUT;';
        EXEC sys.sp_executesql @sql, N'@p_mode varchar(8), @p_col varchar(40), @p_text nvarchar(100), @p_pop varchar(12), @p_total int OUTPUT, @p_more bit OUTPUT, @p_trunc bit OUTPUT',
             @p_mode = @match, @p_col = @tagcol, @p_text = @tag, @p_pop = @heaters, @p_total = @total OUTPUT, @p_more = @more OUTPUT, @p_trunc = @trunc OUTPUT;
        IF ISNULL(@total, -1) <> @exp SET @txt += N' total ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N', expected ' + CAST(@exp AS nvarchar(12)) + N';';
        IF (SELECT COUNT(*) FROM #m) <> @exp SET @txt += N' the rows returned are not the capped tier count;';
        IF NOT EXISTS (SELECT 1 FROM #m WHERE rn = 1 AND equipment_tag_number = @tag) SET @txt += N' the exact Tech ID is not the first row;';
        IF EXISTS (SELECT 1 FROM #m AS a JOIN #m AS b ON b.rn < a.rn WHERE a.equipment_tag_number = @tag AND b.equipment_tag_number <> @tag)
            SET @txt += N' a closer row comes after a farther one;';
        IF @more <> 0 SET @txt += N' MATCH answered has_more 1;';
        IF @txt = N'' PRINT 'OK   R4 MATCH on an exact Tech ID: the exact match first (tier 1), then the rest; total ' + CAST(@exp AS varchar(12)) + ' (capped tiers)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R4' + @txt; END
    END

    /* ---- R5 two filters are ANDed --------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF ISNULL(@exp_h, 0) = 0
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R5 see R1';
    END
    ELSE
    BEGIN
        IF @mfr IS NOT NULL
        BEGIN
            SELECT @exp = COUNT(*) FROM app.vw_equipment_search AS s
            WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\'
              AND s.manufacturer COLLATE DATABASE_DEFAULT LIKE @pat2 ESCAPE N'\';
            DELETE FROM #s;
            INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_and, @population = @heaters,
                 @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
            IF ISNULL(@total, -1) <> @exp OR @exp < 1 SET @txt += N' two matching filters gave ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N', expected ' + CAST(@exp AS nvarchar(12)) + N';';
        END
        SELECT @exp = COUNT(*) FROM app.vw_equipment_search AS s
        WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\'
          AND s.manufacturer COLLATE DATABASE_DEFAULT LIKE N'%SYN~NO~SUCH~MAKER~0%';
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_none, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        IF ISNULL(@total, -1) <> @exp SET @txt += N' a non-matching second filter gave ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N';';
        SET @line = CASE WHEN @mfr IS NULL THEN N' (no manufacturer in that group: only the non-matching pair tried)' ELSE N'' END;
        IF @txt = N'' PRINT 'OK   R5 filters are ANDed (case-insensitive contains); a non-matching one gives 0 rows' + @line;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R5' + @txt; END
    END

    /* ---- R6 % and _ are literal --------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT @exp = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND CHARINDEX(N'%', s.manufacturer) > 0;
    DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_pct, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF ISNULL(@total, -1) <> @exp SET @txt += N' % matched ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N' rows, expected ' + CAST(@exp AS nvarchar(12)) + N';';
    SELECT @exp = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND CHARINDEX(N'_', s.manufacturer) > 0;
    DELETE FROM #s;
    INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_us, @population = @heaters,
         @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
    IF ISNULL(@total, -1) <> @exp SET @txt += N' _ matched ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N' rows, expected ' + CAST(@exp AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R6 % and _ typed in a filter are literal (only manufacturers that contain them match)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R6' + @txt; END

    /* ---- R7 refusals of the filters ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad1, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50017 SET @txt += N' not a list gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad1b, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50017 SET @txt += N' an entry without text gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad2, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50018 SET @txt += N' a bad column gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad3, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50019 SET @txt += N' a long text gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @filters_json = @f_bad4, @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50019 SET @txt += N' 21 filters gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @txt = N'' PRINT 'OK   R7 refusals 50017 (not a list, an entry without text), 50018 (a column that cannot be filtered), 50019 (a text over 100 characters, 21 filters)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL R7' + @txt; END

    /* ---- R8 paging ---------------------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF ISNULL(@exp_h, 0) < 2
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R8 fewer than two heaters match the filter (see R1)';
    END
    ELSE
    BEGIN
        SET @p = CASE WHEN @exp_h > 20 THEN 10 ELSE @exp_h / 2 END;
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        SELECT @n = COUNT(*) FROM #s;
        IF @n <> @p OR @more <> 1 SET @txt += N' page 1: ' + CAST(@n AS nvarchar(5)) + N' rows, has_more ' + CAST(@more AS nvarchar(2)) + N';';
        SET @off = @p;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @off, @page_size = @p, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        SELECT @n = COUNT(*), @n2 = COUNT(DISTINCT atlas_equipment_id) FROM #s;
        SET @m = @p + CASE WHEN @exp_h - @p > @p THEN @p ELSE @exp_h - @p END;
        IF @n <> @m OR @n2 <> @m OR @more <> CASE WHEN 2 * @p < @exp_h THEN 1 ELSE 0 END
            SET @txt += N' two pages: ' + CAST(@n AS nvarchar(5)) + N' rows, ' + CAST(@n2 AS nvarchar(5)) + N' distinct, has_more ' + CAST(@more AS nvarchar(2)) + N';';
        DELETE FROM #s;
        SET @off = @exp_h - 1;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @off, @page_size = @p50, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        IF (SELECT COUNT(*) FROM #s) <> 1 OR @more <> 0 SET @txt += N' the last row alone is not one row with has_more 0;';
        IF @txt = N'' PRINT 'OK   R8 paging: pages of ' + CAST(@p AS varchar(12)) + ', no row twice, has_more as expected; the last row alone has has_more 0';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R8' + @txt; END
    END

    /* ---- R9 sort ------------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF ISNULL(@exp_h, 0) < 2
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R9 fewer than two heaters match the filter (see R1)';
    END
    ELSE
    BEGIN
        SET @p = CASE WHEN @exp_h > 20 THEN 10 ELSE @exp_h / 2 END;
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        SELECT @n = COUNT(*) FROM #s AS x
        WHERE x.atlas_equipment_id NOT IN (SELECT TOP (@p) s.atlas_equipment_id FROM app.vw_equipment_search AS s
                                           WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\'
                                           ORDER BY s.equipment_number ASC, s.atlas_equipment_id);
        IF @n > 0 SET @txt += N' ASC: ' + CAST(@n AS nvarchar(5)) + N' rows are not among the first of that order;';
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @nofac,
             @sort_column = @sortnum, @sort_direction = @desc, @offset = @o0, @page_size = @p, @filters_json = @f_pc, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        SELECT @n = COUNT(*) FROM #s AS x
        WHERE x.atlas_equipment_id NOT IN (SELECT TOP (@p) s.atlas_equipment_id FROM app.vw_equipment_search AS s
                                           WHERE s.in_heater_population = 1 AND s.profit_center_name COLLATE DATABASE_DEFAULT LIKE @pat ESCAPE N'\'
                                           ORDER BY s.equipment_number DESC, s.atlas_equipment_id);
        IF @n > 0 SET @txt += N' DESC: ' + CAST(@n AS nvarchar(5)) + N' rows are not among the first of that order;';
        IF @txt = N'' PRINT 'OK   R9 sort by equipment_number ASC and DESC: each page holds exactly the first rows of that order';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R9' + @txt; END
    END

    /* ---- R10 facility drill-down ------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF @fac IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP R10 no seed heater has a parent FLOC';
    END
    ELSE
    BEGIN
        SELECT @exp = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 AND s.parent_functional_location = @fac;
        SELECT @m = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.parent_functional_location = @fac;
        DELETE FROM #s;
        INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @fac,
             @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @population = @heaters,
             @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        IF ISNULL(@total, -1) <> @exp OR EXISTS (SELECT 1 FROM #s WHERE ISNULL(parent_functional_location, N'~') <> @fac)
            SET @txt += N' heaters: total ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N', expected ' + CAST(@exp AS nvarchar(12)) + N';';
        DELETE FROM #s;
        SET @err = 0;
        BEGIN TRY
            INSERT INTO #s EXEC app.usp_equipment_search @mode = @sorted, @search_column = @tagcol, @search_text = @empty, @facility = @fac,
                 @sort_column = @sortnum, @sort_direction = @asc, @offset = @o0, @page_size = @p50, @population = @all,
                 @total_matches = @total OUTPUT, @has_more = @more OUTPUT, @truncated = @trunc OUTPUT;
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 OR ISNULL(@total, -1) <> @m SET @txt += N' all ORCM with only a facility gave error ' + CAST(@err AS nvarchar(12)) + N' / total ' + ISNULL(CAST(@total AS nvarchar(12)), N'NULL') + N';';
        IF @txt = N'' PRINT 'OK   R10 facility drill-down: ' + CAST(@exp AS varchar(12)) + ' heaters under a seed parent FLOC (' + CAST(@m AS varchar(12)) + ' equipment with all ORCM; a facility alone is filter enough)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL R10' + @txt; END
    END

    /* ---- D1 equipment detail ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @h IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP D1 no seed heater with a class and a FLOC, without open requests, offers F:MANUFACTURER (F1 is skipped too)';
    END
    ELSE
    BEGIN
        INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
        VALUES (N'00000000-0000-4000-8000-0000000a2601', @u, N'TD requester', 1, N'test:t_equipment_read');
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eqt, @atlas_entity_id = @h, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u, @notify = @zero, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
        DELETE FROM #s;
        SET @set = 1; INSERT INTO #s    EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 2; INSERT INTO @floc EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 3; INSERT INTO @cls  EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 4; INSERT INTO @chr  EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 5; INSERT INTO @chg  EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 6; INSERT INTO @own  EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        SET @set = 7; INSERT INTO @badge EXEC app.usp_equipment_detail @atlas_equipment_id = @h, @only_set = @set;
        IF (SELECT COUNT(*) FROM #s WHERE atlas_equipment_id = @h) <> 1 OR (SELECT COUNT(*) FROM #s) <> 1 SET @txt += N' set 1 (the row);';
        IF (SELECT COUNT(*) FROM @floc) <> 1 OR NOT EXISTS (SELECT 1 FROM @floc WHERE atlas_floc_id = @hf) SET @txt += N' set 2 (its FLOC);';
        SELECT @n = COUNT(*) FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = @h AND c.equip_class IS NOT NULL;
        SELECT @m = CASE WHEN EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e JOIN app.vw_gold_equipment_class AS c
                                             ON c.atlas_equipment_id = e.atlas_equipment_id AND c.equip_class = e.primary_equip_class
                                      WHERE e.atlas_equipment_id = @h) THEN 1 ELSE 0 END;
        IF (SELECT COUNT(*) FROM @cls) <> @n OR (SELECT COUNT(*) FROM @cls WHERE is_primary = 1) <> @m SET @txt += N' set 3 (classes, one primary);';
        IF EXISTS (SELECT 1 FROM @chr AS x WHERE x.has_definition = 1 AND NOT EXISTS (SELECT 1 FROM @cls AS c WHERE c.class_name = x.class_name))
           OR EXISTS (SELECT 1 FROM @chr GROUP BY class_name, characteristic HAVING COUNT(*) > 1)
            SET @txt += N' set 4 (characteristics: one per class and characteristic, definitions only of assigned classes);';
        IF NOT EXISTS (SELECT 1 FROM @chg WHERE request_id = @rid AND status_group = N'DECISION_OPEN')
           OR (SELECT COUNT(*) FROM @chg) <> (SELECT COUNT(*) FROM app.vw_request_queue AS q
                                              WHERE q.entity_type = N'EQUIPMENT' AND q.atlas_entity_id = @h AND q.status_group <> N'CLOSED')
            SET @txt += N' set 5 (open changes, the new request among them);';
        IF (SELECT COUNT(*) FROM @own) = 0 OR (SELECT COUNT(*) FROM @own) <> (SELECT COUNT(*) FROM app.vw_field_ownership) SET @txt += N' set 6 (owners);';
        IF (SELECT COUNT(*) FROM @badge) <> (SELECT COUNT(*) FROM app.vw_equipment_rule_status AS r WHERE r.atlas_equipment_id = @h) SET @txt += N' set 7 (rule status);';
        SELECT @n = COUNT(*) FROM @chr; SELECT @n2 = COUNT(*) FROM @chr WHERE has_definition = 1; SELECT @m = COUNT(*) FROM @badge;
        SET @line = CAST(@n AS nvarchar(12)) + N' characteristics (' + CAST(@n2 AS nvarchar(12)) + N' with a SAP definition), ' + CAST(@m AS nvarchar(12)) + N' rule rows';
        IF @txt = N'' PRINT 'OK   D1 equipment detail of a seed heater: the seven sets agree with his tables and the app views; ' + @line;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL D1' + @txt; END
    END

    /* ---- D2 an unknown equipment ----------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DELETE FROM #s; DELETE FROM @cls;
    SET @set = 1; INSERT INTO #s   EXEC app.usp_equipment_detail @atlas_equipment_id = @gone, @only_set = @set;
    SET @set = 3; INSERT INTO @cls EXEC app.usp_equipment_detail @atlas_equipment_id = @gone, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM #s) AND NOT EXISTS (SELECT 1 FROM @cls) PRINT 'OK   D2 an unknown equipment: set 1 and set 3 empty, no error';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL D2 rows for an unknown equipment'; END

    /* ---- F1 FLOC detail ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @hf IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP F1 no detail heater (see D1)';
    END
    ELSE
    BEGIN
        DELETE FROM @cls; DELETE FROM @chr; DELETE FROM @chg;
        SET @set = 1; INSERT INTO @f1  EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        SET @set = 2; INSERT INTO @cls EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        SET @set = 3; INSERT INTO @chr EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        SET @set = 4; INSERT INTO @f4  EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        SET @set = 5; INSERT INTO @f5  EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        SET @set = 6; INSERT INTO @chg EXEC app.usp_floc_detail @atlas_floc_id = @hf, @only_set = @set;
        IF (SELECT COUNT(*) FROM @f1) <> 1 OR NOT EXISTS (SELECT 1 FROM @f1 AS x JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = x.atlas_floc_id
                                                         WHERE x.atlas_floc_id = @hf AND ISNULL(x.primary_floc_class, N'~') = ISNULL(f.primary_floc_class, N'~')
                                                           AND ISNULL(x.parent_atlas_floc_id, -1) = ISNULL(f.parent_atlas_floc_id, -1))
            SET @txt += N' set 1 (the row, its primary class and parent);';
        SELECT @n = COUNT(*) FROM app.vw_gold_floc_class AS c WHERE c.atlas_floc_id = @hf AND c.floc_class IS NOT NULL;
        IF (SELECT COUNT(*) FROM @cls) <> @n OR (SELECT COUNT(*) FROM @cls WHERE is_primary = 1) > 1 SET @txt += N' set 2 (classes, at most one primary);';
        IF EXISTS (SELECT 1 FROM @chr GROUP BY class_name, characteristic HAVING COUNT(*) > 1) SET @txt += N' set 3 (a characteristic twice);';
        SELECT @n = COUNT(*) FROM app.vw_equipment_search AS s WHERE s.atlas_floc_id = @hf;
        IF (SELECT COUNT(*) FROM @f4) <> CASE WHEN @n > 200 THEN 200 ELSE @n END
           OR (@n <= 200 AND NOT EXISTS (SELECT 1 FROM @f4 WHERE atlas_equipment_id = @h AND open_request_count = 1))
            SET @txt += N' set 4 (the installed equipment, the heater with its open request);';
        SELECT @m = COUNT(*) FROM app.vw_gold_floc AS c WHERE c.parent_atlas_floc_id = @hf;
        IF (SELECT COUNT(*) FROM @f5) <> CASE WHEN @m > 200 THEN 200 ELSE @m END SET @txt += N' set 5 (children);';
        IF (SELECT COUNT(*) FROM @chg) <> (SELECT COUNT(*) FROM app.vw_request_queue AS q WHERE q.entity_type = N'FLOC' AND q.atlas_entity_id = @hf AND q.status_group <> N'CLOSED')
            SET @txt += N' set 6 (open changes);';
        SET @line = CAST(@n AS nvarchar(12)) + N' equipment installed, ' + CAST(@m AS nvarchar(12)) + N' child FLOCs';
        IF @txt = N'' PRINT 'OK   F1 FLOC detail of the heater''s FLOC: the six sets agree with his tables; ' + @line;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL F1' + @txt; END
    END

    /* ---- F2 an unknown FLOC ------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DELETE FROM @f1;
    SET @set = 1; INSERT INTO @f1 EXEC app.usp_floc_detail @atlas_floc_id = @flgone, @only_set = @set;
    IF NOT EXISTS (SELECT 1 FROM @f1) PRINT 'OK   F2 an unknown FLOC: set 1 empty, no error';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL F2 rows for an unknown FLOC'; END

    ROLLBACK TRANSACTION;

    /* ---- X nothing left ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u)
       AND (@rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid))
        PRINT 'OK   X  the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL X  rows of the test were left behind'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_equipment_read RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_equipment_read error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_equipment_read RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
