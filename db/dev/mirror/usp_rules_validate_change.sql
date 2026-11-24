/* =====================================================================
   dev.usp_rules_validate_change   MIG-7: rules stand-in of rules.usp_validate_change (handoff 5.3, 7.1 VALIDATE;
                                   DA-27; FINAL_PLAN_2.0/03 sections 4.5 "As built" and 4.6). Called by
                                   app.usp_request_validate (the advisory check on submit). Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Needs dev.usp_rules_exec.

   Runs every rule in force against the submitted changes and returns what they would find on the changed objects.
   Nothing is stored: everything happens inside a transaction (a savepoint inside the caller's) that is rolled back.
     1  @changes_json: a JSON array of {entity_type, atlas_entity_id, target_table, column_name, class_name,
        characteristic_name, change_action, new_value} (handoff 5.3), 1 to 50 changes (50745)
     2  copies ONLY the changed objects (DA-27) into dev.rules_vo_<session>_gold_<table> for the object tables of their
        entity type (equipment: equipment, equipment_class, equipment_characteristic; FLOC likewise), then overlays:
          SET of a header column      the column takes the new value (converted to its type; a value that does not
                                      convert becomes NULL, as the entry checks refuse it anyway)
          SET of a characteristic     the value changes (under class_name, or under every class that has it); when the
                                      object has none, a row is added under the object's primary class
          ADD_CLASS                   a class row is added (class_name, else the new value)
          anything else (CREATE_EQUIPMENT: DA-41)   not overlaid [INFERRED: APP-7b decides]
     3  each rule in force for that entity type runs with the copies as {EQUIPMENT} ... {FLOC_CHAR}; the other tokens
        read the mirror. A rule that compares objects with each other (duplicates) sees only the changed objects.
        A rule that fails is left out. Only rows about the changed objects are kept.
   Result: rows (rule_id, rule_version, severity, the 8 contract columns) when @emit_result = 1; always
   @o_results_json (the same rows, at most 500) and @o_rule_count (rules that ran).
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_validate_change
    @changes_json   nvarchar(max),
    @actor          nvarchar(256),
    @emit_result    bit           = 1,
    @o_results_json nvarchar(max) = NULL OUTPUT,
    @o_rule_count   int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    IF ISJSON(@changes_json) = 0 OR LEFT(LTRIM(@changes_json), 1) <> N'['
        THROW 50745, N'The changes must be a JSON array of {entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name, change_action, new_value}.', 1;
    DECLARE @chg TABLE
    (
        k int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, class_name nvarchar(20) NULL, characteristic_name nvarchar(30) NULL, change_action nvarchar(16) NULL,
        new_value nvarchar(400) NULL
    );
    BEGIN TRY
        INSERT INTO @chg (entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name, change_action, new_value)
        SELECT UPPER(j.entity_type), j.atlas_entity_id, LOWER(j.target_table), LOWER(j.column_name), j.class_name, j.characteristic_name,
               UPPER(ISNULL(j.change_action, N'SET')), j.new_value
        FROM OPENJSON(@changes_json)
             WITH (entity_type nvarchar(10), atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128), class_name nvarchar(20),
                   characteristic_name nvarchar(30), change_action nvarchar(16), new_value nvarchar(400)) AS j;
    END TRY
    BEGIN CATCH
        THROW 50745, N'A change could not be read (atlas_entity_id must be a whole number; texts within their lengths).', 1;
    END CATCH;
    IF NOT EXISTS (SELECT 1 FROM @chg) OR (SELECT COUNT(*) FROM @chg) > 50
        THROW 50745, N'Send 1 to 50 changes.', 1;

    CREATE TABLE #v_ids (entity_type nvarchar(10) NOT NULL, atlas_entity_id int NOT NULL, PRIMARY KEY (entity_type, atlas_entity_id));
    INSERT INTO #v_ids (entity_type, atlas_entity_id)
    SELECT DISTINCT c.entity_type, c.atlas_entity_id FROM @chg AS c WHERE c.entity_type IN (N'EQUIPMENT', N'FLOC') AND c.atlas_entity_id IS NOT NULL;

    CREATE TABLE #rules_rows
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
        change_action nvarchar(16) NULL, profit_center_name nvarchar(40) NULL, class_code nvarchar(20) NULL, class_type nvarchar(30) NULL,
        functional_location nvarchar(40) NULL, result_hash char(64) NULL
    );
    DECLARE @res TABLE
    (
        rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL, severity nvarchar(5) NOT NULL, entity_type nvarchar(10) NULL,
        atlas_entity_id int NULL, target_table nvarchar(64) NULL, column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL,
        current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, violation_description nvarchar(400) NULL
    );

    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @overlay nvarchar(20) = CAST(@@SPID AS nvarchar(12));
    DECLARE @p nvarchar(128) = N'dev.rules_vo_' + @overlay + N'_';
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END, @ran int = 0;
    DECLARE @sql nvarchar(max), @k int, @kn int;

    IF EXISTS (SELECT 1 FROM #v_ids)
    BEGIN
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION rules_validate;
        BEGIN TRY
            /* ---- 2 copies of the changed objects ------------------------------------------------------------ */
            IF EXISTS (SELECT 1 FROM #v_ids WHERE entity_type = N'EQUIPMENT')
            BEGIN
                SET @sql = N'DROP TABLE IF EXISTS ' + @p + N'gold_equipment; DROP TABLE IF EXISTS ' + @p + N'gold_equipment_class; DROP TABLE IF EXISTS ' + @p + N'gold_equipment_characteristic;'
                         + N' SELECT t.* INTO ' + @p + N'gold_equipment FROM dev.gold_equipment AS t WHERE t.atlas_equipment_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''EQUIPMENT'');'
                         + N' SELECT t.* INTO ' + @p + N'gold_equipment_class FROM dev.gold_equipment_class AS t WHERE t.atlas_equipment_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''EQUIPMENT'');'
                         + N' SELECT t.* INTO ' + @p + N'gold_equipment_characteristic FROM dev.gold_equipment_characteristic AS t WHERE t.atlas_equipment_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''EQUIPMENT'');';
                EXEC sys.sp_executesql @sql;
            END
            IF EXISTS (SELECT 1 FROM #v_ids WHERE entity_type = N'FLOC')
            BEGIN
                SET @sql = N'DROP TABLE IF EXISTS ' + @p + N'gold_floc; DROP TABLE IF EXISTS ' + @p + N'gold_floc_class; DROP TABLE IF EXISTS ' + @p + N'gold_floc_characteristic;'
                         + N' SELECT t.* INTO ' + @p + N'gold_floc FROM dev.gold_floc AS t WHERE t.atlas_floc_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''FLOC'');'
                         + N' SELECT t.* INTO ' + @p + N'gold_floc_class FROM dev.gold_floc_class AS t WHERE t.atlas_floc_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''FLOC'');'
                         + N' SELECT t.* INTO ' + @p + N'gold_floc_characteristic FROM dev.gold_floc_characteristic AS t WHERE t.atlas_floc_id IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''FLOC'');';
                EXEC sys.sp_executesql @sql;
            END

            /* ---- the overlays, one change at a time ---------------------------------------------------------- */
            DECLARE @et nvarchar(10), @aid int, @tt nvarchar(64), @col nvarchar(128), @cls nvarchar(20), @chr nvarchar(30), @act nvarchar(16),
                    @val nvarchar(400), @base nvarchar(20), @idcol sysname, @typ nvarchar(60), @clscol sysname;
            SELECT @k = 1, @kn = MAX(k) FROM @chg;
            WHILE @k <= @kn
            BEGIN
                SELECT @et = c.entity_type, @aid = c.atlas_entity_id, @tt = c.target_table, @col = c.column_name, @cls = c.class_name,
                       @chr = c.characteristic_name, @act = c.change_action, @val = c.new_value
                FROM @chg AS c WHERE c.k = @k;
                SET @k += 1;
                IF @aid IS NULL OR @et NOT IN (N'EQUIPMENT', N'FLOC') CONTINUE;
                SELECT @base = CASE @et WHEN N'EQUIPMENT' THEN N'equipment' ELSE N'floc' END,
                       @idcol = CASE @et WHEN N'EQUIPMENT' THEN N'atlas_equipment_id' ELSE N'atlas_floc_id' END,
                       @clscol = CASE @et WHEN N'EQUIPMENT' THEN N'equip_class' ELSE N'floc_class' END;

                IF @act = N'SET' AND @tt = @base AND @col IS NOT NULL
                BEGIN
                    SET @typ = NULL;
                    SELECT @typ = ty.name + CASE WHEN ty.name IN (N'nvarchar', N'nchar') THEN N'(' + CAST(c.max_length / 2 AS nvarchar(6)) + N')'
                                                 WHEN ty.name IN (N'varchar', N'char') THEN N'(' + CAST(c.max_length AS nvarchar(6)) + N')'
                                                 WHEN ty.name IN (N'decimal', N'numeric') THEN N'(' + CAST(c.precision AS nvarchar(4)) + N',' + CAST(c.scale AS nvarchar(4)) + N')'
                                                 ELSE N'' END
                    FROM sys.columns AS c JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
                    WHERE c.object_id = OBJECT_ID(N'dev.gold_' + @base) AND c.name = @col AND c.name <> @idcol AND LEFT(c.name, 1) <> N'_';
                    IF @typ IS NOT NULL
                    BEGIN
                        SET @sql = N'UPDATE ' + @p + N'gold_' + @base + N' SET ' + QUOTENAME(@col) + N' = TRY_CONVERT(' + @typ + N', @v) WHERE ' + QUOTENAME(@idcol) + N' = @id;';
                        EXEC sys.sp_executesql @sql, N'@v nvarchar(400), @id int', @v = @val, @id = @aid;
                    END
                END
                ELSE IF @act = N'SET' AND @tt = @base + N'_characteristic' AND @chr IS NOT NULL
                BEGIN
                    SET @sql = N'UPDATE ' + @p + N'gold_' + @base + N'_characteristic SET characteristic_value = @v, value_normalized = UPPER(LTRIM(RTRIM(@v)))'
                             + N' WHERE ' + QUOTENAME(@idcol) + N' = @id AND characteristic = @chr AND (@cls IS NULL OR ' + QUOTENAME(@clscol) + N' = @cls);'
                             + N' IF @@ROWCOUNT = 0'
                             + N' INSERT INTO ' + @p + N'gold_' + @base + N'_characteristic (' + QUOTENAME(@idcol) + N', ' + QUOTENAME(@clscol)
                             + N', characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)'
                             + N' SELECT @id, ISNULL(@cls, (SELECT TOP (1) x.' + QUOTENAME(@clscol) + N' FROM ' + @p + N'gold_' + @base + N'_class AS x'
                             + N' WHERE x.' + QUOTENAME(@idcol) + N' = @id AND x.' + QUOTENAME(@clscol) + N' IS NOT NULL ORDER BY CASE WHEN x.std_class_ind = N''X'' THEN 0 ELSE 1 END, x.class_seq)),'
                             + N' @chr, 1, @v, UPPER(LTRIM(RTRIM(@v))), N''AtlasOnly'', NULL, @now'
                             + N' WHERE ISNULL(@cls, (SELECT TOP (1) x.' + QUOTENAME(@clscol) + N' FROM ' + @p + N'gold_' + @base + N'_class AS x WHERE x.' + QUOTENAME(@idcol) + N' = @id AND x.' + QUOTENAME(@clscol) + N' IS NOT NULL)) IS NOT NULL;';
                    EXEC sys.sp_executesql @sql, N'@v nvarchar(400), @id int, @chr nvarchar(30), @cls nvarchar(20), @now datetime2(3)',
                         @v = @val, @id = @aid, @chr = @chr, @cls = @cls, @now = @now;
                END
                ELSE IF @act = N'ADD_CLASS' AND ISNULL(@cls, @val) IS NOT NULL
                BEGIN
                    SET @cls = LEFT(ISNULL(@cls, @val), 20);
                    SET @sql = N'IF NOT EXISTS (SELECT 1 FROM ' + @p + N'gold_' + @base + N'_class WHERE ' + QUOTENAME(@idcol) + N' = @id AND ' + QUOTENAME(@clscol) + N' = @cls)'
                             + N' INSERT INTO ' + @p + N'gold_' + @base + N'_class (' + QUOTENAME(@idcol) + N', class_seq, ' + QUOTENAME(@clscol)
                             + N', std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)'
                             + N' SELECT @id, ISNULL(MAX(x.class_seq), 0) + 1, @cls, NULL, NULL, N''AtlasOnly'', NULL, @now FROM ' + @p + N'gold_' + @base + N'_class AS x WHERE x.' + QUOTENAME(@idcol) + N' = @id;';
                    EXEC sys.sp_executesql @sql, N'@id int, @cls nvarchar(20), @now datetime2(3)', @id = @aid, @cls = @cls, @now = @now;
                END
            END

            /* ---- 3 the rules in force for the changed entity types ------------------------------------------- */
            DECLARE @rules TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL,
                                  entity_type nvarchar(10) NOT NULL, severity nvarchar(5) NOT NULL, query_text nvarchar(max) NOT NULL);
            INSERT INTO @rules (rule_id, rule_version, entity_type, severity, query_text)
            SELECT v.rule_id, v.rule_version, v.entity_type, v.severity, v.query_text
            FROM (SELECT b.rule_id, b.rule_version, b.entity_type, b.severity, b.query_text,
                         ROW_NUMBER() OVER (PARTITION BY b.rule_id ORDER BY b.rule_version DESC) AS rn
                  FROM dev.rules_business_rule AS b
                  WHERE b.status = N'PUBLISHED' AND (b.effective_to_utc IS NULL OR b.effective_to_utc > @now)
                    AND b.entity_type IN (SELECT DISTINCT v.entity_type FROM #v_ids AS v)) AS v
            WHERE v.rn = 1
            ORDER BY v.rule_id;

            DECLARE @rid nvarchar(64), @ver int, @rtype nvarchar(10), @sev nvarchar(5), @q nvarchar(max), @rows int, @kind nvarchar(10), @err nvarchar(2000), @ms int;
            SELECT @k = 1, @kn = MAX(k) FROM @rules;
            WHILE @k <= ISNULL(@kn, 0)
            BEGIN
                SELECT @rid = r.rule_id, @ver = r.rule_version, @rtype = r.entity_type, @sev = r.severity, @q = r.query_text FROM @rules AS r WHERE r.k = @k;
                SET @k += 1;
                TRUNCATE TABLE #rules_rows;
                SELECT @rows = NULL, @kind = NULL, @err = NULL;
                EXEC dev.usp_rules_exec @query_text = @q, @entity_type = @rtype, @rule_id = @rid, @rule_version = @ver, @overlay = @overlay,
                     @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT, @o_error_message = @err OUTPUT, @o_duration_ms = @ms OUTPUT;
                IF @kind IS NULL
                BEGIN
                    SET @ran += 1;
                    INSERT INTO @res (rule_id, rule_version, severity, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
                                      current_value, proposed_value, violation_description)
                    SELECT @rid, @ver, @sev, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
                           r.proposed_value, r.violation_description
                    FROM #rules_rows AS r
                    WHERE EXISTS (SELECT 1 FROM #v_ids AS v WHERE v.entity_type = r.entity_type AND v.atlas_entity_id = r.atlas_entity_id);
                END
            END

            IF @own = 1 ROLLBACK TRANSACTION; ELSE ROLLBACK TRANSACTION rules_validate;
        END TRY
        BEGIN CATCH
            IF @own = 1
            BEGIN
                IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            END
            ELSE IF XACT_STATE() = 1
                ROLLBACK TRANSACTION rules_validate;
            THROW;
        END CATCH;
    END

    SELECT @o_rule_count = @ran,
           @o_results_json = ISNULL((SELECT TOP (500) r.rule_id, r.rule_version, r.severity, r.entity_type, r.atlas_entity_id, r.target_table,
                                            r.column_name, r.characteristic_name, r.current_value, r.proposed_value, r.violation_description
                                     FROM @res AS r ORDER BY CASE r.severity WHEN N'ERROR' THEN 0 ELSE 1 END, r.rule_id
                                     FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]');
    IF @emit_result = 1
        SELECT r.rule_id, r.rule_version, r.severity, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name,
               r.current_value, r.proposed_value, r.violation_description
        FROM @res AS r ORDER BY CASE r.severity WHEN N'ERROR' THEN 0 ELSE 1 END, r.rule_id;
END
