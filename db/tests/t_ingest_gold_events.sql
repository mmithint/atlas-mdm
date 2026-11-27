/* =====================================================================
   t_ingest_gold_events.sql  app.usp_ingest_gold_events and app.fn_gold_event_status, on the data engineer's seed
                             (PLAN_3.0/03 sections 3.2 "Tests run on the seed", 5 and 6.2; decisions D-93, D-98; handoff 5.4)
   Objects: app.usp_ingest_gold_events, app.fn_gold_event_status, app.gold_event_watermark, app.gold_event_ingest,
            app.change_request_event (their CHECK constraints after migration 0014).
   Rewritten for the seed in Goal 3 (MIG-9). The seed's gold.sync_event is empty and the app never writes his schemas, so
   no gold event can be planted: the transitions are tested with typed-in inputs on app.fn_gold_event_status (the decision
   part of the procedure), and the procedure itself on what needs no event (refusals, an empty read, idempotence, the
   watermark). The rest of the ingest path is tested when his events land (03 section 3.2).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; never writes his schemas (F-15); data found at run time; prints only
   OK / FAIL / SKIP / INFO lines with codes and counts, never a value (hard rule 3). Synthetic people (@example.test) exist
   only inside the rolled-back transaction. Final line: `t_ingest_gold_events RESULT: ...`

   I1  refusals: a blank actor and a person who is not an admin (50241), @max_events 0 and 100001 (50242); nothing moves
   I2  an admin's call with @max_events = 1: with no new event it reads 0 and leaves the watermark (last event, running
       count) and the ingest log as they are; with new events (his pipeline has started) it reads exactly one, records it
       once and moves the watermark to it
   I3  the pipeline (system:...) reads the rest; I4 a further call reads nothing (idempotent): watermark unchanged, every
       event read has exactly one ingest row
   I5  app.fn_gold_event_status: every row of the 03 section 5 table with typed-in inputs (47 cases: each transition,
       CREATED as APPLIED for a create only, EXPORT_HELD and MATCH_CANDIDATE recorded, ERROR and moves not in the table
       ignored with a GOLD_ERROR event, a repeated event ignored without one)
   I6  app.change_request_event accepts the event types EXPORT_HELD and MATCH_CANDIDATE and still refuses an unknown one
   I7  app.gold_event_ingest accepts CREATED, EXPORT_HELD and MATCH_CANDIDATE with related_atlas_entity_id and
       related_equipment_number, and still refuses an unknown event type
   I8  no watermark row for the source -> 50243 (the GOLD row is deleted inside the transaction)
   I9  the rollback left nothing behind; the watermark is back where it was
   Dropped with the build stand-in and the simulate procedure (D-92): DUPLICATE, STATUS_CHANGED on a real request,
   UNKNOWN_REQUEST, NO_REQUEST, SAP_DATA_CHANGED and the notifications, all of which need a planted gold event.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_ingest_gold_events wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_ingest_gold_events', N'P') IS NULL OR OBJECT_ID(N'app.fn_gold_event_status', N'IF') IS NULL
   OR OBJECT_ID(N'app.gold_event_watermark', N'U') IS NULL OR COL_LENGTH(N'app.gold_event_ingest', N'related_equipment_number') IS NULL
BEGIN
    PRINT 'FAIL t_ingest_gold_events run the MIG-9 bundles first (migration 0014, app.fn_gold_event_status). Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @m int, @zero bit = 0, @line nvarchar(4000), @emsg nvarchar(2048);
DECLARE @u_admin nvarchar(256) = N'ti.admin@example.test', @u_other nvarchar(256) = N'ti.other@example.test',
        @sys nvarchar(256) = N'system:t_ingest_gold_events', @blank nvarchar(256) = N' ';
DECLARE @one int = 1, @none int = 0, @toomany int = 100001;
DECLARE @mark0 bigint, @count0 bigint, @ingest0 int, @pend0 int, @first bigint, @read int, @last bigint, @read2 int, @read3 int;
DECLARE @aid int, @eqno bigint, @rid bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @base bigint;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_ingest_gold_events',
        @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'SYN TI VALUE';
DECLARE @sql nvarchar(4000);

SELECT @mark0 = w.last_event_id, @count0 = w.events_ingested FROM app.gold_event_watermark AS w WHERE w.source_key = N'GOLD';
SELECT @ingest0 = COUNT(*) FROM app.gold_event_ingest;
SELECT @pend0 = COUNT(*) FROM app.vw_gold_sync_event AS e WHERE e.event_id > ISNULL(@mark0, 0);
SELECT @first = MIN(e.event_id) FROM app.vw_gold_sync_event AS e WHERE e.event_id > ISNULL(@mark0, 0);

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a4101', @u_admin, N'TI admin', 1, N'test:t_ingest_gold_events'),
        (N'00000000-0000-4000-8000-0000000a4102', @u_other, N'TI other', 1, N'test:t_ingest_gold_events');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TI admin', N'Admin', N'ALL_ORCM', NULL, 1);
    PRINT 'INFO gold events after the GOLD watermark: ' + CAST(@pend0 AS varchar(12)) + CASE WHEN @mark0 IS NULL THEN ' (no GOLD watermark row)' ELSE '' END;

    /* ---- I1 refusals ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @blank, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50241 SET @txt += N' a blank actor gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @u_other, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50241 SET @txt += N' a non-admin person gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @sys, @max_events = @none, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50242 SET @txt += N' @max_events 0 gave ' + CAST(@err AS nvarchar(12)) + N';';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @sys, @max_events = @toomany, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50242 SET @txt += N' @max_events 100001 gave ' + CAST(@err AS nvarchar(12)) + N';';
    IF @mark0 IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD' AND last_event_id = @mark0 AND events_ingested = @count0)
        SET @txt += N' a refused call moved the watermark;';
    IF @txt = N'' PRINT 'OK   I1 refusals: blank actor and a non-admin person 50241; @max_events 0 and 100001 50242; nothing moved';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I1' + @txt; END

    /* ---- I2 an admin's first read ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @mark0 IS NULL
    BEGIN
        SET @fails += 1;
        PRINT 'FAIL I2 no GOLD row in app.gold_event_watermark (run seed 0111); I3 and I4 are skipped';
    END
    ELSE
    BEGIN
        SELECT @read = NULL, @last = NULL;
        EXEC app.usp_ingest_gold_events @actor = @u_admin, @max_events = @one, @emit_result = @zero, @o_events_read = @read OUTPUT, @o_last_event_id = @last OUTPUT;
        IF @pend0 = 0
        BEGIN
            IF ISNULL(@read, -1) <> 0 OR ISNULL(@last, -1) <> @mark0
                SET @txt += N' read ' + ISNULL(CAST(@read AS nvarchar(12)), N'NULL') + N' events with none after the watermark;';
            IF NOT EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD' AND last_event_id = @mark0 AND events_ingested = @count0)
                SET @txt += N' the watermark moved;';
            IF @ingest0 <> (SELECT COUNT(*) FROM app.gold_event_ingest) SET @txt += N' an ingest row was written;';
            SET @line = N'no new gold event: read 0, the watermark and the ingest log unchanged';
        END
        ELSE
        BEGIN
            IF ISNULL(@read, -1) <> 1 OR ISNULL(@last, -1) <> @first SET @txt += N' read ' + ISNULL(CAST(@read AS nvarchar(12)), N'NULL') + N' events, expected 1;';
            IF NOT EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD' AND last_event_id = @first AND events_ingested = @count0 + 1)
                SET @txt += N' the watermark is not at the first new event;';
            IF (SELECT COUNT(*) FROM app.gold_event_ingest WHERE source_key = N'GOLD' AND gold_event_id = @first) <> 1
                SET @txt += N' the event read has no ingest row;';
            SET @line = N'his pipeline has sent events: read exactly 1, recorded once, the watermark at it';
        END
        IF @txt = N'' PRINT 'OK   I2 an admin may read: ' + @line;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL I2' + @txt; END
    END

    /* ---- I3 the pipeline reads the rest; I4 a further call reads nothing ------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF @mark0 IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP I3 no GOLD watermark row (see I2)';
    END
    ELSE
    BEGIN
        SELECT @read2 = NULL, @last = NULL;
        EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read2 OUTPUT, @o_last_event_id = @last OUTPUT;
        SET @n = CASE WHEN @pend0 = 0 THEN 0 ELSE @pend0 - 1 END;
        SET @m = ISNULL((SELECT TRY_CONVERT(int, s.setting_value) FROM app.app_setting AS s WHERE s.setting_key = N'INGEST_BATCH_SIZE'), 5000);
        IF @n > @m SET @n = @m;   -- one call reads at most INGEST_BATCH_SIZE events
        IF ISNULL(@read2, -1) <> @n
            SET @txt += N' the pipeline read ' + ISNULL(CAST(@read2 AS nvarchar(12)), N'NULL') + N' of the ' + CAST(@n AS nvarchar(12)) + N' remaining events;';
        IF @txt = N'' PRINT 'OK   I3 the pipeline (system:...) reads the remaining ' + CAST(@n AS varchar(12)) + ' event(s)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL I3' + @txt; END
    END

    SET @checks += 1; SET @txt = N'';
    IF @mark0 IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP I4 no GOLD watermark row (see I2)';
    END
    ELSE
    BEGIN
        SELECT @m = last_event_id FROM app.gold_event_watermark WHERE source_key = N'GOLD';
        SELECT @n = COUNT(*) FROM app.gold_event_ingest;
        SELECT @read3 = NULL, @last = NULL;
        EXEC app.usp_ingest_gold_events @actor = @sys, @emit_result = @zero, @o_events_read = @read3 OUTPUT, @o_last_event_id = @last OUTPUT;
        IF ISNULL(@read3, -1) <> 0 OR ISNULL(@last, -1) <> @m SET @txt += N' a further call read ' + ISNULL(CAST(@read3 AS nvarchar(12)), N'NULL') + N';';
        IF NOT EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD' AND last_event_id = @m
                       AND events_ingested = @count0 + ISNULL(@read, 0) + ISNULL(@read2, 0))
            SET @txt += N' the watermark or its running count is wrong;';
        IF @n <> (SELECT COUNT(*) FROM app.gold_event_ingest) SET @txt += N' the further call wrote ingest rows;';
        IF EXISTS (SELECT 1 FROM app.vw_gold_sync_event AS e
                   WHERE e.event_id > @mark0 AND e.event_id <= @m
                     AND (SELECT COUNT(*) FROM app.gold_event_ingest AS g WHERE g.source_key = N'GOLD' AND g.gold_event_id = e.event_id) <> 1)
            SET @txt += N' an event read has no ingest row, or more than one;';
        IF @txt = N'' PRINT 'OK   I4 a further call reads nothing (idempotent); the watermark and its running count hold; one ingest row per event read';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL I4' + @txt; END
    END

    /* ---- I5 the transition table, typed-in inputs ------------------------------------------------------------------------- */
    SET @checks += 1;
    DECLARE @cases TABLE (n int NOT NULL PRIMARY KEY, et nvarchar(24) NULL, fs nvarchar(24) NULL, act nvarchar(16) NULL, sync nvarchar(12) NULL,
                          new_status nvarchar(24) NULL, event_type nvarchar(24) NULL, outcome nvarchar(20) NULL, is_closed bit NULL, writes bit NULL);
    INSERT INTO @cases VALUES
        /* transitions (03 section 5) */
        ( 1, N'APPLIED',         N'APPROVED',            N'SET',              N'PendingSAP', N'APPLIED',      N'APPLIED',         N'STATUS_CHANGED',     0, 1),
        ( 2, N'APPLIED',         N'APPROVED',            N'SET',              N'AtlasOnly',  N'ATLAS_ONLY',   N'APPLIED',         N'STATUS_CHANGED',     1, 1),
        ( 3, N'APPLIED',         N'APPROVED',            N'SET',              NULL,          N'APPLIED',      N'APPLIED',         N'STATUS_CHANGED',     0, 1),
        ( 4, N'CREATED',         N'APPROVED',            N'CREATE_EQUIPMENT', N'PendingSAP', N'APPLIED',      N'APPLIED',         N'STATUS_CHANGED',     0, 1),
        ( 5, N'CREATED',         N'APPROVED',            N'CREATE_EQUIPMENT', N'AtlasOnly',  N'ATLAS_ONLY',   N'APPLIED',         N'STATUS_CHANGED',     1, 1),
        ( 6, N'CREATED',         N'APPROVED',            N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        ( 7, N'CREATED',         N'APPLIED',             N'CREATE_EQUIPMENT', NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        ( 8, N'STALE',           N'APPROVED',            N'SET',              NULL,          N'STALE',        N'STALE',           N'STATUS_CHANGED',     1, 1),
        ( 9, N'SUBMITTED',       N'APPLIED',             N'SET',              NULL,          N'SUBMITTED',    N'SUBMITTED',       N'STATUS_CHANGED',     0, 1),
        (10, N'SUBMITTED',       N'SAP_REJECTED',        N'SET',              NULL,          N'SUBMITTED',    N'SUBMITTED',       N'STATUS_CHANGED',     0, 1),
        (11, N'SAP_VERIFIED',    N'APPLIED',             N'SET',              NULL,          N'SAP_VERIFIED', N'SAP_VERIFIED',    N'STATUS_CHANGED',     1, 1),
        (12, N'SAP_VERIFIED',    N'SUBMITTED',           N'SET',              NULL,          N'SAP_VERIFIED', N'SAP_VERIFIED',    N'STATUS_CHANGED',     1, 1),
        (13, N'SAP_VERIFIED',    N'SAP_MISMATCH',        N'SET',              NULL,          N'SAP_VERIFIED', N'SAP_VERIFIED',    N'STATUS_CHANGED',     1, 1),
        (14, N'SAP_VERIFIED',    N'SAP_REJECTED',        N'SET',              NULL,          N'SAP_VERIFIED', N'SAP_VERIFIED',    N'STATUS_CHANGED',     1, 1),
        (15, N'SAP_MISMATCH',    N'APPLIED',             N'SET',              NULL,          N'SAP_MISMATCH', N'SAP_MISMATCH',    N'STATUS_CHANGED',     0, 1),
        (16, N'SAP_MISMATCH',    N'SUBMITTED',           N'SET',              NULL,          N'SAP_MISMATCH', N'SAP_MISMATCH',    N'STATUS_CHANGED',     0, 1),
        (17, N'SAP_REJECTED',    N'SUBMITTED',           N'SET',              NULL,          N'SAP_REJECTED', N'SAP_REJECTED',    N'STATUS_CHANGED',     0, 1),
        (18, N'SUPERSEDED',      N'APPROVED',            N'SET',              NULL,          N'SUPERSEDED',   N'SUPERSEDED',      N'STATUS_CHANGED',     1, 1),
        (19, N'SUPERSEDED',      N'APPLIED',             N'SET',              NULL,          N'SUPERSEDED',   N'SUPERSEDED',      N'STATUS_CHANGED',     1, 1),
        (20, N'SUPERSEDED',      N'SUBMITTED',           N'SET',              NULL,          N'SUPERSEDED',   N'SUPERSEDED',      N'STATUS_CHANGED',     1, 1),
        (21, N'SUPERSEDED',      N'SAP_MISMATCH',        N'SET',              NULL,          N'SUPERSEDED',   N'SUPERSEDED',      N'STATUS_CHANGED',     1, 1),
        (22, N'SUPERSEDED',      N'SAP_REJECTED',        N'SET',              NULL,          N'SUPERSEDED',   N'SUPERSEDED',      N'STATUS_CHANGED',     1, 1),
        /* recorded, status unchanged (D-98) */
        (23, N'EXPORT_HELD',     N'APPLIED',             N'SET',              NULL,          NULL,            N'EXPORT_HELD',     N'RECORDED',           0, 1),
        (24, N'EXPORT_HELD',     N'SUBMITTED',           N'SET',              NULL,          NULL,            N'EXPORT_HELD',     N'RECORDED',           0, 1),
        (25, N'EXPORT_HELD',     N'APPROVED',            N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (26, N'MATCH_CANDIDATE', N'APPROVED',            N'CREATE_EQUIPMENT', NULL,          NULL,            N'MATCH_CANDIDATE', N'RECORDED',           0, 1),
        (27, N'MATCH_CANDIDATE', N'APPLIED',             N'CREATE_EQUIPMENT', NULL,          NULL,            N'MATCH_CANDIDATE', N'RECORDED',           0, 1),
        (28, N'MATCH_CANDIDATE', N'SAP_VERIFIED',        N'CREATE_EQUIPMENT', NULL,          NULL,            N'MATCH_CANDIDATE', N'RECORDED',           0, 1),
        (29, N'MATCH_CANDIDATE', N'PENDING_RESPONSIBLE', N'CREATE_EQUIPMENT', NULL,          NULL,            N'MATCH_CANDIDATE', N'RECORDED',           0, 1),
        (30, N'MATCH_CANDIDATE', N'APPLIED',             N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        /* ERROR and moves not in the table: a GOLD_ERROR event */
        (31, N'ERROR',           N'APPROVED',            N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (32, N'ERROR',           N'APPLIED',             N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (33, N'SAP_REJECTED',    N'APPLIED',             N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (34, N'SUBMITTED',       N'APPROVED',            N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (35, N'APPLIED',         N'SUBMITTED',           N'SET',              N'PendingSAP', NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (36, N'STALE',           N'APPLIED',             N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (37, N'SAP_VERIFIED',    N'APPROVED',            N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (38, N'SUPERSEDED',      N'SAP_VERIFIED',        N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        (39, N'APPLIED',         N'ATLAS_ONLY',          N'SET',              N'PendingSAP', NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 1),
        /* a repeated event (the request already has the status it leads to): ignored, no event */
        (40, N'APPLIED',         N'APPLIED',             N'SET',              N'PendingSAP', NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (41, N'APPLIED',         N'ATLAS_ONLY',          N'SET',              N'AtlasOnly',  NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (42, N'STALE',           N'STALE',               N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (43, N'SUBMITTED',       N'SUBMITTED',           N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (44, N'SAP_VERIFIED',    N'SAP_VERIFIED',        N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (45, N'SAP_MISMATCH',    N'SAP_MISMATCH',        N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (46, N'SAP_REJECTED',    N'SAP_REJECTED',        N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0),
        (47, N'SUPERSEDED',      N'SUPERSEDED',          N'SET',              NULL,          NULL,            N'GOLD_ERROR',      N'IGNORED_TRANSITION', 0, 0);
    SELECT @n = COUNT(*) FROM @cases AS c
    OUTER APPLY app.fn_gold_event_status(c.et, c.fs, c.act, c.sync) AS f
    WHERE f.outcome IS NULL
       OR ISNULL(f.new_status, N'~') <> ISNULL(c.new_status, N'~') OR ISNULL(f.event_type, N'~') <> ISNULL(c.event_type, N'~')
       OR f.outcome <> c.outcome OR ISNULL(f.is_closed, 1) <> c.is_closed OR ISNULL(f.writes_event, 1) <> c.writes;
    SELECT @m = COUNT(*) FROM @cases AS c CROSS APPLY app.fn_gold_event_status(c.et, c.fs, c.act, c.sync) AS f;
    SET @line = (SELECT STRING_AGG(CAST(c.n AS nvarchar(4)), N',') WITHIN GROUP (ORDER BY c.n)
                 FROM @cases AS c
                 OUTER APPLY app.fn_gold_event_status(c.et, c.fs, c.act, c.sync) AS f
                 WHERE f.outcome IS NULL
                    OR ISNULL(f.new_status, N'~') <> ISNULL(c.new_status, N'~') OR ISNULL(f.event_type, N'~') <> ISNULL(c.event_type, N'~')
                    OR f.outcome <> c.outcome OR ISNULL(f.is_closed, 1) <> c.is_closed OR ISNULL(f.writes_event, 1) <> c.writes);
    IF @n = 0 AND @m = 47 PRINT 'OK   I5 fn_gold_event_status: all 47 typed-in cases give the right status, event, outcome, closed flag and writes_event';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I5 ' + CAST(@n AS varchar(12)) + ' of 47 cases map wrongly (cases ' + ISNULL(@line, N'-') + '); rows returned ' + CAST(@m AS varchar(12)); END

    /* ---- I6 app.change_request_event accepts the two new event types -------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SELECT TOP (1) @aid = s.atlas_equipment_id, @eqno = s.equipment_number
    FROM app.vw_equipment_search AS s
    WHERE s.in_heater_population = 1 AND s.open_request_count = 0 AND s.pending_sap_count = 0
      AND EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', s.atlas_equipment_id) AS t WHERE t.target_code = @code AND ISNULL(t.is_ambiguous, 0) = 0)
    ORDER BY s.atlas_equipment_id;
    IF @aid IS NULL
    BEGIN
        SET @skips += 1;
        PRINT 'SKIP I6 no seed heater without open requests offers F:MANUFACTURER (no request to hang the events on)';
    END
    ELSE
    BEGIN
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @aid, @target_code = @code, @new_value = @nv,
             @reason = @why, @requested_by = @u_admin, @notify = @zero, @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @ref OUTPUT,
             @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        SET @err = 0;
        BEGIN TRY
            INSERT INTO app.change_request_event (request_id, event_type, actor, comments, status_from, status_to) VALUES
                (@rid, N'EXPORT_HELD', @sys, N'test', N'PENDING_RESPONSIBLE', N'PENDING_RESPONSIBLE'),
                (@rid, N'MATCH_CANDIDATE', @sys, N'test', N'PENDING_RESPONSIBLE', N'PENDING_RESPONSIBLE');
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 SET @txt += N' EXPORT_HELD / MATCH_CANDIDATE refused with ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0;
        BEGIN TRY
            INSERT INTO app.change_request_event (request_id, event_type, actor, comments) VALUES (@rid, N'NOT_AN_EVENT', @sys, N'test');
        END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 547 SET @txt += N' an unknown event type gave ' + CAST(@err AS nvarchar(12)) + N', expected 547;';
        IF @txt = N'' PRINT 'OK   I6 app.change_request_event accepts EXPORT_HELD and MATCH_CANDIDATE; an unknown type is still refused (547)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL I6' + @txt; END
    END

    /* ---- I7 app.gold_event_ingest accepts the three new event types and the related ids ------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    SET @base = (SELECT MAX(x.id) FROM (SELECT MAX(g.gold_event_id) AS id FROM app.gold_event_ingest AS g
                                        UNION ALL SELECT MAX(e.event_id) FROM app.vw_gold_sync_event AS e) AS x);
    SET @base = ISNULL(@base, 0) + 1000000;
    IF @aid IS NULL
        SELECT TOP (1) @aid = e.atlas_equipment_id, @eqno = e.equipment_number FROM app.vw_gold_equipment AS e ORDER BY e.atlas_equipment_id;
    /* dynamic, so that the file still compiles before migration 0014 (the guard above then stops it) */
    SET @sql = N'INSERT INTO app.gold_event_ingest (source_key, gold_event_id, event_type, change_request_id, entity_type, atlas_entity_id, '
             + N'occurred_at_utc, outcome, request_event_id, related_atlas_entity_id, related_equipment_number) VALUES '
             + N'(N''GOLD'', @b + 1, N''CREATED'', @r, N''EQUIPMENT'', @a, SYSUTCDATETIME(), N''STATUS_CHANGED'', NULL, NULL, NULL), '
             + N'(N''GOLD'', @b + 2, N''EXPORT_HELD'', @r, N''EQUIPMENT'', @a, SYSUTCDATETIME(), N''RECORDED'', NULL, NULL, NULL), '
             + N'(N''GOLD'', @b + 3, N''MATCH_CANDIDATE'', @r, N''EQUIPMENT'', @a, SYSUTCDATETIME(), N''RECORDED'', NULL, @a, @q);';
    SET @err = 0;
    BEGIN TRY
        EXEC sys.sp_executesql @sql, N'@b bigint, @r bigint, @a int, @q bigint', @b = @base, @r = @rid, @a = @aid, @q = @eqno;
    END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 0 SET @txt += N' CREATED / EXPORT_HELD / MATCH_CANDIDATE with related ids refused with ' + CAST(@err AS nvarchar(12)) + N';';
    ELSE IF NOT EXISTS (SELECT 1 FROM app.gold_event_ingest WHERE source_key = N'GOLD' AND gold_event_id = @base + 3 AND event_type = N'MATCH_CANDIDATE')
        SET @txt += N' the MATCH_CANDIDATE row is not there;';
    SET @err = 0;
    BEGIN TRY
        INSERT INTO app.gold_event_ingest (source_key, gold_event_id, event_type, occurred_at_utc, outcome)
        VALUES (N'GOLD', @base + 4, N'NOT_AN_EVENT', SYSUTCDATETIME(), N'RECORDED');
    END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 547 SET @txt += N' an unknown event type gave ' + CAST(@err AS nvarchar(12)) + N', expected 547;';
    IF @txt = N'' PRINT 'OK   I7 app.gold_event_ingest accepts CREATED, EXPORT_HELD, MATCH_CANDIDATE with related_atlas_entity_id / related_equipment_number; an unknown type is refused (547)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I7' + @txt; END

    /* ---- I8 no watermark row ------------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    DELETE FROM app.gold_event_watermark WHERE source_key = N'GOLD';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_ingest_gold_events @actor = @u_admin, @emit_result = @zero; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err = 50243 PRINT 'OK   I8 no GOLD watermark row -> 50243 (the row was deleted inside the transaction)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I8 no watermark row gave ' + CAST(@err AS varchar(12)) + ', expected 50243'; END

    ROLLBACK TRANSACTION;

    /* ---- I9 nothing left ------------------------------------------------------------------------------------------------------ */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email IN (@u_admin, @u_other))
       AND (@rid IS NULL OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid))
       AND @ingest0 = (SELECT COUNT(*) FROM app.gold_event_ingest)
       AND (   (@mark0 IS NULL AND NOT EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD'))
            OR EXISTS (SELECT 1 FROM app.gold_event_watermark WHERE source_key = N'GOLD' AND last_event_id = @mark0 AND events_ingested = @count0))
        PRINT 'OK   I9 the rollback left nothing behind; the GOLD watermark is back where it was';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL I9 rows of the test were left behind, or the watermark moved'; END

    SET @line = CAST(@checks - @fails - @skips AS nvarchar(12)) + N' of ' + CAST(@checks AS nvarchar(12)) + N' checks passed, ' + CAST(@skips AS nvarchar(12)) + N' skipped';
    PRINT 't_ingest_gold_events RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + @line + ')';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @emsg = CASE WHEN ERROR_NUMBER() IN (201, 207, 208, 213, 266, 2812, 3915, 3930, 4121, 8144, 8164)
                     THEN ERROR_MESSAGE() ELSE N'(message not printed: it may hold a seed value)' END;
    PRINT 'FAIL t_ingest_gold_events error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12))
        + ' in ' + ISNULL(ERROR_PROCEDURE(), N'the test') + ': ' + @emsg;
    PRINT 't_ingest_gold_events RESULT: FAIL (stopped by an error; everything was rolled back)';
END CATCH;
