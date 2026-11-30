/* =====================================================================
   app.usp_request_resubmit     APP-3; MIG-2 rewrite on targets, and VALUE_PROVIDED (FINAL_PLAN_2.0/03 section 5)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_return_rights, app.fn_value_check, app.usp_notification_enqueue.

   Sends a request that waits on its holder back to the first stage (PENDING_RESPONSIBLE):
     RETURNED      correct (optionally a new proposed value) and resubmit   -> event RESUBMITTED
     NEEDS_VALUE   a rule flagged the target without a value; the holder (the rule's resolution group) provides
                   it (@new_value required)                                  -> event VALUE_PROVIDED
   Who may: app.fn_return_rights (the person or group it is held by; when that holder can no longer act on it, also
   the submitter, a member of the responsible group or an admin). "Raised by" never changes.
   A refusal is a THROW; nothing is written:
     50161 no such request                       50162 the request is neither RETURNED nor NEEDS_VALUE
     50163 the person may not pick it up (app.fn_return_rights)
     50166 a NEEDS_VALUE request needs a value
     50120 the value equals the old value        50121 the value is not acceptable (app.fn_value_check, on the stored target)
     50164 another request already proposes that change (same de-duplication key, decision-open or in flight)
     50165 another decision-open request proposes a different value for the same target
     50149 somebody else changed the request at the same moment
     50167 (APP-7b) a new heater request: it is sent again through app.usp_new_record_submit @request_id (routed again, D-118)
     50168 (APP-12) a new field request: it is sent again through app.usp_characteristic_request_submit @request_id (D-125)

   @reason (MIG-9, REQ-07: "corrects the value or the reason"): when given, replaces the request's reason (at most 400
   characters; the previous one is kept in the event's details). Blank or NULL keeps the reason.
   With a new value the de-duplication key is computed again (same formula as app.usp_request_create: rule id, entity
   type, ATLAS id, target key, old value, new value). Both approval stages start again; an earlier approval stays in the
   history. One transaction: status, value, key, holder cleared, the event (comment, old and new proposed value),
   notification to the responsible group.

   Result: ONE row (request_id, request_ref, previous_status, new_status, new_value) when @emit_result = 1, and always
   @o_new_status.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_resubmit
    @request_id   bigint,
    @actor_email  nvarchar(256),
    @new_value    nvarchar(400)  = NULL,
    @comment      nvarchar(1000) = NULL,
    @reason       nvarchar(400)  = NULL,
    @emit_result  bit            = 1,
    @o_new_status nvarchar(24)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @msg nvarchar(2048);
    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @cmt nvarchar(1000) = NULLIF(LTRIM(RTRIM(@comment)), N'');
    DECLARE @nv nvarchar(400) = NULLIF(LTRIM(RTRIM(@new_value)), N'');

    DECLARE @status nvarchar(24), @etype nvarchar(10), @aid int, @field nvarchar(64), @tt nvarchar(64), @col nvarchar(128),
            @cls nvarchar(20), @chr nvarchar(30), @act nvarchar(16), @tkey nvarchar(200);
    DECLARE @oldv nvarchar(400), @curv nvarchar(400), @rule nvarchar(64), @rg nvarchar(64), @ref nvarchar(12), @rowver binary(8),
            @label nvarchar(100), @entity_label nvarchar(60);
    SELECT @status = r.request_status, @etype = r.entity_type, @aid = r.atlas_entity_id, @field = r.field_code, @tt = r.target_table,
           @col = r.column_name, @cls = r.class_name, @chr = r.characteristic_name, @act = r.change_action, @tkey = r.target_key,
           @oldv = r.old_value, @curv = r.new_value, @rule = r.source_rule_id, @rg = r.responsible_group,
           @ref = r.request_ref, @rowver = r.row_version, @label = r.target_label,
           @entity_label = ISNULL(CAST(r.equipment_number AS nvarchar(20)), r.functional_location)
    FROM app.change_request AS r
    WHERE r.request_id = @request_id;
    IF @status IS NULL
        THROW 50161, N'That request does not exist.', 1;
    IF EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.request_id = @request_id AND r.source_type = N'NEW_RECORD')
        THROW 50167, N'A new heater request is corrected and sent again from the new heater form (it is routed again, D-118).', 1;
    IF EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.request_id = @request_id AND r.source_type = N'NEW_CHARACTERISTIC')
        THROW 50168, N'A new field request is corrected and sent again from the new field form (D-125).', 1;
    IF @status NOT IN (N'RETURNED', N'NEEDS_VALUE')
    BEGIN
        SET @msg = N'The request is ' + @status + N'; only a returned request, or one that needs a value, can be resubmitted.';
        THROW 50162, @msg, 1;
    END

    IF NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@request_id, @actor) AS rr WHERE rr.can_resubmit = 1)
        THROW 50163, N'Only the person or group the request is held by may pick it up (or, when that holder can no longer act on it, the submitter, a member of the responsible group or an admin).', 1;
    IF @status = N'NEEDS_VALUE' AND @nv IS NULL
        THROW 50166, N'This request needs a value: a rule flagged the field without proposing one.', 1;

    /* ---- a new value ----------------------------------------------------------------- */
    DECLARE @newv nvarchar(400) = @curv;
    DECLARE @key char(64) = NULL;
    IF @nv IS NOT NULL AND @nv COLLATE Latin1_General_BIN2 <> ISNULL(@curv, N'') COLLATE Latin1_General_BIN2
    BEGIN
        IF @act = N'ADD_CLASS' AND @cls IS NOT NULL AND @nv COLLATE Latin1_General_BIN2 <> @cls COLLATE Latin1_General_BIN2 AND @field IS NULL
            THROW 50121, N'The corrected value is not acceptable: the value of a class addition is the class itself.', 1;
        DECLARE @problem nvarchar(400) =
            (SELECT v.problem FROM app.fn_value_check(@etype, @aid, @field, @tt, @col,
                                                      CASE WHEN @act = N'ADD_CLASS' THEN @nv WHEN @act = N'REPLACE_CLASS' THEN @oldv ELSE @cls END,
                                                      @chr, @act, @nv) AS v);
        IF @problem IS NOT NULL
        BEGIN
            SET @msg = N'The corrected value is not acceptable: ' + @problem + N'.';
            THROW 50121, @msg, 1;
        END
        DECLARE @tcls nvarchar(20) = CASE WHEN @act = N'REPLACE_CLASS' THEN @oldv ELSE @cls END;   -- R: is found by the class replaced
        DECLARE @ttype nvarchar(10) = (SELECT t.data_type FROM app.fn_target_current_value(@etype, @aid, @field, @tt, @col, @tcls, @chr, @act) AS t);
        IF @act = N'SET'
           AND (   ISNULL(@oldv, N'') COLLATE Latin1_General_BIN2 = @nv COLLATE Latin1_General_BIN2
                OR (@ttype IN (N'DECIMAL', N'INTEGER') AND TRY_CONVERT(decimal(38, 10), @oldv) = TRY_CONVERT(decimal(38, 10), @nv)))
            THROW 50120, N'The corrected value is the same as the old value.', 1;

        IF @act = N'ADD_CLASS'
        BEGIN
            SET @cls = @nv;
            SET @tkey = @tt + N'|+' + @nv;
        END
        IF @act = N'REPLACE_CLASS'
            SET @cls = @nv;   -- class_name = new_value = the new class; target_key (table|~old class) is unchanged
        SET @key = CONVERT(char(64), HASHBYTES('SHA2_256',
            CONCAT(ISNULL(@rule, N''), NCHAR(31), @etype, NCHAR(31), CAST(@aid AS nvarchar(12)), NCHAR(31),
                   @tkey, NCHAR(31), ISNULL(@oldv, N''), NCHAR(31), @nv)), 2);

        IF EXISTS (SELECT 1 FROM app.change_request AS d
                   WHERE d.deduplication_key = @key AND d.request_id <> @request_id
                     AND d.request_status NOT IN (N'REJECTED', N'CANCELLED', N'STALE', N'SUPERSEDED', N'SAP_VERIFIED', N'ATLAS_ONLY', N'SAP_MISMATCH', N'SAP_REJECTED'))
            THROW 50164, N'Another request already proposes that change.', 1;
        IF EXISTS (SELECT 1 FROM app.change_request AS o
                   WHERE o.request_id <> @request_id AND o.entity_type = @etype AND o.atlas_entity_id = @aid AND o.target_key = @tkey
                     AND o.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
                     AND ISNULL(o.new_value, N'') COLLATE Latin1_General_BIN2 <> @nv COLLATE Latin1_General_BIN2)
            THROW 50165, N'Another open request proposes a different value for the same target.', 1;
        SET @newv = @nv;
    END

    /* ---- write ----------------------------------------------------------------------- */
    DECLARE @event_type nvarchar(24) = CASE WHEN @status = N'NEEDS_VALUE' THEN N'VALUE_PROVIDED' ELSE N'RESUBMITTED' END;
    DECLARE @why nvarchar(400) = NULLIF(LTRIM(RTRIM(@reason)), N'');
    DECLARE @prev_why nvarchar(400) = (SELECT r.reason FROM app.change_request AS r WHERE r.request_id = @request_id);
    DECLARE @details nvarchar(max) =
        (SELECT @curv AS previous_new_value, @newv AS new_value,
                CASE WHEN @why IS NOT NULL AND @why <> @prev_why THEN @prev_why END AS previous_reason,
                CASE WHEN @why IS NOT NULL AND @why <> @prev_why THEN @why END AS new_reason
         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @event_id bigint, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000);

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;

        UPDATE app.change_request
        SET request_status = N'PENDING_RESPONSIBLE',
            new_value = @newv,
            reason = ISNULL(@why, reason),
            class_name = CASE WHEN change_action IN (N'ADD_CLASS', N'REPLACE_CLASS') THEN @cls ELSE class_name END,
            deduplication_key = ISNULL(@key, deduplication_key),
            return_recipient_type = NULL,
            return_recipient = NULL,
            updated_at_utc = SYSUTCDATETIME()
        WHERE request_id = @request_id AND request_status = @status AND row_version = @rowver;
        IF @@ROWCOUNT <> 1
            THROW 50149, N'Somebody else changed this request at the same moment: reload it and try again.', 1;

        INSERT INTO app.change_request_event
            (request_id, event_type, approval_stage, actor, actor_group, comments, status_from, status_to, event_details_json)
        VALUES
            (@request_id, @event_type, NULL, @actor, NULL, @cmt, @status, N'PENDING_RESPONSIBLE', @details);
        SET @event_id = SCOPE_IDENTITY();
        SET @ek = N'E' + CAST(@event_id AS nvarchar(20));

        SET @t = N'Request ' + @ref + CASE WHEN @status = N'NEEDS_VALUE' THEN N' needs your approval' ELSE N' needs your approval again' END;
        SET @b = LEFT(@ref + N': ' + ISNULL(@label, N'') + N' of ' + ISNULL(@entity_label, N'') + N' now proposes "' + ISNULL(@newv, N'') + N'".', 1000);
        EXEC app.usp_notification_enqueue @topic = N'REQUEST_PENDING_RESPONSIBLE', @request_id = @request_id, @event_key = @ek,
                                          @title = @t, @body = @b, @recipient_group = @rg;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SET @o_new_status = N'PENDING_RESPONSIBLE';
    IF @emit_result = 1
        SELECT @request_id AS request_id, @ref AS request_ref, @status AS previous_status,
               N'PENDING_RESPONSIBLE' AS new_status, @newv AS new_value;
END
