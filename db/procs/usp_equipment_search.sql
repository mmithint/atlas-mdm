/* =====================================================================
   app.usp_equipment_search     APP-2; MIG-3 rewrite on the version-2 view (FINAL_PLAN_2.0/04 MIG-3 item 1; D-34, D-35)
                                read path C (D-17); screen S-4; function searchEquipment
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs app.vw_equipment_search. Test: db/tests/t_equipment_search.sql, t_equipment_read.sql

   The search RULES live here, not in the browser: which columns can be searched or filtered, the closest-match order,
   the row caps, the paging, and which population is searched. Column filters are CR-1's design (19 Nov,
   feature/mockup; rebuilt here, the branch is not merged, D-35).

   One result set: the rows, in the column order of app.vw_equipment_search. Three OUTPUT values:
     @total_matches  SORTED: every row that matches (all pages). MATCH: the rows returned (after the caps).
     @has_more       SORTED: another page follows. MATCH: always 0.
     @truncated      MATCH: a closeness tier held more rows than its cap. SORTED: always 0.

   @population   POV_HEATER (default: the heater population, setting HEATER_POPULATION_CODE) or ALL (every equipment
                 of ORCM). ALL needs at least one filter (a search text, a column filter or a facility), so a full scan of
                 ORCM is never the default (D-34, MR-4): 50020.
   @mode         MATCH (a text was typed and no sort chosen: closest first; tier 1 equals, tier 2 starts with, tier 3
                 contains; each tier capped 200 / 500 / 500) or SORTED (one column order, page by page, the text a
                 "contains" filter).
   @search_column one of the eight searchable columns (POC-APP-05), see the check below; anything else: 50014.
   @facility     only equipment whose parent FLOC (gold.floc.parent_atlas_floc_id, V-25) is this FLOC; empty = all.
   @filters_json the boxes under the column headers (CR-1): a JSON list [{"column":"manufacturer","text":"abc"}, ...];
                 every entry must match ("contains", AND). The column must be one of the 20 text columns of @filter_cols;
                 at most 20 entries, each at most 100 characters; a blank text is ignored. Parsed once into escaped
                 patterns and handed to the dynamic query as ONE JSON parameter, so no caller text becomes SQL.
   Text is matched literally: % _ [ and \ typed by a person are escaped. Comparison follows the database collation.
   A blank (NULL) value never matches a filter on that column. Paging is stable: every order ends with
   atlas_equipment_id.

   Errors (THROW): 50010 view missing, 50011 bad mode, 50012 bad direction, 50013 bad offset or page size, 50014 column
   not searchable, 50015 MATCH without text, 50016 sort column unknown, 50017 @filters_json is not a JSON list of
   {column, text}, 50018 a filter column cannot be filtered, 50019 more than 20 filters or a text over 100 characters,
   50020 ALL without any filter, 50021 unknown population.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_equipment_search
    @mode           varchar(8),
    @search_column  varchar(40),
    @search_text    nvarchar(100)  = N'',
    @facility       nvarchar(40)   = N'',
    @sort_column    varchar(40)    = 'equipment_number',
    @sort_direction varchar(4)     = 'ASC',
    @offset         int            = 0,
    @page_size      int            = 50,
    @filters_json   nvarchar(4000) = NULL,
    @population     varchar(12)    = 'POV_HEATER',
    @total_matches  int OUTPUT,
    @has_more       bit OUTPUT,
    @truncated      bit OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @cap_exact    int = 200;
    DECLARE @cap_starts   int = 500;
    DECLARE @cap_contains int = 500;
    DECLARE @max_page     int = 100;

    DECLARE @view_id int = OBJECT_ID(N'app.vw_equipment_search', N'V');

    SET @mode           = UPPER(LTRIM(RTRIM(ISNULL(@mode, ''))));
    SET @search_column  = LTRIM(RTRIM(ISNULL(@search_column, '')));
    SET @search_text    = LTRIM(RTRIM(ISNULL(@search_text, N'')));
    SET @facility       = LTRIM(RTRIM(ISNULL(@facility, N'')));
    SET @sort_column    = LTRIM(RTRIM(ISNULL(@sort_column, '')));
    SET @sort_direction = UPPER(LTRIM(RTRIM(ISNULL(@sort_direction, 'ASC'))));
    SET @offset         = ISNULL(@offset, 0);
    SET @page_size      = ISNULL(@page_size, 50);
    SET @filters_json   = LTRIM(RTRIM(ISNULL(@filters_json, N'')));
    SET @population     = UPPER(LTRIM(RTRIM(ISNULL(@population, 'POV_HEATER'))));

    /* the text columns a person can filter on (the boxes under the headers); the screen's list (columns.ts,
       FILTER_COLUMNS) must equal this one: a unit test compares them */
    DECLARE @filter_cols TABLE (col varchar(40) NOT NULL PRIMARY KEY);
    INSERT INTO @filter_cols (col) VALUES
        ('equipment_number_text'), ('equipment_description'), ('equipment_tag_number'), ('functional_location'),
        ('floc_description'), ('parent_functional_location'), ('primary_equip_class'), ('class_type'), ('object_type'),
        ('primary_floc_class'), ('manufacturer'), ('model_number'), ('manufacturer_serial_number'), ('equipment_user_status'),
        ('user_status_primary'), ('profit_center_name'), ('planner_group'), ('planning_plant'), ('criticality'), ('fired_unfired');
    DECLARE @max_filters     int = 20;
    DECLARE @max_filter_text int = 100;

    SET @total_matches = 0;
    SET @has_more      = 0;
    SET @truncated     = 0;

    /* ---- checks ----------------------------------------------------------- */
    IF @view_id IS NULL
        THROW 50010, N'app.vw_equipment_search is missing: run the MIG-3 reads stage first.', 1;
    IF @mode NOT IN ('MATCH', 'SORTED')
        THROW 50011, N'mode must be MATCH or SORTED.', 1;
    IF @sort_direction NOT IN ('ASC', 'DESC')
        THROW 50012, N'sort direction must be ASC or DESC.', 1;
    IF @offset < 0 OR @page_size < 1 OR @page_size > @max_page
        THROW 50013, N'offset must be 0 or more and page size 1 to 100.', 1;
    IF @search_column NOT IN ('equipment_tag_number', 'manufacturer_serial_number', 'equipment_number_text',
                              'functional_location', 'manufacturer', 'primary_equip_class', 'primary_floc_class', 'profit_center_name')
        THROW 50014, N'that column cannot be searched.', 1;
    IF @mode = 'MATCH' AND @search_text = N''
        THROW 50015, N'MATCH needs a search text.', 1;
    IF NOT EXISTS (SELECT 1 FROM sys.columns AS c WHERE c.object_id = @view_id AND c.name = @sort_column)
        THROW 50016, N'unknown sort column.', 1;
    IF @population NOT IN ('POV_HEATER', 'ALL')
        THROW 50021, N'population must be POV_HEATER (heaters) or ALL (all ORCM equipment).', 1;

    DECLARE @fj nvarchar(max) = NULL;
    IF @filters_json <> N''
    BEGIN
        IF ISJSON(@filters_json) <> 1 OR LEFT(@filters_json, 1) <> N'['
            THROW 50017, N'filters must be a JSON list of {column, text}.', 1;
        IF EXISTS (SELECT 1
                   FROM OPENJSON(@filters_json) WITH (col nvarchar(200) '$.column', txt nvarchar(1000) '$.text') AS f
                   WHERE f.col IS NULL OR f.txt IS NULL)
            THROW 50017, N'every filter needs a column and a text.', 1;
        IF EXISTS (SELECT 1
                   FROM OPENJSON(@filters_json) WITH (col nvarchar(200) '$.column') AS f
                   WHERE f.col NOT IN (SELECT fc.col FROM @filter_cols AS fc))
            THROW 50018, N'a filter column cannot be searched.', 1;
        IF (SELECT COUNT(*)
            FROM OPENJSON(@filters_json) WITH (txt nvarchar(1000) '$.text') AS f
            WHERE LTRIM(RTRIM(f.txt)) <> N'') > @max_filters
           OR EXISTS (SELECT 1
                      FROM OPENJSON(@filters_json) WITH (txt nvarchar(1000) '$.text') AS f
                      WHERE LEN(LTRIM(RTRIM(f.txt))) > @max_filter_text)
            THROW 50019, N'at most 20 filters, each text at most 100 characters.', 1;

        SELECT @fj = (SELECT f.col AS [col],
                             N'%' + REPLACE(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(f.txt)), N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[') + N'%' AS [pat]
                      FROM OPENJSON(@filters_json) WITH (col nvarchar(200) '$.column', txt nvarchar(1000) '$.text') AS f
                      WHERE LTRIM(RTRIM(f.txt)) <> N''
                      FOR JSON PATH);
    END

    IF @population = 'ALL' AND @search_text = N'' AND @facility = N'' AND @fj IS NULL
        THROW 50020, N'Searching all ORCM equipment needs a search text, a column filter or a facility (the heater population is the default).', 1;

    /* ---- the pieces of the query ------------------------------------------ */
    DECLARE @col  nvarchar(130) = QUOTENAME(@search_column);
    DECLARE @sort nvarchar(130) = QUOTENAME(@sort_column);
    DECLARE @dir  nvarchar(4)   = CASE WHEN @sort_direction = 'DESC' THEN N'DESC' ELSE N'ASC' END;
    DECLARE @esc  nvarchar(400) = REPLACE(REPLACE(REPLACE(REPLACE(@search_text, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[');

    DECLARE @cols nvarchar(max);
    SELECT @cols = STRING_AGG(CAST(QUOTENAME(c.name) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY c.column_id)
    FROM sys.columns AS c
    WHERE c.object_id = @view_id;

    DECLARE @filter nvarchar(max) = N'(@facility = N'''' OR v.parent_functional_location = @facility)';
    IF @population = 'POV_HEATER'
        SET @filter = @filter + N' AND v.in_heater_population = 1';
    IF @search_text <> N''
        SET @filter = @filter + N' AND v.' + @col + N' LIKE N''%'' + @esc + N''%'' ESCAPE N''\''';

    IF @fj IS NOT NULL
    BEGIN
        DECLARE @pick nvarchar(max);
        SELECT @pick = N'CASE f.col ' + STRING_AGG(CAST(N'WHEN ''' + fc.col + N''' THEN v.' + QUOTENAME(fc.col) + N' COLLATE DATABASE_DEFAULT' AS nvarchar(max)), N' ') + N' END'
        FROM @filter_cols AS fc;
        SET @filter = @filter
            + N' AND NOT EXISTS (SELECT 1 FROM OPENJSON(@fj) WITH (col varchar(40) ''$.col'', pat nvarchar(500) ''$.pat'') AS f'
            + N' WHERE 1 = CASE WHEN (' + @pick + N') LIKE f.pat ESCAPE N''\'' THEN 0 ELSE 1 END)';
    END

    DECLARE @sql nvarchar(max);
    DECLARE @n int = 0, @flag int = 0;

    DECLARE @p_count nvarchar(400) =
        N'@text nvarchar(100), @esc nvarchar(400), @facility nvarchar(40), @fj nvarchar(max), @cap1 int, @cap2 int, @cap3 int, @total int OUTPUT, @trunc int OUTPUT';
    DECLARE @p_rows nvarchar(400) =
        N'@text nvarchar(100), @esc nvarchar(400), @facility nvarchar(40), @fj nvarchar(max), @cap1 int, @cap2 int, @cap3 int, @offset int, @page_size int';

    /* ---- MATCH: closest first --------------------------------------------- */
    IF @mode = 'MATCH'
    BEGIN
        DECLARE @hits nvarchar(max) =
            N'WITH hits AS (SELECT v.*, CASE WHEN v.' + @col + N' = @text THEN 1'
            + N' WHEN v.' + @col + N' LIKE @esc + N''%'' ESCAPE N''\'' THEN 2 ELSE 3 END AS tier'
            + N' FROM app.vw_equipment_search AS v WHERE ' + @filter + N')';

        SET @sql = @hits
            + N' SELECT @total = ISNULL(SUM(CASE t.tier WHEN 1 THEN CASE WHEN t.n > @cap1 THEN @cap1 ELSE t.n END'
            + N' WHEN 2 THEN CASE WHEN t.n > @cap2 THEN @cap2 ELSE t.n END'
            + N' ELSE CASE WHEN t.n > @cap3 THEN @cap3 ELSE t.n END END), 0),'
            + N' @trunc = ISNULL(MAX(CASE WHEN (t.tier = 1 AND t.n > @cap1) OR (t.tier = 2 AND t.n > @cap2) OR (t.tier = 3 AND t.n > @cap3) THEN 1 ELSE 0 END), 0)'
            + N' FROM (SELECT tier, COUNT(*) AS n FROM hits GROUP BY tier) AS t';
        EXEC sp_executesql @sql, @p_count,
            @text = @search_text, @esc = @esc, @facility = @facility, @fj = @fj,
            @cap1 = @cap_exact, @cap2 = @cap_starts, @cap3 = @cap_contains,
            @total = @n OUTPUT, @trunc = @flag OUTPUT;
        SET @total_matches = @n;
        SET @truncated     = CASE WHEN @flag = 1 THEN 1 ELSE 0 END;

        DECLARE @ties_h nvarchar(100) = CASE WHEN @search_column = 'equipment_number_text' THEN N'h.atlas_equipment_id' ELSE N'h.equipment_number, h.atlas_equipment_id' END;
        DECLARE @ties_r nvarchar(100) = CASE WHEN @search_column = 'equipment_number_text' THEN N'r.atlas_equipment_id' ELSE N'r.equipment_number, r.atlas_equipment_id' END;
        SET @sql = @hits
            + N', ranked AS (SELECT h.*, ROW_NUMBER() OVER (PARTITION BY h.tier ORDER BY h.' + @col + N', ' + @ties_h + N') AS rn FROM hits AS h)'
            + N' SELECT ' + @cols + N' FROM ranked AS r'
            + N' WHERE r.rn <= CASE r.tier WHEN 1 THEN @cap1 WHEN 2 THEN @cap2 ELSE @cap3 END'
            + N' ORDER BY r.tier, r.' + @col + N', ' + @ties_r;
        EXEC sp_executesql @sql, @p_rows,
            @text = @search_text, @esc = @esc, @facility = @facility, @fj = @fj,
            @cap1 = @cap_exact, @cap2 = @cap_starts, @cap3 = @cap_contains,
            @offset = @offset, @page_size = @page_size;
        RETURN;
    END

    /* ---- SORTED: one column order, page by page ---------------------------- */
    SET @sql = N'SELECT @total = COUNT(*) FROM app.vw_equipment_search AS v WHERE ' + @filter;
    EXEC sp_executesql @sql, @p_count,
        @text = @search_text, @esc = @esc, @facility = @facility, @fj = @fj,
        @cap1 = @cap_exact, @cap2 = @cap_starts, @cap3 = @cap_contains,
        @total = @n OUTPUT, @trunc = @flag OUTPUT;
    SET @total_matches = @n;
    SET @has_more      = CASE WHEN @offset + @page_size < @n THEN 1 ELSE 0 END;

    SET @sql = N'SELECT ' + @cols + N' FROM app.vw_equipment_search AS v WHERE ' + @filter
        + N' ORDER BY v.' + @sort + N' ' + @dir
        + CASE WHEN @sort_column = 'atlas_equipment_id' THEN N'' ELSE N', v.atlas_equipment_id' END
        + N' OFFSET @offset ROWS FETCH NEXT @page_size ROWS ONLY';
    EXEC sp_executesql @sql, @p_rows,
        @text = @search_text, @esc = @esc, @facility = @facility, @fj = @fj,
        @cap1 = @cap_exact, @cap2 = @cap_starts, @cap3 = @cap_contains,
        @offset = @offset, @page_size = @page_size;
END
