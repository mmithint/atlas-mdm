/* =====================================================================
   t_request_targets.sql     MIG-2 test: the target allow-list and the entry checks (FINAL_PLAN_2.0/03 sections 4.2, 4.6;
                             decisions D-28, D-30, D-38, D-39)
   Objects: app.fn_request_targets, app.fn_target_current_value, app.fn_value_check, app.usp_request_create (target and
            value refusals), app.usp_request_form_options, app.usp_route_resolve (v2 matching), app.vw_target_value,
            app.vw_primary_class.
   Fixture mode (03 section 3.2): sets the session flag, loads fixture REQUESTS (dev.usp_test_fixture: negative ids only),
   makes its own people (addresses ending @example.test) and requests INSIDE ONE TRANSACTION THAT IS ROLLED BACK; the flag
   is reset at the end and on error. Never touches a data-engineer schema.
   Final line: `t_request_targets RESULT: ...`

   T1  the list of equipment -900011: catalogued fields with their targets and current values; FUNCTIONAL_LOCATION is not
       offered in any form (F-03); raw header codes shadowed by a catalogued field carry its field code; a header column
       without a catalogued field is offered (H:equipment.startup_date, DATE); characteristics carry their SAP definition;
       FIRED_UNFIRED resolves to the one class that defines it; HEAT_DUTY is ATLAS-only under the primary class
   T2  admin-only targets (setting ADMIN_ONLY_TARGETS): class type, object type, class additions; not manufacturer
   T3  a characteristic two assigned classes define (-900002 FXT_PRESSURE): C:* is ambiguous, the class-named codes are not
   T4  domain lists: object type under the object's category (parent code M); user status from the domain
   T5  app.fn_value_check: list, number, decimals, length, date, domain (INAC not settable), class additions
   T6  app.usp_request_create refusals: 50119 (functional location, both codes), 50118, 50117, 50113 (and an admin may),
       50110, 50111, 50112, 50124, 50120, 50121
   T7  a created request stores the explicit target (09 section 4.1): F:FIRED_UNFIRED, a raw shadowed code (field code
       stored), a class-named characteristic, a class addition (class = value, H-05), the target key
   T8  app.usp_request_form_options: no shadowed or ambiguous row, no functional location; drop-down values from the domain
       and the class lists; blocked admin-only rows for a non-admin; the object must exist (50332)
   T9  routing: OP RES DB NM and OP EOR route to two different responsible groups (wildcard route, the profit centre);
       usp_route_resolve still answers the version-1 call unchanged
   T10 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;   -- the expected refusals must not doom the test's transaction

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_targets wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL OR OBJECT_ID(N'app.fn_value_check', N'IF') IS NULL
   OR OBJECT_ID(N'app.usp_request_create', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_form_options', N'P') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL OR COL_LENGTH(N'app.field_catalog', N'class_rule') IS NULL
   OR NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'ADMIN_ONLY_TARGETS')
BEGIN
    PRINT 'FAIL t_request_targets run mig2_1 (migrations, seeds 0110 and 0111) and mig2_2 (objects) first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @s nvarchar(400), @s2 nvarchar(400);
DECLARE @id bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @zero bit = 0, @one bit = 1;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @fl nvarchar(10) = N'FLOC', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_targets';
DECLARE @code nvarchar(200), @nv nvarchar(400), @null_v nvarchar(400) = NULL;
DECLARE @u_req nvarchar(256) = N'tt.requester@example.test', @u_admin nvarchar(256) = N'tt.admin@example.test';
DECLARE @e1 int = -900011, @e2 int = -900002, @e3 int = -900012, @eor int = -900031, @f1 int = -900011;
DECLARE @t TABLE (target_code nvarchar(200) PRIMARY KEY, target_kind nvarchar(1), field_code nvarchar(64), target_table nvarchar(64), column_name nvarchar(128),
                  class_name nvarchar(20), characteristic_name nvarchar(30), change_action nvarchar(16), data_type nvarchar(10), decimals int, unit nvarchar(20),
                  list_source nvarchar(30), domain_name nvarchar(40), domain_parent_code nvarchar(40), resolved_class nvarchar(20), routing_class nvarchar(20),
                  current_value nvarchar(400), is_admin_only bit, is_atlas_only bit, is_ambiguous bit, is_shadowed bit);
DECLARE @fo1 TABLE (target_code nvarchar(200), target_kind nvarchar(1), field_code nvarchar(64), label nvarchar(100), target_table nvarchar(64), column_name nvarchar(128),
                    class_name nvarchar(20), characteristic_name nvarchar(30), change_action nvarchar(16), data_type nvarchar(10), max_length int, decimals int,
                    unit nvarchar(20), list_source nvarchar(30), current_value nvarchar(400), is_key_field bit, is_admin_only bit, is_blocked bit,
                    blocked_reason nvarchar(200), display_group nvarchar(12), display_order int);
DECLARE @fo2 TABLE (target_code nvarchar(200), value nvarchar(70), description nvarchar(100), sort_order int);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);

BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000020a1', @u_req,   N'TT requester', 1, N'test:t_request_targets'),
        (N'00000000-0000-4000-8000-0000000020a2', @u_admin, N'TT admin',     1, N'test:t_request_targets');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TT admin', N'Admin', N'ALL_ORCM', NULL, 1);

    INSERT INTO @t
    SELECT target_code, target_kind, field_code, target_table, column_name, class_name, characteristic_name, change_action, data_type, decimals, unit,
           list_source, domain_name, domain_parent_code, resolved_class, routing_class, current_value, is_admin_only, is_atlas_only, is_ambiguous, is_shadowed
    FROM app.fn_request_targets(@eq, @e1);

    /* ---- T1 the list of one heater ------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:MANUFACTURER' AND target_table = N'equipment' AND column_name = N'manufacturer' AND current_value = N'SYN FXT MFR' AND is_shadowed = 0)
        SET @txt += N' F:MANUFACTURER missing or wrong;';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'H:equipment.manufacturer' AND is_shadowed = 1 AND field_code = N'MANUFACTURER')
        SET @txt += N' H:equipment.manufacturer not shadowed by MANUFACTURER;';
    IF EXISTS (SELECT 1 FROM @t WHERE column_name = N'functional_location' OR target_code = N'F:FUNCTIONAL_LOCATION')
        SET @txt += N' the functional location is offered (F-03);';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'H:equipment.startup_date' AND data_type = N'DATE' AND is_shadowed = 0 AND current_value = N'2018-06-01')
        SET @txt += N' H:equipment.startup_date (DATE, 2018-06-01) missing;';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:FIRED_UNFIRED' AND target_table = N'equipment_characteristic' AND characteristic_name = N'VE_FIRED_OR_UNFIRED'
                   AND class_name IS NULL AND resolved_class = N'FXT_HEATER' AND list_source = N'CLASS_CHARACTERISTIC' AND current_value = N'UNFIRED' AND is_ambiguous = 0)
        SET @txt += N' F:FIRED_UNFIRED not resolved to FXT_HEATER with its list and value;';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:HEAT_DUTY' AND is_atlas_only = 1 AND resolved_class = N'FXT_HEATER' AND data_type = N'DECIMAL' AND unit = N'MMBTU/hr')
        SET @txt += N' F:HEAT_DUTY not ATLAS-only under the primary class;';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'C:FXT_HEATER:FXT_PRESSURE' AND data_type = N'DECIMAL' AND decimals = 2 AND unit = N'PSIG' AND current_value = N'10.00')
        SET @txt += N' C:FXT_HEATER:FXT_PRESSURE definition or value wrong;';
    IF NOT EXISTS (SELECT 1 FROM @t WHERE target_code = N'K:FXT_EXTRA' AND change_action = N'ADD_CLASS' AND is_shadowed = 1 AND field_code = N'EQUIP_CLASS')
        SET @txt += N' K:FXT_EXTRA missing or not shadowed by EQUIP_CLASS;';
    IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'K:FXT_HEATER')
        SET @txt += N' an assigned class is offered as a class to add;';
    IF EXISTS (SELECT 1 FROM @t WHERE routing_class IS NULL)
        SET @txt += N' a target has no routing class;';
    IF NOT EXISTS (SELECT 1 FROM app.vw_primary_class WHERE entity_type = N'EQUIPMENT' AND atlas_entity_id = @e2 AND primary_class = N'FXT_HEATER' AND class_count = 2)
        SET @txt += N' vw_primary_class wrong for -900002;';
    IF @txt = N'' PRINT 'OK   T1 the list of one heater: catalogued fields, shadowed raw codes, a header-only column, SAP definitions, ATLAS-only heat duty, no functional location';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T1' + @txt; END

    /* ---- T2 admin-only -------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:CLASS_TYPE' AND is_admin_only = 1)
       AND EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:OBJECT_TYPE' AND is_admin_only = 1)
       AND EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:EQUIP_CLASS' AND is_admin_only = 1)
       AND EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:MANUFACTURER' AND is_admin_only = 0)
        PRINT 'OK   T2 admin-only targets: class type, object type, class additions; manufacturer is not';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T2 the admin-only flags do not follow ADMIN_ONLY_TARGETS'; END

    /* ---- T3 ambiguous class ---------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.fn_request_targets(@eq, @e2) WHERE target_code = N'C:*:FXT_PRESSURE' AND is_ambiguous = 1 AND resolved_class IS NULL)
       AND EXISTS (SELECT 1 FROM app.fn_request_targets(@eq, @e2) WHERE target_code = N'C:FXT_VESSEL:FXT_PRESSURE' AND is_ambiguous = 0)
       AND EXISTS (SELECT 1 FROM app.fn_request_targets(@eq, @e2) WHERE target_code = N'C:FXT_HEATER:FXT_PRESSURE' AND is_ambiguous = 0 AND current_value = N'20.00')
        PRINT 'OK   T3 a characteristic two assigned classes define: C:* is ambiguous, the class-named codes are not';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T3 ambiguous characteristic rows wrong'; END

    /* ---- T4 domains ------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:OBJECT_TYPE' AND list_source = N'DOMAIN' AND domain_name = N'OBJECT_TYPE' AND domain_parent_code = N'M' AND current_value = N'HTR')
       AND EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:EQUIPMENT_USER_STATUS' AND list_source = N'DOMAIN' AND domain_name = N'EQUIPMENT_USER_STATUS' AND domain_parent_code IS NULL AND current_value = N'OPER')
        PRINT 'OK   T4 domain lists: object type under category M, user status from its domain';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T4 domain rows wrong'; END

    /* ---- T5 fn_value_check ------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @vc TABLE (k nvarchar(40) PRIMARY KEY, problem nvarchar(400));
    INSERT INTO @vc SELECT N'fired ok',     problem FROM app.fn_value_check(@eq, @e1, N'FIRED_UNFIRED', N'equipment_characteristic', NULL, NULL, N'VE_FIRED_OR_UNFIRED', N'SET', N'FIRED');
    INSERT INTO @vc SELECT N'fired warm',   problem FROM app.fn_value_check(@eq, @e1, N'FIRED_UNFIRED', N'equipment_characteristic', NULL, NULL, N'VE_FIRED_OR_UNFIRED', N'SET', N'WARM');
    INSERT INTO @vc SELECT N'fired lower',  problem FROM app.fn_value_check(@eq, @e1, N'FIRED_UNFIRED', N'equipment_characteristic', NULL, NULL, N'VE_FIRED_OR_UNFIRED', N'SET', N'fired');
    INSERT INTO @vc SELECT N'press ok',     problem FROM app.fn_value_check(@eq, @e1, NULL, N'equipment_characteristic', NULL, N'FXT_HEATER', N'FXT_PRESSURE', N'SET', N'-12.5');
    INSERT INTO @vc SELECT N'press text',   problem FROM app.fn_value_check(@eq, @e1, NULL, N'equipment_characteristic', NULL, N'FXT_HEATER', N'FXT_PRESSURE', N'SET', N'12,5');
    INSERT INTO @vc SELECT N'press dec',    problem FROM app.fn_value_check(@eq, @e1, NULL, N'equipment_characteristic', NULL, N'FXT_HEATER', N'FXT_PRESSURE', N'SET', N'1.234');
    INSERT INTO @vc SELECT N'mfr long',     problem FROM app.fn_value_check(@eq, @e1, N'MANUFACTURER', N'equipment', N'manufacturer', NULL, NULL, N'SET', REPLICATE(N'M', 31));
    INSERT INTO @vc SELECT N'date ok',      problem FROM app.fn_value_check(@eq, @e1, NULL, N'equipment', N'startup_date', NULL, NULL, N'SET', N'2020-01-31');
    INSERT INTO @vc SELECT N'date bad',     problem FROM app.fn_value_check(@eq, @e1, NULL, N'equipment', N'startup_date', NULL, NULL, N'SET', N'31/01/2020');
    INSERT INTO @vc SELECT N'status avfs',  problem FROM app.fn_value_check(@eq, @e1, N'EQUIPMENT_USER_STATUS', N'equipment', N'user_status_primary', NULL, NULL, N'SET', N'AVFS');
    INSERT INTO @vc SELECT N'status inac',  problem FROM app.fn_value_check(@eq, @e1, N'EQUIPMENT_USER_STATUS', N'equipment', N'user_status_primary', NULL, NULL, N'SET', N'INAC');
    INSERT INTO @vc SELECT N'class extra',   problem FROM app.fn_value_check(@eq, @e1, N'EQUIP_CLASS', N'equipment_class', NULL, N'FXT_EXTRA', NULL, N'ADD_CLASS', N'FXT_EXTRA');
    INSERT INTO @vc SELECT N'class assigned', problem FROM app.fn_value_check(@eq, @e1, N'EQUIP_CLASS', N'equipment_class', NULL, N'FXT_HEATER', NULL, N'ADD_CLASS', N'FXT_HEATER');
    INSERT INTO @vc SELECT N'class unknown', problem FROM app.fn_value_check(@eq, @e1, N'EQUIP_CLASS', N'equipment_class', NULL, N'NO_SUCH', NULL, N'ADD_CLASS', N'NO_SUCH');
    INSERT INTO @vc SELECT N'ambiguous',     problem FROM app.fn_value_check(@eq, @e2, NULL, N'equipment_characteristic', NULL, NULL, N'FXT_PRESSURE', N'SET', N'5');
    INSERT INTO @vc SELECT N'blank',         problem FROM app.fn_value_check(@eq, @e1, N'MANUFACTURER', N'equipment', N'manufacturer', NULL, NULL, N'SET', N'  ');
    SELECT @txt = ISNULL(STRING_AGG(CAST(k AS nvarchar(max)) + N'=' + ISNULL(problem, N'OK'), N'; '), N'')
    FROM @vc
    WHERE (k IN (N'fired ok', N'press ok', N'date ok', N'status avfs', N'class extra') AND problem IS NOT NULL)
       OR (k NOT IN (N'fired ok', N'press ok', N'date ok', N'status avfs', N'class extra') AND problem IS NULL);
    IF @txt = N'' PRINT 'OK   T5 fn_value_check: list (exact case), number, decimals, length, date, domain (INAC not settable), class additions, ambiguous, blank';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T5 ' + LEFT(@txt, 1500); END

    /* ---- T6 create refusals ------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @cases TABLE (seq int PRIMARY KEY, who nvarchar(256), etype nvarchar(10), aid int, code nvarchar(200), val nvarchar(400), expect int);
    INSERT INTO @cases VALUES
        (1,  @u_req,   N'EQUIPMENT', -900011, N'F:FUNCTIONAL_LOCATION',            N'SYN-FXT-FL-12', 50119),
        (2,  @u_req,   N'EQUIPMENT', -900011, N'H:equipment.functional_location',  N'SYN-FXT-FL-12', 50119),
        (3,  @u_req,   N'EQUIPMENT', -900011, N'C:FXT_VESSEL:FXT_PRESSURE',        N'5',             50118),
        (4,  @u_req,   N'EQUIPMENT', -900002, N'C:*:FXT_PRESSURE',                 N'5',             50117),
        (5,  @u_req,   N'EQUIPMENT', -900011, N'F:CLASS_TYPE',                     N'HEATER X',      50113),
        (6,  @u_req,   N'EQUIPMENT', -900011, N'X:anything',                       N'1',             50110),
        (7,  @u_req,   N'EQUIPMENT', -900011, N'F:NO_SUCH_FIELD',                  N'1',             50110),
        (8,  @u_req,   N'EQUIPMENT', -900011, N'F:FLOC_CLASS',                     N'FXT_YARD',      50112),
        (9,  @u_req,   N'EQUIPMENT', -900011, N'F:MANUFACTURER',                   NULL,             50124),
        (10, @u_req,   N'EQUIPMENT', -900011, N'F:MANUFACTURER',                   N'syn fxt mfr ',  0),
        (11, @u_req,   N'EQUIPMENT', -900011, N'F:MANUFACTURER',                   N'SYN FXT MFR',   50120),
        (12, @u_req,   N'EQUIPMENT', -900011, N'F:FIRED_UNFIRED',                  N'WARM',          50121),
        (13, @u_req,   N'EQUIPMENT', -900099, N'F:MANUFACTURER',                   N'X',             50115),
        (14, @u_req,   N'EQUIPMENT', -900011, N'C:*:FXT_PRESSURE',                 N'10',            50120);
    -- case 10 (a different letter case) is a real change: created, then withdrawn so it does not block later cases
    DECLARE @i int = 1, @who nvarchar(256), @etype nvarchar(10), @aid int, @expect int, @cancel_cmt nvarchar(100) = N'test cleanup';
    WHILE @i <= 14
    BEGIN
        SELECT @who = who, @etype = etype, @aid = aid, @code = code, @nv = val, @expect = expect FROM @cases WHERE seq = @i;
        SELECT @err = 0, @id = NULL;
        BEGIN TRY
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @etype, @atlas_entity_id = @aid, @target_code = @code,
                 @new_value = @nv, @reason = @why, @requested_by = @who, @emit_result = @zero,
                 @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        END TRY
        BEGIN CATCH
            SET @err = ERROR_NUMBER();
        END CATCH;
        IF @err <> @expect SET @txt += N' case ' + CAST(@i AS nvarchar(3)) + N' (' + @code + N') gave ' + CAST(@err AS nvarchar(12)) + N', expected ' + CAST(@expect AS nvarchar(12)) + N';';
        IF @expect = 0 AND @id IS NOT NULL
            EXEC app.usp_request_cancel @request_id = @id, @actor_email = @who, @comment = @cancel_cmt, @emit_result = @zero;
        SET @i += 1;
    END
    -- an admin may request an admin-only target
    SELECT @err = 0, @id = NULL;
    SET @code = N'F:CLASS_TYPE'; SET @nv = N'HEATER X';
    BEGIN TRY
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @e1, @target_code = @code,
             @new_value = @nv, @reason = @why, @requested_by = @u_admin, @emit_result = @zero,
             @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    IF @err <> 0 OR @out <> N'CREATED' SET @txt += N' the admin could not request F:CLASS_TYPE (' + CAST(@err AS nvarchar(12)) + N');';
    IF @txt = N'' PRINT 'OK   T6 create refuses: 50119 x2 (F-03), 50118, 50117, 50113 (an admin may), 50110 x2, 50112, 50124, 50120 x2, 50121, 50115';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T6' + LEFT(@txt, 1500); END

    /* ---- T7 the stored target ------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @code = N'F:FIRED_UNFIRED'; SET @nv = N'FIRED';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @e1, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND entity_type = N'EQUIPMENT' AND atlas_entity_id = @e1
                     AND target_table = N'equipment_characteristic' AND column_name IS NULL AND class_name IS NULL AND characteristic_name = N'VE_FIRED_OR_UNFIRED'
                     AND change_action = N'SET' AND field_code = N'FIRED_UNFIRED' AND old_value = N'UNFIRED' AND new_value = N'FIRED'
                     AND class_code = N'FXT_HEATER' AND target_key = N'equipment_characteristic||VE_FIRED_OR_UNFIRED'
                     AND equipment_number = 990000900011 AND functional_location = N'SYN-FXT-FL-11' AND profit_center_name = N'OP RES DB NM'
                     AND request_status = N'PENDING_RESPONSIBLE' AND target_label LIKE N'Fired%')
        SET @txt += N' F:FIRED_UNFIRED stored wrongly;';
    SET @code = N'H:equipment.model_number'; SET @nv = N'SYN-FXT-M2';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900012, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND field_code = N'MODEL_NUMBER' AND target_table = N'equipment'
                     AND column_name = N'model_number' AND target_key = N'equipment|model_number|')
        SET @txt += N' a raw shadowed code did not store the catalogued field code;';
    SET @code = N'C:FXT_VESSEL:FXT_PRESSURE'; SET @nv = N'5';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @e2, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND class_name = N'FXT_VESSEL' AND characteristic_name = N'FXT_PRESSURE'
                     AND field_code IS NULL AND old_value IS NULL AND class_code = N'FXT_VESSEL')
        SET @txt += N' a class-named characteristic stored wrongly;';
    SET @code = N'F:EQUIP_CLASS'; SET @nv = N'FXT_EXTRA';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900013, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @id AND target_table = N'equipment_class' AND change_action = N'ADD_CLASS'
                     AND class_name = N'FXT_EXTRA' AND new_value = N'FXT_EXTRA' AND old_value IS NULL AND target_key = N'equipment_class|+FXT_EXTRA'
                     AND class_code = N'FXT_EXTRA')
        SET @txt += N' a class addition stored wrongly (class = value, H-05);';
    IF @txt = N'' PRINT 'OK   T7 created requests store the explicit target: catalogued, raw shadowed, class-named, class addition; target keys';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T7' + @txt; END

    /* ---- T8 form options --------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @set1 tinyint = 1, @set2 tinyint = 2;
    INSERT INTO @fo1 EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = @e1, @only_set = @set1;
    INSERT INTO @fo2 EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = @e1, @only_set = @set2;
    IF EXISTS (SELECT 1 FROM @fo1 WHERE target_code LIKE N'H:equipment.manufacturer' OR target_code = N'C:*:VE_FIRED_OR_UNFIRED' OR column_name = N'functional_location')
        SET @txt += N' set 1 offers a shadowed row or the functional location;';
    IF NOT EXISTS (SELECT 1 FROM @fo1 WHERE target_code = N'F:CLASS_TYPE' AND is_blocked = 1 AND blocked_reason IS NOT NULL)
        SET @txt += N' F:CLASS_TYPE is not blocked for a non-admin;';
    IF NOT EXISTS (SELECT 1 FROM @fo1 WHERE target_code = N'F:MANUFACTURER' AND is_blocked = 0 AND current_value = N'SYN FXT MFR')
        SET @txt += N' F:MANUFACTURER missing from set 1;';
    SELECT @n = COUNT(*) FROM @fo2 WHERE target_code = N'F:FIRED_UNFIRED' AND value IN (N'FIRED', N'UNFIRED');
    IF @n <> 2 SET @txt += N' fired / unfired values: ' + CAST(@n AS nvarchar(5)) + N' of 2;';
    IF EXISTS (SELECT 1 FROM @fo2 WHERE target_code = N'F:EQUIPMENT_USER_STATUS' AND value = N'INAC')
       OR (SELECT COUNT(*) FROM @fo2 WHERE target_code = N'F:EQUIPMENT_USER_STATUS') <> 4
        SET @txt += N' user status values are not exactly AVFS, NOPE, OPER, DECM;';
    IF NOT EXISTS (SELECT 1 FROM @fo2 WHERE target_code = N'F:OBJECT_TYPE' AND value = N'HTR')
       OR EXISTS (SELECT 1 FROM @fo2 WHERE target_code = N'F:OBJECT_TYPE' AND value = N'TOOL')
        SET @txt += N' object types are not the category M list;';
    IF NOT EXISTS (SELECT 1 FROM @fo2 WHERE target_code = N'F:EQUIP_CLASS' AND value = N'FXT_EXTRA')
       OR EXISTS (SELECT 1 FROM @fo2 WHERE target_code = N'F:EQUIP_CLASS' AND value = N'FXT_HEATER')
        SET @txt += N' class values wrong (FXT_EXTRA offered, FXT_HEATER not);';
    SET @err = 0;
    BEGIN TRY
        EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = -900099, @only_set = @set1;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    IF @err <> 50332 SET @txt += N' unknown object gave ' + CAST(@err AS nvarchar(12)) + N', expected 50332;';
    IF @txt = N'' PRINT 'OK   T8 form options: no shadowed / ambiguous / functional-location row; drop-downs from the domains and the class lists; admin-only blocked; 50332';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T8' + @txt; END

    /* ---- T9 routing ---------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    DECLARE @rg_nm nvarchar(64), @rg_eor nvarchar(64);
    SELECT @rg_nm = responsible_group FROM app.change_request WHERE atlas_entity_id = @e1 AND field_code = N'FIRED_UNFIRED' AND request_status = N'PENDING_RESPONSIBLE';
    SET @code = N'F:MANUFACTURER'; SET @nv = N'SYN FXT MFR EOR';
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @eor, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rg_eor OUTPUT, @o_accountable_group = @ago OUTPUT;
    IF @rg_nm IS NULL OR @rg_eor IS NULL OR @rg_nm = N'UNROUTED' OR @rg_eor = N'UNROUTED' OR @rg_nm = @rg_eor
        SET @txt += N' OP RES DB NM -> ' + ISNULL(@rg_nm, N'NULL') + N', OP EOR -> ' + ISNULL(@rg_eor, N'NULL') + N' (expected two different routed groups);';
    INSERT INTO @route EXEC app.usp_route_resolve @entity_type = N'EQUIPMENT', @request_action = N'UPDATE', @profit_center_name = N'OP RES DB NM', @field_code = N'MANUFACTURER', @class_code = N'FXT_HEATER';
    IF NOT EXISTS (SELECT 1 FROM @route WHERE responsible_group = @rg_nm)
        SET @txt += N' the version-1 call of usp_route_resolve answers differently;';
    IF @txt = N'' PRINT 'OK   T9 routing: OP RES DB NM -> ' + @rg_nm + ', OP EOR -> ' + @rg_eor + '; the version-1 call answers the same';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T9' + @txt; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    /* ---- T10 nothing left ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE atlas_entity_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tt.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
        PRINT 'OK   T10 the rollback left no fixture row, test person or request behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T10 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_request_targets stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_request_targets RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_request_targets RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
