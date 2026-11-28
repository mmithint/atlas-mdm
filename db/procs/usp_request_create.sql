/* =====================================================================
   app.usp_request_create       APP-3; MIG-2 rewrite on targets. Contract: FINAL_PLAN_2.0/03 section 6.3 ("the only door
                                into the workflow"), 4.2 (targets, D-30); columns 09 section 4.1.
                                Tests: db/tests/t_request_targets.sql, t_request_lifecycle.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_request_targets, app.fn_value_check, app.fn_requester_rights, app.usp_route_resolve,
   app.usp_notification_enqueue, app.vw_gold_equipment / vw_gold_floc, app.vw_rules_business_rule.

   Every source (field user, desktop user, rule run, data-engineer import) creates a request here. The caller names
   the object by ATLAS id and the target by a TARGET CODE from app.fn_request_targets; the procedure stores the
   explicit target the gold build expects (target_table, column_name, class_name, characteristic_name, change_action).

   In order (a refusal is a THROW, nothing is written):
     1  who and what: source and requester agree (a person for FIELD / MANUAL; system:... for BUSINESS_RULE /
        CORRECTION_IMPORT); a person must be registered and may submit; a rule request names an existing rule
        version (app.vw_rules_business_rule)
     2  the object in gold (equipment or FLOC by ATLAS id): equipment number, FLOC, profit centre
     3  the target (F:, H:, C:, K:, or R:<class> = replace that class, MIG-9 / D-75): never the functional location
        (F-03); the code must be in the object's list now; a characteristic
        that two of the object's classes define needs the class in the code (50117); an admin-only target
        (ADMIN_ONLY_TARGETS) needs can_manage_admin from a person, except the field form's class corrections inside a
        field visit (@field_submission_id of the requester's own visit, source FIELD; APP-7a, D-108)
     4  the value: app.fn_value_check accepts it and it differs from the old value (the value the requester saw; when
        not given, the current golden value). Only a rule may leave the new value empty: the request is then
        NEEDS_VALUE, held by the rule's resolution group (handoff G-08)
     5  suppresses or blocks (no error, an outcome; both return the OTHER request's id and reference):
          DUPLICATE_SUPPRESSED  a request with the same de-duplication key is decision-open or in flight; for a rule
                                source also when the latest request with the same result hash or the same key ended
                                REJECTED or CANCELLED (rejection memory, 09 section 4.5)
          BLOCKED_INCOMPATIBLE  another decision-open request proposes a different value for the same target of the
                                same object
     6  routes it (app.usp_route_resolve: field code, then characteristic, then column; class = the target's class or
        the object's primary class, the routing class)
     7  ONE transaction: the request (PENDING_RESPONSIBLE, or NEEDS_VALUE), the CREATED event with the evidence snapshot,
        the notification (responsible group; for NEEDS_VALUE the resolution group) unless @notify = 0 (the rule run
        sends one digest per group instead). A concurrent twin (unique index) is reported as DUPLICATE_SUPPRESSED.

   De-duplication key: SHA-256 (upper-case hex, char(64)) over rule id (empty for other sources), entity type, ATLAS
   id, target key, old value, new value, joined by character 31 (09 section 4.1). Rule version and run are left out,
   so a new rule version does not duplicate an open request.

   Results: ONE row (request_id, request_ref, outcome, responsible_group, accountable_group) when @emit_result = 1, and
   always the OUTPUT parameters. Outcome: CREATED, NEEDS_VALUE_CREATED, DUPLICATE_SUPPRESSED, BLOCKED_INCOMPATIBLE.
   Do not call it from INSERT ... EXEC (it uses INSERT ... EXEC itself); read the OUTPUT parameters.

   Refusals (THROW): 50101 unknown source, 50102 source not created here (NEW_CHARACTERISTIC, NEW_RECORD have their own
   procedures), 50103 entity type, 50104 requester, 50105 source and requester disagree, 50106 rule missing or named by a
   non-rule source, 50107 not registered or may not submit, 50108 unknown rule version, 50110 malformed target code or
   unknown field, 50111 field switched off or not changeable, 50112 field of the other entity type, 50113 admin-only
   target, 50114 no object named, 50115 object not in gold, 50116 no profit centre, 50117 ambiguous class, 50118 target not
   offered for this object, 50119 functional location (no equipment moves, F-03), 50120 new value equals the old,
   50121 value not acceptable, 50122 evidence not JSON, 50123 no reason, 50124 only a rule may leave the value empty.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_create
    @source_type         nvarchar(20),
    @entity_type         nvarchar(10),
    @atlas_entity_id     int,
    @target_code         nvarchar(200),
    @reason              nvarchar(400),
    @requested_by        nvarchar(256),
    @old_value           nvarchar(400)  = NULL,
    @new_value           nvarchar(400)  = NULL,
    @note                nvarchar(200)  = NULL,
    @source_rule_id      nvarchar(64)   = NULL,
    @source_rule_version int            = NULL,
    @source_run_id       bigint         = NULL,
    @source_result_id    bigint         = NULL,
    @source_result_hash  char(64)       = NULL,
    @detected_at_utc     datetime2(3)   = NULL,
    @comment             nvarchar(1000) = NULL,
    @evidence_json       nvarchar(4000) = NULL,
    @notify              bit            = 1,
    @emit_result         bit            = 1,
    @field_submission_id uniqueidentifier = NULL,
    @o_request_id        bigint         = NULL OUTPUT,
    @o_request_ref       nvarchar(12)   = NULL OUTPUT,
    @o_outcome           nvarchar(24)   = NULL OUTPUT,
    @o_responsible_group nvarchar(64)   = NULL OUTPUT,
    @o_accountable_group nvarchar(64)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @msg nvarchar(2048);
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@requested_by)));
    DECLARE @is_system bit = CASE WHEN LEFT(@by, 7) = N'system:' THEN 1 ELSE 0 END;
    DECLARE @code nvarchar(200) = LTRIM(RTRIM(@target_code));
    DECLARE @newv nvarchar(400) = NULLIF(LTRIM(RTRIM(@new_value)), N'');
    DECLARE @why nvarchar(400) = LTRIM(RTRIM(@reason));

    /* ---- 1 who and what ---------------------------------------------------------- */
    IF @source_type IS NULL OR @source_type NOT IN (N'BUSINESS_RULE', N'FIELD', N'MANUAL', N'CORRECTION_IMPORT', N'NEW_CHARACTERISTIC', N'NEW_RECORD')
        THROW 50101, N'Unknown request source.', 1;
    IF @source_type IN (N'NEW_CHARACTERISTIC', N'NEW_RECORD')
        THROW 50102, N'This source is not created through usp_request_create (a new field request and new equipment have their own procedures).', 1;
    IF @entity_type IS NULL OR @entity_type NOT IN (N'EQUIPMENT', N'FLOC')
        THROW 50103, N'The entity type must be EQUIPMENT or FLOC.', 1;
    IF @by IS NULL OR @by = N'' OR (@is_system = 0 AND CHARINDEX(N'@', @by) < 2)
        THROW 50104, N'The requester must be a person''s e-mail address or a system:... name.', 1;
    IF (@source_type IN (N'BUSINESS_RULE', N'CORRECTION_IMPORT') AND @is_system = 0)
       OR (@source_type IN (N'FIELD', N'MANUAL') AND @is_system = 1)
        THROW 50105, N'The requester does not fit the source: a person raises FIELD and MANUAL requests; the rule run and the data engineer''s import (system:...) raise BUSINESS_RULE and CORRECTION_IMPORT requests.', 1;
    IF @source_type = N'BUSINESS_RULE' AND (@source_rule_id IS NULL OR @source_rule_version IS NULL)
        THROW 50106, N'A rule request must name its rule and rule version.', 1;
    IF @source_type <> N'BUSINESS_RULE' AND (@source_rule_id IS NOT NULL OR @source_rule_version IS NOT NULL)
        THROW 50106, N'Only a rule request may name a rule.', 1;
    DECLARE @resolution_group nvarchar(64) = NULL;
    IF @source_type = N'BUSINESS_RULE'
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS br WHERE br.rule_id = @source_rule_id AND br.rule_version = @source_rule_version)
            THROW 50108, N'Unknown rule version.', 1;
        SELECT @resolution_group = br.resolution_group FROM app.vw_rules_business_rule AS br
        WHERE br.rule_id = @source_rule_id AND br.rule_version = @source_rule_version;
    END

    DECLARE @reg bit = 1, @can_submit bit = 1, @is_admin bit = 1;
    IF @is_system = 0
    BEGIN
        SELECT @reg = u.is_registered, @can_submit = u.can_submit_requests, @is_admin = u.can_manage_admin
        FROM app.fn_requester_rights(@by) AS u;
        IF @reg = 0 OR @can_submit = 0
            THROW 50107, N'This person is not registered, or may not submit requests.', 1;
    END

    IF @why IS NULL OR @why = N''
        THROW 50123, N'A reason is required.', 1;
    IF @evidence_json IS NOT NULL AND ISJSON(@evidence_json) = 0
        THROW 50122, N'The evidence must be valid JSON.', 1;

    /* ---- 2 the object in gold ------------------------------------------------------- */
    IF @atlas_entity_id IS NULL
        THROW 50114, N'Name the equipment or functional location (its ATLAS id).', 1;
    DECLARE @eqnum bigint = NULL, @floc nvarchar(40) = NULL, @pc nvarchar(40) = NULL, @found bit = 0, @entity_label nvarchar(60);
    IF @entity_type = N'EQUIPMENT'
        SELECT @found = 1, @eqnum = e.equipment_number, @floc = e.functional_location, @pc = e.profit_center_name
        FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_entity_id;
    ELSE
        SELECT @found = 1, @floc = f.functional_location, @pc = f.profit_center_name
        FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @atlas_entity_id;
    IF @found = 0
        THROW 50115, N'That equipment or functional location is not in gold.', 1;
    IF @pc IS NULL OR @pc = N''
        THROW 50116, N'The object has no profit centre, so the request cannot be routed.', 1;
    SET @entity_label = ISNULL(CAST(@eqnum AS nvarchar(20)), @floc);

    /* ---- 3 the target ----------------------------------------------------------------- */
    IF @code IS NULL OR @code NOT LIKE N'[FHCKR]:_%'
        THROW 50110, N'The target code is missing or malformed (expected F:, H:, C:, K: or R:, from the target list).', 1;
    IF @code = N'F:FUNCTIONAL_LOCATION' OR @code LIKE N'H:%.functional[_]location'
        THROW 50119, N'The functional location of equipment cannot be changed: there are no equipment moves in the POC (F-03, D-28).', 1;
    IF LEFT(@code, 2) = N'F:'
    BEGIN
        DECLARE @f_entity nvarchar(10), @f_ok bit;
        SELECT @f_entity = c.entity_type, @f_ok = CASE WHEN c.is_active = 1 AND c.is_editable = 1 THEN 1 ELSE 0 END
        FROM app.field_catalog AS c WHERE c.field_code = SUBSTRING(@code, 3, 64);
        IF @f_entity IS NULL
            THROW 50110, N'That field is not in the catalogue.', 1;
        IF @f_ok = 0
            THROW 50111, N'That field is switched off or cannot be changed by a request.', 1;
        IF @f_entity <> @entity_type
            THROW 50112, N'That field belongs to the other entity type (equipment or functional location).', 1;
    END

    DECLARE @t_found bit = 0, @t_field nvarchar(64), @t_label nvarchar(100), @t_table nvarchar(64), @t_col nvarchar(128),
            @t_class nvarchar(20), @t_char nvarchar(30), @t_action nvarchar(16), @t_admin bit, @t_amb bit,
            @t_route_class nvarchar(20), @t_current nvarchar(400), @t_type nvarchar(10);
    SELECT @t_found = 1, @t_field = t.field_code, @t_label = t.label, @t_table = t.target_table, @t_col = t.column_name,
           @t_class = t.class_name, @t_char = t.characteristic_name, @t_action = t.change_action, @t_admin = t.is_admin_only,
           @t_amb = t.is_ambiguous, @t_route_class = t.routing_class, @t_current = t.current_value, @t_type = t.data_type
    FROM app.fn_request_targets(@entity_type, @atlas_entity_id) AS t
    WHERE t.target_code = @code;
    IF @t_found = 0
    BEGIN
        SET @msg = N'The target ' + LEFT(@code, 120) + N' is not offered for this object (not in its list of changeable targets).';
        THROW 50118, @msg, 1;
    END
    IF @t_amb = 1
    BEGIN
        SET @msg = N'Two or more classes of this object define ' + ISNULL(@t_char, N'that characteristic') + N': name the class (C:<class>:' + ISNULL(@t_char, N'') + N').';
        THROW 50117, @msg, 1;
    END
    /* D-108 (APP-7a): a field visit may request the form's class corrections (FLOC class, equipment class: add or replace;
       class type) for any person with the submit right. Only through app.usp_field_verification_submit: the visit must
       exist, be this person's, and the source FIELD. Every other caller keeps the admin-only rule. */
    DECLARE @field_class_ok bit = 0;
    IF @source_type = N'FIELD' AND @field_submission_id IS NOT NULL
       AND (@t_action IN (N'ADD_CLASS', N'REPLACE_CLASS') OR (@t_table = N'equipment' AND @t_col = N'class_type'))
       AND EXISTS (SELECT 1 FROM app.field_submission AS s
                   WHERE s.submission_id = @field_submission_id AND LOWER(s.submitted_by) = @by)
        SET @field_class_ok = 1;
    IF @is_system = 0 AND @is_admin = 0 AND @t_admin = 1 AND @field_class_ok = 0
        THROW 50113, N'Only an admin may ask to change this by hand (a rule or the data engineer''s import may propose it).', 1;

    /* ---- 4 the value ------------------------------------------------------------------ */
    DECLARE @oldv nvarchar(400);
    IF @t_action = N'ADD_CLASS'
    BEGIN
        SET @oldv = NULL;
        IF @t_class IS NOT NULL AND @newv IS NOT NULL AND @newv COLLATE Latin1_General_BIN2 <> @t_class COLLATE Latin1_General_BIN2
        BEGIN
            SET @msg = N'The new value is not acceptable: the value must be the class to add (' + @t_class + N').';
            THROW 50121, @msg, 1;
        END
        SET @newv = ISNULL(@newv, @t_class);                              -- K:<class> needs no value of its own
        SET @t_class = ISNULL(@t_class, @newv);                           -- F:..._CLASS: the value is the class (H-05)
        SET @t_route_class = ISNULL(@t_class, @t_route_class);            -- a class addition routes by the class added
    END
    ELSE IF @t_action = N'REPLACE_CLASS'
        SET @oldv = @t_class;                                             -- R:<class>: the old value is the class replaced
    ELSE
        SET @oldv = CASE WHEN @old_value IS NULL THEN @t_current ELSE NULLIF(LTRIM(RTRIM(@old_value)), N'') END;

    DECLARE @status nvarchar(24) = N'PENDING_RESPONSIBLE', @outcome_new nvarchar(24) = N'CREATED';
    IF @newv IS NULL
    BEGIN
        IF @source_type <> N'BUSINESS_RULE'
            THROW 50124, N'A new value is required (only a rule may flag a field without proposing a value).', 1;
        SELECT @status = N'NEEDS_VALUE', @outcome_new = N'NEEDS_VALUE_CREATED';
    END
    ELSE
    BEGIN
        DECLARE @problem nvarchar(400) =
            (SELECT v.problem FROM app.fn_value_check(@entity_type, @atlas_entity_id, @t_field, @t_table, @t_col, @t_class, @t_char, @t_action, @newv) AS v);
        IF @problem IS NOT NULL
        BEGIN
            SET @msg = N'The new value is not acceptable: ' + @problem + N'.';
            THROW 50121, @msg, 1;
        END
        IF @t_action = N'SET'
           AND (   ISNULL(@oldv, N'') COLLATE Latin1_General_BIN2 = @newv COLLATE Latin1_General_BIN2
                OR (@t_type IN (N'DECIMAL', N'INTEGER') AND TRY_CONVERT(decimal(38, 10), @oldv) = TRY_CONVERT(decimal(38, 10), @newv)))
            THROW 50120, N'The new value is the same as the old value.', 1;
    END

    /* REPLACE_CLASS (handoff 5.2, G-21): stored as old_value = the class replaced, class_name = new_value = the new class;
       it routes by the new class (PLAN_3.0/03 section 6.3) */
    IF @t_action = N'REPLACE_CLASS'
        SELECT @t_class = @newv, @t_route_class = ISNULL(@newv, @t_route_class);

    /* ---- 5 duplicates and conflicts ----------------------------------------------------- */
    -- the same expression as the computed column app.change_request.target_key (migration 0014)
    DECLARE @tkey nvarchar(200) = CASE WHEN @t_action = N'ADD_CLASS' THEN @t_table + N'|+' + ISNULL(@t_class, N'')
                                       WHEN @t_action = N'REPLACE_CLASS' THEN @t_table + N'|~' + ISNULL(@oldv, N'')
                                       ELSE @t_table + N'|' + ISNULL(@t_col, N'') + N'|' + ISNULL(@t_char, N'') END;
    DECLARE @key char(64) = CONVERT(char(64), HASHBYTES('SHA2_256',
        CONCAT(ISNULL(@source_rule_id, N''), NCHAR(31), @entity_type, NCHAR(31), CAST(@atlas_entity_id AS nvarchar(12)), NCHAR(31),
               @tkey, NCHAR(31), ISNULL(@oldv, N''), NCHAR(31), ISNULL(@newv, N''))), 2);

    DECLARE @outcome nvarchar(24) = NULL, @id bigint = NULL, @ref nvarchar(12) = NULL;
    DECLARE @rg nvarchar(64), @ag nvarchar(64), @route_id int, @route_used nvarchar(12);

    -- decision-open or in flight with the same key (the 8 statuses below are the closed and attention ones)
    SELECT TOP (1) @id = d.request_id, @ref = d.request_ref, @rg = d.responsible_group, @ag = d.accountable_group, @outcome = N'DUPLICATE_SUPPRESSED'
    FROM app.change_request AS d
    WHERE d.deduplication_key = @key
      AND d.request_status NOT IN (N'REJECTED', N'CANCELLED', N'STALE', N'SUPERSEDED', N'SAP_VERIFIED', N'ATLAS_ONLY', N'SAP_MISMATCH', N'SAP_REJECTED')
    ORDER BY d.request_id;

    -- rejection memory for rule sources: the latest request with the same result hash, or else the same key
    IF @outcome IS NULL AND @source_type = N'BUSINESS_RULE'
        SELECT TOP (1) @id = d.request_id, @ref = d.request_ref, @rg = d.responsible_group, @ag = d.accountable_group,
               @outcome = CASE WHEN d.request_status IN (N'REJECTED', N'CANCELLED') THEN N'DUPLICATE_SUPPRESSED' END
        FROM app.change_request AS d
        WHERE (@source_result_hash IS NOT NULL AND d.source_result_hash = @source_result_hash) OR d.deduplication_key = @key
        ORDER BY d.request_id DESC;
    IF @outcome IS NULL SELECT @id = NULL, @ref = NULL, @rg = NULL, @ag = NULL;

    IF @outcome IS NULL
        SELECT TOP (1) @id = o.request_id, @ref = o.request_ref, @rg = o.responsible_group, @ag = o.accountable_group, @outcome = N'BLOCKED_INCOMPATIBLE'
        FROM app.change_request AS o
        WHERE o.entity_type = @entity_type AND o.atlas_entity_id = @atlas_entity_id AND o.target_key = @tkey
          AND o.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
          AND ISNULL(o.new_value, N'') COLLATE Latin1_General_BIN2 <> ISNULL(@newv, N'') COLLATE Latin1_General_BIN2
        ORDER BY o.request_id;

    /* ---- 6 and 7 route and write ------------------------------------------------------ */
    IF @outcome IS NULL
    BEGIN
        DECLARE @route TABLE
        (
            route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL,
            responsible_group nvarchar(64) NULL, accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL
        );
        DECLARE @update nvarchar(10) = N'UPDATE';
        INSERT INTO @route (route_id, route_used, responsible_role, responsible_group, accountable_role, accountable_group)
        EXEC app.usp_route_resolve @entity_type = @entity_type, @request_action = @update, @profit_center_name = @pc,
                                   @field_code = @t_field, @class_code = @t_route_class, @characteristic_name = @t_char, @column_name = @t_col;
        SELECT TOP (1) @route_id = r.route_id, @route_used = r.route_used, @rg = r.responsible_group, @ag = r.accountable_group
        FROM @route AS r;
        SET @rg = ISNULL(@rg, N'UNROUTED');
        SET @ag = ISNULL(@ag, N'UNROUTED');

        DECLARE @rtype nvarchar(10) = NULL, @rrec nvarchar(256) = NULL;
        IF @status = N'NEEDS_VALUE'
            SELECT @rtype = N'GROUP', @rrec = ISNULL(@resolution_group, @rg);

        DECLARE @details nvarchar(max) =
            (SELECT N'CREATED' AS [event], @source_type AS source_type, @entity_type AS entity_type, @atlas_entity_id AS atlas_entity_id,
                    @entity_label AS entity_key, @code AS target_code, @t_current AS current_value_at_creation,
                    @route_used AS route_used, @t_route_class AS routing_class,
                    @source_run_id AS source_run_id, @source_result_id AS source_result_id,
                    JSON_QUERY(@evidence_json) AS evidence
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);

        DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
        DECLARE @errno int;
        BEGIN TRY
            IF @own = 1 BEGIN TRANSACTION;

            INSERT INTO app.change_request
                (entity_type, atlas_entity_id, equipment_number, functional_location, profit_center_name, class_code, request_action,
                 target_table, column_name, class_name, characteristic_name, change_action, field_code, target_label,
                 source_type, source_rule_id, source_rule_version, source_run_id, source_result_id, source_result_hash, detected_at_utc,
                 old_value, new_value, reason, note, requested_by, request_status, responsible_group, accountable_group, route_id,
                 return_recipient_type, return_recipient, deduplication_key)
            VALUES
                (@entity_type, @atlas_entity_id, @eqnum, @floc, @pc, @t_route_class, N'UPDATE',
                 @t_table, @t_col, @t_class, @t_char, @t_action, @t_field, @t_label,
                 @source_type, @source_rule_id, @source_rule_version, @source_run_id, @source_result_id, @source_result_hash, @detected_at_utc,
                 @oldv, @newv, @why, @note, @by, @status, @rg, @ag, @route_id,
                 @rtype, @rrec, @key);
            SET @id = SCOPE_IDENTITY();
            SET @ref = (SELECT c.request_ref FROM app.change_request AS c WHERE c.request_id = @id);

            INSERT INTO app.change_request_event
                (request_id, event_type, approval_stage, actor, actor_group, comments, status_from, status_to, event_details_json)
            VALUES
                (@id, N'CREATED', NULL, @by, NULL, @comment, NULL, @status, @details);

            IF @notify = 1
            BEGIN
                DECLARE @title nvarchar(200), @body nvarchar(1000), @topic nvarchar(30), @to_group nvarchar(64), @ek nvarchar(60) = N'CREATED';
                IF @status = N'NEEDS_VALUE'
                    SELECT @topic = N'REQUEST_NEEDS_VALUE', @to_group = @rrec,
                           @title = N'Request ' + @ref + N' needs a value',
                           @body = LEFT(@ref + N': a rule flagged ' + @t_label + N' of ' + ISNULL(@entity_label, N'') + N' (now "' + ISNULL(@oldv, N'(blank)')
                                        + N'") without proposing a value. Reason: ' + @why, 1000);
                ELSE
                    SELECT @topic = N'REQUEST_PENDING_RESPONSIBLE', @to_group = @rg,
                           @title = N'Request ' + @ref + N' needs your approval',
                           @body = LEFT(@ref + N': ' + @t_label + N' of ' + ISNULL(@entity_label, N'') + N' from "' + ISNULL(@oldv, N'(blank)')
                                        + N'" to "' + @newv + N'". Reason: ' + @why, 1000);
                EXEC app.usp_notification_enqueue @topic = @topic, @request_id = @id, @event_key = @ek,
                                                  @title = @title, @body = @body, @recipient_group = @to_group;
            END

            IF @own = 1 COMMIT TRANSACTION;
            SET @outcome = @outcome_new;
        END TRY
        BEGIN CATCH
            SET @errno = ERROR_NUMBER();
            IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            IF @errno IN (2601, 2627)
            BEGIN
                -- a concurrent twin got in first: report it as the duplicate it is
                SET @id = NULL;
                SELECT TOP (1) @id = d.request_id, @ref = d.request_ref, @rg = d.responsible_group, @ag = d.accountable_group
                FROM app.change_request AS d
                WHERE d.deduplication_key = @key
                  AND d.request_status NOT IN (N'REJECTED', N'CANCELLED', N'STALE', N'SUPERSEDED', N'SAP_VERIFIED', N'ATLAS_ONLY', N'SAP_MISMATCH', N'SAP_REJECTED')
                ORDER BY d.request_id;
                IF @id IS NULL THROW;
                SET @outcome = N'DUPLICATE_SUPPRESSED';
            END
            ELSE
                THROW;
        END CATCH;
    END

    SET @o_request_id = @id;
    SET @o_request_ref = @ref;
    SET @o_outcome = @outcome;
    SET @o_responsible_group = @rg;
    SET @o_accountable_group = @ag;

    IF @emit_result = 1
        SELECT @id AS request_id, @ref AS request_ref, @outcome AS outcome, @rg AS responsible_group, @ag AS accountable_group;
END
