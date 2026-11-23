/* dev.usp_build_golden: the app's stand-in for the data engineer's gold.usp_build_golden, REQUEST mode only, on the dev mirror
   (FINAL_PLAN_2.0/03 section 4.4; handoff section 6 REQUEST; decisions D-32, D-53). MIG-1.

   Same signature as the one asked of the data engineer (handoff 5.3 + DA-01, DA-35): @mode, @change_request_id, @actor,
   @emit_result, and OUTPUT @o_build_run_id, @o_outcome, @o_message, @o_sync_status, @o_atlas_entity_id.

   Outcomes (handoff section 6 REQUEST, with the app's positions on its gaps):
     NOT_ELIGIBLE     no row in app.approved_change; the object is not in the mirror; the object is NotInSAP (H-18, DA-10);
                      a non-negative id (the stand-in only touches synthetic rows, DA-09)
     ALREADY_APPLIED  the request is already in dev.gold_applied_change (returns its sync status and id; idempotent)
     STALE            the normalized old value differs from the current golden value; nothing changes, and the STALE row
                      and event ARE recorded (H-01, DA-04)
     APPLIED          the change is applied: sync status PendingSAP, or AtlasOnly when the target has no SAP definition;
                      an earlier open change on the same target becomes Superseded (with its own SUPERSEDED event)
     ERROR            bad target (unknown or protected column, functional_location F-03, unassigned class, ambiguous class),
                      CREATE_EQUIPMENT (comes with MIG-2 item 3a), or any SQL error. Nothing is applied; an ERROR event and a
                      FAILED build run are recorded
   Characteristic class (handoff section 6): class_name if given (must be assigned to the object); otherwise the single
   assigned class whose definition has the characteristic; none -> AtlasOnly under the primary class (std_class_ind X, else
   the lowest class_seq; H-20); two or more -> ERROR "ambiguous class". Normalization: trim and upper-case; numeric targets
   compare as numbers. Only value_seq 1 (no multi-value characteristics in the POV, handoff 5.2).

   Transactions: its own when called outside one; a savepoint inside a caller's transaction (tests), so a rolled-back test
   leaves nothing. Throws only for wrong arguments (50701-50703) or a doomed transaction. Refuses to run on a real
   (non-negative) id, so it can never write anything but synthetic rows. */
