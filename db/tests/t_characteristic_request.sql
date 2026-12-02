/* =====================================================================
   t_characteristic_request.sql   APP-12 New field request (PLAN_3.0/11 section 7; decisions D-81, D-100, D-124 to D-128)
   Objects: app.fn_characteristic_class_list, app.fn_characteristic_matches, app.usp_characteristic_request_form,
            app.usp_characteristic_request_matches, app.usp_characteristic_request_submit, app.usp_request_decide (50146,
            no contract row), app.fn_request_actions, app.usp_request_resubmit (50168), app.usp_notification_enqueue (ADMINS),
            app.vw_request_queue (status_group CLOSED once approved).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   class, a characteristic name of the seed or a person. Synthetic people tc.*@example.test and the synthetic names
   SYN_12_... exist only inside the transaction. Two classes are found at run time (D-93). Final line:
   `t_characteristic_request RESULT: ...`

   C1  the class list: equipment (class type 002) and FLOC (003) counts (INFO); an unknown object type gives none; the form
       procedure returns the equipment list
   C2  refusals: unregistered 50861; bad object type 50864; a name with a hyphen 50865; 31 characters 50865; no justification
       50870; a bad data type 50867; a drop-down without values 50874; free entry with values 50874; a value of 71
       characters 50875; a value twice 50875; a class of 19 characters 50872; a class not in the list 50873
   C3  "already exists" (D-127): the exact name of a SAP characteristic 50876 (lower case typed); an active ATLAS attribute
       50877 (SKIP when the seed has none)
   C4  submit: CREATED; carrier NEW_CHARACTERISTIC / CREATE, no ATLAS id, no target, both groups ADMINS, no route, new value
       = the name in upper case; reason cut to 400 with "…" (D-128), full justification kept; 2 class rows, 3 value rows
       in order; event CREATED; the admin is notified (ADMINS = the active admins, D-126), the submitter is not
   C5  matches: the same name lists the request as EXACT and blocking; a second submit 50878; a longer name containing it
       lists it as CLOSE, not blocking
   C6  only admins decide (D-126): a non-admin 50146, and fn_request_actions gives the same reason; the admin approves the
       responsible stage (PENDING_ACCOUNTABLE)
   C7  return and send again (D-125): returned to the submitter; usp_request_resubmit 50168; the submit with @request_id
       RESUBMITTED, pending at the first stage, classes and values replaced, the previous definition in the event
   C8  final approval (D-81): both stages by the admin; APPROVED, closed, no app.approved_change row, status_group CLOSED;
       a new submit of the same name 50878 (approved = already with SAP governance)
   C9  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_characteristic_request wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_characteristic_request_submit', N'P') IS NULL OR COL_LENGTH(N'app.characteristic_request', N'field_kind') IS NULL
BEGIN
    PRINT 'FAIL t_characteristic_request run the APP-12 schema and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @emsg nvarchar(2048);
DECLARE @u nvarchar(256) = N'tc.field@example.test', @adm nvarchar(256) = N'tc.admin@example.test', @ghost nvarchar(256) = N'tc.ghost@example.test';
DECLARE @c1 nvarchar(20), @c2 nvarchar(20), @sapname nvarchar(30), @atlname nvarchar(30);
DECLARE @name nvarchar(100) = N'SYN_12_HEAT_SOURCE', @lname nvarchar(100) = N'syn_12_heat_source', @longer nvarchar(30) = N'SYN_12_HEAT_SOURCE_X';
DECLARE @eq nvarchar(20) = N'EQUIPMENT', @desc nvarchar(1000) = N'Synthetic test field', @char nvarchar(20) = N'CHAR', @dd nvarchar(20) = N'DROPDOWN',
        @free nvarchar(20) = N'FREE', @cond nvarchar(20) = N'CONDITIONAL', @just nvarchar(2000) = N'Synthetic justification', @longjust nvarchar(2000),
        @classes nvarchar(max), @values nvarchar(max) = N'["SYN_A","SYN_B","SYN_C"]', @novals nvarchar(max) = NULL, @bad nvarchar(100),
        @badtype nvarchar(20) = N'TEXT', @badobj nvarchar(20) = N'PUMP', @nojust nvarchar(2000) = N'';
DECLARE @rid bigint, @rref nvarchar(12), @rout nvarchar(24), @rid2 bigint, @rref2 nvarchar(12), @rout2 nvarchar(24), @nullid bigint = NULL;
DECLARE @zero bit = 0, @approve nvarchar(10) = N'APPROVE', @ret nvarchar(10) = N'RETURN', @cmt nvarchar(100) = N't_characteristic_request';
DECLARE @ns nvarchar(24), @na bit, @reason nvarchar(400);
DECLARE @list TABLE (class_code nvarchar(20), class_description nvarchar(40));
DECLARE @m TABLE (source nvarchar(8), match_kind nvarchar(8), is_blocking bit, name nvarchar(30), description nvarchar(400), class_name nvarchar(20),
                  class_count int, request_id bigint, request_ref nvarchar(12), request_status nvarchar(24));

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000c1201', @u,   N'TC field', 1, N'test:t_characteristic_request'),
        (N'00000000-0000-4000-8000-0000000c1202', @adm, N'TC admin', 1, N'test:t_characteristic_request');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @adm, N'TC admin', N'Admin', N'ALL_ORCM', NULL, 1);

    SELECT TOP (1) @c1 = l.class_code FROM app.fn_characteristic_class_list(N'EQUIPMENT') AS l ORDER BY l.class_code;
    SELECT TOP (1) @c2 = l.class_code FROM app.fn_characteristic_class_list(N'EQUIPMENT') AS l WHERE l.class_code > @c1 ORDER BY l.class_code;
    SET @classes = N'["' + ISNULL(@c2, N'') + N'","' + ISNULL(@c1, N'') + N'"]';
    SELECT TOP (1) @sapname = d.characteristic FROM app.vw_ref_class_characteristic_def AS d
    WHERE d.characteristic NOT LIKE N'%[^A-Za-z0-9_]%' AND LEN(d.characteristic) BETWEEN 2 AND 30 ORDER BY d.characteristic;
    SELECT TOP (1) @atlname = a.characteristic FROM app.vw_cfg_atlas_characteristic_def AS a
    WHERE a.is_active = 1 AND a.characteristic NOT LIKE N'%[^A-Za-z0-9_]%'
      AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d WHERE d.characteristic = a.characteristic)
    ORDER BY a.characteristic;
    SET @longjust = REPLICATE(N'J', 450);

    /* ---- C1 the class list ------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SELECT @n = COUNT(*) FROM app.fn_characteristic_class_list(N'EQUIPMENT');
    SELECT @n2 = COUNT(*) FROM app.fn_characteristic_class_list(N'FLOC');
    IF @n = 0 SET @txt += N' no equipment class in the list;';
    IF EXISTS (SELECT 1 FROM app.fn_characteristic_class_list(N'PUMP')) SET @txt += N' an unknown object type gives classes;';
    -- V4-3b (D-156): the list is his ref.class (622 classes, the 14 without characteristics included), not ref.class_characteristic_def
    IF @n <> (SELECT COUNT(*) FROM app.vw_ref_class AS r WHERE r.class_type = N'002' AND r.is_currently_valid = 1 AND LEN(r.class) <= 18)
        SET @txt += N' the equipment class list is not ref.class;';
    INSERT INTO @list EXEC app.usp_characteristic_request_form @object_type = @eq;
    IF (SELECT COUNT(*) FROM @list) <> @n SET @txt += N' the form procedure gives another count;';
    IF @txt = N'' PRINT 'OK   C1 class list: equipment ' + CAST(@n AS varchar(12)) + ' classes, FLOC ' + CAST(@n2 AS varchar(12)) + '; unknown type none; form procedure agrees';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL C1' + @txt; END

    IF @c1 IS NULL OR @c2 IS NULL
    BEGIN
        SET @checks += 7; SET @skips += 7;
        PRINT 'SKIP C2-C8 fewer than two equipment classes in the class list';
    END
    ELSE IF NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1 AND r.can_submit_requests = 1)
    BEGIN
        SET @checks += 7; SET @skips += 7;
        PRINT 'SKIP C2-C8 a registered person without roles may not submit here: report it';
    END
    ELSE IF EXISTS (SELECT 1 FROM app.fn_characteristic_matches(N'SYN_12_HEAT_SOURCE', NULL) WHERE is_blocking = 1)
    BEGIN
        SET @checks += 7; SET @skips += 7;
        PRINT 'SKIP C2-C8 the synthetic name already exists: report it';
    END
    ELSE
    BEGIN
        /* ---- C2 refusals ---------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @case TABLE (seq int IDENTITY(1,1), label nvarchar(40), want int, got int);
        -- unregistered
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @ghost, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'unregistered', 50861, @err);
        -- object type
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @badobj, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'object type', 50864, @err);
        -- hyphen
        SET @bad = N'SYN-12'; SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @bad, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'name with hyphen', 50865, @err);
        -- 31 characters
        SET @bad = N'SYN_' + REPLICATE(N'X', 27); SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @bad, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'name of 31', 50865, @err);
        -- no justification
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @nojust, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'no justification', 50870, @err);
        -- data type
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @badtype, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'data type', 50867, @err);
        -- drop-down without values
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @novals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'drop-down without values', 50874, @err);
        -- free entry with values
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @free, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'free entry with values', 50874, @err);
        -- a value of 71
        DECLARE @v71 nvarchar(max) = N'["' + REPLICATE(N'V', 71) + N'"]'; SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @v71, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'value of 71', 50875, @err);
        -- a value twice
        DECLARE @vtwice nvarchar(max) = N'["SYN_A","syn_a"]'; SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @vtwice, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'value twice', 50875, @err);
        -- a class of 19
        DECLARE @c19 nvarchar(max) = N'["' + REPLICATE(N'C', 19) + N'"]'; SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @c19, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'class of 19', 50872, @err);
        -- a class not in the list (D-124)
        DECLARE @cmiss nvarchar(max) = N'["' + @c1 + N'","SYN_NO_CLASS_12"]'; SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @cmiss, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @case (label, want, got) VALUES (N'class not in the list', 50873, @err);

        SELECT @txt = ISNULL(STRING_AGG(CAST(N' ' + c.label + N' gave ' + CAST(c.got AS nvarchar(12)) + N' (want ' + CAST(c.want AS nvarchar(12)) + N');' AS nvarchar(max)), N''), N'')
        FROM @case AS c WHERE c.got <> c.want;
        IF EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tc.%@example.test') SET @txt += N' a refused submit wrote a request;';
        SELECT @n = COUNT(*) FROM @case;
        IF @txt = N'' PRINT 'OK   C2 refusals: ' + CAST(@n AS varchar(12)) + ' cases refused with the expected code, nothing written';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C2' + @txt; END

        /* ---- C3 already exists (D-127) -------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF @sapname IS NULL SET @txt += N' no SAP characteristic in the seed;';
        ELSE
        BEGIN
            SET @bad = LOWER(@sapname); SET @err = 0;
            BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @bad, @description = @desc,
                @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50876 SET @txt += N' a SAP name gave ' + CAST(@err AS nvarchar(12)) + N' (want 50876);';
        END
        IF @atlname IS NOT NULL
        BEGIN
            SET @bad = @atlname; SET @err = 0;
            BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @bad, @description = @desc,
                @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50877 SET @txt += N' an ATLAS attribute gave ' + CAST(@err AS nvarchar(12)) + N' (want 50877);';
        END
        IF @txt = N'' PRINT 'OK   C3 already exists: a SAP characteristic 50876' + CASE WHEN @atlname IS NULL THEN '; ATLAS attribute SKIP (none active in the seed outside SAP)' ELSE '; an ATLAS attribute 50877' END;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C3' + @txt; END

        /* ---- C4 submit ------------------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @lname, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @longjust, @classes_json = @classes, @values_json = @values,
            @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @rref OUTPUT, @o_outcome = @rout OUTPUT;
        IF @rout <> N'CREATED' OR @rid IS NULL SET @txt += N' outcome not CREATED;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request AS r
                       WHERE r.request_id = @rid AND r.source_type = N'NEW_CHARACTERISTIC' AND r.request_action = N'CREATE' AND r.entity_type = N'EQUIPMENT'
                         AND r.atlas_entity_id IS NULL AND r.target_table IS NULL AND r.change_action IS NULL AND r.route_id IS NULL
                         AND r.responsible_group = N'ADMINS' AND r.accountable_group = N'ADMINS' AND r.request_status = N'PENDING_RESPONSIBLE'
                         AND r.new_value = @name AND r.profit_center_name = N'ALL ORCM')
            SET @txt += N' the carrier row is not as designed;';
        SELECT @reason = r.reason FROM app.change_request AS r WHERE r.request_id = @rid;
        IF LEN(@reason) <> 400 OR RIGHT(@reason, 1) <> N'…' SET @txt += N' the reason is not cut to 400 with an ellipsis;';
        IF NOT EXISTS (SELECT 1 FROM app.characteristic_request AS c WHERE c.request_id = @rid AND LEN(c.justification) = 450 AND c.proposed_name = @name
                         AND c.data_type = N'CHAR' AND c.input_type = N'DROPDOWN' AND c.requirement = N'CONDITIONAL' AND c.field_kind = N'CHARACTERISTIC')
            SET @txt += N' the definition row is not as sent;';
        SELECT @n = COUNT(*) FROM app.characteristic_request_class AS k JOIN app.characteristic_request AS c ON c.characteristic_request_id = k.characteristic_request_id WHERE c.request_id = @rid;
        IF @n <> 2 SET @txt += N' not 2 class rows;';
        IF NOT EXISTS (SELECT 1 FROM app.characteristic_request_value AS v JOIN app.characteristic_request AS c ON c.characteristic_request_id = v.characteristic_request_id
                       WHERE c.request_id = @rid AND v.seq = 3 AND v.allowed_value = N'SYN_C')
           OR (SELECT COUNT(*) FROM app.characteristic_request_value AS v JOIN app.characteristic_request AS c ON c.characteristic_request_id = v.characteristic_request_id WHERE c.request_id = @rid) <> 3
            SET @txt += N' the values are not 3 in order;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid AND event_type = N'CREATED') SET @txt += N' no CREATED event;';
        IF NOT EXISTS (SELECT 1 FROM app.notification WHERE request_id = @rid AND recipient_email = @adm) SET @txt += N' the admin was not notified;';
        IF EXISTS (SELECT 1 FROM app.notification WHERE request_id = @rid AND recipient_email = @u) SET @txt += N' the submitter was notified;';
        IF @txt = N'' PRINT 'OK   C4 submit: CREATED, carrier to ADMINS without route or target, reason cut (D-128), 2 classes, 3 values in order, event, admin notified';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C4' + @txt; END

        /* ---- C5 matches ----------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        INSERT INTO @m EXEC app.usp_characteristic_request_matches @name = @name, @exclude_request_id = @nullid;
        IF NOT EXISTS (SELECT 1 FROM @m WHERE source = N'REQUEST' AND match_kind = N'EXACT' AND is_blocking = 1 AND request_id = @rid)
            SET @txt += N' the request is not listed as exact and blocking;';
        SET @err = 0; SET @emsg = N'';
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50878 OR CHARINDEX(@rref, @emsg) = 0 SET @txt += N' a second submit gave ' + CAST(@err AS nvarchar(12)) + N' (want 50878 naming the request);';
        DELETE FROM @m;
        INSERT INTO @m EXEC app.usp_characteristic_request_matches @name = @longer, @exclude_request_id = @nullid;
        IF NOT EXISTS (SELECT 1 FROM @m WHERE source = N'REQUEST' AND match_kind = N'CLOSE' AND is_blocking = 0 AND request_id = @rid)
            SET @txt += N' a longer name does not list it as close;';
        DELETE FROM @m;
        INSERT INTO @m EXEC app.usp_characteristic_request_matches @name = @name, @exclude_request_id = @rid;
        IF EXISTS (SELECT 1 FROM @m WHERE request_id = @rid) SET @txt += N' the excluded request still matches itself;';
        IF @txt = N'' PRINT 'OK   C5 matches: exact and blocking, second submit 50878 naming it, a longer name lists it as close, excluded on resend';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C5' + @txt; END

        /* ---- C6 only admins decide (D-126) ---------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_decide @request_id = @rid, @actor_email = @u, @decision = @approve, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50146 SET @txt += N' a non-admin gave ' + CAST(@err AS nvarchar(12)) + N' (want 50146);';
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@rid, @u) WHERE can_decide = 0 AND decide_blocked_reason LIKE N'Only an admin%')
            SET @txt += N' fn_request_actions does not give the admin-only reason;';
        IF NOT EXISTS (SELECT 1 FROM app.fn_request_actions(@rid, @adm) WHERE can_decide = 1) SET @txt += N' the admin may not decide;';
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF @ns <> N'PENDING_ACCOUNTABLE' SET @txt += N' the responsible approval gave ' + ISNULL(@ns, N'?') + N';';
        IF @txt = N'' PRINT 'OK   C6 only admins decide: non-admin 50146 and the same reason on the page; admin approved the responsible stage';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C6' + @txt; END

        /* ---- C7 return and send again (D-125) ------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @ret, @comment = @cmt, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF @ns <> N'RETURNED' OR NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid AND return_recipient_type = N'USER' AND return_recipient = @u)
            SET @txt += N' not returned to the submitter;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_request_resubmit @request_id = @rid, @actor_email = @u, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50168 SET @txt += N' the generic resubmit gave ' + CAST(@err AS nvarchar(12)) + N' (want 50168);';
        DECLARE @classes1 nvarchar(max) = N'["' + @c1 + N'"]', @values2 nvarchar(max) = N'["SYN_X","SYN_Y"]';
        EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes1, @values_json = @values2,
            @request_id = @rid, @emit_result = @zero, @o_request_id = @rid2, @o_request_ref = @rref2, @o_outcome = @rout2;
        IF @rout2 <> N'RESUBMITTED' OR @rid2 <> @rid SET @txt += N' outcome not RESUBMITTED on the same request;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid AND request_status = N'PENDING_RESPONSIBLE' AND reason = @just AND return_recipient IS NULL)
            SET @txt += N' not pending at the first stage with the new reason;';
        SELECT @n = COUNT(*) FROM app.characteristic_request_class AS k JOIN app.characteristic_request AS c ON c.characteristic_request_id = k.characteristic_request_id WHERE c.request_id = @rid;
        SELECT @n2 = COUNT(*) FROM app.characteristic_request_value AS v JOIN app.characteristic_request AS c ON c.characteristic_request_id = v.characteristic_request_id WHERE c.request_id = @rid;
        IF @n <> 1 OR @n2 <> 2 SET @txt += N' classes and values not replaced;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid AND event_type = N'RESUBMITTED'
                         AND JSON_VALUE(event_details_json, '$.previous_definition.input_type') = N'DROPDOWN'
                         AND JSON_QUERY(event_details_json, '$.previous_definition.allowed_values') IS NOT NULL)
            SET @txt += N' the RESUBMITTED event lacks the previous definition;';
        IF @txt = N'' PRINT 'OK   C7 return: to the submitter; generic resubmit 50168; sent again from the form: RESUBMITTED, pending, rows replaced, previous definition kept';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C7' + @txt; END

        /* ---- C8 final approval (D-81) --------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT, @o_needs_apply = @na OUTPUT;
        IF @ns <> N'APPROVED' OR @na <> 0 SET @txt += N' the final approval gave ' + ISNULL(@ns, N'?') + N' (needs_apply ' + ISNULL(CAST(@na AS nvarchar(1)), N'?') + N');';
        IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid AND closed_at_utc IS NOT NULL AND approved_at_utc IS NOT NULL) SET @txt += N' not closed;';
        IF EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @rid) SET @txt += N' a contract row was written;';
        IF NOT EXISTS (SELECT 1 FROM app.vw_request_queue WHERE request_id = @rid AND status_group = N'CLOSED') SET @txt += N' status_group is not CLOSED;';
        SET @err = 0;
        BEGIN TRY EXEC app.usp_characteristic_request_submit @submitted_by = @u, @object_type = @eq, @proposed_name = @name, @description = @desc,
            @data_type = @char, @input_type = @dd, @requirement = @cond, @justification = @just, @classes_json = @classes, @values_json = @values, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50878 SET @txt += N' a submit after approval gave ' + CAST(@err AS nvarchar(12)) + N' (want 50878);';
        IF @txt = N'' PRINT 'OK   C8 final approval: APPROVED and closed, no contract row, status_group CLOSED; the same name is then refused (50878)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL C8' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- C9 nothing left ----------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tc.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tc.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.characteristic_request WHERE proposed_name LIKE N'SYN[_]12[_]%')
        PRINT 'OK   C9 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL C9 test rows are left behind: report it'; END
END TRY
BEGIN CATCH
    SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    PRINT 'FAIL t_characteristic_request stopped: error ' + CAST(@err AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + LEFT(@emsg, 300);
END CATCH;

PRINT 't_characteristic_request RESULT: ' + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@fails AS varchar(12)) + ' failed, ' + CAST(@skips AS varchar(12)) + ' skipped';
