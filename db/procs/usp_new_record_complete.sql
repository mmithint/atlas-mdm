/* =====================================================================
   app.usp_new_record_complete  APP-7b: an approver fills or corrects "Details for SAP" on the request page (NEW-05,
                                NEW-07; decision D-119)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_new_record.sql

   Input: @actor_email, @request_id, @values_json [{"field_code", "value"}] (a blank value clears the field),
   @expected_status (the status the screen showed), @comment.
   Rules (a refusal is a THROW; nothing is written):
     50831 the actor is not a person                    50832 no such new heater request
     50833 not pending at a stage (only PENDING_RESPONSIBLE and PENDING_ACCOUNTABLE; never after the final approval)
     50834 the screen is out of date (@expected_status)
     50835 not a registered member of the current stage's group, and not an admin (app.fn_stage_eligibility)
     50836 a field that may not be changed here: only "Details for SAP" (section SAP) and the required-before-final fields
           that are not identity fields; class, description, P&ID tag, Tech ID and parent FLOC change only by Return and
           resubmit (D-118)
     50837 the entry checks (app.fn_new_record_problem), with the field's label        50838 JSON not valid, or a field twice
   Writes, in one transaction: the changed app.new_record_value rows (insert, update, or delete for a cleared value), ONE
   event VALUE_PROVIDED with the stage, the actor's group and the list of {field_code, label, old_value, new_value}; the
   request's updated_at_utc. Nothing changed: no event. The status does not change.
   Output: one row (request_id, request_ref, changed_count, missing_count) when @emit_result = 1.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_complete
    @actor_email     nvarchar(256),
    @request_id      bigint,
    @values_json     nvarchar(max),
    @expected_status nvarchar(24)   = NULL,
    @comment         nvarchar(1000) = NULL,
    @emit_result     bit            = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg nvarchar(2048);
    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF @actor IS NULL OR CHARINDEX(N'@', @actor) < 2 OR LEFT(@actor, 7) = N'system:'
        THROW 50831, N'Only a person can complete the details.', 1;

    DECLARE @status nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @pc nvarchar(40), @ref nvarchar(12);
    SELECT @status = r.request_status, @rg = r.responsible_group, @ag = r.accountable_group, @pc = r.profit_center_name, @ref = r.request_ref
    FROM app.change_request AS r WHERE r.request_id = @request_id AND r.source_type = N'NEW_RECORD';
    IF @status IS NULL
        THROW 50832, N'That new heater request does not exist.', 1;
    IF @status NOT IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE')
    BEGIN
        SET @msg = N'The request is ' + @status + N'; "Details for SAP" can be changed only while it waits for an approval.';
        THROW 50833, @msg, 1;
    END
    IF @expected_status IS NOT NULL AND @expected_status <> @status
    BEGIN
        SET @msg = N'The request is now ' + @status + N', not ' + @expected_status + N': reload it.';
        THROW 50834, @msg, 1;
    END
    DECLARE @stage nvarchar(12) = CASE WHEN @status = N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE' ELSE N'ACCOUNTABLE' END;
    DECLARE @grp nvarchar(64) = CASE WHEN @stage = N'RESPONSIBLE' THEN @rg ELSE @ag END;
    DECLARE @is_member bit = 0, @is_admin bit = 0;
    SELECT @is_member = e.is_group_member, @is_admin = e.is_admin FROM app.fn_stage_eligibility(@actor, @stage, @grp, @pc) AS e;
    IF ISNULL(@is_admin, 0) = 0 AND ISNULL(@is_member, 0) = 0
    BEGIN
        SET @msg = N'Only a member of ' + ISNULL(@grp, N'the group of this stage') + N' (or an admin) can complete the details now.';
        THROW 50835, @msg, 1;
    END

    IF @values_json IS NULL OR ISJSON(@values_json) = 0
        THROW 50838, N'The values are missing or not valid JSON.', 1;
    DECLARE @v TABLE
    (
        field_code nvarchar(64) NOT NULL, value nvarchar(400) NULL, label nvarchar(100) NULL, section nvarchar(10) NULL,
        req_final bit NULL, parent_field nvarchar(64) NULL, parent_value nvarchar(400) NULL, old_value nvarchar(400) NULL
    );
    INSERT INTO @v (field_code, value)
    SELECT CASE WHEN LEFT(LTRIM(j.field_code), 2) = N'H:' THEN LTRIM(RTRIM(j.field_code)) ELSE UPPER(LTRIM(RTRIM(j.field_code))) END,
           NULLIF(LTRIM(RTRIM(j.value)), N'')
    FROM OPENJSON(@values_json) WITH (field_code nvarchar(64) '$.field_code', value nvarchar(400) '$.value') AS j
    WHERE j.field_code IS NOT NULL;
    IF EXISTS (SELECT 1 FROM @v GROUP BY field_code HAVING COUNT(*) > 1)
        THROW 50838, N'A field is sent twice.', 1;

    UPDATE v SET v.label = f.label, v.section = f.section, v.req_final = f.is_required_final, v.parent_field = f.parent_field_code
    FROM @v AS v JOIN app.fn_new_record_fields() AS f ON f.field_code = v.field_code;
    SELECT TOP (1) @msg = N'"' + ISNULL(v.label, LEFT(v.field_code, 64)) + N'" cannot be changed here: only "Details for SAP". The class, description, P&ID tag, Tech ID and location change by returning the request.'
    FROM @v AS v WHERE v.section IS NULL OR v.section = N'IDENTITY' OR (v.section <> N'SAP' AND ISNULL(v.req_final, 0) = 0);
    IF @msg IS NOT NULL THROW 50836, @msg, 1;

    -- the parent code: the value sent now, else the stored one
    UPDATE v SET v.parent_value = COALESCE(x.value, s.value)
    FROM @v AS v
    LEFT JOIN @v AS x ON x.field_code = v.parent_field
    LEFT JOIN app.new_record_value AS s ON s.request_id = @request_id AND s.field_code = v.parent_field
    WHERE v.parent_field IS NOT NULL;
    SELECT TOP (1) @msg = p.problem + N'.'
    FROM @v AS v CROSS APPLY app.fn_new_record_problem(v.field_code, v.value, v.parent_value) AS p
    WHERE v.value IS NOT NULL AND p.problem IS NOT NULL;
    IF @msg IS NOT NULL THROW 50837, @msg, 1;

    UPDATE v SET v.old_value = s.value
    FROM @v AS v JOIN app.new_record_value AS s ON s.request_id = @request_id AND s.field_code = v.field_code;
    DELETE FROM @v WHERE ISNULL(value, N'') COLLATE Latin1_General_BIN2 = ISNULL(old_value, N'') COLLATE Latin1_General_BIN2;
    DECLARE @changed int = (SELECT COUNT(*) FROM @v);

    IF @changed > 0
    BEGIN
        DECLARE @details nvarchar(max) =
            (SELECT N'DETAILS_FOR_SAP' AS kind, @stage AS stage,
                    (SELECT v.field_code, v.label, v.old_value, v.value AS new_value FROM @v AS v ORDER BY v.field_code FOR JSON PATH) AS changes
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
        BEGIN TRY
            IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION nr_complete;

            UPDATE app.change_request SET updated_at_utc = SYSUTCDATETIME()
            WHERE request_id = @request_id AND request_status = @status;
            IF @@ROWCOUNT <> 1
                THROW 50849, N'Somebody else changed this request at the same moment: reload it and try again.', 1;

            DELETE s FROM app.new_record_value AS s JOIN @v AS v ON v.field_code = s.field_code
            WHERE s.request_id = @request_id AND v.value IS NULL;
            UPDATE s SET s.value = v.value, s.updated_by = @actor, s.updated_at_utc = SYSUTCDATETIME()
            FROM app.new_record_value AS s JOIN @v AS v ON v.field_code = s.field_code
            WHERE s.request_id = @request_id AND v.value IS NOT NULL;
            INSERT INTO app.new_record_value (request_id, field_code, value, reason_code, updated_by, updated_at_utc)
            SELECT @request_id, v.field_code, v.value, NULL, @actor, SYSUTCDATETIME()
            FROM @v AS v
            WHERE v.value IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.new_record_value AS s WHERE s.request_id = @request_id AND s.field_code = v.field_code);

            INSERT INTO app.change_request_event
                (request_id, event_type, approval_stage, actor, actor_group, comments, status_from, status_to, event_details_json)
            VALUES
                (@request_id, N'VALUE_PROVIDED', @stage, @actor, CASE WHEN ISNULL(@is_member, 0) = 1 THEN @grp END,
                 NULLIF(LTRIM(RTRIM(@comment)), N''), @status, @status, @details);

            IF @own = 1 COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION nr_complete;
            THROW;
        END CATCH;
    END

    IF @emit_result = 1
        SELECT @request_id AS request_id, @ref AS request_ref, @changed AS changed_count,
               (SELECT COUNT(*) FROM app.fn_new_record_missing(@request_id)) AS missing_count;
END
