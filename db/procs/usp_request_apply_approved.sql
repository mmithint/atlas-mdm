/* =====================================================================
   app.usp_request_apply_approved  MIG-2; FINAL_PLAN_2.0/03 sections 4.4 and 5 (decision D-31); handoff 5.3, section 6 REQUEST
                                   Tests: db/tests/t_apply_approved.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_gold_source, app.approved_change, app.usp_notification_enqueue, and the build procedure it names
   (dev.usp_build_golden, the stand-in, until gate G2; the data engineer's build after the switch).

   Read cutover (PLAN_3.0 step 2.2, 26 Nov; D-60, D-90, D-92): no build stand-in any more. When app.fn_gold_source() names
   no build (BUILD_SOURCE = NONE, or his procedure does not exist yet) the request is WAITING for gold: nothing is called
   or written, it stays APPROVED, outcome WAITING. The status mapping of step 4 is app.fn_apply_outcome_status.

   Applies ONE final-approved request in gold, after the approval has committed (the approval is never undone by this,
   03 section 5). Called by the decide and bulk-approve functions (needs_apply = 1) and by an admin's "Retry apply".
     1  checks: the request exists (50181), is APPROVED (50182: anything else has already been applied or closed; the
        answer tells the screen to reload) and has its app.approved_change row (50183)
     2  picks the build: app.fn_gold_source() -> the data engineer's build when BUILD_SOURCE = DE and it exists; otherwise
        none: WAITING, nothing written (read cutover, D-90, D-92). The build is never called inside an open transaction (50185,
        03 section 7 rule 5: a rollback on the data engineer's side must never undo an app decision, and an app rollback
        must never undo his)
     3  calls it: @mode = REQUEST, @change_request_id, @actor, @emit_result = 0, OUTPUT @o_build_run_id, @o_outcome,
        @o_message, @o_sync_status, @o_atlas_entity_id (DA-01, DA-35). A call that fails with an error is outcome ERROR
     4  in its own transaction: maps the answer to the request's status (03 section 5) and writes the event with the build
        run, sets last_build_run_id (and, for CREATE_EQUIPMENT, atlas_entity_id from the id gold returned, D-43):
          APPLIED / ALREADY_APPLIED with sync status PendingSAP  -> APPLIED       event APPLIED
                                                  AtlasOnly       -> ATLAS_ONLY    event APPLIED   (closed: never exported)
                                                  Submitted       -> SUBMITTED     event APPLIED
                                                  InSync          -> SAP_VERIFIED  event APPLIED   (closed)
                                                  Mismatch / Rejected -> SAP_MISMATCH / SAP_REJECTED   event APPLIED
                                                  Superseded / Stale  -> SUPERSEDED / STALE (closed)   event APPLIED
          STALE                                                    -> STALE         event STALE     (closed; requester told)
          NOT_ELIGIBLE, ERROR, a failed call                       -> stays APPROVED, event APPLY_FAILED (the nightly FULL
                                                                      build retries every approved change, handoff 6)
        A request that moved on meanwhile (another apply, an ingested event) is left alone: outcome kept, nothing written.
   The event of an APPLIED / STALE answer carries the build run, so the same event ingested later from gold.sync_event is
   recognised as a DUPLICATE (H-17, app.usp_ingest_gold_events, MIG-4).

   Result: ONE row (request_id, outcome, sync_status, new_status, build_run_id, message) when @emit_result = 1, and
   always the OUTPUT parameters. Outcome: the build's (APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE, ERROR), or WAITING when no build is connected.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_apply_approved
    @request_id    bigint,
    @actor         nvarchar(256),
    @emit_result   bit           = 1,
    @o_outcome     nvarchar(16)  = NULL OUTPUT,
    @o_sync_status nvarchar(12)  = NULL OUTPUT,
    @o_new_status  nvarchar(24)  = NULL OUTPUT,
    @o_build_run_id int          = NULL OUTPUT,
    @o_message     nvarchar(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;   -- a failing build call must leave this procedure able to record the failure

    DECLARE @msg nvarchar(2048);
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    IF @by IS NULL OR @by = N''
        THROW 50180, N'@actor is required (a person''s e-mail or system:...).', 1;

    /* ---- 1 the request -------------------------------------------------------------------- */
    DECLARE @status nvarchar(24), @ref nvarchar(12), @source nvarchar(20), @action nvarchar(16), @by_req nvarchar(256),
            @label nvarchar(100), @entity_label nvarchar(60), @aid int;
    SELECT @status = r.request_status, @ref = r.request_ref, @source = r.source_type, @action = r.change_action,
           @by_req = r.requested_by, @label = r.target_label, @aid = r.atlas_entity_id,
           @entity_label = ISNULL(CAST(r.equipment_number AS nvarchar(20)), ISNULL(r.functional_location, N'a new record'))
    FROM app.change_request AS r WHERE r.request_id = @request_id;
    IF @status IS NULL
        THROW 50181, N'That request does not exist.', 1;
    IF @status <> N'APPROVED'
    BEGIN
        SET @msg = N'The request is ' + @status + N': only an approved request that is not yet in gold can be applied.';
        THROW 50182, @msg, 1;
    END
    IF NOT EXISTS (SELECT 1 FROM app.approved_change AS a WHERE a.change_request_id = @request_id)
        THROW 50183, N'The request has no row in app.approved_change (a NEW_CHARACTERISTIC request is never applied in gold).', 1;

    /* ---- 2 which build --------------------------------------------------------------------- */
    DECLARE @proc nvarchar(128), @src nvarchar(4);
    SELECT @proc = g.build_procedure, @src = g.gold_source FROM app.fn_gold_source() AS g;

    /* waiting for gold (D-60, D-90): no build to call. Nothing is written; the request stays APPROVED. */
    IF @proc IS NULL
    BEGIN
        SELECT @o_outcome = N'WAITING', @o_sync_status = NULL, @o_new_status = N'APPROVED', @o_build_run_id = NULL,
               @o_message = N'Waiting for gold: the data engineer''s build is not connected yet (BUILD_SOURCE). The approval is recorded; the change is applied when it is.';
        IF @emit_result = 1
            SELECT @request_id AS request_id, @o_outcome AS outcome, @o_sync_status AS sync_status, @o_new_status AS new_status,
                   @o_build_run_id AS build_run_id, @o_message AS message;
        RETURN;
    END
    IF @@TRANCOUNT > 0
        THROW 50185, N'The gold build is never called inside an open transaction (03 section 7 rule 5). Call app.usp_request_apply_approved on its own.', 1;

    /* ---- 3 the call ------------------------------------------------------------------------- */
    DECLARE @mode nvarchar(10) = N'REQUEST', @zero bit = 0;
    DECLARE @run int = NULL, @outcome nvarchar(16) = NULL, @bmsg nvarchar(400) = NULL, @sync nvarchar(12) = NULL, @new_id int = NULL;
    BEGIN TRY
        EXEC @proc @mode = @mode, @change_request_id = @request_id, @actor = @by, @emit_result = @zero,
                   @o_build_run_id = @run OUTPUT, @o_outcome = @outcome OUTPUT, @o_message = @bmsg OUTPUT,
                   @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @new_id OUTPUT;
    END TRY
    BEGIN CATCH
        SELECT @outcome = N'ERROR', @sync = NULL,
               @bmsg = LEFT(N'The build call failed with error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N': ' + ERROR_MESSAGE(), 400);
        IF XACT_STATE() = -1 AND @@TRANCOUNT > 0
            THROW;   -- the caller's transaction is doomed: nothing can be recorded in it
    END CATCH;
    SET @outcome = ISNULL(@outcome, N'ERROR');

    /* ---- 4 the status ------------------------------------------------------------------------ */
    DECLARE @new_status nvarchar(24), @event_type nvarchar(24), @closed bit;
    SELECT @new_status = m.new_status, @event_type = m.event_type, @closed = m.is_closed
    FROM app.fn_apply_outcome_status(@outcome, @sync) AS m;   -- the mapping, tested on its own (D-93)
    DECLARE @details nvarchar(max) =
        (SELECT @outcome AS outcome, @sync AS sync_status, @run AS build_run_id, @bmsg AS message, @proc AS build_procedure,
                @src AS gold_source, CASE WHEN @action = N'CREATE_EQUIPMENT' THEN @new_id END AS atlas_entity_id_returned
         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @event_id bigint, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000), @mail nvarchar(256);
    DECLARE @written bit = 0;

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;

        UPDATE app.change_request
        SET request_status = @new_status,
            last_build_run_id = ISNULL(@run, last_build_run_id),
            atlas_entity_id = CASE WHEN change_action = N'CREATE_EQUIPMENT' AND atlas_entity_id IS NULL THEN @new_id ELSE atlas_entity_id END,
            closed_at_utc = CASE WHEN @closed = 1 THEN @now ELSE closed_at_utc END,
            updated_at_utc = @now
        WHERE request_id = @request_id AND request_status = N'APPROVED';
        SET @written = CASE WHEN @@ROWCOUNT = 1 THEN 1 ELSE 0 END;

        IF @written = 1
        BEGIN
            INSERT INTO app.change_request_event
                (request_id, event_type, approval_stage, actor, actor_group, occurred_at_utc, comments, status_from, status_to,
                 gold_build_run_id, gold_event_id, event_details_json)
            VALUES
                (@request_id, @event_type, NULL, @by, NULL, @now, LEFT(@bmsg, 1000), N'APPROVED', @new_status, @run, NULL, @details);
            SET @event_id = SCOPE_IDENTITY();
            SET @ek = N'E' + CAST(@event_id AS nvarchar(20));

            IF @new_status = N'STALE'
            BEGIN
                SET @mail = CASE WHEN LEFT(@by_req, 7) = N'system:' THEN NULL ELSE @by_req END;
                SET @t = N'Request ' + @ref + N' was not applied: the value changed';
                SET @b = LEFT(@ref + N': ' + ISNULL(@label, N'') + N' of ' + ISNULL(@entity_label, N'') + N' was approved, but gold now holds another value, so it was not applied (STALE). '
                              + ISNULL(@bmsg, N''), 1000);
                EXEC app.usp_notification_enqueue @topic = N'REQUEST_STALE', @request_id = @request_id, @event_key = @ek,
                                                  @title = @t, @body = @b, @recipient_email = @mail;
            END
        END

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    IF @written = 0
        SELECT @new_status = r.request_status FROM app.change_request AS r WHERE r.request_id = @request_id;

    SELECT @o_outcome = @outcome, @o_sync_status = @sync, @o_new_status = @new_status, @o_build_run_id = @run, @o_message = @bmsg;
    IF @emit_result = 1
        SELECT @request_id AS request_id, @outcome AS outcome, @sync AS sync_status, @new_status AS new_status,
               @run AS build_run_id, @bmsg AS message;
END
