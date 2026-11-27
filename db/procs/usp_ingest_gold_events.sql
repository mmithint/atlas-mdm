/* =====================================================================
   app.usp_ingest_gold_events   MIG-4; FINAL_PLAN_2.0/03 sections 5 and 6.2 (handoff 5.4, H-17, Q-G06); tables 09 section 8
                                Tests: db/tests/t_ingest_gold_events.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_gold_source, app.fn_gold_event_status, app.fn_requester_rights, app.vw_gold_sync_event, app.vw_gold_applied_change,
   app.vw_gold_equipment, app.vw_gold_floc, app.vw_gold_population_member, app.gold_event_watermark,
   app.gold_event_ingest, app.usp_notification_enqueue.

   Reads the gold sync events the app has not read yet and moves the requests they name through the SAP lifecycle.
   Called by the data engineer's nightly pipeline (step 8, @actor = system:pipeline) and by an admin's "Refresh SAP
   status" (refreshGoldStatus, @actor = the admin's e-mail). Contract: 03 section 6.2.

     1  who: @actor is system:... or a person with can_manage_admin (50241)
     2  which copy: app.fn_gold_source() -> watermark row GOLD or DEV (50243 when the row is missing: run seed 0111)
     3  ONE call at a time: the watermark row is locked (UPDLOCK, HOLDLOCK) for the whole call
     4  reads app.vw_gold_sync_event WHERE event_id > last_event_id, in event_id order, at most @max_events
        (default: setting INGEST_BATCH_SIZE, else 5000)
     5  per event, one outcome in app.gold_event_ingest (primary key source + event id: an event is never read twice):
          DUPLICATE          the app already wrote this event from the REQUEST answer: same request, same event type
                             (APPLIED, STALE; ERROR matches APPLY_FAILED) and same build run (H-17). Nothing written
          STATUS_CHANGED     a transition of 03 section 5 (since MIG-9 decided by app.fn_gold_event_status): the request's
                             status, last_build_run_id, closed_at_utc, and one change_request_event with the gold event id
                             and build run (time = the gold event's)
                             APPLIED      APPROVED -> APPLIED, or ATLAS_ONLY (closed) when gold's applied change is AtlasOnly
                             CREATED      (MIG-9, D-98) the same for a CREATE_EQUIPMENT request, written as an APPLIED event;
                                          the request takes the new heater's ATLAS id (the event's atlas_entity_id)
                             STALE        APPROVED -> STALE (closed; the requester is told)
                             SUBMITTED    APPLIED, SAP_REJECTED -> SUBMITTED
                             SAP_VERIFIED APPLIED, SUBMITTED, SAP_MISMATCH, SAP_REJECTED -> SAP_VERIFIED (closed; requester told)
                             SAP_MISMATCH APPLIED, SUBMITTED -> SAP_MISMATCH (requester and accountable group told)
                             SAP_REJECTED SUBMITTED -> SAP_REJECTED (requester and accountable group told)
                             SUPERSEDED   APPROVED, APPLIED, SUBMITTED, SAP_MISMATCH, SAP_REJECTED -> SUPERSEDED (closed)
          RECORDED           (MIG-9, D-98) EXPORT_HELD on an APPLIED or SUBMITTED request: an EXPORT_HELD event with the
                             reason, status unchanged; MATCH_CANDIDATE on a create request (named by change_request_id,
                             else the create request whose ATLAS id is the event's related_atlas_entity_id [INFERRED, DA-59]):
                             a MATCH_CANDIDATE event with the SAP equipment number, status unchanged. The two related ids
                             are kept in app.gold_event_ingest.
                             SAP_DATA_CHANGED: a SAP_DATA_CHANGED event (status unchanged) on every decision-open request
                             for the same target of the same object (its old value may now be wrong); subscribers with
                             topic SAP_CHANGES whose scope matches get SUBSCRIBED_CHANGE
          NO_REQUEST         the event names no request (or SAP_DATA_CHANGED found no open request)
          UNKNOWN_REQUEST    the event names a request the app does not have
          IGNORED_TRANSITION an ERROR event, or a move not in the table: a GOLD_ERROR event, status unchanged. When the
                             request already has the status the event leads to, nothing is written [INFERRED, Claude:
                             a repeated event is not an error]
     6  advances the watermark in the same transaction (last event read, running count)
   One bad event never stops the others: it is undone to its savepoint and recorded as IGNORED_TRANSITION. Only a
   failure that dooms the whole transaction undoes the call (the watermark does not move; the next call retries).

   Result: ONE row (source_key, events_read, last_event_id, status_changes, duplicates, unknown_requests) when
   @emit_result = 1, and always the OUTPUT parameters.
   Refusals (THROW): 50241 actor, 50242 @max_events, 50243 no watermark row.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_ingest_gold_events
    @actor           nvarchar(256) = N'system:pipeline',
    @max_events      int           = NULL,
    @emit_result     bit           = 1,
    @o_events_read   int           = NULL OUTPUT,
    @o_last_event_id bigint        = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;   -- one bad event is undone to its savepoint, not the whole call

    /* ---- 1 who ------------------------------------------------------------------------------ */
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    IF @by IS NULL OR @by = N''
        THROW 50241, N'@actor is required (system:pipeline, or an admin''s e-mail).', 1;
    IF LEFT(@by, 7) <> N'system:'
       AND ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50241, N'Only the pipeline (system:...) or an admin may read the gold events.', 1;

    /* ---- 2 which copy, how many ----------------------------------------------------------- */
    DECLARE @src nvarchar(10) = (SELECT g.gold_source FROM app.fn_gold_source() AS g);
    DECLARE @batch int = @max_events;
    IF @batch IS NULL
        SET @batch = ISNULL((SELECT TRY_CONVERT(int, s.setting_value) FROM app.app_setting AS s WHERE s.setting_key = N'INGEST_BATCH_SIZE'), 5000);
    IF @batch IS NULL OR @batch < 1 OR @batch > 100000
        THROW 50242, N'@max_events must be from 1 to 100000.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.gold_event_watermark AS w WHERE w.source_key = @src)
        THROW 50243, N'There is no watermark row for this source: run seed 0111 (app.gold_event_watermark).', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @last bigint, @read int = 0, @changes int = 0, @dups int = 0, @unknown int = 0;
    DECLARE @ev TABLE
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, event_id bigint NOT NULL, event_type nvarchar(24) NOT NULL,
        change_request_id bigint NULL, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, class_name nvarchar(20) NULL, characteristic_name nvarchar(30) NULL,
        old_value nvarchar(400) NULL, new_value nvarchar(400) NULL, export_batch_id int NULL, build_run_id int NULL,
        occurred_at_utc datetime2(3) NOT NULL, message nvarchar(400) NULL,
        related_atlas_entity_id int NULL, related_equipment_number bigint NULL
    );

    DECLARE @i int, @n int, @eid bigint, @type nvarchar(24), @cr bigint, @etype nvarchar(10), @aid int, @ttable nvarchar(64),
            @col nvarchar(128), @cls nvarchar(20), @chr nvarchar(30), @oldv nvarchar(400), @newv nvarchar(400), @xb int, @run int,
            @at datetime2(3), @gmsg nvarchar(400), @rel_aid int, @rel_eq bigint, @act nvarchar(16), @evt nvarchar(24), @writes bit;
    DECLARE @from nvarchar(24), @to nvarchar(24), @lands nvarchar(24), @outcome nvarchar(20), @rev bigint, @sync nvarchar(12),
            @closed bit, @details nvarchar(max), @ref nvarchar(12), @by_req nvarchar(256), @ag nvarchar(64), @label nvarchar(100),
            @what nvarchar(60), @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000), @mail nvarchar(256), @topic nvarchar(30),
            @pc nvarchar(40), @sub nvarchar(256);
    DECLARE @open TABLE (request_id bigint NOT NULL PRIMARY KEY, request_status nvarchar(24) NOT NULL);
    DECLARE @subs TABLE (email nvarchar(256) NOT NULL PRIMARY KEY);

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;

        /* ---- 3 one call at a time --------------------------------------------------------- */
        SELECT @last = w.last_event_id FROM app.gold_event_watermark AS w WITH (UPDLOCK, HOLDLOCK) WHERE w.source_key = @src;

        /* ---- 4 the events not read yet ------------------------------------------------------ */
        INSERT INTO @ev (event_id, event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name,
                         characteristic_name, old_value, new_value, export_batch_id, build_run_id, occurred_at_utc, message,
                         related_atlas_entity_id, related_equipment_number)
        SELECT TOP (@batch) e.event_id, e.event_type, e.change_request_id, e.entity_type, e.atlas_entity_id, e.target_table,
               e.column_name, e.class_name, e.characteristic_name, e.old_value, e.new_value, e.export_batch_id, e.build_run_id,
               e.occurred_at_utc, e.message, e.related_atlas_entity_id, e.related_equipment_number
        FROM app.vw_gold_sync_event AS e
        WHERE e.event_id > @last
        ORDER BY e.event_id;
        SELECT @n = COUNT(*) FROM @ev;
        SET @i = 1;

        /* ---- 5 one event at a time -------------------------------------------------------------- */
        WHILE @i <= @n
        BEGIN
            SELECT @eid = e.event_id, @type = e.event_type, @cr = e.change_request_id, @etype = e.entity_type, @aid = e.atlas_entity_id,
                   @ttable = e.target_table, @col = e.column_name, @cls = e.class_name, @chr = e.characteristic_name,
                   @oldv = e.old_value, @newv = e.new_value, @xb = e.export_batch_id, @run = e.build_run_id,
                   @at = e.occurred_at_utc, @gmsg = e.message,
                   @rel_aid = e.related_atlas_entity_id, @rel_eq = e.related_equipment_number
            FROM @ev AS e WHERE e.seq = @i;
            SET @read += 1;
            SET @last = @eid;

            IF NOT EXISTS (SELECT 1 FROM app.gold_event_ingest AS g WHERE g.source_key = @src AND g.gold_event_id = @eid)
            BEGIN
                SAVE TRANSACTION ingest_event;
                BEGIN TRY
                    SELECT @outcome = NULL, @rev = NULL, @from = NULL, @to = NULL, @lands = NULL, @sync = NULL, @ref = NULL,
                           @by_req = NULL, @ag = NULL, @label = NULL, @what = NULL, @act = NULL, @evt = NULL, @writes = NULL;

                    IF @type = N'SAP_DATA_CHANGED'
                    BEGIN
                        /* decision-open requests on the same target of the same object */
                        DELETE FROM @open;
                        INSERT INTO @open (request_id, request_status)
                        SELECT r.request_id, r.request_status
                        FROM app.change_request AS r
                        WHERE r.entity_type = @etype AND r.atlas_entity_id = @aid AND r.target_table = @ttable
                          AND ISNULL(r.column_name, N'') = ISNULL(@col, N'') AND ISNULL(r.characteristic_name, N'') = ISNULL(@chr, N'')
                          AND (r.class_name IS NULL OR @cls IS NULL OR r.class_name = @cls)
                          AND r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED');

                        SET @details = (SELECT @src AS source_key, @type AS gold_event_type, N'RECORDED' AS outcome, @newv AS sap_value,
                                               @gmsg AS message FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
                        INSERT INTO app.change_request_event
                            (request_id, event_type, approval_stage, actor, actor_group, occurred_at_utc, comments, status_from, status_to,
                             gold_build_run_id, gold_event_id, event_details_json)
                        SELECT o.request_id, N'SAP_DATA_CHANGED', NULL, @by, NULL, @at,
                               LEFT(N'SAP now holds "' + ISNULL(@newv, N'(blank)') + N'" for this target: check the old value of this request.', 1000),
                               o.request_status, o.request_status, @run, @eid, @details
                        FROM @open AS o;
                        SET @outcome = CASE WHEN @@ROWCOUNT > 0 THEN N'RECORDED' ELSE N'NO_REQUEST' END;
                        SET @rev = (SELECT MIN(x.event_id) FROM app.change_request_event AS x JOIN @open AS o ON o.request_id = x.request_id
                                    WHERE x.gold_event_id = @eid);

                        /* subscribers to SAP changes whose scope matches the object */
                        SET @pc = CASE WHEN @etype = N'EQUIPMENT' THEN (SELECT q.profit_center_name FROM app.vw_gold_equipment AS q WHERE q.atlas_equipment_id = @aid)
                                       ELSE (SELECT q.profit_center_name FROM app.vw_gold_floc AS q WHERE q.atlas_floc_id = @aid) END;
                        DELETE FROM @subs;
                        INSERT INTO @subs (email)
                        SELECT DISTINCT LOWER(s.subscriber_email)
                        FROM app.subscription AS s
                        WHERE s.is_active = 1 AND s.topic = N'SAP_CHANGES'
                          AND (s.profit_center_name IS NULL OR s.profit_center_name = @pc)
                          AND (s.entity_type IS NULL OR (s.entity_type = @etype AND (s.atlas_entity_id IS NULL OR s.atlas_entity_id = @aid)))
                          AND (s.characteristic_name IS NULL OR s.characteristic_name = @chr)
                          AND (s.population_code IS NULL
                               OR EXISTS (SELECT 1 FROM app.vw_gold_population_member AS p
                                          WHERE p.population_code = s.population_code AND p.entity_type = @etype AND p.atlas_entity_id = @aid));
                        SET @what = CASE WHEN @etype = N'EQUIPMENT'
                                         THEN N'equipment ' + ISNULL((SELECT CAST(q.equipment_number AS nvarchar(20)) FROM app.vw_gold_equipment AS q WHERE q.atlas_equipment_id = @aid), CAST(@aid AS nvarchar(12)))
                                         ELSE N'functional location ' + ISNULL((SELECT q.functional_location FROM app.vw_gold_floc AS q WHERE q.atlas_floc_id = @aid), CAST(@aid AS nvarchar(12))) END;
                        SET @t = LEFT(N'SAP changed ' + ISNULL(@chr, ISNULL(@col, @ttable)) + N' of ' + @what, 200);
                        SET @b = LEFT(N'The nightly SAP load changed ' + ISNULL(@chr, ISNULL(@col, @ttable)) + N' of ' + @what + N' to "'
                                      + ISNULL(@newv, N'(blank)') + N'".', 1000);
                        SET @ek = N'G' + @src + CAST(@eid AS nvarchar(20));
                        WHILE EXISTS (SELECT 1 FROM @subs)
                        BEGIN
                            SELECT TOP (1) @sub = s.email FROM @subs AS s ORDER BY s.email;
                            EXEC app.usp_notification_enqueue @topic = N'SUBSCRIBED_CHANGE', @request_id = NULL, @event_key = @ek,
                                                              @title = @t, @body = @b, @recipient_email = @sub;
                            DELETE FROM @subs WHERE email = @sub;
                        END
                    END
                    ELSE
                    BEGIN
                        /* MATCH_CANDIDATE without a request id: the create request whose new heater is the related ATLAS row
                           (DA-59 asks him to confirm which field holds what) [INFERRED] */
                        IF @cr IS NULL AND @type = N'MATCH_CANDIDATE' AND @rel_aid IS NOT NULL
                            SET @cr = (SELECT TOP (1) r.request_id FROM app.change_request AS r
                                       WHERE r.change_action = N'CREATE_EQUIPMENT' AND r.atlas_entity_id = @rel_aid
                                       ORDER BY r.request_id DESC);
                        IF @cr IS NULL
                            SET @outcome = N'NO_REQUEST';
                        ELSE
                        BEGIN
                        SELECT @from = r.request_status, @ref = r.request_ref, @by_req = r.requested_by, @ag = r.accountable_group,
                               @label = r.target_label, @act = r.change_action,
                               @what = ISNULL(CAST(r.equipment_number AS nvarchar(20)), ISNULL(r.functional_location, N'a new record'))
                        FROM app.change_request AS r WHERE r.request_id = @cr;

                        IF @from IS NULL
                            SET @outcome = N'UNKNOWN_REQUEST';
                        ELSE
                        BEGIN
                            /* the event the app already wrote from the REQUEST answer (H-17); gold's CREATED is written as APPLIED */
                            SELECT TOP (1) @rev = x.event_id
                            FROM app.change_request_event AS x
                            WHERE x.request_id = @cr AND x.gold_event_id IS NULL AND @run IS NOT NULL AND x.gold_build_run_id = @run
                              AND x.event_type = CASE @type WHEN N'ERROR' THEN N'APPLY_FAILED' WHEN N'CREATED' THEN N'APPLIED' ELSE @type END
                              AND @type IN (N'APPLIED', N'CREATED', N'STALE', N'ERROR')
                            ORDER BY x.event_id;
                            IF @rev IS NOT NULL
                                SET @outcome = N'DUPLICATE';
                            ELSE
                            BEGIN
                                IF @type IN (N'APPLIED', N'CREATED')
                                    SET @sync = (SELECT a.sync_status FROM app.vw_gold_applied_change AS a WHERE a.change_request_id = @cr);
                                /* the transition table lives in app.fn_gold_event_status (03 section 5; D-98) */
                                SELECT @to = f.new_status, @evt = f.event_type, @outcome = f.outcome, @closed = f.is_closed, @writes = f.writes_event
                                FROM app.fn_gold_event_status(@type, @from, @act, @sync) AS f;

                                IF @to IS NOT NULL
                                BEGIN
                                    UPDATE app.change_request
                                    SET request_status = @to, last_build_run_id = ISNULL(@run, last_build_run_id),
                                        /* a created heater: the request now names its new ATLAS id (D-98, 03 section 4.7) */
                                        atlas_entity_id = CASE WHEN @type = N'CREATED' AND change_action = N'CREATE_EQUIPMENT' AND atlas_entity_id IS NULL
                                                               THEN @aid ELSE atlas_entity_id END,
                                        closed_at_utc = CASE WHEN @closed = 1 THEN SYSUTCDATETIME() ELSE closed_at_utc END,
                                        updated_at_utc = SYSUTCDATETIME()
                                    WHERE request_id = @cr AND request_status = @from;
                                    IF @@ROWCOUNT <> 1
                                        SELECT @outcome = N'IGNORED_TRANSITION', @evt = N'GOLD_ERROR', @writes = 1;
                                END

                                IF @writes = 1
                                BEGIN
                                    SET @details = (SELECT @src AS source_key, @type AS gold_event_type, @outcome AS outcome, @sync AS sync_status,
                                                           @oldv AS old_value, @newv AS new_value, @xb AS export_batch_id,
                                                           @rel_aid AS related_atlas_entity_id, @rel_eq AS related_equipment_number, @gmsg AS message
                                                    FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
                                    INSERT INTO app.change_request_event
                                        (request_id, event_type, approval_stage, actor, actor_group, occurred_at_utc, comments, status_from, status_to,
                                         gold_build_run_id, gold_event_id, event_details_json)
                                    VALUES
                                        (@cr, @evt, NULL, @by, NULL, @at,
                                         CASE WHEN @outcome = N'IGNORED_TRANSITION'
                                                  THEN LEFT(N'Gold sent ' + @type + N' while the request was ' + @from + N'; the status is unchanged. ' + ISNULL(@gmsg, N''), 1000)
                                              WHEN @type = N'MATCH_CANDIDATE'
                                                  THEN LEFT(N'Possible SAP match' + ISNULL(N': SAP equipment ' + CAST(@rel_eq AS nvarchar(20)), N'') + N'. ' + ISNULL(@gmsg, N''), 1000)
                                              WHEN @type = N'EXPORT_HELD'
                                                  THEN LEFT(N'Held back from the SAP file. ' + ISNULL(@gmsg, N''), 1000)
                                              ELSE LEFT(@gmsg, 1000) END,
                                         @from, CASE WHEN @outcome = N'STATUS_CHANGED' THEN @to ELSE @from END, @run, @eid, @details);
                                    SET @rev = SCOPE_IDENTITY();
                                END

                                /* who is told */
                                IF @outcome = N'STATUS_CHANGED' AND @to IN (N'STALE', N'SAP_VERIFIED', N'SAP_MISMATCH', N'SAP_REJECTED')
                                BEGIN
                                    SET @mail = CASE WHEN LEFT(@by_req, 7) = N'system:' THEN NULL ELSE @by_req END;
                                    SET @ek = N'E' + CAST(@rev AS nvarchar(20));
                                    SELECT @topic = CASE @to WHEN N'STALE' THEN N'REQUEST_STALE' WHEN N'SAP_VERIFIED' THEN N'REQUEST_SAP_VERIFIED'
                                                             ELSE N'REQUEST_SAP_ISSUE' END,
                                           @t = LEFT(CASE @to WHEN N'STALE' THEN N'Request ' + @ref + N' was not applied: the value changed'
                                                              WHEN N'SAP_VERIFIED' THEN N'Request ' + @ref + N' is now in SAP'
                                                              WHEN N'SAP_MISMATCH' THEN N'Request ' + @ref + N': SAP shows another value'
                                                              ELSE N'Request ' + @ref + N' was rejected by SAP' END, 200),
                                           @b = LEFT(@ref + N': ' + ISNULL(@label, N'') + N' of ' + ISNULL(@what, N'') + N'. '
                                                     + CASE @to WHEN N'STALE' THEN N'Gold held another value when the approved change was applied, so it was not applied (STALE). '
                                                                WHEN N'SAP_VERIFIED' THEN N'SAP now shows the approved value; the request is closed. '
                                                                WHEN N'SAP_MISMATCH' THEN N'SAP now shows "' + ISNULL(@newv, N'(blank)') + N'"; gold keeps the approved value. Raise a new request if SAP is right. '
                                                                ELSE N'The EVOLVE line for this change was rejected; it stays open until SAP shows the value or a new request replaces it. ' END
                                                     + ISNULL(@gmsg, N''), 1000);
                                    EXEC app.usp_notification_enqueue @topic = @topic, @request_id = @cr, @event_key = @ek,
                                                                      @title = @t, @body = @b, @recipient_email = @mail;
                                    IF @to IN (N'SAP_MISMATCH', N'SAP_REJECTED')
                                        EXEC app.usp_notification_enqueue @topic = @topic, @request_id = @cr, @event_key = @ek,
                                                                          @title = @t, @body = @b, @recipient_group = @ag;
                                END
                            END
                        END
                        END
                    END

                    INSERT INTO app.gold_event_ingest
                        (source_key, gold_event_id, event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name,
                         class_name, characteristic_name, old_value, new_value, build_run_id, export_batch_id, occurred_at_utc, outcome,
                         request_event_id, related_atlas_entity_id, related_equipment_number)
                    VALUES
                        (@src, @eid, @type, @cr, @etype, @aid, @ttable, @col, @cls, @chr, @oldv, @newv, @run, @xb, @at, @outcome, @rev,
                         @rel_aid, @rel_eq);

                    IF @outcome = N'STATUS_CHANGED' SET @changes += 1;
                    ELSE IF @outcome = N'DUPLICATE' SET @dups += 1;
                    ELSE IF @outcome = N'UNKNOWN_REQUEST' SET @unknown += 1;
                END TRY
                BEGIN CATCH
                    IF XACT_STATE() = -1 THROW;   -- the transaction is doomed: undo the whole call (outer CATCH)
                    ROLLBACK TRANSACTION ingest_event;
                    /* keep the event visible: recorded, nothing else changed */
                    BEGIN TRY
                        INSERT INTO app.gold_event_ingest
                            (source_key, gold_event_id, event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name,
                             class_name, characteristic_name, old_value, new_value, build_run_id, export_batch_id, occurred_at_utc, outcome,
                             request_event_id, related_atlas_entity_id, related_equipment_number)
                        VALUES
                            (@src, @eid, @type, @cr, @etype, @aid, @ttable, @col, @cls, @chr, @oldv, @newv, @run, @xb, @at, N'IGNORED_TRANSITION', NULL,
                             @rel_aid, @rel_eq);
                    END TRY
                    BEGIN CATCH
                        IF XACT_STATE() = -1 THROW;   -- e.g. an event type outside the handoff list cannot be recorded: it is passed over
                    END CATCH;
                END CATCH;
            END

            SET @i += 1;
        END

        /* ---- 6 the watermark ---------------------------------------------------------------------- */
        UPDATE app.gold_event_watermark
        SET last_event_id = @last, events_ingested = events_ingested + @read, updated_by = @by, updated_at_utc = SYSUTCDATETIME()
        WHERE source_key = @src;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @o_events_read = @read, @o_last_event_id = @last;
    IF @emit_result = 1
        SELECT @src AS source_key, @read AS events_read, @last AS last_event_id, @changes AS status_changes, @dups AS duplicates,
               @unknown AS unknown_requests;
END
