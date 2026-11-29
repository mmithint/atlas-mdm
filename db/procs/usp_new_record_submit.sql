/* =====================================================================
   app.usp_new_record_submit    APP-7b New heater request: submit, and resubmit after a return (PLAN_3.0/11 section 9
                                NEW-01 to NEW-06; 03 section 4.7; decisions D-43, D-85, D-113 to D-120; 09 sections 5.4, 12.7)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_new_record.sql

   Input
     @submitted_by          the caller's e-mail (resolved by the function from the token)
     @parent_atlas_floc_id  the parent FLOC (Field view: the location picked in the visit, FV-04; desktop: the FLOC picker)
     @values_json           [{"field_code", "value"}], field codes of app.fn_new_record_fields; a blank value = not given
     @reason                why the heater is requested (default: "New heater missing from SAP")
     @submission_id         the visit id the browser makes once per form (photos are registered against it, D-110). When
                            given, an app.field_submission row NEW_EQUIPMENT is written with the request id (D-120;
                            the desktop form makes one too, so its photos use the same path), and sending the same id again
                            returns the request already made (a retry after a lost answer) instead of a second request
     @search_mode, @business_unit, @sub_asset, @facility, @well, @latitude, @longitude, @device_entry_utc, @form_version
                            the visit's facts (Field view only; NULL on the desktop)
     @request_id            resubmit THIS returned new-heater request (D-118): its values are replaced and it is routed again

   What it does (a refusal is a THROW, nothing is written)
     1  who: registered, may submit (50801); a resubmit: the request is NEW_RECORD and RETURNED (50802) and the person may
        pick it up (app.fn_return_rights, 50803)
     2  the parent FLOC exists in SAP (functional_location_id NOT NULL; not deleted; 50804) and has a profit centre (50805)
     3  the values: known fields (50810), each once (50811), the entry checks of app.fn_new_record_problem (50812, the field's
        label in front); required to submit: the class and the description, and the P&ID tag or the Tech ID (50813; NEW-03)
     4  no duplicate (D-116): equipment in gold on the same FLOC with the same Tech ID or P&ID tag (50814), or an open
        new-heater request on the same FLOC with the same Tech ID or P&ID tag (50815; the message names it)
     5  pre-fill of "Details for SAP" not given (D-113, D-117): from the parent FLOC maintenance plant, planning plant,
        planner group, cost centre; from ref.class_header_default (app.vw_ref_class_header_default) category and object type.
        A pre-filled value that the entry checks refuse is left out (an approver fills it). The parent FLOC is stored as
        H:equipment.functional_location (handoff section 9: SET functional_location, on create only)
     6  route (D-118): app.usp_route_resolve EQUIPMENT, CREATE, the FLOC's profit centre and the class
     7  ONE transaction (its own, or a savepoint in a caller's): app.change_request (source NEW_RECORD, request_action CREATE,
        change_action CREATE_EQUIPMENT, target_table equipment, no ATLAS id, functional_location = the parent FLOC,
        class_code = the class, new_value = the P&ID tag or else the Tech ID, DA-54), its app.new_record_value rows, the
        event (CREATED; RESUBMITTED on a resubmit), the visit row, and the notification to the responsible group
   Output parameters: request id, reference, responsible and accountable group, outcome (CREATED, RESUBMITTED, EXISTING:
   the same visit id sent again). @emit_result = 1: the same as one row. Never call it from INSERT ... EXEC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_submit
    @submitted_by          nvarchar(256),
    @parent_atlas_floc_id  int,
    @values_json           nvarchar(max),
    @reason                nvarchar(400)  = NULL,
    @comment               nvarchar(1000) = NULL,
    @submission_id         uniqueidentifier = NULL,
    @search_mode           nvarchar(20)   = NULL,
    @business_unit         nvarchar(100)  = NULL,
    @sub_asset             nvarchar(100)  = NULL,
    @facility              nvarchar(100)  = NULL,
    @well                  nvarchar(100)  = NULL,
    @latitude              decimal(9,6)   = NULL,
    @longitude             decimal(9,6)   = NULL,
    @device_entry_utc      datetime2(3)   = NULL,
    @form_version          nvarchar(20)   = NULL,
    @request_id            bigint         = NULL,
    @emit_result           bit            = 1,
    @o_request_id          bigint         = NULL OUTPUT,
    @o_request_ref         nvarchar(12)   = NULL OUTPUT,
    @o_outcome             nvarchar(24)   = NULL OUTPUT,
    @o_responsible_group   nvarchar(64)   = NULL OUTPUT,
    @o_accountable_group   nvarchar(64)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg nvarchar(2048);
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@submitted_by)));
    DECLARE @why nvarchar(400) = ISNULL(NULLIF(LTRIM(RTRIM(@reason)), N''), N'New heater missing from SAP');
    DECLARE @cmt nvarchar(1000) = NULLIF(LTRIM(RTRIM(@comment)), N'');

    /* ---- 1 who ------------------------------------------------------------------------------------------------------ */
    DECLARE @reg bit = 0, @can bit = 0;
    SELECT @reg = u.is_registered, @can = u.can_submit_requests FROM app.fn_requester_rights(@by) AS u;
    IF ISNULL(@reg, 0) = 0 OR ISNULL(@can, 0) = 0
        THROW 50801, N'You are not registered, or your roles do not allow you to send change requests.', 1;

    -- the same visit sent again: the request already made (never a second one)
    IF @submission_id IS NOT NULL AND @request_id IS NULL
       AND EXISTS (SELECT 1 FROM app.field_submission AS s WHERE s.submission_id = @submission_id)
    BEGIN
        DECLARE @prev bigint, @owner nvarchar(256);
        SELECT @prev = s.request_id, @owner = LOWER(s.submitted_by) FROM app.field_submission AS s WHERE s.submission_id = @submission_id;
        IF @owner <> @by OR @prev IS NULL
            THROW 50806, N'That form id is already used by another visit.', 1;
        SELECT @o_request_id = r.request_id, @o_request_ref = r.request_ref, @o_responsible_group = r.responsible_group,
               @o_accountable_group = r.accountable_group, @o_outcome = N'EXISTING'
        FROM app.change_request AS r WHERE r.request_id = @prev;
        IF @emit_result = 1
            SELECT @o_request_id AS request_id, @o_request_ref AS request_ref, @o_outcome AS outcome,
                   @o_responsible_group AS responsible_group, @o_accountable_group AS accountable_group;
        RETURN;
    END

    DECLARE @old_status nvarchar(24) = NULL, @rowver binary(8) = NULL;
    IF @request_id IS NOT NULL
    BEGIN
        SELECT @old_status = r.request_status, @rowver = r.row_version
        FROM app.change_request AS r WHERE r.request_id = @request_id AND r.source_type = N'NEW_RECORD';
        IF @old_status IS NULL OR @old_status <> N'RETURNED'
            THROW 50802, N'Only a returned new heater request can be sent again from this form.', 1;
        IF NOT EXISTS (SELECT 1 FROM app.fn_return_rights(@request_id, @by) AS rr WHERE rr.can_resubmit = 1)
            THROW 50803, N'Only the person or group the request is held by may send it again.', 1;
    END

    /* ---- 2 the parent FLOC ------------------------------------------------------------------------------------------ */
    DECLARE @floc nvarchar(40), @pc nvarchar(40), @in_sap bit = 0, @deleted bit = 0;
    DECLARE @f_mplant nvarchar(4), @f_pplant nvarchar(4), @f_pgroup nvarchar(3), @f_cc bigint;
    SELECT @floc = f.functional_location, @pc = NULLIF(f.profit_center_name, N''),
           @in_sap = CASE WHEN f.functional_location_id IS NOT NULL THEN 1 ELSE 0 END, @deleted = ISNULL(f.is_deleted, 0),
           @f_mplant = f.maintenance_plant, @f_pplant = f.planning_plant, @f_pgroup = f.planner_group, @f_cc = f.cost_center
    FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @parent_atlas_floc_id;
    IF @floc IS NULL OR @in_sap = 0 OR @deleted = 1
        THROW 50804, N'The parent location must be a functional location that exists in SAP (a new FLOC cannot be requested here).', 1;
    IF @pc IS NULL
        THROW 50805, N'The parent location has no profit centre, so the request cannot be routed.', 1;

    /* ---- 3 the values ----------------------------------------------------------------------------------------------- */
    IF @values_json IS NULL OR ISJSON(@values_json) = 0
        THROW 50810, N'The values are missing or not valid JSON.', 1;
    DECLARE @v TABLE
    (
        field_code nvarchar(64) NOT NULL, value nvarchar(400) NOT NULL, label nvarchar(100) NULL, known bit NOT NULL DEFAULT 0,
        parent_field nvarchar(64) NULL, parent_value nvarchar(400) NULL, prefilled bit NOT NULL DEFAULT 0
    );
    INSERT INTO @v (field_code, value)
    SELECT CASE WHEN LEFT(LTRIM(j.field_code), 2) = N'H:' THEN LTRIM(RTRIM(j.field_code)) ELSE UPPER(LTRIM(RTRIM(j.field_code))) END,
           LTRIM(RTRIM(j.value))
    FROM OPENJSON(@values_json) WITH (field_code nvarchar(64) '$.field_code', value nvarchar(400) '$.value') AS j
    WHERE NULLIF(LTRIM(RTRIM(j.value)), N'') IS NOT NULL AND j.field_code IS NOT NULL;

    UPDATE v SET v.known = 1, v.label = f.label, v.parent_field = f.parent_field_code
    FROM @v AS v JOIN app.fn_new_record_fields() AS f ON f.field_code = v.field_code;
    SELECT TOP (1) @msg = N'"' + LEFT(v.field_code, 64) + N'" is not a field of the new heater form.' FROM @v AS v WHERE v.known = 0;
    IF @msg IS NOT NULL THROW 50810, @msg, 1;
    SELECT TOP (1) @msg = v.label + N' is sent twice.' FROM @v AS v GROUP BY v.field_code, v.label HAVING COUNT(*) > 1;
    IF @msg IS NOT NULL THROW 50811, @msg, 1;
    UPDATE v SET v.parent_value = x.value FROM @v AS v JOIN @v AS x ON x.field_code = v.parent_field;
    SELECT TOP (1) @msg = p.problem + N'.'
    FROM @v AS v
    CROSS APPLY app.fn_new_record_problem(v.field_code, v.value, v.parent_value) AS p
    WHERE p.problem IS NOT NULL;
    IF @msg IS NOT NULL THROW 50812, @msg, 1;

    DECLARE @cls nvarchar(20) = (SELECT TOP (1) v.value FROM @v AS v WHERE v.field_code = N'EQUIP_CLASS');
    DECLARE @pid nvarchar(60) = (SELECT TOP (1) v.value FROM @v AS v WHERE v.field_code = N'PID_TAG');
    DECLARE @tech nvarchar(25) = (SELECT TOP (1) v.value FROM @v AS v WHERE v.field_code = N'EQUIPMENT_TAG_NUMBER');
    IF @cls IS NULL OR NOT EXISTS (SELECT 1 FROM @v AS v WHERE v.field_code = N'EQUIPMENT_DESCRIPTION') OR (@pid IS NULL AND @tech IS NULL)
        THROW 50813, N'A new heater needs its equipment class, a description, and the P&ID tag or the Tech ID.', 1;

    /* ---- 4 no duplicate (D-116) ------------------------------------------------------------------------------------- */
    DECLARE @dup_eq bigint = NULL, @dup_eq_id int = NULL;
    SELECT TOP (1) @dup_eq_id = e.atlas_equipment_id, @dup_eq = e.equipment_number
    FROM app.vw_gold_equipment AS e
    WHERE e.atlas_floc_id = @parent_atlas_floc_id
      AND (   (@tech IS NOT NULL AND e.equipment_tag_number = @tech)
           OR (@pid IS NOT NULL AND EXISTS (SELECT 1 FROM app.vw_equipment_attribute AS a
                                            WHERE a.atlas_equipment_id = e.atlas_equipment_id AND a.attribute_code = N'PID_TAG' AND a.attribute_value = @pid)));
    IF @dup_eq_id IS NOT NULL
    BEGIN
        SET @msg = N'This heater already exists at ' + @floc + N': equipment ' + ISNULL(CAST(@dup_eq AS nvarchar(20)), N'ATLAS ' + CAST(@dup_eq_id AS nvarchar(12)))
                 + N' has the same ' + CASE WHEN @tech IS NOT NULL THEN N'Tech ID or P&ID tag' ELSE N'P&ID tag' END + N'. Open it instead.';
        THROW 50814, @msg, 1;
    END
    DECLARE @dup_ref nvarchar(12) = NULL, @dup_status nvarchar(24) = NULL;
    SELECT TOP (1) @dup_ref = r.request_ref, @dup_status = r.request_status
    FROM app.change_request AS r
    WHERE r.source_type = N'NEW_RECORD' AND r.functional_location = @floc
      AND (@request_id IS NULL OR r.request_id <> @request_id)
      AND r.request_status NOT IN (N'REJECTED', N'CANCELLED', N'STALE', N'SUPERSEDED', N'SAP_VERIFIED', N'ATLAS_ONLY', N'SAP_MISMATCH', N'SAP_REJECTED')
      AND (   (@tech IS NOT NULL AND EXISTS (SELECT 1 FROM app.new_record_value AS x WHERE x.request_id = r.request_id AND x.field_code = N'EQUIPMENT_TAG_NUMBER' AND x.value = @tech))
           OR (@pid IS NOT NULL AND EXISTS (SELECT 1 FROM app.new_record_value AS x WHERE x.request_id = r.request_id AND x.field_code = N'PID_TAG' AND x.value = @pid)))
    ORDER BY r.request_id;
    IF @dup_ref IS NOT NULL
    BEGIN
        SET @msg = N'This heater is already requested in ' + @dup_ref + N' (status: ' + @dup_status + N'). Open that request instead.';
        THROW 50815, @msg, 1;
    END

    /* ---- 5 pre-fill (D-113, D-117) and the parent FLOC ------------------------------------------------------------- */
    DECLARE @cat nvarchar(1), @otype nvarchar(10);
    SELECT @cat = d.category_code, @otype = d.object_type FROM app.vw_ref_class_header_default AS d WHERE d.equip_class = @cls;
    INSERT INTO @v (field_code, value, known, prefilled)
    SELECT f.field_code, x.value, 1, 1
    FROM app.fn_new_record_fields() AS f
    CROSS APPLY (SELECT CAST(CASE f.column_name WHEN N'maintenance_plant' THEN @f_mplant WHEN N'planning_plant' THEN @f_pplant
                                                WHEN N'planner_group' THEN @f_pgroup WHEN N'cost_center' THEN CAST(@f_cc AS nvarchar(20))
                                                WHEN N'category_code' THEN @cat WHEN N'object_type' THEN @otype END AS nvarchar(400)) AS value) AS x
    WHERE f.prefill_source IS NOT NULL AND NULLIF(LTRIM(RTRIM(x.value)), N'') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM @v AS v WHERE v.field_code = f.field_code);
    -- a pre-filled value the entry checks refuse is left for the approver (never a refusal of the person's submit)
    UPDATE v SET v.parent_field = f.parent_field_code
    FROM @v AS v JOIN app.fn_new_record_fields() AS f ON f.field_code = v.field_code WHERE v.prefilled = 1;
    UPDATE v SET v.parent_value = x.value FROM @v AS v JOIN @v AS x ON x.field_code = v.parent_field WHERE v.prefilled = 1;
    DELETE v
    FROM @v AS v
    CROSS APPLY app.fn_new_record_problem(v.field_code, v.value, v.parent_value) AS p
    WHERE v.prefilled = 1 AND p.problem IS NOT NULL;
    INSERT INTO @v (field_code, value, known) VALUES (N'H:equipment.functional_location', @floc, 1);

    /* ---- 6 route (D-118) -------------------------------------------------------------------------------------------- */
    DECLARE @route TABLE
    (
        route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL,
        responsible_group nvarchar(64) NULL, accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL
    );
    DECLARE @eqt nvarchar(10) = N'EQUIPMENT', @create nvarchar(10) = N'CREATE';
    INSERT INTO @route (route_id, route_used, responsible_role, responsible_group, accountable_role, accountable_group)
    EXEC app.usp_route_resolve @entity_type = @eqt, @request_action = @create, @profit_center_name = @pc, @class_code = @cls;
    DECLARE @route_id int, @route_used nvarchar(12), @rg nvarchar(64), @ag nvarchar(64);
    SELECT TOP (1) @route_id = r.route_id, @route_used = r.route_used, @rg = ISNULL(r.responsible_group, N'UNROUTED'),
           @ag = ISNULL(r.accountable_group, N'UNROUTED')
    FROM @route AS r;
    SELECT @rg = ISNULL(@rg, N'UNROUTED'), @ag = ISNULL(@ag, N'UNROUTED');

    /* ---- 7 write ---------------------------------------------------------------------------------------------------- */
    DECLARE @newv nvarchar(400) = ISNULL(@pid, @tech);
    DECLARE @key char(64) = CONVERT(char(64), HASHBYTES('SHA2_256',
        CONCAT(N'NEW_RECORD', NCHAR(31), CAST(@parent_atlas_floc_id AS nvarchar(12)), NCHAR(31), UPPER(ISNULL(@pid, N'')), NCHAR(31), UPPER(ISNULL(@tech, N'')))), 2);
    DECLARE @label nvarchar(100) = N'New equipment';
    DECLARE @details nvarchar(max) =
        (SELECT N'NEW_RECORD' AS source_type, @parent_atlas_floc_id AS parent_atlas_floc_id, @floc AS functional_location,
                @cls AS equip_class, @pid AS pid_tag, @tech AS tech_id, @route_used AS route_used,
                CAST(@submission_id AS nvarchar(36)) AS submission_id,
                (SELECT v.field_code FROM @v AS v WHERE v.prefilled = 1 FOR JSON PATH) AS prefilled_fields
         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @id bigint = @request_id, @ref nvarchar(12), @status_to nvarchar(24) = N'PENDING_RESPONSIBLE';
    DECLARE @event nvarchar(24) = CASE WHEN @request_id IS NULL THEN N'CREATED' ELSE N'RESUBMITTED' END;
    DECLARE @event_id bigint, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000);
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION nr_submit;

        IF @request_id IS NULL
        BEGIN
            INSERT INTO app.change_request
                (entity_type, atlas_entity_id, equipment_number, functional_location, profit_center_name, class_code, request_action,
                 target_table, column_name, class_name, characteristic_name, change_action, field_code, target_label,
                 source_type, old_value, new_value, reason, note, requested_by, request_status, responsible_group, accountable_group,
                 route_id, deduplication_key)
            VALUES
                (N'EQUIPMENT', NULL, NULL, @floc, @pc, @cls, N'CREATE',
                 N'equipment', NULL, NULL, NULL, N'CREATE_EQUIPMENT', NULL, @label,
                 N'NEW_RECORD', NULL, @newv, @why, NULL, @by, @status_to, @rg, @ag,
                 @route_id, @key);
            SET @id = SCOPE_IDENTITY();
        END
        ELSE
        BEGIN
            UPDATE app.change_request
            SET functional_location = @floc, profit_center_name = @pc, class_code = @cls, new_value = @newv, reason = @why,
                request_status = @status_to, responsible_group = @rg, accountable_group = @ag, route_id = @route_id,
                deduplication_key = @key, return_recipient_type = NULL, return_recipient = NULL, updated_at_utc = SYSUTCDATETIME()
            WHERE request_id = @request_id AND request_status = N'RETURNED' AND row_version = @rowver;
            IF @@ROWCOUNT <> 1
                THROW 50849, N'Somebody else changed this request at the same moment: reload it and try again.', 1;
            DELETE FROM app.new_record_value WHERE request_id = @request_id;
        END
        SET @ref = (SELECT c.request_ref FROM app.change_request AS c WHERE c.request_id = @id);

        INSERT INTO app.new_record_value (request_id, field_code, value, reason_code, updated_by, updated_at_utc)
        SELECT @id, v.field_code, v.value, NULL, @by, SYSUTCDATETIME() FROM @v AS v;

        INSERT INTO app.change_request_event
            (request_id, event_type, approval_stage, actor, actor_group, comments, status_from, status_to, event_details_json)
        VALUES
            (@id, @event, NULL, @by, NULL, @cmt, @old_status, @status_to, @details);
        SET @event_id = SCOPE_IDENTITY();
        SET @ek = CASE WHEN @request_id IS NULL THEN N'CREATED' ELSE N'E' + CAST(@event_id AS nvarchar(20)) END;

        IF @submission_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.field_submission AS s WHERE s.submission_id = @submission_id)
            INSERT INTO app.field_submission
                (submission_id, submission_kind, atlas_equipment_id, request_id, on_site_verified, existing_equipment, business_unit,
                 sub_asset, facility, well, final_parent_location, facility_or_well, latitude, longitude, form_version,
                 device_entry_utc, submitted_by, submitted_at_utc, search_mode, final_parent_atlas_floc_id)
            VALUES
                (@submission_id, N'NEW_EQUIPMENT', NULL, @id, CASE WHEN @search_mode IS NOT NULL THEN N'YES' END, N'NOT_FOUND',
                 NULLIF(LTRIM(RTRIM(@business_unit)), N''), NULLIF(LTRIM(RTRIM(@sub_asset)), N''), NULLIF(LTRIM(RTRIM(@facility)), N''),
                 NULLIF(LTRIM(RTRIM(@well)), N''), @floc,
                 CASE WHEN @search_mode LIKE N'%WELL' THEN N'WELL' WHEN @search_mode IS NOT NULL THEN N'FACILITY' END,
                 @latitude, @longitude, ISNULL(@form_version, CASE WHEN @search_mode IS NULL THEN N'NH-DESKTOP-1' ELSE N'FV-1' END),
                 @device_entry_utc, @by, SYSUTCDATETIME(),
                 CASE WHEN UPPER(@search_mode) IN (N'MANUAL_FACILITY', N'MANUAL_WELL', N'GEO_FACILITY', N'GEO_WELL') THEN UPPER(@search_mode) END,
                 @parent_atlas_floc_id);

        SET @t = N'Request ' + @ref + N' needs your approval' + CASE WHEN @request_id IS NULL THEN N'' ELSE N' again' END;
        SET @b = LEFT(@ref + N': new equipment ' + ISNULL(@newv, N'') + N' (class ' + @cls + N') at ' + @floc + N'. Reason: ' + @why, 1000);
        DECLARE @topic nvarchar(30) = N'REQUEST_PENDING_RESPONSIBLE';
        EXEC app.usp_notification_enqueue @topic = @topic, @request_id = @id, @event_key = @ek,
                                          @title = @t, @body = @b, @recipient_group = @rg;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION nr_submit;
        THROW;
    END CATCH;

    SELECT @o_request_id = @id, @o_request_ref = @ref, @o_outcome = CASE WHEN @request_id IS NULL THEN N'CREATED' ELSE N'RESUBMITTED' END,
           @o_responsible_group = @rg, @o_accountable_group = @ag;
    IF @emit_result = 1
        SELECT @o_request_id AS request_id, @o_request_ref AS request_ref, @o_outcome AS outcome,
               @o_responsible_group AS responsible_group, @o_accountable_group AS accountable_group;
END