CREATE OR ALTER PROCEDURE dev.usp_build_golden
    @mode              nvarchar(10),
    @change_request_id bigint        = NULL,
    @actor             nvarchar(256),
    @emit_result       bit           = 1,
    @o_build_run_id    int           = NULL OUTPUT,
    @o_outcome         nvarchar(16)  = NULL OUTPUT,
    @o_message         nvarchar(400) = NULL OUTPUT,
    @o_sync_status     nvarchar(12)  = NULL OUTPUT,
    @o_atlas_entity_id int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;   -- the savepoint below needs a statement error to leave the caller's transaction usable
    IF @mode IS NULL OR @mode <> N'REQUEST'
        THROW 50701, N'dev.usp_build_golden is the stand-in for REQUEST mode only (FULL and STATUS are the data engineer''s pipeline).', 1;
    IF @change_request_id IS NULL
        THROW 50702, N'@change_request_id is required in REQUEST mode.', 1;
    IF NULLIF(LTRIM(RTRIM(@actor)), N'') IS NULL
        THROW 50703, N'@actor is required.', 1;

    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @outer int = @@TRANCOUNT;
    DECLARE @run int, @outcome nvarchar(16), @msg nvarchar(400), @sync nvarchar(12), @atlas int, @found bit = 0;
    DECLARE @etype nvarchar(10), @ttable nvarchar(64), @col nvarchar(128), @class nvarchar(20), @char nvarchar(30),
            @action nvarchar(16), @old nvarchar(400), @new nvarchar(400), @approved_at datetime2(3);
    DECLARE @kind nvarchar(10), @tbl sysname, @idcol sysname, @ctype nvarchar(3), @coltype sysname, @ent_status nvarchar(12);
    DECLARE @resolved nvarchar(20), @has_def bit = 1, @is_num bit = 0, @current nvarchar(400), @ndefs int;
    DECLARE @o_norm nvarchar(400), @c_norm nvarchar(400), @same bit, @sql nvarchar(max);
    DECLARE @defs TABLE (class nvarchar(20) NOT NULL, data_type nvarchar(4) NOT NULL);
    DECLARE @sup TABLE (change_request_id bigint NOT NULL);
    DECLARE @applied int = 0, @stale int = 0;

    IF @outer = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION dev_build_golden;
    BEGIN TRY
        INSERT INTO dev.gold_build_run
            (mode, sap_batch_id, change_request_id, started_by, started_at_utc, completed_at_utc, status, entities_inserted,
             entities_updated, changes_applied, changes_stale, changes_posted, changes_mismatch, population_rows, error_message)
        VALUES (N'REQUEST', NULL, @change_request_id, @actor, @now, NULL, N'RUNNING', 0, 0, 0, 0, 0, 0, 0, NULL);
        SET @run = CAST(SCOPE_IDENTITY() AS int);

        /* ---- 1. the approved change ---------------------------------------- */
        IF OBJECT_ID(N'app.approved_change', N'U') IS NULL
            SELECT @outcome = N'NOT_ELIGIBLE', @msg = N'app.approved_change does not exist yet (migration 0008, MIG-2).';
        ELSE
            SELECT @found = 1, @etype = ac.entity_type, @atlas = ac.atlas_entity_id, @ttable = ac.target_table,
                   @col = ac.column_name, @class = ac.class_name, @char = ac.characteristic_name, @action = ac.change_action,
                   @old = ac.old_value, @new = ac.new_value, @approved_at = ac.approved_at_utc
            FROM app.approved_change AS ac
            WHERE ac.change_request_id = @change_request_id;

        IF @outcome IS NULL AND @found = 0
            SELECT @outcome = N'NOT_ELIGIBLE', @msg = N'No row in app.approved_change for this request.';

        IF @outcome IS NULL AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @change_request_id)
            SELECT @outcome = N'ALREADY_APPLIED', @sync = a.sync_status, @atlas = a.atlas_entity_id,
                   @msg = N'Already applied earlier (sync status ' + a.sync_status + N').'
            FROM dev.gold_applied_change AS a WHERE a.change_request_id = @change_request_id;

        IF @outcome IS NULL AND @action = N'CREATE_EQUIPMENT'
            SELECT @outcome = N'ERROR', @msg = N'CREATE_EQUIPMENT is not handled by the stand-in yet (MIG-2 item 3a).';

        IF @outcome IS NULL AND (@atlas IS NULL OR @atlas >= 0)
            SELECT @outcome = N'NOT_ELIGIBLE', @msg = N'The stand-in applies synthetic (negative) ATLAS ids only (DA-09).';

        /* ---- 2. the object --------------------------------------------------- */
        IF @outcome IS NULL
        BEGIN
            IF @etype = N'EQUIPMENT'
                SELECT @tbl = N'gold_equipment', @idcol = N'atlas_equipment_id', @ctype = N'002';
            ELSE IF @etype = N'FLOC'
                SELECT @tbl = N'gold_floc', @idcol = N'atlas_floc_id', @ctype = N'003';
            ELSE
                SELECT @outcome = N'ERROR', @msg = N'Unknown entity type ' + ISNULL(@etype, N'(null)') + N'.';
        END
        IF @outcome IS NULL
        BEGIN
            IF @etype = N'EQUIPMENT'
                SELECT @ent_status = e.sap_sync_status FROM dev.gold_equipment AS e WHERE e.atlas_equipment_id = @atlas;
            ELSE
                SELECT @ent_status = f.sap_sync_status FROM dev.gold_floc AS f WHERE f.atlas_floc_id = @atlas;
            IF @ent_status IS NULL
                SELECT @outcome = N'NOT_ELIGIBLE', @msg = N'The object is not in the dev mirror.';
            ELSE IF @ent_status = N'NotInSAP'
                SELECT @outcome = N'NOT_ELIGIBLE', @msg = N'The object is no longer in SAP (NotInSAP; H-18, DA-10).';
        END

        /* ---- 3. the target ------------------------------------------------------ */
        IF @outcome IS NULL
        BEGIN
            SET @kind = CASE
                WHEN @ttable = LOWER(@etype) AND @action = N'SET' THEN N'HEADER'
                WHEN @ttable = LOWER(@etype) + N'_characteristic' AND @action = N'SET' THEN N'CHAR'
                WHEN @ttable = LOWER(@etype) + N'_class' AND @action = N'ADD_CLASS' THEN N'ADD_CLASS'
                ELSE NULL END;
            IF @kind IS NULL
                SELECT @outcome = N'ERROR', @msg = N'Target table ' + ISNULL(@ttable, N'(null)') + N' with action ' + ISNULL(@action, N'(null)') + N' is not valid for ' + @etype + N'.';
        END

        IF @outcome IS NULL AND @kind = N'HEADER'
        BEGIN
            SET @coltype = NULL;
            SELECT @coltype = ty.name
            FROM sys.columns AS c JOIN sys.types AS ty ON ty.user_type_id = c.user_type_id
            WHERE c.object_id = OBJECT_ID(N'dev.' + @tbl, N'U') AND c.name = @col;
            IF @coltype IS NULL
                SELECT @outcome = N'ERROR', @msg = N'Column ' + ISNULL(@col, N'(null)') + N' does not exist on ' + LOWER(@etype) + N'.';
            ELSE IF @col IN (N'atlas_equipment_id', N'equipment_number', N'atlas_floc_id', N'functional_location', N'functional_location_id',
                             N'parent_atlas_floc_id', N'record_origin', N'sap_sync_status') OR LEFT(@col, 1) = N'_'
                SELECT @outcome = N'ERROR', @msg = N'Column ' + @col + N' cannot be changed through a request (key or system column; functional_location: F-03).';
            ELSE
            BEGIN
                SET @sql = N'SELECT @v = ' + CASE WHEN @coltype IN (N'date', N'datetime2')
                                                  THEN N'CONVERT(nvarchar(400), t.' + QUOTENAME(@col) + N', 23)'
                                                  ELSE N'CONVERT(nvarchar(400), t.' + QUOTENAME(@col) + N')' END
                         + N' FROM dev.' + QUOTENAME(@tbl) + N' AS t WHERE t.' + QUOTENAME(@idcol) + N' = @id;';
                EXEC sys.sp_executesql @sql, N'@v nvarchar(400) OUTPUT, @id int', @v = @current OUTPUT, @id = @atlas;
                SET @is_num = CASE WHEN @coltype IN (N'int', N'bigint', N'smallint', N'tinyint', N'decimal', N'numeric') THEN 1 ELSE 0 END;
                SET @has_def = 1;
            END
        END

        IF @outcome IS NULL AND @kind = N'CHAR'
        BEGIN
            IF @char IS NULL
                SELECT @outcome = N'ERROR', @msg = N'A characteristic change needs characteristic_name.';
            ELSE
            BEGIN
                IF @etype = N'EQUIPMENT'
                    INSERT INTO @defs (class, data_type)
                    SELECT d.class, d.char_data_type
                    FROM dev.gold_equipment_class AS c
                    JOIN dev.ref_class_characteristic_def AS d ON d.class_type = @ctype AND d.class = c.equip_class AND d.characteristic = @char
                    WHERE c.atlas_equipment_id = @atlas AND c.equip_class IS NOT NULL;
                ELSE
                    INSERT INTO @defs (class, data_type)
                    SELECT d.class, d.char_data_type
                    FROM dev.gold_floc_class AS c
                    JOIN dev.ref_class_characteristic_def AS d ON d.class_type = @ctype AND d.class = c.floc_class AND d.characteristic = @char
                    WHERE c.atlas_floc_id = @atlas AND c.floc_class IS NOT NULL;
                SELECT @ndefs = COUNT(*) FROM @defs;

                IF @class IS NOT NULL
                BEGIN
                    IF (@etype = N'EQUIPMENT' AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment_class WHERE atlas_equipment_id = @atlas AND equip_class = @class))
                       OR (@etype = N'FLOC' AND NOT EXISTS (SELECT 1 FROM dev.gold_floc_class WHERE atlas_floc_id = @atlas AND floc_class = @class))
                        SELECT @outcome = N'ERROR', @msg = N'Class ' + @class + N' is not assigned to the object.';
                    ELSE
                        SELECT @resolved = @class, @has_def = CASE WHEN EXISTS (SELECT 1 FROM @defs WHERE class = @class) THEN 1 ELSE 0 END;
                END
                ELSE IF @ndefs = 1
                    SELECT @resolved = class, @has_def = 1 FROM @defs;
                ELSE IF @ndefs > 1
                    SELECT @outcome = N'ERROR',
                           @msg = N'Ambiguous class: ' + @char + N' is defined by ' + CAST(@ndefs AS nvarchar(12)) + N' of the object''s classes; the request must name the class.';
                ELSE
                BEGIN
                    SET @has_def = 0;   -- no SAP definition: ATLAS-only, stored under the primary class (H-20 working assumption)
                    IF @etype = N'EQUIPMENT'
                        SELECT TOP (1) @resolved = c.equip_class FROM dev.gold_equipment_class AS c
                        WHERE c.atlas_equipment_id = @atlas AND c.equip_class IS NOT NULL
                        ORDER BY CASE WHEN c.std_class_ind = N'X' THEN 0 ELSE 1 END, c.class_seq;
                    ELSE
                        SELECT TOP (1) @resolved = c.floc_class FROM dev.gold_floc_class AS c
                        WHERE c.atlas_floc_id = @atlas AND c.floc_class IS NOT NULL
                        ORDER BY CASE WHEN c.std_class_ind = N'X' THEN 0 ELSE 1 END, c.class_seq;
                    IF @resolved IS NULL
                        SELECT @outcome = N'ERROR', @msg = N'The object has no class to hold the ATLAS-only characteristic ' + @char + N'.';
                END

                IF @outcome IS NULL
                BEGIN
                    SET @is_num = CASE WHEN EXISTS (SELECT 1 FROM @defs WHERE class = @resolved AND data_type = N'NUM') THEN 1
                                       WHEN @has_def = 0 THEN 1   -- ATLAS-only: compare as numbers when both sides are numbers
                                       ELSE 0 END;
                    IF @etype = N'EQUIPMENT'
                        SELECT @current = ch.characteristic_value FROM dev.gold_equipment_characteristic AS ch
                        WHERE ch.atlas_equipment_id = @atlas AND ch.equip_class = @resolved AND ch.characteristic = @char AND ch.value_seq = 1;
                    ELSE
                        SELECT @current = ch.characteristic_value FROM dev.gold_floc_characteristic AS ch
                        WHERE ch.atlas_floc_id = @atlas AND ch.floc_class = @resolved AND ch.characteristic = @char AND ch.value_seq = 1;
                END
            END
        END

        IF @outcome IS NULL AND @kind = N'ADD_CLASS'
        BEGIN
            SET @resolved = ISNULL(@class, @new);
            IF @resolved IS NULL
                SELECT @outcome = N'ERROR', @msg = N'ADD_CLASS needs the class in class_name (H-05).';
            ELSE IF NOT EXISTS (SELECT 1 FROM dev.ref_class_characteristic_def WHERE class_type = @ctype AND class = @resolved)
                SELECT @outcome = N'ERROR', @msg = N'Class ' + @resolved + N' is not a class of type ' + @ctype + N'.';
            ELSE IF (@etype = N'EQUIPMENT' AND EXISTS (SELECT 1 FROM dev.gold_equipment_class WHERE atlas_equipment_id = @atlas AND equip_class = @resolved))
                 OR (@etype = N'FLOC' AND EXISTS (SELECT 1 FROM dev.gold_floc_class WHERE atlas_floc_id = @atlas AND floc_class = @resolved))
                SELECT @outcome = N'STALE', @current = @resolved, @msg = N'Class ' + @resolved + N' is already assigned.';
            SET @has_def = 1;
        END

        /* ---- 4. STALE check (SET only): trim, upper-case, numbers as numbers ---- */
        IF @outcome IS NULL AND @kind IN (N'HEADER', N'CHAR')
        BEGIN
            SET @o_norm = NULLIF(UPPER(LTRIM(RTRIM(@old))), N'');
            SET @c_norm = NULLIF(UPPER(LTRIM(RTRIM(@current))), N'');
            SET @same = CASE
                WHEN @o_norm IS NULL AND @c_norm IS NULL THEN 1
                WHEN @o_norm IS NULL OR @c_norm IS NULL THEN 0
                WHEN @is_num = 1 AND TRY_CONVERT(decimal(38, 10), @o_norm) IS NOT NULL AND TRY_CONVERT(decimal(38, 10), @c_norm) IS NOT NULL
                     THEN CASE WHEN TRY_CONVERT(decimal(38, 10), @o_norm) = TRY_CONVERT(decimal(38, 10), @c_norm) THEN 1 ELSE 0 END
                WHEN @o_norm = @c_norm THEN 1 ELSE 0 END;
            IF @same = 0
                SELECT @outcome = N'STALE',
                       @msg = LEFT(N'The value changed since the request was made: requester saw "' + ISNULL(@old, N'(empty)') + N'", gold now holds "' + ISNULL(@current, N'(empty)') + N'".', 400);
        END

        /* ---- 5. STALE: record it (H-01), change nothing ------------------------- */
        IF @outcome = N'STALE'
        BEGIN
            SET @sync = N'Stale';
            INSERT INTO dev.gold_applied_change
                (change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name, change_action,
                 requested_old_value, approved_value, sap_value_at_apply, sap_value_current, sync_status, approved_at_utc, applied_at_utc,
                 submitted_at_utc, closed_at_utc, export_batch_id, superseded_by_request_id, message)
            VALUES (@change_request_id, @etype, @atlas, @ttable, @col, ISNULL(@resolved, @class), @char, LEFT(@action, 10), @old, @new,
                    @current, @current, N'Stale', @approved_at, NULL, NULL, @now, NULL, NULL, @msg);
            INSERT INTO dev.gold_sync_event
                (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                 old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
            VALUES (N'STALE', @change_request_id, @etype, @atlas, @ttable, @col, ISNULL(@resolved, @class), @char, @current, @new,
                    NULL, NULL, @run, @now, @msg);
            SET @stale = 1;
        END

        /* ---- 6. APPLY ------------------------------------------------------------- */
        IF @outcome IS NULL
        BEGIN
            SET @sync = CASE WHEN @has_def = 1 THEN N'PendingSAP' ELSE N'AtlasOnly' END;

            /* an earlier open change on the same target is superseded */
            UPDATE dev.gold_applied_change
            SET sync_status = N'Superseded', superseded_by_request_id = @change_request_id, closed_at_utc = @now,
                message = N'Superseded by a later approved change on the same target.'
            OUTPUT inserted.change_request_id INTO @sup (change_request_id)
            WHERE entity_type = @etype AND atlas_entity_id = @atlas AND target_table = @ttable AND change_action = LEFT(@action, 10)
              AND ISNULL(column_name, N'') = ISNULL(@col, N'') AND ISNULL(class_name, N'') = ISNULL(@resolved, N'')
              AND ISNULL(characteristic_name, N'') = ISNULL(@char, N'')
              AND sync_status IN (N'PendingSAP', N'Submitted', N'Mismatch', N'Rejected')
              AND change_request_id <> @change_request_id;
            INSERT INTO dev.gold_sync_event
                (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                 old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
            SELECT N'SUPERSEDED', a.change_request_id, a.entity_type, a.atlas_entity_id, a.target_table, a.column_name, a.class_name,
                   a.characteristic_name, a.approved_value, @new, NULL, NULL, @run, @now,
                   N'Superseded by request ' + CAST(@change_request_id AS nvarchar(20)) + N'.'
            FROM dev.gold_applied_change AS a JOIN @sup AS s ON s.change_request_id = a.change_request_id;

            IF @kind = N'HEADER'
            BEGIN
                SET @sql = N'UPDATE dev.' + QUOTENAME(@tbl) + N' SET ' + QUOTENAME(@col) + N' = @v, _rebuilt_at_utc = @now WHERE '
                         + QUOTENAME(@idcol) + N' = @id;';
                EXEC sys.sp_executesql @sql, N'@v nvarchar(400), @now datetime2(3), @id int', @v = @new, @now = @now, @id = @atlas;
            END
            ELSE IF @kind = N'CHAR' AND @etype = N'EQUIPMENT'
            BEGIN
                UPDATE dev.gold_equipment_characteristic
                SET characteristic_value = LEFT(@new, 70), value_normalized = LEFT(UPPER(LTRIM(RTRIM(@new))), 70), sap_sync_status = @sync, _rebuilt_at_utc = @now
                WHERE atlas_equipment_id = @atlas AND equip_class = @resolved AND characteristic = @char AND value_seq = 1;
                IF @@ROWCOUNT = 0
                    INSERT INTO dev.gold_equipment_characteristic
                        (atlas_equipment_id, equip_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
                    VALUES (@atlas, @resolved, @char, 1, LEFT(@new, 70), LEFT(UPPER(LTRIM(RTRIM(@new))), 70), @sync, NULL, @now);
            END
            ELSE IF @kind = N'CHAR'
            BEGIN
                UPDATE dev.gold_floc_characteristic
                SET characteristic_value = LEFT(@new, 70), value_normalized = LEFT(UPPER(LTRIM(RTRIM(@new))), 70), sap_sync_status = @sync, _rebuilt_at_utc = @now
                WHERE atlas_floc_id = @atlas AND floc_class = @resolved AND characteristic = @char AND value_seq = 1;
                IF @@ROWCOUNT = 0
                    INSERT INTO dev.gold_floc_characteristic
                        (atlas_floc_id, floc_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
                    VALUES (@atlas, @resolved, @char, 1, LEFT(@new, 70), LEFT(UPPER(LTRIM(RTRIM(@new))), 70), @sync, NULL, @now);
            END
            ELSE IF @kind = N'ADD_CLASS' AND @etype = N'EQUIPMENT'
                INSERT INTO dev.gold_equipment_class (atlas_equipment_id, class_seq, equip_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
                SELECT @atlas, CAST(ISNULL(MAX(c.class_seq), 0) + 1 AS tinyint), @resolved, NULL, NULL, @sync, NULL, @now
                FROM dev.gold_equipment_class AS c WHERE c.atlas_equipment_id = @atlas;
            ELSE IF @kind = N'ADD_CLASS'
                INSERT INTO dev.gold_floc_class (atlas_floc_id, class_seq, floc_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
                SELECT @atlas, CAST(ISNULL(MAX(c.class_seq), 0) + 1 AS tinyint), @resolved, NULL, NULL, @sync, NULL, @now
                FROM dev.gold_floc_class AS c WHERE c.atlas_floc_id = @atlas;

            INSERT INTO dev.gold_applied_change
                (change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name, change_action,
                 requested_old_value, approved_value, sap_value_at_apply, sap_value_current, sync_status, approved_at_utc, applied_at_utc,
                 submitted_at_utc, closed_at_utc, export_batch_id, superseded_by_request_id, message)
            VALUES (@change_request_id, @etype, @atlas, @ttable, @col, @resolved, @char, LEFT(@action, 10), @old, @new,
                    CASE WHEN @has_def = 1 THEN @current END, CASE WHEN @has_def = 1 THEN @current END, @sync, @approved_at, @now,
                    NULL, CASE WHEN @sync = N'AtlasOnly' THEN @now END, NULL, NULL, NULL);
            INSERT INTO dev.gold_sync_event
                (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                 old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
            VALUES (N'APPLIED', @change_request_id, @etype, @atlas, @ttable, @col, @resolved, @char, @current, @new, NULL, NULL, @run, @now,
                    CASE WHEN @sync = N'AtlasOnly' THEN N'Applied; no SAP definition (AtlasOnly).' ELSE N'Applied; waiting for SAP (PendingSAP).' END);

            /* row-level sap_sync_status of the header row (handoff section 6): Submitted > PendingSAP > InSync */
            IF @etype = N'EQUIPMENT'
                UPDATE e SET sap_sync_status = CASE
                        WHEN e.record_origin = N'ATLAS_NEW' THEN N'AtlasOnly'
                        WHEN e.sap_sync_status = N'NotInSAP' THEN N'NotInSAP'
                        WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = e.atlas_equipment_id AND a.target_table = N'equipment' AND a.sync_status = N'Submitted') THEN N'Submitted'
                        WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = e.atlas_equipment_id AND a.target_table = N'equipment' AND a.sync_status = N'PendingSAP') THEN N'PendingSAP'
                        ELSE N'InSync' END,
                    _rebuilt_at_utc = @now
                FROM dev.gold_equipment AS e WHERE e.atlas_equipment_id = @atlas;
            ELSE
                UPDATE f SET sap_sync_status = CASE
                        WHEN f.record_origin = N'ATLAS_NEW' THEN N'AtlasOnly'
                        WHEN f.sap_sync_status = N'NotInSAP' THEN N'NotInSAP'
                        WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'FLOC' AND a.atlas_entity_id = f.atlas_floc_id AND a.target_table = N'floc' AND a.sync_status = N'Submitted') THEN N'Submitted'
                        WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'FLOC' AND a.atlas_entity_id = f.atlas_floc_id AND a.target_table = N'floc' AND a.sync_status = N'PendingSAP') THEN N'PendingSAP'
                        ELSE N'InSync' END,
                    _rebuilt_at_utc = @now
                FROM dev.gold_floc AS f WHERE f.atlas_floc_id = @atlas;

            SELECT @outcome = N'APPLIED', @applied = 1,
                   @msg = CASE WHEN @sync = N'AtlasOnly' THEN N'Applied in gold; the target has no SAP definition (AtlasOnly).'
                               ELSE N'Applied in gold; waiting for SAP (PendingSAP).' END;
        END

        /* ---- 7. a logical ERROR is recorded as an event ------------------------------ */
        IF @outcome = N'ERROR' AND @atlas IS NOT NULL AND @atlas < 0 AND @etype IS NOT NULL AND @ttable IS NOT NULL
            INSERT INTO dev.gold_sync_event
                (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                 old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
            VALUES (N'ERROR', @change_request_id, @etype, @atlas, @ttable, @col, @class, @char, @old, @new, NULL, NULL, @run, @now, @msg);

        UPDATE dev.gold_build_run
        SET status = CASE WHEN @outcome = N'ERROR' THEN N'FAILED' ELSE N'SUCCEEDED' END, completed_at_utc = SYSUTCDATETIME(),
            entities_updated = @applied, changes_applied = @applied, changes_stale = @stale,
            error_message = CASE WHEN @outcome = N'ERROR' THEN @msg END
        WHERE build_run_id = @run;

        IF @outer = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        SET @msg = LEFT(N'SQL error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N': ' + ERROR_MESSAGE(), 400);
        IF XACT_STATE() = -1
        BEGIN
            IF @outer = 0 ROLLBACK TRANSACTION;
            THROW;   -- the caller's transaction is doomed: nothing can be recorded here
        END
        IF @outer = 0
        BEGIN
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        END
        ELSE IF XACT_STATE() = 1
            ROLLBACK TRANSACTION dev_build_golden;
        SELECT @outcome = N'ERROR', @sync = NULL;
        /* record the failure (the work above was undone) */
        BEGIN TRY
            IF @outer = 0 BEGIN TRANSACTION;
            INSERT INTO dev.gold_build_run
                (mode, sap_batch_id, change_request_id, started_by, started_at_utc, completed_at_utc, status, entities_inserted,
                 entities_updated, changes_applied, changes_stale, changes_posted, changes_mismatch, population_rows, error_message)
            VALUES (N'REQUEST', NULL, @change_request_id, @actor, @now, SYSUTCDATETIME(), N'FAILED', 0, 0, 0, 0, 0, 0, 0, @msg);
            SET @run = CAST(SCOPE_IDENTITY() AS int);
            IF @atlas IS NOT NULL AND @atlas < 0 AND @etype IS NOT NULL AND @ttable IS NOT NULL
                INSERT INTO dev.gold_sync_event
                    (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                     old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
                VALUES (N'ERROR', @change_request_id, @etype, @atlas, @ttable, @col, @class, @char, @old, @new, NULL, NULL, @run, @now, @msg);
            IF @outer = 0 COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @outer = 0 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            SET @run = NULL;
        END CATCH;
    END CATCH;

    SELECT @o_build_run_id = @run, @o_outcome = @outcome, @o_message = @msg, @o_sync_status = @sync,
           @o_atlas_entity_id = CASE WHEN @atlas < 0 THEN @atlas END;
    IF @emit_result = 1
        SELECT @run AS build_run_id, @change_request_id AS change_request_id, @outcome AS outcome, @msg AS message,
               @sync AS sync_status, @o_atlas_entity_id AS atlas_entity_id;
END;
