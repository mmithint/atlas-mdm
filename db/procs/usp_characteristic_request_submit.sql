/* =====================================================================
   app.usp_characteristic_request_submit   APP-12 New field request: submit, and send again after a return
                                (PLAN_3.0/11 section 7 NFR-01 to NFR-03; 09 sections 4.3 to 4.3.2; decisions D-81, D-100,
                                D-124 to D-128)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_characteristic_request.sql

   Input
     @submitted_by       the caller's e-mail (resolved by the function from the token)
     @object_type        EQUIPMENT or FLOC
     @proposed_name      the characteristic name; stored in upper case
     @description, @data_type (CHAR / NUM / DATE), @input_type (FREE / DROPDOWN), @unit, @requirement (REQUIRED /
     OPTIONAL / CONDITIONAL), @justification, @notes, @sample_data
     @classes_json       ["CLASS", ...]: at least one class of the object's class type in SAP's class list
     @values_json        ["VALUE", ...] in order: a drop-down needs at least one; free entry takes none
     @request_id         send THIS returned new-field request again (D-125): its definition is replaced, routed again

   What it does (a refusal is a THROW, nothing is written)
     1  who: registered and may submit (50861); a resend: the request is NEW_CHARACTERISTIC and RETURNED (50862) and the
        person may pick it up (app.fn_return_rights, 50863)
     2  the entry checks (D-38): object type (50864); name: given, at most 30, letters, digits and underscore (50865);
        sizes of the texts (50866); data type (50867); input type (50868); requirement (50869); justification given (50870)
     3  classes (D-124): a JSON list with at least one (50871); each at most 18 characters (50872); each in SAP's class list
        for the object type, app.fn_characteristic_class_list (50873; the message names the first one missing)
     4  allowed values: a drop-down needs at least one and free entry none (50874); each given, at most 70 characters, not
        twice (50875)
     5  "does it already exist?" (D-127, app.fn_characteristic_matches): the exact name in SAP (50876), as an active ATLAS
        attribute (50877), or in a pending, returned or approved new-field request (50878, naming it)
     6  ONE transaction (its own, or a savepoint in a caller's): the carrier app.change_request (source NEW_CHARACTERISTIC,
        request_action CREATE, entity_type = the object type, no ATLAS id, no target, profit_center_name 'ALL ORCM' (D-129), target_label "New field <name>",
        new_value = the name, reason = the first 400 characters of the justification, D-128; both groups ADMINS, no route,
        D-100), app.characteristic_request with its class and value rows, the event (CREATED; RESUBMITTED with the previous
        definition in its details on a resend), and the notification to the admins (the label ADMINS, D-126). 50879: the
        returned request changed meanwhile
   Output parameters: request id, reference, outcome (CREATED or RESUBMITTED). @emit_result = 1: the same as one row.
   Never call it from INSERT ... EXEC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_characteristic_request_submit
    @submitted_by   nvarchar(256),
    @object_type    nvarchar(20),
    @proposed_name  nvarchar(100),
    @description    nvarchar(1000),
    @data_type      nvarchar(20),
    @input_type     nvarchar(20),
    @unit           nvarchar(100)  = NULL,
    @requirement    nvarchar(20),
    @justification  nvarchar(2000),
    @notes          nvarchar(2000) = NULL,
    @sample_data    nvarchar(1000) = NULL,
    @classes_json   nvarchar(max),
    @values_json    nvarchar(max)  = NULL,
    @request_id     bigint         = NULL,
    @emit_result    bit            = 1,
    @o_request_id   bigint         = NULL OUTPUT,
    @o_request_ref  nvarchar(12)   = NULL OUTPUT,
    @o_outcome      nvarchar(24)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg nvarchar(2048);
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@submitted_by)));

    /* ---- 1 who ------------------------------------------------------------------------------------------------------ */
    DECLARE @reg bit = 0, @can bit = 0;
    SELECT @reg = u.is_registered, @can = u.can_submit_requests FROM app.fn_requester_rights(@by) AS u;
    IF ISNULL(@reg, 0) = 0 OR ISNULL(@can, 0) = 0
        THROW 50861, N'You are not registered, or your roles do not allow you to send change requests.', 1;

    DECLARE @old_status nvarchar(24) = NULL, @rowver binary(8) = NULL, @crid int = NULL;
    IF @request_id IS NOT NULL
    BEGIN
        SELECT @old_status = r.request_status, @rowver = r.row_version, @crid = c.characteristic_request_id
        FROM app.change_request AS r
        LEFT JOIN app.characteristic_request AS c ON c.request_id = r.request_id
        WHERE r.request_id = @request_id AND r.source_type = N'NEW_CHARACTERISTIC';
        IF @old_status IS NULL OR @old_status <> N'RETURNED' OR @crid IS NULL
            THROW 50862, N'Only a returned new field request can be sent again from this form.', 1;
        IF NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@request_id, @by) AS rr WHERE rr.can_resubmit = 1)
            THROW 50863, N'Only the person or group the request is held by may send it again.', 1;
    END

    /* ---- 2 the entry checks ----------------------------------------------------------------------------------------- */
    DECLARE @obj nvarchar(20) = UPPER(LTRIM(RTRIM(@object_type)));
    DECLARE @name nvarchar(100) = UPPER(LTRIM(RTRIM(@proposed_name)));
    DECLARE @desc nvarchar(1000) = NULLIF(LTRIM(RTRIM(@description)), N'');
    DECLARE @dt nvarchar(20) = UPPER(LTRIM(RTRIM(@data_type)));
    DECLARE @it nvarchar(20) = UPPER(LTRIM(RTRIM(@input_type)));
    DECLARE @unit_t nvarchar(100) = NULLIF(LTRIM(RTRIM(@unit)), N'');
    DECLARE @rq nvarchar(20) = UPPER(LTRIM(RTRIM(@requirement)));
    DECLARE @just nvarchar(2000) = NULLIF(LTRIM(RTRIM(@justification)), N'');
    DECLARE @notes_t nvarchar(2000) = NULLIF(LTRIM(RTRIM(@notes)), N'');
    DECLARE @sample_t nvarchar(1000) = NULLIF(LTRIM(RTRIM(@sample_data)), N'');

    IF @obj IS NULL OR @obj NOT IN (N'EQUIPMENT', N'FLOC')
        THROW 50864, N'Say whether the field is for equipment or for functional locations (FLOC).', 1;
    IF @name IS NULL OR @name = N''
        THROW 50865, N'Give the characteristic name.', 1;
    IF LEN(@name) > 30
        THROW 50865, N'The characteristic name has at most 30 characters (SAP).', 1;
    IF @name COLLATE Latin1_General_BIN2 LIKE N'%[^A-Z0-9_]%'
        THROW 50865, N'The characteristic name may hold only letters, digits and the underscore (SAP naming).', 1;
    IF @desc IS NULL
        THROW 50866, N'Give a description of the field.', 1;
    IF LEN(@desc) > 400 THROW 50866, N'The description has at most 400 characters.', 1;
    IF LEN(@unit_t) > 20 THROW 50866, N'The unit of measure has at most 20 characters.', 1;
    IF LEN(@notes_t) > 1000 THROW 50866, N'The notes have at most 1000 characters.', 1;
    IF LEN(@sample_t) > 400 THROW 50866, N'The sample data has at most 400 characters.', 1;
    IF @dt IS NULL OR @dt NOT IN (N'CHAR', N'NUM', N'DATE')
        THROW 50867, N'The data type must be Text, Number or Date.', 1;
    IF @it IS NULL OR @it NOT IN (N'FREE', N'DROPDOWN')
        THROW 50868, N'The input type must be free entry or drop-down.', 1;
    IF @rq IS NULL OR @rq NOT IN (N'REQUIRED', N'OPTIONAL', N'CONDITIONAL')
        THROW 50869, N'The requirement must be Required, Optional or Conditional.', 1;
    IF @just IS NULL
        THROW 50870, N'Say why the field is needed (justification).', 1;
    IF LEN(@just) > 1000 THROW 50866, N'The justification has at most 1000 characters.', 1;

    /* ---- 3 classes (D-124) ------------------------------------------------------------------------------------------ */
    IF @classes_json IS NULL OR ISJSON(@classes_json) = 0 OR LEFT(LTRIM(@classes_json), 1) <> N'['
        THROW 50871, N'The classes are missing or not a valid list.', 1;
    DECLARE @cls TABLE (class_code nvarchar(400) NOT NULL PRIMARY KEY);
    INSERT INTO @cls (class_code)
    SELECT DISTINCT UPPER(LTRIM(RTRIM(j.value)))
    FROM OPENJSON(@classes_json) AS j
    WHERE j.type = 1 AND NULLIF(LTRIM(RTRIM(j.value)), N'') IS NOT NULL;
    IF NOT EXISTS (SELECT 1 FROM @cls)
        THROW 50871, N'Pick at least one class the field applies to.', 1;
    SELECT TOP (1) @msg = N'Class ' + LEFT(c.class_code, 40) + N' is longer than 18 characters (SAP).' FROM @cls AS c WHERE LEN(c.class_code) > 18;
    IF @msg IS NOT NULL THROW 50872, @msg, 1;
    DECLARE @missing_cls nvarchar(400), @missing_n int;
    SELECT @missing_n = COUNT(*), @missing_cls = MIN(c.class_code)
    FROM @cls AS c
    WHERE NOT EXISTS (SELECT 1 FROM app.fn_characteristic_class_list(@obj) AS l WHERE l.class_code = c.class_code);
    IF @missing_n > 0
    BEGIN
        SET @msg = N'Class ' + @missing_cls + N' is not in SAP''s class list for ' + CASE @obj WHEN N'FLOC' THEN N'functional locations' ELSE N'equipment' END
                 + CASE WHEN @missing_n > 1 THEN N' (and ' + CAST(@missing_n - 1 AS nvarchar(10)) + N' more)' ELSE N'' END
                 + N'. Only listed classes can be requested until the full class list is available.';
        THROW 50873, @msg, 1;
    END

    /* ---- 4 allowed values -------------------------------------------------------------------------------------------- */
    DECLARE @vals TABLE (seq smallint NOT NULL PRIMARY KEY, allowed_value nvarchar(max) NOT NULL);
    IF NULLIF(LTRIM(RTRIM(@values_json)), N'') IS NOT NULL
    BEGIN
        IF ISJSON(@values_json) = 0 OR LEFT(LTRIM(@values_json), 1) <> N'['
            THROW 50875, N'The allowed values are not a valid list.', 1;
        INSERT INTO @vals (seq, allowed_value)
        SELECT CAST(ROW_NUMBER() OVER (ORDER BY CAST(j.[key] AS int)) AS smallint), LTRIM(RTRIM(j.value))
        FROM OPENJSON(@values_json) AS j
        WHERE NULLIF(LTRIM(RTRIM(j.value)), N'') IS NOT NULL;
    END
    IF @it = N'DROPDOWN' AND NOT EXISTS (SELECT 1 FROM @vals)
        THROW 50874, N'A drop-down needs at least one allowed value.', 1;
    IF @it = N'FREE' AND EXISTS (SELECT 1 FROM @vals)
        THROW 50874, N'Only a drop-down has allowed values: remove them, or choose drop-down.', 1;
    SELECT TOP (1) @msg = N'The allowed value "' + LEFT(v.allowed_value, 40) + N'..." is longer than 70 characters (SAP).' FROM @vals AS v WHERE LEN(v.allowed_value) > 70;
    IF @msg IS NOT NULL THROW 50875, @msg, 1;
    SELECT TOP (1) @msg = N'The allowed value "' + MIN(v.allowed_value) + N'" is listed twice.' FROM @vals AS v GROUP BY UPPER(v.allowed_value) HAVING COUNT(*) > 1;
    IF @msg IS NOT NULL THROW 50875, @msg, 1;

    /* ---- 5 does it already exist? (D-127) ---------------------------------------------------------------------------- */
    DECLARE @name30 nvarchar(30) = @name;
    IF EXISTS (SELECT 1 FROM app.fn_characteristic_matches(@name30, @request_id) AS m WHERE m.is_blocking = 1 AND m.source = N'SAP')
    BEGIN
        SET @msg = @name + N' already exists in SAP as a characteristic. Use it instead of requesting a new one.';
        THROW 50876, @msg, 1;
    END
    IF EXISTS (SELECT 1 FROM app.fn_characteristic_matches(@name30, @request_id) AS m WHERE m.is_blocking = 1 AND m.source = N'ATLAS')
    BEGIN
        SET @msg = @name + N' is already an ATLAS attribute.';
        THROW 50877, @msg, 1;
    END
    DECLARE @dup_ref nvarchar(12), @dup_status nvarchar(24);
    SELECT TOP (1) @dup_ref = m.request_ref, @dup_status = m.request_status
    FROM app.fn_characteristic_matches(@name30, @request_id) AS m
    WHERE m.is_blocking = 1 AND m.source = N'REQUEST'
    ORDER BY m.request_id;
    IF @dup_ref IS NOT NULL
    BEGIN
        SET @msg = @name + N' is already requested in ' + @dup_ref + N' (status: ' + @dup_status + N'). Open that request instead.';
        THROW 50878, @msg, 1;
    END

    /* ---- 6 write ---------------------------------------------------------------------------------------------------- */
    DECLARE @why nvarchar(400) = CASE WHEN LEN(@just) > 400 THEN LEFT(@just, 399) + N'…' ELSE @just END;
    DECLARE @label nvarchar(100) = N'New field ' + @name;
    DECLARE @grp nvarchar(64) = N'ADMINS';
    DECLARE @pc nvarchar(40) = N'ALL ORCM';   -- D-129: a new field has no profit centre; the required column says it applies to all of ORCM
    DECLARE @key char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(N'NEW_CHARACTERISTIC', NCHAR(31), @name)), 2);
    DECLARE @previous nvarchar(max) = NULL;
    IF @request_id IS NOT NULL
        SET @previous =
            (SELECT c.object_type, c.proposed_name, c.description, c.data_type, c.input_type, c.unit, c.requirement,
                    c.justification, c.notes, c.sample_data,
                    JSON_QUERY(ISNULL((SELECT N'[' + STRING_AGG(N'"' + STRING_ESCAPE(k.class_code, 'json') + N'"', N',') WITHIN GROUP (ORDER BY k.class_code) + N']'
                                       FROM app.characteristic_request_class AS k WHERE k.characteristic_request_id = c.characteristic_request_id), N'[]')) AS classes,
                    JSON_QUERY(ISNULL((SELECT N'[' + STRING_AGG(N'"' + STRING_ESCAPE(v.allowed_value, 'json') + N'"', N',') WITHIN GROUP (ORDER BY v.seq) + N']'
                                       FROM app.characteristic_request_value AS v WHERE v.characteristic_request_id = c.characteristic_request_id), N'[]')) AS allowed_values
             FROM app.characteristic_request AS c WHERE c.characteristic_request_id = @crid
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @details nvarchar(max) =
        (SELECT N'NEW_CHARACTERISTIC' AS source_type, @obj AS object_type, @name AS proposed_name, @dt AS data_type, @it AS input_type,
                @rq AS requirement, (SELECT COUNT(*) FROM @cls) AS class_count, (SELECT COUNT(*) FROM @vals) AS value_count,
                JSON_QUERY(@previous) AS previous_definition
         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @id bigint = @request_id, @ref nvarchar(12), @status_to nvarchar(24) = N'PENDING_RESPONSIBLE';
    DECLARE @event nvarchar(24) = CASE WHEN @request_id IS NULL THEN N'CREATED' ELSE N'RESUBMITTED' END;
    DECLARE @event_id bigint, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000);
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION cr_submit;

        IF @request_id IS NULL
        BEGIN
            INSERT INTO app.change_request
                (entity_type, atlas_entity_id, equipment_number, functional_location, profit_center_name, class_code, request_action,
                 target_table, column_name, class_name, characteristic_name, change_action, field_code, target_label,
                 source_type, old_value, new_value, reason, note, requested_by, request_status, responsible_group, accountable_group,
                 route_id, deduplication_key)
            VALUES
                (@obj, NULL, NULL, NULL, @pc, NULL, N'CREATE',
                 NULL, NULL, NULL, NULL, NULL, NULL, @label,
                 N'NEW_CHARACTERISTIC', NULL, @name, @why, NULL, @by, @status_to, @grp, @grp,
                 NULL, @key);
            SET @id = SCOPE_IDENTITY();
            INSERT INTO app.characteristic_request
                (request_id, object_type, field_kind, proposed_name, description, data_type, input_type, unit, requirement,
                 justification, notes, sample_data)
            VALUES
                (@id, @obj, N'CHARACTERISTIC', @name, @desc, @dt, @it, @unit_t, @rq, @just, @notes_t, @sample_t);
            SET @crid = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            UPDATE app.change_request
            SET entity_type = @obj, target_label = @label, new_value = @name, reason = @why, request_status = @status_to,
                responsible_group = @grp, accountable_group = @grp, route_id = NULL, deduplication_key = @key,
                return_recipient_type = NULL, return_recipient = NULL, updated_at_utc = SYSUTCDATETIME()
            WHERE request_id = @request_id AND request_status = N'RETURNED' AND row_version = @rowver;
            IF @@ROWCOUNT <> 1
                THROW 50879, N'Somebody else changed this request at the same moment: reload it and try again.', 1;
            DELETE FROM app.characteristic_request_class WHERE characteristic_request_id = @crid;
            DELETE FROM app.characteristic_request_value WHERE characteristic_request_id = @crid;
            UPDATE app.characteristic_request
            SET object_type = @obj, proposed_name = @name, description = @desc, data_type = @dt, input_type = @it, unit = @unit_t,
                requirement = @rq, justification = @just, notes = @notes_t, sample_data = @sample_t
            WHERE characteristic_request_id = @crid;
        END
        SET @ref = (SELECT c.request_ref FROM app.change_request AS c WHERE c.request_id = @id);

        INSERT INTO app.characteristic_request_class (characteristic_request_id, class_code)
        SELECT @crid, c.class_code FROM @cls AS c;
        INSERT INTO app.characteristic_request_value (characteristic_request_id, seq, allowed_value)
        SELECT @crid, v.seq, v.allowed_value FROM @vals AS v;

        INSERT INTO app.change_request_event
            (request_id, event_type, approval_stage, actor, actor_group, comments, status_from, status_to, event_details_json)
        VALUES
            (@id, @event, NULL, @by, NULL, NULL, @old_status, @status_to, @details);
        SET @event_id = SCOPE_IDENTITY();
        SET @ek = CASE WHEN @request_id IS NULL THEN N'CREATED' ELSE N'E' + CAST(@event_id AS nvarchar(20)) END;

        SET @t = N'Request ' + @ref + N' needs your approval' + CASE WHEN @request_id IS NULL THEN N'' ELSE N' again' END;
        SET @b = LEFT(@ref + N': new field ' + @name + N' for ' + CASE @obj WHEN N'FLOC' THEN N'functional locations' ELSE N'equipment' END
                      + N'. Reason: ' + @why, 1000);
        DECLARE @topic nvarchar(30) = N'REQUEST_PENDING_RESPONSIBLE';
        EXEC app.usp_notification_enqueue @topic = @topic, @request_id = @id, @event_key = @ek,
                                          @title = @t, @body = @b, @recipient_group = @grp;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION cr_submit;
        THROW;
    END CATCH;

    SELECT @o_request_id = @id, @o_request_ref = @ref, @o_outcome = @event;
    IF @emit_result = 1
        SELECT @o_request_id AS request_id, @o_request_ref AS request_ref, @o_outcome AS outcome;
END
