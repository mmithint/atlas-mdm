/* =====================================================================
   app.usp_request_decide       APP-3; MIG-2 rewrite (FINAL_PLAN_2.0/03 sections 4.3, 5; decision D-31);
                                tests: db/tests/t_request_lifecycle.sql, t_apply_approved.sql, t_request_approval_rules.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_stage_eligibility, app.fn_request_checks, app.fn_return_candidates, app.usp_notification_enqueue,
   app.vw_rules_business_rule, app.approved_change (+ _value), app.new_record_value, app.fn_new_record_missing (APP-7b).

   One approver decides one request: APPROVE, REJECT or RETURN. All the rules live here (the function only identifies
   the caller). In order; a refusal is a THROW and nothing is written:

     50131 the actor must be a person's e-mail (never a system:... name)      50132 unknown decision
     50133 no such request                                                     50134 not waiting for a decision
           (only PENDING_RESPONSIBLE and PENDING_ACCOUNTABLE; a NEEDS_VALUE request first needs its value)
     50135 @expected_status given and the request has moved on (the screen is out of date)
     50136 REJECT and RETURN need a comment
     50141 not an active member of the group the request was routed to for this stage (an admin is exempt)
     50146 (APP-12, D-126) a new field request (NEW_CHARACTERISTIC) and the person is not an admin
     50142 no role of the person has the stage's flag with a scope that covers the profit centre (an admin is exempt)
     50144 APPROVE blocked by a FAILED approval check (app.fn_request_checks rows 1 to 5; NOT_CHECKED does not block; a
           stale request can still be REJECTED or RETURNED)
     50145 (APP-7b, D-119) the final approval of a new heater while "Details for SAP" is incomplete
           (app.fn_new_record_missing); the responsible stage may approve it incomplete
     50137 RETURN to someone who is not allowed (Q-465): @return_recipient is ONE person from app.fn_return_candidates,
           or the default: the submitter of a field or manual request, the rule's resolution group for a rule request,
           the responsible group for another system request
     50149 somebody else changed the request between the read and the write (row_version)

   What it writes, in ONE transaction: the new status, the event (type, stage, actor, group, comment, status before and
   after, the check results as JSON), the notifications, and at the final approval the contract rows:
     APPROVE at RESPONSIBLE  -> PENDING_ACCOUNTABLE, event RESPONSIBLE_APPROVED, accountable group notified
     APPROVE at ACCOUNTABLE  -> APPROVED, approved_at_utc, event ACCOUNTABLE_APPROVED, requester notified, and
                                ONE ROW IN app.approved_change (09 section 4.4; old_value NULL for ADD_CLASS and
                                CREATE_EQUIPMENT; class = value for ADD_CLASS, H-05; REPLACE_CLASS as stored: old_value =
                                the class replaced, class_name = new_value = the new class, MIG-9); for CREATE_EQUIPMENT also the
                                attribute rows of app.new_record_value into app.approved_change_value (D-43).
                                A NEW_CHARACTERISTIC request writes no contract row and closes here (closed_at_utc).
     REJECT                  -> REJECTED (closed), event REJECTED, requester notified with the comment
     RETURN                  -> RETURNED, event RETURNED, the recipient notified (not when the actor returned it to
                                themselves)
   Applying the change in gold is NOT done here: it is a separate call after the approval commits (03 section 4.4),
   app.usp_request_apply_approved, which the function makes when needs_apply = 1.

   Result: ONE row (request_id, request_ref, decision, previous_status, new_status, stage, needs_apply) when
   @emit_result = 1 (the default), and always @o_new_status and @o_needs_apply. Do not call it from INSERT ... EXEC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_decide
    @request_id            bigint,
    @actor_email           nvarchar(256),
    @decision              nvarchar(10),
    @comment               nvarchar(1000) = NULL,
    @expected_status       nvarchar(24)   = NULL,
    @return_recipient_type nvarchar(10)   = NULL,
    @return_recipient      nvarchar(256)  = NULL,
    @emit_result           bit            = 1,
    @o_new_status          nvarchar(24)   = NULL OUTPUT,
    @o_needs_apply         bit            = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @msg nvarchar(2048);
    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @dec nvarchar(10) = UPPER(LTRIM(RTRIM(@decision)));
    DECLARE @cmt nvarchar(1000) = NULLIF(LTRIM(RTRIM(@comment)), N'');

    IF @actor IS NULL OR CHARINDEX(N'@', @actor) < 2 OR LEFT(@actor, 7) = N'system:'
        THROW 50131, N'The decision must come from a person (an e-mail address).', 1;
    IF @dec IS NULL OR @dec NOT IN (N'APPROVE', N'REJECT', N'RETURN')
        THROW 50132, N'The decision must be APPROVE, REJECT or RETURN.', 1;

    /* ---- the request -------------------------------------------------------------- */
    DECLARE @status nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @pc nvarchar(40), @source nvarchar(20);
    DECLARE @rule nvarchar(64), @rv int, @by nvarchar(256), @ref nvarchar(12), @rowver binary(8), @action nvarchar(16);
    SELECT @status = r.request_status, @rg = r.responsible_group, @ag = r.accountable_group, @pc = r.profit_center_name,
           @source = r.source_type, @rule = r.source_rule_id, @rv = r.source_rule_version, @by = r.requested_by,
           @ref = r.request_ref, @rowver = r.row_version, @action = r.change_action
    FROM app.change_request AS r
    WHERE r.request_id = @request_id;
    IF @status IS NULL
        THROW 50133, N'That request does not exist.', 1;
    IF @status NOT IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE')
    BEGIN
        SET @msg = N'The request is ' + @status + N'; only a request that waits for a decision can be decided.';
        THROW 50134, @msg, 1;
    END
    IF @expected_status IS NOT NULL AND @expected_status <> @status
    BEGIN
        SET @msg = N'The request is now ' + @status + N', not ' + @expected_status + N': reload it and decide again.';
        THROW 50135, @msg, 1;
    END

    DECLARE @stage nvarchar(12) = CASE WHEN @status = N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE' ELSE N'ACCOUNTABLE' END;
    DECLARE @grp nvarchar(64) = CASE WHEN @stage = N'RESPONSIBLE' THEN @rg ELSE @ag END;

    IF @dec IN (N'REJECT', N'RETURN') AND @cmt IS NULL
        THROW 50136, N'A comment is required to reject or return a request.', 1;

    /* ---- who may decide ---------------------------------------------------------- */
    DECLARE @is_member bit, @has_flag bit, @is_admin bit;
    SELECT @is_member = e.is_group_member, @has_flag = e.has_flag_in_scope, @is_admin = e.is_admin
    FROM app.fn_stage_eligibility(@actor, @stage, @grp, @pc) AS e;
    /* APP-12 (D-126): only an admin decides a new field request, whatever the person's groups and roles */
    IF @source = N'NEW_CHARACTERISTIC' AND ISNULL(@is_admin, 0) = 0
        THROW 50146, N'Only an admin may decide a new field request.', 1;
    IF ISNULL(@is_admin, 0) = 0 AND @is_member = 0
    BEGIN
        SET @msg = N'You are not an active member of the group for this stage (' + ISNULL(@grp, N'none') + N').';
        THROW 50141, @msg, 1;
    END
    IF ISNULL(@is_admin, 0) = 0 AND @has_flag = 0
    BEGIN
        SET @msg = N'No role of yours allows the ' + @stage + N' stage for ' + ISNULL(@pc, N'this profit centre') + N'.';
        THROW 50142, @msg, 1;
    END
    DECLARE @decided_as nvarchar(12) = CASE WHEN @is_member = 1 AND @has_flag = 1 THEN N'GROUP_MEMBER' ELSE N'ADMIN' END;
    DECLARE @same_person bit = CASE WHEN @dec = N'APPROVE' AND @stage = N'ACCOUNTABLE'
                                     AND EXISTS (SELECT 1 FROM app.change_request_event AS ev
                                                 WHERE ev.request_id = @request_id AND ev.event_type = N'RESPONSIBLE_APPROVED' AND ev.actor = @actor)
                                    THEN 1 ELSE 0 END;

    /* ---- approval checks (a stale or failing request may still be rejected or returned) -- */
    DECLARE @failed nvarchar(max);
    IF @dec = N'APPROVE'
    BEGIN
        SELECT @failed = STRING_AGG(CAST(c.check_code AS nvarchar(max)), N', ')
        FROM app.fn_request_checks(@request_id, @actor) AS c
        WHERE c.check_status = N'FAIL' AND c.check_code <> N'USER_ELIGIBLE_FOR_STAGE';
        IF @failed IS NOT NULL
        BEGIN
            SET @msg = N'Approval is blocked by failed checks: ' + LEFT(@failed, 600) + N'.';
            THROW 50144, @msg, 1;
        END
        /* APP-7b (NEW-05, D-119): a new heater's final approval needs "Details for SAP" complete */
        IF @source = N'NEW_RECORD' AND @stage = N'ACCOUNTABLE'
        BEGIN
            DECLARE @missing nvarchar(max) =
                (SELECT STRING_AGG(CAST(m.label AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY m.display_order)
                 FROM app.fn_new_record_missing(@request_id) AS m);
            IF @missing IS NOT NULL
            BEGIN
                SET @msg = N'Complete "Details for SAP" before the final approval. Missing: ' + LEFT(@missing, 600) + N'.';
                THROW 50145, @msg, 1;
            END
        END
    END
    DECLARE @checks_json nvarchar(max) =
        (SELECT c.check_code AS code, c.check_status AS status
         FROM app.fn_request_checks(@request_id, @actor) AS c
         ORDER BY c.check_order
         FOR JSON PATH);

    /* ---- who a returned request goes to --------------------------------------------- */
    DECLARE @rtype nvarchar(10) = NULL, @rrec nvarchar(256) = NULL;
    IF @dec = N'RETURN'
    BEGIN
        IF @source = N'BUSINESS_RULE'
        BEGIN
            SET @rtype = N'GROUP';
            SELECT @rrec = br.resolution_group FROM app.vw_rules_business_rule AS br WHERE br.rule_id = @rule AND br.rule_version = @rv;
            IF @rrec IS NULL SET @rrec = @rg;
        END
        ELSE IF LEFT(@by, 7) <> N'system:'
            SELECT @rtype = N'USER', @rrec = @by;
        ELSE
            SELECT @rtype = N'GROUP', @rrec = @rg;

        DECLARE @want_type nvarchar(10) = NULLIF(UPPER(LTRIM(RTRIM(@return_recipient_type))), N'');
        DECLARE @want nvarchar(256) = NULLIF(LOWER(LTRIM(RTRIM(@return_recipient))), N'');
        IF @want IS NOT NULL OR @want_type IS NOT NULL
        BEGIN
            IF @want_type = N'GROUP'
            BEGIN
                IF @rtype <> N'GROUP' OR @want IS NULL OR @want <> LOWER(@rrec)
                BEGIN
                    SET @msg = N'This request can only be returned to a person, or to ' + CASE WHEN @rtype = N'GROUP' THEN @rrec ELSE N'no group' END + N'.';
                    THROW 50137, @msg, 1;
                END
            END
            ELSE
            BEGIN
                IF (@want_type IS NOT NULL AND @want_type <> N'USER')
                   OR @want IS NULL
                   OR NOT EXISTS (SELECT 1 FROM app.fn_return_candidates(@request_id, @actor) AS c WHERE c.user_email = @want)
                    THROW 50137, N'A request can only be returned to its submitter, to a registered member of one of its two approval groups, or to yourself.', 1;
                SELECT @rtype = N'USER', @rrec = @want;
            END
        END
    END

    /* ---- write ---------------------------------------------------------------------- */
    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @final bit = CASE WHEN @dec = N'APPROVE' AND @stage = N'ACCOUNTABLE' THEN 1 ELSE 0 END;
    DECLARE @new_status nvarchar(24) = CASE WHEN @dec = N'REJECT' THEN N'REJECTED'
                                            WHEN @dec = N'RETURN' THEN N'RETURNED'
                                            WHEN @stage = N'RESPONSIBLE' THEN N'PENDING_ACCOUNTABLE'
                                            ELSE N'APPROVED' END;
    DECLARE @event_type nvarchar(24) = CASE WHEN @dec = N'REJECT' THEN N'REJECTED'
                                            WHEN @dec = N'RETURN' THEN N'RETURNED'
                                            WHEN @stage = N'RESPONSIBLE' THEN N'RESPONSIBLE_APPROVED'
                                            ELSE N'ACCOUNTABLE_APPROVED' END;
    DECLARE @closes bit = CASE WHEN @dec = N'REJECT' OR (@final = 1 AND @source = N'NEW_CHARACTERISTIC') THEN 1 ELSE 0 END;
    DECLARE @writes_contract bit = CASE WHEN @final = 1 AND @source <> N'NEW_CHARACTERISTIC' THEN 1 ELSE 0 END;
    DECLARE @details nvarchar(max) =
        (SELECT @stage AS stage, @dec AS decision, @decided_as AS decided_as,
                CAST(@same_person AS bit) AS same_person_both_stages, JSON_QUERY(@checks_json) AS checks,
                @rtype AS return_recipient_type, @rrec AS return_recipient,
                CASE WHEN @writes_contract = 1 THEN CAST(1 AS bit) END AS approved_change_written
         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @req_mail nvarchar(256) = CASE WHEN @by = @actor THEN NULL ELSE @by END;
    DECLARE @ret_mail nvarchar(256) = CASE WHEN @rtype = N'USER' AND @rrec <> @actor THEN @rrec ELSE NULL END;
    DECLARE @ret_group nvarchar(64) = CASE WHEN @rtype = N'GROUP' THEN @rrec ELSE NULL END;
    DECLARE @what nvarchar(400) = (SELECT TOP (1) r.target_label + N' of ' + ISNULL(CAST(r.equipment_number AS nvarchar(20)), ISNULL(r.functional_location, N'a new record'))
                                   FROM app.change_request AS r WHERE r.request_id = @request_id);
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @event_id bigint, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000);

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;

        UPDATE app.change_request
        SET request_status = @new_status,
            updated_at_utc = @now,
            approved_at_utc = CASE WHEN @final = 1 THEN @now ELSE approved_at_utc END,
            closed_at_utc = CASE WHEN @closes = 1 THEN @now ELSE closed_at_utc END,
            return_recipient_type = @rtype,
            return_recipient = @rrec
        WHERE request_id = @request_id AND request_status = @status AND row_version = @rowver;
        IF @@ROWCOUNT <> 1
            THROW 50149, N'Somebody else changed this request at the same moment: reload it and try again.', 1;

        INSERT INTO app.change_request_event
            (request_id, event_type, approval_stage, actor, actor_group, occurred_at_utc, comments, status_from, status_to, event_details_json)
        VALUES
            (@request_id, @event_type, @stage, @actor, @grp, @now, @cmt, @status, @new_status, @details);
        SET @event_id = SCOPE_IDENTITY();
        SET @ek = N'E' + CAST(@event_id AS nvarchar(20));

        /* the contract row the gold build reads (D-31), in the approval transaction */
        IF @writes_contract = 1
        BEGIN
            INSERT INTO app.approved_change
                (change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
                 change_action, old_value, new_value, approved_by, approved_at_utc)
            SELECT r.request_id, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name,
                   CASE WHEN r.change_action = N'ADD_CLASS' THEN ISNULL(r.class_name, r.new_value) ELSE r.class_name END,
                   r.characteristic_name, r.change_action,
                   CASE WHEN r.change_action IN (N'ADD_CLASS', N'CREATE_EQUIPMENT') THEN NULL ELSE r.old_value END,
                   r.new_value, @actor, @now
            FROM app.change_request AS r
            WHERE r.request_id = @request_id;

            IF @action = N'CREATE_EQUIPMENT'
                INSERT INTO app.approved_change_value
                    (change_request_id, seq, target_table, column_name, class_name, characteristic_name, change_action, new_value)
                SELECT @request_id,
                       ROW_NUMBER() OVER (ORDER BY CASE WHEN m.target_table = N'equipment' THEN 0 WHEN m.target_table = N'equipment_class' THEN 1 ELSE 2 END, v.field_code),
                       m.target_table, m.column_name, m.class_name, m.characteristic_name, m.change_action, v.value
                FROM app.new_record_value AS v
                /* H:<table>.<column> (09 section 12.7): table and column split at the dot (D-115; was SUBSTRING from
                   position 3, which kept "equipment." in column_name) */
                CROSS APPLY (SELECT CASE WHEN v.field_code LIKE N'H:%.%' THEN SUBSTRING(v.field_code, 3, CHARINDEX(N'.', v.field_code) - 3)
                                         ELSE fc.target_table END AS target_table,
                                    CASE WHEN v.field_code LIKE N'H:%.%' THEN SUBSTRING(v.field_code, CHARINDEX(N'.', v.field_code) + 1, 128)
                                         ELSE fc.column_name END AS column_name,
                                    CASE WHEN fc.change_action = N'ADD_CLASS' THEN v.value WHEN fc.class_rule = N'NAMED' THEN fc.class_name END AS class_name,
                                    fc.characteristic_name,
                                    ISNULL(fc.change_action, N'SET') AS change_action
                             FROM (SELECT 1 AS one) AS o
                             LEFT JOIN app.field_catalog AS fc ON fc.field_code = v.field_code) AS m
                WHERE v.request_id = @request_id AND v.value IS NOT NULL AND m.target_table IS NOT NULL;
        END

        IF @dec = N'APPROVE' AND @stage = N'RESPONSIBLE'
        BEGIN
            SET @t = N'Request ' + @ref + N' needs your approval';
            SET @b = LEFT(@ref + N': ' + ISNULL(@what, N'') + N' passed the responsible stage and now waits for the accountable stage.', 1000);
            EXEC app.usp_notification_enqueue @topic = N'REQUEST_PENDING_ACCOUNTABLE', @request_id = @request_id, @event_key = @ek,
                                              @title = @t, @body = @b, @recipient_group = @ag;
        END
        ELSE IF @dec = N'APPROVE'
        BEGIN
            SET @t = N'Request ' + @ref + N' was approved';
            SET @b = LEFT(@ref + N': ' + ISNULL(@what, N'') + N' was approved by both stages.', 1000);
            EXEC app.usp_notification_enqueue @topic = N'REQUEST_APPROVED', @request_id = @request_id, @event_key = @ek,
                                              @title = @t, @body = @b, @recipient_email = @req_mail;
        END
        ELSE IF @dec = N'REJECT'
        BEGIN
            SET @t = N'Request ' + @ref + N' was rejected';
            SET @b = LEFT(@ref + N': ' + ISNULL(@what, N'') + N' was rejected. Comment: ' + @cmt, 1000);
            EXEC app.usp_notification_enqueue @topic = N'REQUEST_REJECTED', @request_id = @request_id, @event_key = @ek,
                                              @title = @t, @body = @b, @recipient_email = @req_mail;
        END
        ELSE
        BEGIN
            SET @t = N'Request ' + @ref + N' was returned to you';
            SET @b = LEFT(@ref + N': ' + ISNULL(@what, N'') + N' was returned. Comment: ' + @cmt, 1000);
            EXEC app.usp_notification_enqueue @topic = N'REQUEST_RETURNED', @request_id = @request_id, @event_key = @ek,
                                              @title = @t, @body = @b, @recipient_email = @ret_mail, @recipient_group = @ret_group;
        END

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SET @o_new_status = @new_status;
    SET @o_needs_apply = @writes_contract;

    IF @emit_result = 1
        SELECT @request_id AS request_id, @ref AS request_ref, @dec AS decision, @status AS previous_status,
               @new_status AS new_status, @stage AS stage, @o_needs_apply AS needs_apply;
END
