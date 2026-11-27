/* =====================================================================
   dev.usp_rules_exec           MIG-7, re-pointed at the seed in MIG-9: the rules stand-in's engine core
                                (PLAN_3.0/03 section 4.5 "The stand-in on the seed"; handoff v0.3 5.6 G-07 and 7.1).
                                Called only by the other dev.usp_rules_* procedures. Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Owner: the app (schema dev); the data engineer's
   own engine replaces it when it lands (GS7, setting RULES_SOURCE).
   MIG-9: the 15 tokens read the app's first-level views over HIS tables (app.vw_gold_equipment, ...; D-91, D-92), never
   a test copy; the engine's own columns use his v0.3 names; class_code is the object's primary class (his
   primary_equip_class / primary_floc_class, handoff 7.1); result_hash follows handoff 7.1 (class_name and change_action
   included; a missing change_action counts as SET).

   Runs ONE rule query and puts its rows into the caller's temporary table #rules_rows (the caller creates it; shape
   below). Nothing the query does can last: it runs inside a transaction (a savepoint when the caller has one) that is
   ALWAYS rolled back, and its rows leave that transaction as JSON.
     1  text checks (TEXT): not empty, at most 8,000 characters, starts with SELECT or WITH, one statement (a ';' only at
        the end), no '@' or '#', no word of the deny-list, no 'sp_' / 'xp_' name, only the 15 known {TOKENS}. String
        literals and comments are ignored by these checks.
     2  tokens -> first-level views: {EQUIPMENT} app.vw_gold_equipment, {EQUIPMENT_CLASS} app.vw_gold_equipment_class,
        {EQUIPMENT_CHAR} app.vw_gold_equipment_characteristic, {FLOC} app.vw_gold_floc, {FLOC_CLASS} app.vw_gold_floc_class,
        {FLOC_CHAR} app.vw_gold_floc_characteristic, {POPULATION} app.vw_gold_population_member, {SAP_EQUIPMENT}
        app.vw_sap_equipment, {SAP_FLOC} app.vw_sap_floc, {CLASS_CHAR_DEF} app.vw_ref_class_characteristic_def,
        {CLASS_CHAR_VALUE} app.vw_ref_class_characteristic_value, {DOMAIN} app.vw_ref_domain_value,
        {CLASS_COMBINATION_MAP} app.vw_rules_class_combination_map, {VALUE_ALIAS} app.vw_rules_value_alias,
        {DATA_CORRECTION} app.vw_rules_data_correction. With @overlay (validate mode, handoff 7.3) the six gold object
        tokens read the view dev.rules_vo_<overlay>_<gold_table> when the caller created it (his rows minus the submitted
        objects, plus their overlaid copies: dev.usp_rules_validate_change).
     3  compile check (COMPILE) without running it: sys.dm_exec_describe_first_result_set; and the 8 contract columns by
        name (COLUMNS): entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value,
        proposed_value, violation_description; optional (DA-12): note, evidence_json, class_name, change_action
     4  run (inside the rolled-back transaction): the query becomes the view dev.rules_probe_<session>; every object the
        view depends on must be one of the token objects (TABLE: "something outside the tokens"); the rows are counted
        and read as JSON. More than @max_rows rows: TOO_MANY. An error while running: RUNTIME
     5  after the rollback: rows with no ATLAS id or another entity type than the rule's are refused (ROWS); the rule's
        classes (dev.rules_business_rule_class; '*' = all) drop rows of objects that have none of them (read through the
        class tokens, so validate mode sees the classes after the change); change_action NULL becomes SET; the engine
        adds profit_center_name, class_code (the object's primary class), class_type, functional_location (his gold
        columns) and result_hash (handoff 7.1: SHA-256, upper-case hex, of rule id, entity type, ATLAS id, target table,
        column, characteristic, class_name, change_action, normalised current and proposed value, joined by NCHAR(31))

   #rules_rows (created by the caller):
     seq int IDENTITY, entity_type nvarchar(10), atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128),
     characteristic_name nvarchar(30), current_value nvarchar(400), proposed_value nvarchar(400),
     violation_description nvarchar(400), note nvarchar(200), evidence_json nvarchar(4000), class_name nvarchar(20),
     change_action nvarchar(16), profit_center_name nvarchar(40), class_code nvarchar(20), class_type nvarchar(30),
     functional_location nvarchar(40), result_hash char(64)
   OUTPUT: @o_row_count (rows kept), @o_error_kind (NULL = it ran; TEXT, COMPILE, COLUMNS, TABLE, RUNTIME, TOO_MANY, ROWS),
   @o_error_message, @o_duration_ms. A problem with the rule is never thrown: it comes back in @o_error_*.
   Inside a caller's transaction an error that dooms it (XACT_STATE -1) is re-thrown: nothing more can run in it.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_exec
    @query_text      nvarchar(max),
    @entity_type     nvarchar(10),
    @rule_id         nvarchar(64)   = NULL,
    @rule_version    int            = NULL,
    @overlay         nvarchar(20)   = NULL,
    @max_rows        int            = 50000,
    @o_row_count     int            = NULL OUTPUT,
    @o_error_kind    nvarchar(10)   = NULL OUTPUT,
    @o_error_message nvarchar(2000) = NULL OUTPUT,
    @o_duration_ms   int            = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @t0 datetime2(7) = SYSUTCDATETIME();
    SELECT @o_row_count = 0, @o_error_kind = NULL, @o_error_message = NULL, @o_duration_ms = 0;
    IF OBJECT_ID(N'tempdb..#rules_rows') IS NULL
        THROW 50730, N'dev.usp_rules_exec needs the caller''s temporary table #rules_rows.', 1;

    DECLARE @q nvarchar(max) = LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(ISNULL(@query_text, N''), NCHAR(13), N' '), NCHAR(10), N' '), NCHAR(9), N' ')));
    -- keep the author's line breaks for running; @q is only used for the checks below
    DECLARE @run nvarchar(max) = RTRIM(ISNULL(@query_text, N''));
    -- DATALENGTH guard: for an empty @run, RIGHT() returns N'' which equals N' ' (trailing blanks ignored) -> LEFT(-1)
    WHILE DATALENGTH(@run) > 0 AND RIGHT(@run, 1) IN (N';', N' ', NCHAR(9), NCHAR(10), NCHAR(13)) SET @run = LEFT(@run, LEN(@run + N'x') - 2);

    /* ---- 1 text checks ----------------------------------------------------------------------------------------- */
    IF @q = N''
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'The query is empty.';
        RETURN;
    END
    IF LEN(@query_text) > 8000
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'The query is longer than 8,000 characters.';
        RETURN;
    END

    -- the code without string literals and comments (state machine, one pass, copying whole segments)
    DECLARE @code nvarchar(max) = N'', @len int = LEN(@run + N'x') - 1, @i int = 1, @seg int = 1, @state tinyint = 0, @ch nchar(1), @nx nchar(1);
    WHILE @i <= @len
    BEGIN
        SET @ch = SUBSTRING(@run, @i, 1);
        SET @nx = SUBSTRING(@run, @i + 1, 1);
        IF @state = 0
        BEGIN
            IF @ch = N''''
            BEGIN
                SET @code += SUBSTRING(@run, @seg, @i - @seg) + N''''' ';
                SET @state = 1;
                SET @i += 1;
            END
            ELSE IF @ch = N'-' AND @nx = N'-'
            BEGIN
                SET @code += SUBSTRING(@run, @seg, @i - @seg) + N' ';
                SET @state = 2;
                SET @i += 2;
            END
            ELSE IF @ch = N'/' AND @nx = N'*'
            BEGIN
                SET @code += SUBSTRING(@run, @seg, @i - @seg) + N' ';
                SET @state = 3;
                SET @i += 2;
            END
            ELSE SET @i += 1;
        END
        ELSE IF @state = 1
        BEGIN
            IF @ch = N'''' AND @nx = N'''' SET @i += 2;
            ELSE IF @ch = N''''
            BEGIN
                SET @state = 0;
                SET @seg = @i + 1;
                SET @i += 1;
            END
            ELSE SET @i += 1;
        END
        ELSE IF @state = 2
        BEGIN
            IF @ch = NCHAR(10)
            BEGIN
                SET @state = 0;
                SET @seg = @i;
            END
            SET @i += 1;
        END
        ELSE
        BEGIN
            IF @ch = N'*' AND @nx = N'/'
            BEGIN
                SET @state = 0;
                SET @seg = @i + 2;
                SET @i += 2;
            END
            ELSE SET @i += 1;
        END
    END
    IF @state = 1
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'A quote is not closed.';
        RETURN;
    END
    IF @state = 0 SET @code += SUBSTRING(@run, @seg, @len - @seg + 1);
    SET @code = UPPER(@code);

    DECLARE @lead nvarchar(10) = LEFT(LTRIM(REPLACE(REPLACE(REPLACE(@code, NCHAR(13), N' '), NCHAR(10), N' '), NCHAR(9), N' ')), 7);
    IF NOT (LEFT(@lead, 7) = N'SELECT ' OR LEFT(@lead, 5) = N'WITH ')
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'A rule is one SELECT (or WITH ... SELECT) statement; it must start with SELECT or WITH.';
        RETURN;
    END
    IF CHARINDEX(N';', @code) > 0
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'A rule is one statement: remove the '';'' inside the query.';
        RETURN;
    END
    IF CHARINDEX(N'@', @code) > 0 OR CHARINDEX(N'#', @code) > 0
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'A rule may not use variables (@) or temporary tables (#).';
        RETURN;
    END

    -- tokens
    -- MIG-9: the app's first-level views over his tables (app.vw_<schema>_<table>); in validate mode the six gold
    -- object tokens read the caller's overlay view dev.rules_vo_<overlay>_<name> when it exists
    DECLARE @tok TABLE (token nvarchar(40) NOT NULL PRIMARY KEY, tbl nvarchar(128) NOT NULL, overlayable bit NOT NULL);
    INSERT INTO @tok (token, tbl, overlayable) VALUES
        (N'{EQUIPMENT}',             N'gold_equipment', 1),
        (N'{EQUIPMENT_CLASS}',       N'gold_equipment_class', 1),
        (N'{EQUIPMENT_CHAR}',        N'gold_equipment_characteristic', 1),
        (N'{FLOC}',                  N'gold_floc', 1),
        (N'{FLOC_CLASS}',            N'gold_floc_class', 1),
        (N'{FLOC_CHAR}',             N'gold_floc_characteristic', 1),
        (N'{POPULATION}',            N'gold_population_member', 0),
        (N'{SAP_EQUIPMENT}',         N'sap_equipment', 0),
        (N'{SAP_FLOC}',              N'sap_floc', 0),
        (N'{CLASS_CHAR_DEF}',        N'ref_class_characteristic_def', 0),
        (N'{CLASS_CHAR_VALUE}',      N'ref_class_characteristic_value', 0),
        (N'{DOMAIN}',                N'ref_domain_value', 0),
        (N'{CLASS_COMBINATION_MAP}', N'rules_class_combination_map', 0),
        (N'{VALUE_ALIAS}',           N'rules_value_alias', 0),
        (N'{DATA_CORRECTION}',       N'rules_data_correction', 0);
    UPDATE t SET tbl = CASE WHEN t.overlayable = 1 AND @overlay IS NOT NULL
                                 AND OBJECT_ID(N'dev.rules_vo_' + @overlay + N'_' + t.tbl, N'V') IS NOT NULL
                            THEN N'dev.rules_vo_' + @overlay + N'_' + t.tbl
                            ELSE N'app.vw_' + t.tbl END
    FROM @tok AS t;
    IF EXISTS (SELECT 1 FROM @tok AS t WHERE OBJECT_ID(t.tbl) IS NULL)
    BEGIN
        SELECT @o_error_kind = N'TABLE',
               @o_error_message = LEFT(N'The stand-in cannot run: these token views are missing: '
                                       + (SELECT STRING_AGG(t.tbl, N', ') FROM @tok AS t WHERE OBJECT_ID(t.tbl) IS NULL)
                                       + N'. Run the first-level views of the read cutover first.', 2000);
        RETURN;
    END

    -- one token at a time (no multi-row variable assignment)
    DECLARE @rest nvarchar(max) = @code, @k int = 1, @kn int, @ktoken nvarchar(40), @ktbl nvarchar(128);
    DECLARE @toks TABLE (k int NOT NULL PRIMARY KEY, token nvarchar(40) NOT NULL, tbl nvarchar(128) NOT NULL);
    INSERT INTO @toks (k, token, tbl) SELECT ROW_NUMBER() OVER (ORDER BY t.token), t.token, t.tbl FROM @tok AS t;
    SET @kn = (SELECT COUNT(*) FROM @toks);
    WHILE @k <= @kn
    BEGIN
        SELECT @ktoken = t.token FROM @toks AS t WHERE t.k = @k;
        SET @rest = REPLACE(@rest, @ktoken, N' ');
        SET @k += 1;
    END
    IF CHARINDEX(N'{', @rest) > 0 OR CHARINDEX(N'}', @rest) > 0
    BEGIN
        DECLARE @p int = CHARINDEX(N'{', @rest);
        SELECT @o_error_kind = N'TEXT',
               @o_error_message = LEFT(N'Unknown table token near "' + SUBSTRING(@rest, CASE WHEN @p > 0 THEN @p ELSE 1 END, 30)
                                       + N'". Use only {EQUIPMENT}, {EQUIPMENT_CLASS}, {EQUIPMENT_CHAR}, {FLOC}, {FLOC_CLASS}, {FLOC_CHAR}, {POPULATION}, {SAP_EQUIPMENT}, {SAP_FLOC}, {CLASS_CHAR_DEF}, {CLASS_CHAR_VALUE}, {DOMAIN}, {CLASS_COMBINATION_MAP}, {VALUE_ALIAS}, {DATA_CORRECTION}.', 2000);
        RETURN;
    END

    -- the deny-list, on whole words of the code
    DECLARE @punct nvarchar(40) = N'(),=<>+-*/%[].!|&^~:"' + NCHAR(9) + NCHAR(10) + NCHAR(13);
    DECLARE @w nvarchar(max) = N' ' + TRANSLATE(@rest, @punct, REPLICATE(N' ', DATALENGTH(@punct) / 2)) + N' ';
    DECLARE @deny TABLE (word nvarchar(40) NOT NULL PRIMARY KEY);
    INSERT INTO @deny (word) VALUES
        (N'INSERT'), (N'UPDATE'), (N'DELETE'), (N'MERGE'), (N'DROP'), (N'ALTER'), (N'CREATE'), (N'EXEC'), (N'EXECUTE'),
        (N'TRUNCATE'), (N'GRANT'), (N'REVOKE'), (N'DENY'), (N'INTO'), (N'OPENROWSET'), (N'OPENQUERY'), (N'OPENDATASOURCE'),
        (N'OPENXML'), (N'BULK'), (N'WAITFOR'), (N'SHUTDOWN'), (N'KILL'), (N'DBCC'), (N'BACKUP'), (N'RESTORE'), (N'DECLARE'),
        (N'SET'), (N'USE'), (N'BEGIN'), (N'COMMIT'), (N'ROLLBACK'), (N'SAVE'), (N'TRAN'), (N'TRANSACTION'), (N'RECONFIGURE'),
        (N'OPTION'), (N'SYS'), (N'INFORMATION_SCHEMA'), (N'NEXT');
    DECLARE @bad nvarchar(40) = (SELECT TOP (1) d.word FROM @deny AS d WHERE CHARINDEX(N' ' + d.word + N' ', @w) > 0 ORDER BY d.word);
    IF @bad IS NULL AND (CHARINDEX(N' SP_', @w) > 0 OR CHARINDEX(N' XP_', @w) > 0) SET @bad = N'sp_ / xp_';
    IF @bad IS NOT NULL
    BEGIN
        SELECT @o_error_kind = N'TEXT', @o_error_message = N'The query uses "' + @bad + N'", which a rule may not use: a rule only reads, with one SELECT.';
        RETURN;
    END

    /* ---- 2 tokens -> tables --------------------------------------------------------------------------------------- */
    SET @k = 1;
    WHILE @k <= @kn
    BEGIN
        SELECT @ktoken = t.token, @ktbl = t.tbl FROM @toks AS t WHERE t.k = @k;
        SET @run = REPLACE(@run, @ktoken, @ktbl);
        SET @k += 1;
    END

    /* ---- 3 compile check and the contract columns ------------------------------------------------------------------ */
    DECLARE @cols TABLE (name sysname NOT NULL);
    DECLARE @cerr nvarchar(2000);
    BEGIN TRY
        SELECT TOP (1) @cerr = CAST(d.error_message AS nvarchar(2000))
        FROM sys.dm_exec_describe_first_result_set(@run, NULL, 0) AS d
        WHERE d.error_number IS NOT NULL;
        IF @cerr IS NULL
            INSERT INTO @cols (name)
            SELECT LOWER(d.name) FROM sys.dm_exec_describe_first_result_set(@run, NULL, 0) AS d WHERE d.name IS NOT NULL;
    END TRY
    BEGIN CATCH
        SET @cerr = ERROR_MESSAGE();
    END CATCH;
    IF @cerr IS NOT NULL
    BEGIN
        SELECT @o_error_kind = N'COMPILE', @o_error_message = LEFT(N'The query does not compile: ' + @cerr, 2000),
               @o_duration_ms = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());
        RETURN;
    END
    DECLARE @missing nvarchar(400) = NULL;
    SELECT @missing = STRING_AGG(r.name, N', ')
    FROM (VALUES (N'entity_type'), (N'atlas_entity_id'), (N'target_table'), (N'column_name'), (N'characteristic_name'),
                 (N'current_value'), (N'proposed_value'), (N'violation_description')) AS r(name)
    WHERE NOT EXISTS (SELECT 1 FROM @cols AS c WHERE c.name = r.name);
    IF @missing IS NOT NULL
    BEGIN
        SELECT @o_error_kind = N'COLUMNS',
               @o_error_message = LEFT(N'The query must return the 8 contract columns; missing: ' + @missing + N'.', 2000),
               @o_duration_ms = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());
        RETURN;
    END
    DECLARE @sel nvarchar(2000) =
          N'TRY_CONVERT(nvarchar(10), q.entity_type) AS entity_type, TRY_CONVERT(int, q.atlas_entity_id) AS atlas_entity_id, '
        + N'TRY_CONVERT(nvarchar(64), q.target_table) AS target_table, TRY_CONVERT(nvarchar(128), q.column_name) AS column_name, '
        + N'TRY_CONVERT(nvarchar(30), q.characteristic_name) AS characteristic_name, TRY_CONVERT(nvarchar(400), q.current_value) AS current_value, '
        + N'TRY_CONVERT(nvarchar(400), q.proposed_value) AS proposed_value, TRY_CONVERT(nvarchar(400), q.violation_description) AS violation_description, '
        + CASE WHEN EXISTS (SELECT 1 FROM @cols WHERE name = N'note') THEN N'TRY_CONVERT(nvarchar(200), q.note)' ELSE N'CAST(NULL AS nvarchar(200))' END + N' AS note, '
        + CASE WHEN EXISTS (SELECT 1 FROM @cols WHERE name = N'evidence_json') THEN N'TRY_CONVERT(nvarchar(4000), q.evidence_json)' ELSE N'CAST(NULL AS nvarchar(4000))' END + N' AS evidence_json, '
        + CASE WHEN EXISTS (SELECT 1 FROM @cols WHERE name = N'class_name') THEN N'TRY_CONVERT(nvarchar(20), q.class_name)' ELSE N'CAST(NULL AS nvarchar(20))' END + N' AS class_name, '
        + CASE WHEN EXISTS (SELECT 1 FROM @cols WHERE name = N'change_action') THEN N'TRY_CONVERT(nvarchar(16), q.change_action)' ELSE N'CAST(NULL AS nvarchar(16))' END + N' AS change_action';

    /* ---- 4 run, inside a transaction that is always rolled back ---------------------------------------------------- */
    DECLARE @view nvarchar(128) = N'dev.rules_probe_' + CAST(@@SPID AS nvarchar(12));
    DECLARE @ddl nvarchar(max), @dyn nvarchar(max), @json nvarchar(max) = NULL, @n bigint = 0, @cap int = ISNULL(@max_rows, 50000);
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END, @step nvarchar(10) = N'COMPILE';
    DECLARE @outside nvarchar(400) = NULL;

    IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION rules_exec;
    BEGIN TRY
        SET @ddl = N'DROP VIEW IF EXISTS ' + @view + N';';
        EXEC sys.sp_executesql @ddl;
        SET @ddl = N'CREATE VIEW ' + @view + N' AS ' + @run;
        EXEC sys.sp_executesql @ddl;

        SELECT @outside = STRING_AGG(CAST(ISNULL(d.referenced_schema_name + N'.', N'') + d.referenced_entity_name AS nvarchar(max)), N', ')
        FROM sys.sql_expression_dependencies AS d
        WHERE d.referencing_id = OBJECT_ID(@view)
          AND (d.referenced_id IS NULL
               OR d.referenced_id NOT IN (SELECT OBJECT_ID(t.tbl) FROM @tok AS t WHERE OBJECT_ID(t.tbl) IS NOT NULL));

        IF @outside IS NULL
        BEGIN
            SET @step = N'RUNTIME';
            SET @dyn = N'SELECT @n = COUNT_BIG(*) FROM ' + @view + N';'
                     + N' SELECT @json = (SELECT TOP (@cap) ' + @sel + N' FROM ' + @view + N' AS q FOR JSON PATH, INCLUDE_NULL_VALUES);';
            EXEC sys.sp_executesql @dyn, N'@cap int, @n bigint OUTPUT, @json nvarchar(max) OUTPUT', @cap = @cap, @n = @n OUTPUT, @json = @json OUTPUT;
        END

        IF @own = 1 ROLLBACK TRANSACTION; ELSE ROLLBACK TRANSACTION rules_exec;
    END TRY
    BEGIN CATCH
        SELECT @o_error_kind = @step,
               @o_error_message = LEFT(CASE WHEN @step = N'COMPILE' THEN N'The query cannot run as a rule: ' ELSE N'The query failed while running: ' END
                                       + N'error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N': ' + ERROR_MESSAGE(), 2000);
        IF @own = 1
        BEGIN
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        END
        ELSE IF XACT_STATE() = -1
            THROW;
        ELSE IF XACT_STATE() = 1
            ROLLBACK TRANSACTION rules_exec;
        SET @o_duration_ms = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());
        RETURN;
    END CATCH;

    SET @o_duration_ms = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());
    IF @outside IS NOT NULL
    BEGIN
        SELECT @o_error_kind = N'TABLE',
               @o_error_message = LEFT(N'The query reads something that is not a table token: ' + @outside + N'. Read the data only through the {TOKENS}.', 2000);
        RETURN;
    END
    IF @n > @cap
    BEGIN
        SELECT @o_error_kind = N'TOO_MANY',
               @o_error_message = N'The query returns ' + CAST(@n AS nvarchar(20)) + N' rows, more than the ' + CAST(@cap AS nvarchar(12)) + N' a rule may return.';
        RETURN;
    END

    /* ---- 5 rows, applicability, engine columns ---------------------------------------------------------------------- */
    -- a temporary table (not a table variable): the dynamic step below reads it
    CREATE TABLE #rules_raw
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
        change_action nvarchar(16) NULL
    );
    INSERT INTO #rules_raw (entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value, proposed_value,
                            violation_description, note, evidence_json, class_name, change_action)
    SELECT j.entity_type, j.atlas_entity_id, j.target_table, j.column_name, j.characteristic_name, j.current_value, j.proposed_value,
           j.violation_description, j.note, j.evidence_json, j.class_name, UPPER(ISNULL(NULLIF(LTRIM(RTRIM(j.change_action)), N''), N'SET'))
    FROM OPENJSON(ISNULL(@json, N'[]'))
         WITH (entity_type nvarchar(10), atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128),
               characteristic_name nvarchar(30), current_value nvarchar(400), proposed_value nvarchar(400),
               violation_description nvarchar(400), note nvarchar(200), evidence_json nvarchar(4000), class_name nvarchar(20),
               change_action nvarchar(16)) AS j;

    DECLARE @wrong int = (SELECT COUNT(*) FROM #rules_raw AS r
                          WHERE r.atlas_entity_id IS NULL OR ISNULL(r.entity_type, N'') <> @entity_type OR r.target_table IS NULL
                             OR r.violation_description IS NULL OR r.change_action NOT IN (N'SET', N'ADD_CLASS', N'REPLACE_CLASS'));
    IF @wrong > 0
    BEGIN
        SELECT @o_error_kind = N'ROWS',
               @o_error_message = CAST(@wrong AS nvarchar(12)) + N' row(s) have no ATLAS id, no target table, no violation description, a change_action other '
                                  + N'than SET, ADD_CLASS or REPLACE_CLASS, or an entity type other than ' + @entity_type + N'.';
        DROP TABLE #rules_raw;
        RETURN;
    END

    DECLARE @all bit = CASE WHEN @rule_id IS NULL
                              OR NOT EXISTS (SELECT 1 FROM dev.rules_business_rule_class AS c WHERE c.rule_id = @rule_id AND c.rule_version = @rule_version)
                              OR EXISTS (SELECT 1 FROM dev.rules_business_rule_class AS c WHERE c.rule_id = @rule_id AND c.rule_version = @rule_version AND c.class_code = N'*')
                            THEN 1 ELSE 0 END;
    -- the object and class tokens as resolved above (validate mode: the overlay, so the classes after the change count)
    DECLARE @t_eq nvarchar(128) = (SELECT t.tbl FROM @tok AS t WHERE t.token = N'{EQUIPMENT}'),
            @t_fl nvarchar(128) = (SELECT t.tbl FROM @tok AS t WHERE t.token = N'{FLOC}'),
            @t_eqc nvarchar(128) = (SELECT t.tbl FROM @tok AS t WHERE t.token = N'{EQUIPMENT_CLASS}'),
            @t_flc nvarchar(128) = (SELECT t.tbl FROM @tok AS t WHERE t.token = N'{FLOC_CLASS}');
    DECLARE @kept int = 0;
    SET @dyn = N'INSERT INTO #rules_rows (entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value, proposed_value,
                             violation_description, note, evidence_json, class_name, change_action, profit_center_name, class_code,
                             class_type, functional_location, result_hash)
    SELECT r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value, r.proposed_value,
           r.violation_description, r.note, r.evidence_json, r.class_name, r.change_action,
           o.profit_center_name, o.primary_class, o.class_type, o.functional_location,
           CONVERT(char(64), HASHBYTES(''SHA2_256'', CONCAT(ISNULL(@rule_id, N''''), NCHAR(31), r.entity_type, NCHAR(31), r.atlas_entity_id, NCHAR(31),
                   r.target_table, NCHAR(31), ISNULL(r.column_name, N''''), NCHAR(31), ISNULL(r.characteristic_name, N''''), NCHAR(31),
                   ISNULL(r.class_name, N''''), NCHAR(31), r.change_action, NCHAR(31),
                   UPPER(LTRIM(RTRIM(ISNULL(r.current_value, N'''')))), NCHAR(31), UPPER(LTRIM(RTRIM(ISNULL(r.proposed_value, N'''')))))), 2)
    FROM #rules_raw AS r
    OUTER APPLY (SELECT x.profit_center_name, x.class_type, x.functional_location, x.primary_class
                 FROM (SELECT e.profit_center_name, e.class_type, e.functional_location, e.primary_equip_class AS primary_class
                       FROM ' + @t_eq + N' AS e WHERE r.entity_type = N''EQUIPMENT'' AND e.atlas_equipment_id = r.atlas_entity_id
                       UNION ALL
                       SELECT f.profit_center_name, f.class_type, f.functional_location, f.primary_floc_class
                       FROM ' + @t_fl + N' AS f WHERE r.entity_type = N''FLOC'' AND f.atlas_floc_id = r.atlas_entity_id) AS x) AS o
    WHERE @all = 1
       OR EXISTS (SELECT 1 FROM dev.rules_business_rule_class AS c
                  WHERE c.rule_id = @rule_id AND c.rule_version = @rule_version AND c.entity_type = r.entity_type
                    AND (   (r.entity_type = N''EQUIPMENT'' AND EXISTS (SELECT 1 FROM ' + @t_eqc + N' AS ec
                                                                       WHERE ec.atlas_equipment_id = r.atlas_entity_id AND ec.equip_class = c.class_code))
                         OR (r.entity_type = N''FLOC'' AND EXISTS (SELECT 1 FROM ' + @t_flc + N' AS fc
                                                                  WHERE fc.atlas_floc_id = r.atlas_entity_id AND fc.floc_class = c.class_code))))
    ORDER BY r.seq;
    SET @kept = @@ROWCOUNT;';
    EXEC sys.sp_executesql @dyn, N'@all bit, @rule_id nvarchar(64), @rule_version int, @kept int OUTPUT',
         @all = @all, @rule_id = @rule_id, @rule_version = @rule_version, @kept = @kept OUTPUT;
    DROP TABLE #rules_raw;
    SET @o_row_count = @kept;
END
