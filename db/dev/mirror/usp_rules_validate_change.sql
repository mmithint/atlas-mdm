/* =====================================================================
   dev.usp_rules_validate_change   MIG-7, MIG-9: rules stand-in of rules.usp_validate_change, with HIS parameters
                                   (handoff v0.3 5.3, 7.3; DA-27; PLAN_3.0/03 sections 4.5 and 4.6). Called by
                                   app.usp_request_validate (the advisory check on submit). Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Needs dev.usp_rules_exec.

   Runs every rule in force against the submitted changes and returns what they would find on the changed objects.
   Nothing is stored: everything happens inside a transaction (a savepoint inside the caller's) that is rolled back;
   his tables are only read (through the first-level views).
     1  @changes_json: a JSON array of {entity_type, atlas_entity_id, target_table, column_name, class_name,
        characteristic_name, change_action, new_value} (handoff 5.3), 1 to 50 changes (50745)
     2  copies ONLY the changed objects (DA-27) from the first-level views into scratch tables
        dev.rules_vo_<session>_t_<gold_table> (equipment: gold_equipment, _class, _characteristic; FLOC likewise), then
        overlays the changes on the copies:
          SET of a header column      the column takes the new value (converted to its type; a value that does not
                                      convert becomes NULL, as the entry checks refuse it anyway)
          SET of a characteristic     the value changes (under class_name, or under every class that has it); when the
                                      object has none, a row is added under the object's first class
          ADD_CLASS                   a class row is added (class_name, else the new value)
          REPLACE_CLASS               the assigned class class_name becomes the new value (D-75) [INFERRED: its
                                      characteristic rows stay under the old class]
          CREATE_EQUIPMENT (no ATLAS id)   not overlaid: the stand-in has no virtual row (handoff 7.3, DA-41) [INFERRED]
        and makes for each copied table the view dev.rules_vo_<session>_<gold_table> = his rows minus the changed
        objects, plus their copies (handoff 7.3: set-wide rules such as uniqueness still see the whole population)
     3  each rule in force for a changed entity type runs with those views as {EQUIPMENT} ... {FLOC_CHAR} (the other
        tokens read his tables as always); the rule's classes are checked against the classes after the change. A rule
        that fails is left out. Only rows about the changed objects are kept.
   OUTPUT (his names): @o_violation_count (the rows found), @o_results_json (the same rows, at most 500: rule_id,
   rule_version, severity, the 8 contract columns, note, evidence_json, class_name, change_action). Result set: the
   same rows when @emit_result = 1.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_validate_change
    @changes_json      nvarchar(max),
    @actor             nvarchar(256),
    @emit_result       bit           = 1,
    @o_violation_count int           = NULL OUTPUT,
    @o_results_json    nvarchar(max) = NULL OUTPUT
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
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY,
        rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL, severity nvarchar(5) NOT NULL, entity_type nvarchar(10) NULL,
        atlas_entity_id int NULL, target_table nvarchar(64) NULL, column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL,
        current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, violation_description nvarchar(400) NULL,
        note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL, change_action nvarchar(16) NULL
    );

    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @overlay nvarchar(20) = CAST(@@SPID AS nvarchar(12));
    DECLARE @p nvarchar(128) = N'dev.rules_vo_' + @overlay + N'_';
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @sql nvarchar(max), @k int, @kn int;

    IF EXISTS (SELECT 1 FROM #v_ids)
    BEGIN
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION rules_validate;
        BEGIN TRY
            /* ---- 2 copies of the changed objects, and the overlay views ------------------------------------- */
            SET @sql = N'DROP TABLE IF EXISTS ' + @p + N'ids; SELECT v.entity_type, v.atlas_entity_id INTO ' + @p + N'ids FROM #v_ids AS v;';
            EXEC sys.sp_executesql @sql;

            DECLARE @objs TABLE (k int NOT NULL PRIMARY KEY, entity_type nvarchar(10) NOT NULL, name sysname NOT NULL, idcol sysname NOT NULL);
            INSERT INTO @objs (k, entity_type, name, idcol) VALUES
                (1, N'EQUIPMENT', N'gold_equipment', N'atlas_equipment_id'),
                (2, N'EQUIPMENT', N'gold_equipment_class', N'atlas_equipment_id'),
                (3, N'EQUIPMENT', N'gold_equipment_characteristic', N'atlas_equipment_id'),
                (4, N'FLOC', N'gold_floc', N'atlas_floc_id'),
                (5, N'FLOC', N'gold_floc_class', N'atlas_floc_id'),
                (6, N'FLOC', N'gold_floc_characteristic', N'atlas_floc_id');
            DECLARE @oet nvarchar(10), @oname sysname, @oid sysname;
            SET @k = 1;
            WHILE @k <= 6
            BEGIN
                SELECT @oet = o.entity_type, @oname = o.name, @oid = o.idcol FROM @objs AS o WHERE o.k = @k;
                SET @k += 1;
                IF NOT EXISTS (SELECT 1 FROM #v_ids WHERE entity_type = @oet) CONTINUE;
                SET @sql = N'DROP VIEW IF EXISTS ' + @p + @oname + N'; DROP TABLE IF EXISTS ' + @p + N't_' + @oname + N';'
                         + N' SELECT t.* INTO ' + @p + N't_' + @oname + N' FROM app.vw_' + @oname + N' AS t'
                         + N' WHERE t.' + QUOTENAME(@oid) + N' IN (SELECT v.atlas_entity_id FROM #v_ids AS v WHERE v.entity_type = N''' + @oet + N''');';
                EXEC sys.sp_executesql @sql;
                SET @sql = N'CREATE VIEW ' + @p + @oname + N' AS SELECT t.* FROM app.vw_' + @oname + N' AS t'
                         + N' WHERE NOT EXISTS (SELECT 1 FROM ' + @p + N'ids AS v WHERE v.entity_type = N''' + @oet + N''' AND v.atlas_entity_id = t.' + QUOTENAME(@oid) + N')'
                         + N' UNION ALL SELECT o.* FROM ' + @p + N't_' + @oname + N' AS o';
                EXEC sys.sp_executesql @sql;
            END

            /* ---- the overlays, one change at a time ---------------------------------------------------------- */
            DECLARE @et nvarchar(10), @aid int, @tt nvarchar(64), @col nvarchar(128), @cls nvarchar(20), @chr nvarchar(30), @act nvarchar(16),
                    @val nvarchar(400), @base nvarchar(20), @idcol sysname, @typ nvarchar(60), @clscol sysname, @t nvarchar(200);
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
                SET @t = @p + N't_gold_' + @base;

                IF @act = N'SET' AND @tt = @base AND @col IS NOT NULL
                BEGIN
                    SET @typ = NULL;
                    SELECT @typ = ty.name + CASE WHEN ty.name IN (N'nvarchar', N'nchar') THEN N'(' + CAST(c.max_length / 2 AS nvarchar(6)) + N')'
                                                 WHEN ty.name IN (N'varchar', N'char') THEN N'(' + CAST(c.max_length AS nvarchar(6)) + N')'
                                                 WHEN ty.name IN (N'decimal', N'numeric') THEN N'(' + CAST(c.precision AS nvarchar(4)) + N',' + CAST(c.scale AS nvarchar(4)) + N')'
                                                 ELSE N'' END
                    FROM sys.columns AS c JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
                    WHERE c.object_id = OBJECT_ID(N'app.vw_gold_' + @base) AND c.name = @col AND c.name <> @idcol AND LEFT(c.name, 1) <> N'_'
                      AND c.name NOT IN (N'record_origin', N'sap_sync_status');
                    IF @typ IS NOT NULL
                    BEGIN
                        SET @sql = N'UPDATE ' + @t + N' SET ' + QUOTENAME(@col) + N' = TRY_CONVERT(' + @typ + N', @v) WHERE ' + QUOTENAME(@idcol) + N' = @id;';
                        EXEC sys.sp_executesql @sql, N'@v nvarchar(400), @id int', @v = @val, @id = @aid;
                    END
                END
                ELSE IF @act = N'SET' AND @tt = @base + N'_characteristic' AND @chr IS NOT NULL
                BEGIN
                    SET @sql = N'UPDATE ' + @t + N'_characteristic SET characteristic_value = @v, value_normalized = UPPER(LTRIM(RTRIM(@v)))'
                             + N' WHERE ' + QUOTENAME(@idcol) + N' = @id AND characteristic = @chr AND (@cls IS NULL OR ' + QUOTENAME(@clscol) + N' = @cls);'
                             + N' IF @@ROWCOUNT = 0'
                             + N' INSERT INTO ' + @t + N'_characteristic (' + QUOTENAME(@idcol) + N', ' + QUOTENAME(@clscol)
                             + N', characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)'
                             + N' SELECT @id, x.cls, @chr, 1, @v, UPPER(LTRIM(RTRIM(@v))), N''AtlasOnly'', NULL, @now'
                             + N' FROM (SELECT ISNULL(@cls, (SELECT TOP (1) c.' + QUOTENAME(@clscol) + N' FROM ' + @t + N'_class AS c'
                             + N' WHERE c.' + QUOTENAME(@idcol) + N' = @id AND c.' + QUOTENAME(@clscol) + N' IS NOT NULL'
                             + N' ORDER BY CASE WHEN c.std_class_ind = N''X'' THEN 0 ELSE 1 END, c.class_seq)) AS cls) AS x'
                             + N' WHERE x.cls IS NOT NULL;';
                    EXEC sys.sp_executesql @sql, N'@v nvarchar(400), @id int, @chr nvarchar(30), @cls nvarchar(20), @now datetime2(3)',
                         @v = @val, @id = @aid, @chr = @chr, @cls = @cls, @now = @now;
                END
                ELSE IF @act = N'ADD_CLASS' AND ISNULL(@cls, @val) IS NOT NULL
                BEGIN
                    SET @cls = LEFT(ISNULL(@cls, @val), 20);
                    SET @sql = N'IF NOT EXISTS (SELECT 1 FROM ' + @t + N'_class WHERE ' + QUOTENAME(@idcol) + N' = @id AND ' + QUOTENAME(@clscol) + N' = @cls)'
                             + N' INSERT INTO ' + @t + N'_class (' + QUOTENAME(@idcol) + N', class_seq, ' + QUOTENAME(@clscol)
                             + N', std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)'
                             + N' SELECT @id, ISNULL(MAX(x.class_seq), 0) + 1, @cls, NULL, NULL, N''AtlasOnly'', NULL, @now FROM ' + @t + N'_class AS x WHERE x.' + QUOTENAME(@idcol) + N' = @id;';
                    EXEC sys.sp_executesql @sql, N'@id int, @cls nvarchar(20), @now datetime2(3)', @id = @aid, @cls = @cls, @now = @now;
                END
                ELSE IF @act = N'REPLACE_CLASS' AND @cls IS NOT NULL AND @val IS NOT NULL
                BEGIN
                    SET @sql = N'IF NOT EXISTS (SELECT 1 FROM ' + @t + N'_class WHERE ' + QUOTENAME(@idcol) + N' = @id AND ' + QUOTENAME(@clscol) + N' = @new)'
                             + N' UPDATE ' + @t + N'_class SET ' + QUOTENAME(@clscol) + N' = @new, sap_sync_status = N''AtlasOnly'', _rebuilt_at_utc = @now'
                             + N' WHERE ' + QUOTENAME(@idcol) + N' = @id AND ' + QUOTENAME(@clscol) + N' = @cls;';
                    EXEC sys.sp_executesql @sql, N'@id int, @cls nvarchar(20), @new nvarchar(20), @now datetime2(3)',
                         @id = @aid, @cls = @cls, @new = @val, @now = @now;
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
                    INSERT INTO @res (rule_id, rule_version, severity, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
                                      current_value, proposed_value, violation_description, note, evidence_json, class_name, change_action)
                    SELECT @rid, @ver, @sev, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
                           r.proposed_value, r.violation_description, r.note, r.evidence_json, r.class_name, r.change_action
                    FROM #rules_rows AS r
                    WHERE EXISTS (SELECT 1 FROM #v_ids AS v WHERE v.entity_type = r.entity_type AND v.atlas_entity_id = r.atlas_entity_id)
                    ORDER BY r.seq;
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

    SELECT @o_violation_count = (SELECT COUNT(*) FROM @res),
           @o_results_json = ISNULL((SELECT TOP (500) r.rule_id, r.rule_version, r.severity, r.entity_type, r.atlas_entity_id, r.target_table,
                                            r.column_name, r.characteristic_name, r.current_value, r.proposed_value, r.violation_description,
                                            r.note, r.evidence_json, r.class_name, r.change_action
                                     FROM @res AS r ORDER BY CASE r.severity WHEN N'ERROR' THEN 0 ELSE 1 END, r.rule_id, r.seq
                                     FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]');
    IF @emit_result = 1
        SELECT r.rule_id, r.rule_version, r.severity, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name,
               r.current_value, r.proposed_value, r.violation_description, r.note, r.evidence_json, r.class_name, r.change_action
        FROM @res AS r ORDER BY CASE r.severity WHEN N'ERROR' THEN 0 ELSE 1 END, r.rule_id, r.seq;
END
