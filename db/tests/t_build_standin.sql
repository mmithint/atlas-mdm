/* =====================================================================
   t_build_standin.sql    MIG-1 test: dev.usp_build_golden (REQUEST), dev.usp_simulate_gold_event,
                          dev.usp_test_fixture, app.fn_gold_source (FINAL_PLAN_2.0/03 sections 3.2, 4.4, 5)
   Needs : de_mirror_ddl, the three dev procedures, app.fn_gold_source (bundles mig1_1, mig1_2).
   Fixture mode: sets the session flag, loads fixture STANDIN, inserts its own approved changes
   (request ids -900101 ..), and ROLLS EVERYTHING BACK; the flag is reset at the end and on error.
   app.approved_change arrives with migration 0008 (MIG-2). Until then this test creates it inside its
   own transaction, in the shape of 09 section 4.4, and the rollback removes it again. Once 0008 has
   run, the real table is used (its foreign key to app.change_request is switched off inside the
   transaction, so the test needs no request rows; the rollback switches it back on).

   B1  fn_gold_source in a test session: DEV, the stand-in, fixture flag seen
   B2  header SET (trim / case ignored in the old value) -> APPLIED, PendingSAP, value written, event, row status
   B3  the same request again -> ALREADY_APPLIED, nothing new written
   B4  characteristic SET, class found from the definitions -> APPLIED under that class
   B5  old value no longer current -> STALE recorded (applied_change row + event), value unchanged
   B6  numbers compare as numbers (10 = 10.00) -> APPLIED
   B7  a later change on the same target -> APPLIED, the earlier one Superseded (+ SUPERSEDED event)
   B8  characteristic defined by two assigned classes, no class named -> ERROR "ambiguous", nothing written
   B9  the same characteristic with the class named -> APPLIED (row added under that class)
   B10 characteristic with no SAP definition -> APPLIED, AtlasOnly, under the primary class
   B11 no approved change -> NOT_ELIGIBLE
   B12 object NotInSAP -> NOT_ELIGIBLE
   B13 ADD_CLASS -> APPLIED, class added with the next class_seq; again -> STALE (already assigned)
   B14 FLOC header SET -> APPLIED
   B15 functional_location (F-03) -> ERROR, nothing written
   B16 simulated SUBMITTED then SAP_VERIFIED -> InSync, closed, SAP value = approved; MISMATCH keeps the gold value
   B17 a disallowed simulated move -> 50712; FULL mode on the stand-in -> 50701
   Final line: `t_build_standin RESULT: ...`
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;   -- the expected refusals (B17) must not doom the test's transaction

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_build_standin wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'dev.usp_build_golden', N'P') IS NULL OR OBJECT_ID(N'dev.usp_simulate_gold_event', N'P') IS NULL
   OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL OR OBJECT_ID(N'app.fn_gold_source') IS NULL
   OR OBJECT_ID(N'dev.gold_applied_change', N'U') IS NULL
BEGIN
    PRINT 'FAIL t_build_standin the mirror or a dev procedure is missing: run mig1_1_mirror and mig1_2_views first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0;
DECLARE @one int = 1, @flag_name nvarchar(128) = N'atlas_fixture', @fx nvarchar(40) = N'STANDIN';
DECLARE @mode nvarchar(10) = N'REQUEST', @actor nvarchar(256) = N'system:t_build_standin', @zero bit = 0;
DECLARE @id bigint, @run int, @out nvarchar(16), @msg nvarchar(400), @sync nvarchar(12), @aid int, @n int, @v nvarchar(400);
DECLARE @ev_before int, @ev_after int, @ev bigint, @erun int, @err int;
DECLARE @t datetime2(3) = SYSUTCDATETIME();
DECLARE @scaffold bit = 0;

BEGIN TRY
    EXEC sys.sp_set_session_context @key = @flag_name, @value = @one;
    BEGIN TRANSACTION;

    IF OBJECT_ID(N'app.approved_change', N'U') IS NULL
    BEGIN
        EXEC (N'CREATE TABLE app.approved_change
        (
            change_request_id bigint NOT NULL,
            entity_type nvarchar(10) NOT NULL,
            atlas_entity_id int NULL,
            target_table nvarchar(64) NOT NULL,
            column_name nvarchar(128) NULL,
            class_name nvarchar(20) NULL,
            characteristic_name nvarchar(30) NULL,
            change_action nvarchar(16) NOT NULL,
            old_value nvarchar(400) NULL,
            new_value nvarchar(400) NULL,
            approved_by nvarchar(256) NOT NULL,
            approved_at_utc datetime2(3) NOT NULL,
            CONSTRAINT pk_approved_change_scaffold PRIMARY KEY (change_request_id)
        )');
        SET @scaffold = 1;
        PRINT 'INFO app.approved_change does not exist yet (0008, MIG-2): a scaffold in the 09 section 4.4 shape is used and rolled back';
    END
    ELSE
        EXEC (N'ALTER TABLE app.approved_change NOCHECK CONSTRAINT ALL');

    EXEC dev.usp_test_fixture @fixture = @fx;

    INSERT INTO app.approved_change
        (change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name, change_action, old_value, new_value, approved_by, approved_at_utc)
    VALUES
        (-900102, N'EQUIPMENT', -900001, N'equipment',                N'manufacturer', NULL,         NULL,           N'SET',       N' syn fxt mfr ', N'SYN FXT MFR 2', N'fxt.approver@example.test', @t),
        (-900104, N'EQUIPMENT', -900001, N'equipment_characteristic', NULL,            NULL,         N'FXT_FIRED',    N'SET',       N'UNFIRED',       N'FIRED',         N'fxt.approver@example.test', @t),
        (-900105, N'EQUIPMENT', -900001, N'equipment_characteristic', NULL,            NULL,         N'FXT_PRESSURE', N'SET',       N'99',            N'15',            N'fxt.approver@example.test', @t),
        (-900106, N'EQUIPMENT', -900001, N'equipment_characteristic', NULL,            NULL,         N'FXT_PRESSURE', N'SET',       N'10',            N'12.5',          N'fxt.approver@example.test', @t),
        (-900107, N'EQUIPMENT', -900001, N'equipment',                N'manufacturer', NULL,         NULL,           N'SET',       N'SYN FXT MFR 2', N'SYN FXT MFR 3', N'fxt.approver@example.test', @t),
        (-900108, N'EQUIPMENT', -900002, N'equipment_characteristic', NULL,            NULL,         N'FXT_PRESSURE', N'SET',       N'20',            N'25',            N'fxt.approver@example.test', @t),
        (-900109, N'EQUIPMENT', -900002, N'equipment_characteristic', NULL,            N'FXT_VESSEL', N'FXT_PRESSURE', N'SET',      NULL,             N'5',             N'fxt.approver@example.test', @t),
        (-900110, N'EQUIPMENT', -900001, N'equipment_characteristic', NULL,            NULL,         N'FXT_DUTY',     N'SET',       NULL,             N'3.5',           N'fxt.approver@example.test', @t),
        (-900112, N'EQUIPMENT', -900003, N'equipment',                N'manufacturer', NULL,         NULL,           N'SET',       N'SYN FXT MFR',   N'SYN FXT MFR X', N'fxt.approver@example.test', @t),
        (-900113, N'EQUIPMENT', -900001, N'equipment_class',          NULL,            N'FXT_EXTRA', NULL,           N'ADD_CLASS', NULL,             N'FXT_EXTRA',     N'fxt.approver@example.test', @t),
        (-900114, N'EQUIPMENT', -900001, N'equipment_class',          NULL,            N'FXT_EXTRA', NULL,           N'ADD_CLASS', NULL,             N'FXT_EXTRA',     N'fxt.approver@example.test', @t),
        (-900115, N'FLOC',      -900001, N'floc',                     N'functional_location_description', NULL, NULL, N'SET',    N'SYN FXT SLOT 1', N'SYN FXT SLOT 1A', N'fxt.approver@example.test', @t),
        (-900116, N'EQUIPMENT', -900001, N'equipment',                N'functional_location', NULL,  NULL,           N'SET',       N'SYN-FXT-FL-1',  N'SYN-ELSEWHERE', N'fxt.approver@example.test', @t);

    /* B1 ------------------------------------------------------------------ */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.fn_gold_source() WHERE gold_source = N'DEV' AND build_procedure = N'dev.usp_build_golden' AND is_fixture_session = 1)
        PRINT 'OK   B1 fn_gold_source in a test session: DEV, dev.usp_build_golden, fixture flag seen';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B1 fn_gold_source does not answer DEV / dev.usp_build_golden / fixture 1 in a test session'; END

    /* B2 ------------------------------------------------------------------ */
    SET @id = -900102;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED' AND @sync = N'PendingSAP' AND @aid = -900001 AND @run IS NOT NULL
       AND EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id = -900001 AND manufacturer = N'SYN FXT MFR 2' AND sap_sync_status = N'PendingSAP')
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'PendingSAP' AND sap_value_at_apply = N'SYN FXT MFR' AND applied_at_utc IS NOT NULL)
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE change_request_id = @id AND event_type = N'APPLIED' AND build_run_id = @run)
       AND EXISTS (SELECT 1 FROM dev.gold_build_run WHERE build_run_id = @run AND mode = N'REQUEST' AND status = N'SUCCEEDED' AND changes_applied = 1)
        PRINT 'OK   B2 header SET -> APPLIED, PendingSAP, value written, APPLIED event with its build run, header row PendingSAP';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B2 header SET: outcome ' + ISNULL(@out, N'(null)') + ', sync ' + ISNULL(@sync, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B3 ------------------------------------------------------------------ */
    SELECT @ev_before = COUNT(*) FROM dev.gold_sync_event;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SELECT @ev_after = COUNT(*) FROM dev.gold_sync_event;
    SELECT @n = COUNT(*) FROM dev.gold_applied_change WHERE change_request_id = @id;
    SET @checks += 1;
    IF @out = N'ALREADY_APPLIED' AND @sync = N'PendingSAP' AND @aid = -900001 AND @ev_after = @ev_before AND @n = 1
        PRINT 'OK   B3 the same request again -> ALREADY_APPLIED (PendingSAP, same id), no new event';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B3 repeat call: outcome ' + ISNULL(@out, N'(null)') + ', events before/after ' + CAST(@ev_before AS varchar(12)) + '/' + CAST(@ev_after AS varchar(12)); END

    /* B4 ------------------------------------------------------------------ */
    SET @id = -900104;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED' AND @sync = N'PendingSAP'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND equip_class = N'FXT_HEATER' AND characteristic = N'FXT_FIRED' AND characteristic_value = N'FIRED' AND sap_sync_status = N'PendingSAP')
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND class_name = N'FXT_HEATER')
        PRINT 'OK   B4 characteristic SET, class found from the definitions (FXT_HEATER) -> APPLIED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B4 characteristic SET: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B5 ------------------------------------------------------------------ */
    SET @id = -900105;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'STALE' AND @sync = N'Stale'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND characteristic = N'FXT_PRESSURE' AND characteristic_value = N'10.00')
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'Stale' AND closed_at_utc IS NOT NULL AND applied_at_utc IS NULL)
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE change_request_id = @id AND event_type = N'STALE' AND build_run_id = @run)
        PRINT 'OK   B5 old value no longer current -> STALE recorded (applied_change row + STALE event), value unchanged';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B5 stale: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B6 ------------------------------------------------------------------ */
    SET @id = -900106;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND characteristic = N'FXT_PRESSURE' AND characteristic_value = N'12.5')
        PRINT 'OK   B6 numbers compare as numbers (requester saw 10, gold holds 10.00) -> APPLIED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B6 numeric compare: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B7 ------------------------------------------------------------------ */
    SET @id = -900107;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED'
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = -900102 AND sync_status = N'Superseded' AND superseded_by_request_id = @id AND closed_at_utc IS NOT NULL)
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE change_request_id = -900102 AND event_type = N'SUPERSEDED' AND build_run_id = @run)
       AND EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id = -900001 AND manufacturer = N'SYN FXT MFR 3')
        PRINT 'OK   B7 a later change on the same target -> APPLIED; the earlier one Superseded, with a SUPERSEDED event';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B7 supersede: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B8 ------------------------------------------------------------------ */
    SET @id = -900108;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'ERROR' AND @msg LIKE N'%mbiguous%'
       AND NOT EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id)
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900002 AND characteristic = N'FXT_PRESSURE' AND characteristic_value = N'20.00')
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE change_request_id = @id AND event_type = N'ERROR')
       AND EXISTS (SELECT 1 FROM dev.gold_build_run WHERE build_run_id = @run AND status = N'FAILED')
        PRINT 'OK   B8 characteristic defined by two assigned classes, no class named -> ERROR "ambiguous", nothing applied, ERROR event, run FAILED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B8 ambiguous class: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B9 ------------------------------------------------------------------ */
    SET @id = -900109;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED' AND @sync = N'PendingSAP'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900002 AND equip_class = N'FXT_VESSEL' AND characteristic = N'FXT_PRESSURE' AND characteristic_value = N'5')
        PRINT 'OK   B9 the same characteristic with the class named (FXT_VESSEL) -> APPLIED, row added under that class';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B9 named class: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B10 ----------------------------------------------------------------- */
    SET @id = -900110;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED' AND @sync = N'AtlasOnly'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND equip_class = N'FXT_HEATER' AND characteristic = N'FXT_DUTY' AND characteristic_value = N'3.5' AND sap_sync_status = N'AtlasOnly')
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'AtlasOnly' AND sap_value_current IS NULL)
        PRINT 'OK   B10 characteristic with no SAP definition -> APPLIED, AtlasOnly, under the primary class';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B10 ATLAS-only: outcome ' + ISNULL(@out, N'(null)') + ', sync ' + ISNULL(@sync, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B11 ----------------------------------------------------------------- */
    SET @id = -900199;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'NOT_ELIGIBLE' AND NOT EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id)
        PRINT 'OK   B11 no approved change -> NOT_ELIGIBLE';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B11 no approved change: outcome ' + ISNULL(@out, N'(null)'); END

    /* B12 ----------------------------------------------------------------- */
    SET @id = -900112;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'NOT_ELIGIBLE' AND @msg LIKE N'%NotInSAP%'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id = -900003 AND manufacturer = N'SYN FXT MFR')
        PRINT 'OK   B12 object no longer in SAP -> NOT_ELIGIBLE, nothing changed (H-18)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B12 NotInSAP: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B13 ----------------------------------------------------------------- */
    SET @id = -900113;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @v = @out;
    SET @id = -900114;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @v = N'APPLIED' AND @out = N'STALE'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_class WHERE atlas_equipment_id = -900001 AND equip_class = N'FXT_EXTRA' AND class_seq = 2 AND sap_sync_status = N'PendingSAP')
       AND EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = -900113 AND change_action = N'ADD_CLASS' AND class_name = N'FXT_EXTRA')
        PRINT 'OK   B13 ADD_CLASS -> APPLIED (class_seq 2, PendingSAP); the same class again -> STALE (already assigned)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B13 ADD_CLASS: first ' + ISNULL(@v, N'(null)') + ', second ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B14 ----------------------------------------------------------------- */
    SET @id = -900115;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'APPLIED'
       AND EXISTS (SELECT 1 FROM dev.gold_floc WHERE atlas_floc_id = -900001 AND functional_location_description = N'SYN FXT SLOT 1A' AND sap_sync_status = N'PendingSAP')
        PRINT 'OK   B14 FLOC header SET -> APPLIED, FLOC row PendingSAP';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B14 FLOC header: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B15 ----------------------------------------------------------------- */
    SET @id = -900116;
    EXEC dev.usp_build_golden @mode = @mode, @change_request_id = @id, @actor = @actor, @emit_result = @zero,
         @o_build_run_id = @run OUTPUT, @o_outcome = @out OUTPUT, @o_message = @msg OUTPUT, @o_sync_status = @sync OUTPUT, @o_atlas_entity_id = @aid OUTPUT;
    SET @checks += 1;
    IF @out = N'ERROR' AND @msg LIKE N'%F-03%'
       AND EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id = -900001 AND functional_location = N'SYN-FXT-FL-1')
        PRINT 'OK   B15 functional_location -> ERROR (no moves, F-03), nothing changed';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B15 functional_location: outcome ' + ISNULL(@out, N'(null)') + ', message ' + ISNULL(@msg, N'(null)'); END

    /* B16 ----------------------------------------------------------------- */
    DECLARE @ev_sub nvarchar(24) = N'SUBMITTED', @ev_ver nvarchar(24) = N'SAP_VERIFIED', @ev_mis nvarchar(24) = N'SAP_MISMATCH', @ev_rej nvarchar(24) = N'SAP_REJECTED';
    DECLARE @batch int = -1, @sapv nvarchar(400) = N'11';
    SET @id = -900104;
    EXEC dev.usp_simulate_gold_event @event_type = @ev_sub, @change_request_id = @id, @export_batch_id = @batch, @actor = @actor, @o_event_id = @ev OUTPUT, @o_build_run_id = @erun OUTPUT;
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'Submitted' AND submitted_at_utc IS NOT NULL AND export_batch_id = -1)
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE event_id = @ev AND event_type = N'SUBMITTED' AND build_run_id = @erun)
       AND EXISTS (SELECT 1 FROM dev.gold_build_run WHERE build_run_id = @erun AND mode = N'STATUS')
        PRINT 'OK   B16a simulated SUBMITTED -> Submitted, in batch -1, event with a STATUS build run';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B16a simulated SUBMITTED'; END
    EXEC dev.usp_simulate_gold_event @event_type = @ev_ver, @change_request_id = @id, @actor = @actor, @o_event_id = @ev OUTPUT, @o_build_run_id = @erun OUTPUT;
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'InSync' AND closed_at_utc IS NOT NULL AND sap_value_current = N'FIRED')
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE event_id = @ev AND event_type = N'SAP_VERIFIED')
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND characteristic = N'FXT_FIRED' AND sap_sync_status = N'InSync')
        PRINT 'OK   B16b simulated SAP_VERIFIED -> InSync, closed, SAP value = approved value, characteristic row InSync';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B16b simulated SAP_VERIFIED'; END
    SET @id = -900106;
    EXEC dev.usp_simulate_gold_event @event_type = @ev_mis, @change_request_id = @id, @sap_value = @sapv, @actor = @actor, @o_event_id = @ev OUTPUT, @o_build_run_id = @erun OUTPUT;
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id = @id AND sync_status = N'Mismatch' AND sap_value_current = N'11')
       AND EXISTS (SELECT 1 FROM dev.gold_equipment_characteristic WHERE atlas_equipment_id = -900001 AND characteristic = N'FXT_PRESSURE' AND characteristic_value = N'12.5')
       AND EXISTS (SELECT 1 FROM dev.gold_sync_event WHERE event_id = @ev AND event_type = N'SAP_MISMATCH' AND new_value = N'11')
        PRINT 'OK   B16c simulated SAP_MISMATCH -> Mismatch with the SAP value; gold keeps the approved value (G-06)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B16c simulated SAP_MISMATCH'; END

    /* B17 ----------------------------------------------------------------- */
    SET @err = NULL;
    BEGIN TRY
        SET @id = -900106;   -- Mismatch: SAP_REJECTED needs Submitted
        EXEC dev.usp_simulate_gold_event @event_type = @ev_rej, @change_request_id = @id, @actor = @actor, @o_event_id = @ev OUTPUT, @o_build_run_id = @erun OUTPUT;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    SET @checks += 1;
    IF @err = 50712 PRINT 'OK   B17a a disallowed simulated move (SAP_REJECTED from Mismatch) -> 50712';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B17a disallowed simulated move: error ' + ISNULL(CAST(@err AS varchar(12)), 'none'); END
    SET @err = NULL;
    BEGIN TRY
        DECLARE @full nvarchar(10) = N'FULL';
        EXEC dev.usp_build_golden @mode = @full, @actor = @actor, @emit_result = @zero, @o_outcome = @out OUTPUT;
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    SET @checks += 1;
    IF @err = 50701 PRINT 'OK   B17b FULL mode on the stand-in -> 50701 (the nightly build is the data engineer''s)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B17b FULL mode: error ' + ISNULL(CAST(@err AS varchar(12)), 'none'); END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = @flag_name, @value = NULL;

    /* after the rollback nothing of the test is left */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM dev.gold_applied_change WHERE change_request_id BETWEEN -900199 AND -900101)
       AND (@scaffold = 0 OR OBJECT_ID(N'app.approved_change', N'U') IS NULL)
        PRINT 'OK   B18 after the rollback no fixture row, applied change or scaffold is left';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL B18 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = @flag_name, @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_build_standin stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_build_standin RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_build_standin RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
