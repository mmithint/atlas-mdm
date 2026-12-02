/* =====================================================================
   t_new_record.sql          APP-7b New heater request (PLAN_3.0/11 section 9; decisions D-85, D-113 to D-120)
   Objects: app.fn_new_record_fields, app.fn_new_record_problem, app.fn_new_record_missing, app.usp_new_record_parent_search,
            app.usp_new_record_candidates, app.usp_new_record_submit, app.usp_new_record_complete, app.usp_new_record_read,
            app.usp_request_decide (50145, the H: column fix D-115), app.usp_request_resubmit (50167), app.usp_file_register
            and app.usp_file_list (a new heater's photos).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   value, a FLOC, a class or a group. Synthetic people tn.*@example.test and synthetic tags SYN-7B-... exist only inside the
   transaction. The parent FLOC is found at run time (D-93): exists in SAP, not deleted, a profit centre, a maintenance
   plant, no new heater request yet. Final line: `t_new_record RESULT: ...`

   N1  the fields: 4 identity fields; at least one required before the final approval; no field targets the functional
       location column directly or the profit centre; the source of the required list (INFO)
   N2  parent search: fewer than 2 characters 50820; the FLOC is found by its code
   N3  refusals: unregistered 50801; unknown field 50810; no Tech ID and no P&ID tag 50813; unknown class 50812; a user status
       not allowed on create 50812 (when the list has one); a FLOC not in SAP 50804 (when the seed has one)
   N4  submit (desktop, with a form id): CREATED, NEW_RECORD / CREATE / CREATE_EQUIPMENT, no ATLAS id, new value = the Tech ID,
       class_code = the class, routed (INFO when UNROUTED); value rows with the parent FLOC and the FLOC's pre-filled plant;
       a NEW_EQUIPMENT visit row with the request id; event CREATED
   N5  the same form id again: EXISTING with the same request; another person 50806
   N6  duplicates (D-116): the same Tech ID on the same FLOC 50815 naming the open request; the candidates list it as
       blocking; an equipment of gold at its own FLOC with its Tech ID 50814 (SKIP when none)
   N7  "Details for SAP" (D-119): an outsider 50835; an identity field 50836; a bad date 50837; the responsible stage may
       approve incomplete; the final approval 50145 while incomplete; an admin completes it (VALUE_PROVIDED event, nothing
       missing); then the final approval writes app.approved_change (CREATE_EQUIPMENT, no ATLAS id, new value = Tech ID) and
       app.approved_change_value rows that name only real gold.equipment columns (D-115), the parent FLOC and the class
   N8  return and send again (D-118): usp_request_resubmit 50167; usp_new_record_submit @request_id RESUBMITTED, pending
       again, routed again
   N9  a photo of the new heater visit is indexed on the request (link basis FLOC) and listed with it
   N10 the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_new_record wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_new_record_submit', N'P') IS NULL OR NOT EXISTS (SELECT 1 FROM app.field_catalog WHERE field_code = N'PID_TAG')
BEGIN
    PRINT 'FAIL t_new_record run the APP-7b seed and object bundles first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @emsg nvarchar(2048);
DECLARE @u nvarchar(256) = N'tn.field@example.test', @u2 nvarchar(256) = N'tn.other@example.test', @adm nvarchar(256) = N'tn.admin@example.test',
        @ghost nvarchar(256) = N'tn.ghost@example.test';
DECLARE @floc int, @floc_code nvarchar(40), @cls nvarchar(20), @tech nvarchar(25) = N'SYN-7B-0001', @tech2 nvarchar(25) = N'SYN-7B-0002',
        @tech3 nvarchar(25) = N'SYN-7B-0003', @q nvarchar(100);
DECLARE @s1 uniqueidentifier = NEWID(), @s2 uniqueidentifier = NEWID(), @s3 uniqueidentifier = NEWID();
DECLARE @vals nvarchar(max), @rid bigint, @rref nvarchar(12), @rout nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @rid2 bigint, @rid0 bigint;
DECLARE @zero bit = 0, @one bit = 1, @approve nvarchar(10) = N'APPROVE', @ret nvarchar(10) = N'RETURN', @cmt nvarchar(100) = N't_new_record';
DECLARE @status nvarchar(24), @ns nvarchar(24), @na bit, @changed int;
DECLARE @found TABLE (atlas_floc_id int, functional_location nvarchar(40), description nvarchar(100), primary_floc_class nvarchar(20),
                      profit_center_name nvarchar(40), equipment_count int);
DECLARE @cand TABLE (source nvarchar(8), match_on nvarchar(12), is_blocking bit, atlas_equipment_id int, equipment_number bigint,
                     equipment_description nvarchar(40), equip_class nvarchar(20), equipment_tag_number nvarchar(25), pid_tag nvarchar(60),
                     serial_number nvarchar(30), functional_location nvarchar(40), atlas_floc_id int, request_id bigint, request_ref nvarchar(12),
                     request_status nvarchar(24));
DECLARE @fill TABLE (seq int IDENTITY(1,1) PRIMARY KEY, field_code nvarchar(64), value nvarchar(400));
DECLARE @files TABLE (file_id bigint, photo_slot nvarchar(20), file_name nvarchar(200), content_type nvarchar(100), size_bytes bigint,
                      captured_at_utc datetime2(3), uploaded_at_utc datetime2(3), uploaded_by nvarchar(256), submission_id uniqueidentifier);
DECLARE @reg_out TABLE (file_id bigint, photo_slot nvarchar(20), file_name nvarchar(200), size_bytes bigint);

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a7b01', @u,   N'TN field', 1, N'test:t_new_record'),
        (N'00000000-0000-4000-8000-0000000a7b02', @u2,  N'TN other', 1, N'test:t_new_record'),
        (N'00000000-0000-4000-8000-0000000a7b03', @adm, N'TN admin', 1, N'test:t_new_record');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @adm, N'TN admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- setup: a parent FLOC and a class ------------------------------------------------------------------------- */
    SELECT TOP (1) @floc = f.atlas_floc_id, @floc_code = f.functional_location
    FROM app.vw_gold_floc AS f
    WHERE f.functional_location_id IS NOT NULL AND ISNULL(f.is_deleted, 0) = 0 AND NULLIF(f.profit_center_name, N'') IS NOT NULL
      AND NULLIF(f.maintenance_plant, N'') IS NOT NULL AND LEN(f.functional_location) >= 2
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.source_type = N'NEW_RECORD' AND r.functional_location = f.functional_location)
      AND EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e WHERE e.atlas_floc_id = f.atlas_floc_id)
    ORDER BY f.atlas_floc_id;
    -- a class the heaters of the seed use, else any currently valid equipment class
    SELECT TOP (1) @cls = d.class
    FROM app.vw_ref_class_characteristic_def AS d
    WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1
      AND EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e WHERE e.primary_equip_class = d.class)
    ORDER BY d.class;
    IF @cls IS NULL
        SELECT TOP (1) @cls = d.class FROM app.vw_ref_class_characteristic_def AS d
        WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1 ORDER BY d.class;

    /* ---- N1 the fields ---------------------------------------------------------------------------------------------- */
    SET @checks += 1; SET @txt = N'';
    IF (SELECT COUNT(*) FROM app.fn_new_record_fields() WHERE section = N'IDENTITY') <> 4 SET @txt += N' not 4 identity fields;';
    IF NOT EXISTS (SELECT 1 FROM app.fn_new_record_fields() WHERE is_required_final = 1) SET @txt += N' nothing required before the final approval;';
    -- V4-3a (D-155): his Standard Class is the identity class picker, never a second required field
    IF EXISTS (SELECT 1 FROM app.fn_new_record_fields() WHERE column_name = N'primary_equip_class') SET @txt += N' the standard class is asked for twice (primary_equip_class);';
    IF EXISTS (SELECT 1 FROM app.fn_new_record_fields() WHERE column_name IN (N'functional_location', N'profit_center', N'profit_center_name'))
        SET @txt += N' a field targets the FLOC or the profit centre;';
    IF EXISTS (SELECT 1 FROM app.fn_new_record_fields() GROUP BY field_code HAVING COUNT(*) > 1) SET @txt += N' a field code twice;';
    IF @txt = N'' PRINT 'OK   N1 fields: 4 identity fields, required-before-final present, no FLOC or profit centre field';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL N1' + @txt; END
    SELECT @n = COUNT(*) FROM app.fn_new_record_fields() WHERE is_required_final = 1;
    SELECT @n2 = COUNT(*) FROM app.fn_new_record_fields() WHERE section = N'SAP';
    DECLARE @src nvarchar(10) = (SELECT TOP (1) required_source FROM app.fn_new_record_fields());
    PRINT 'INFO N1 required source ' + ISNULL(@src, N'?') + ': ' + CAST(@n AS varchar(12)) + ' required before the final approval, '
        + CAST(@n2 AS varchar(12)) + ' fields in Details for SAP';

    IF @floc IS NULL OR @cls IS NULL
    BEGIN
        SET @checks += 9; SET @skips += 9;
        PRINT 'SKIP N2-N9 no parent FLOC qualifies (in SAP, not deleted, profit centre, maintenance plant, equipment, no new heater request) or no equipment class';
    END
    ELSE IF NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1 AND r.can_submit_requests = 1)
    BEGIN
        SET @checks += 9; SET @skips += 9;
        PRINT 'SKIP N2-N9 a registered person without roles may not submit here: report it';
    END
    ELSE
    BEGIN
        /* ---- N2 parent search --------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @q = N'x';
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_parent_search @q = @q; END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
        IF @err <> 50820 SET @txt += N' one character gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @q = @floc_code;
        INSERT INTO @found EXEC app.usp_new_record_parent_search @q = @q;
        IF NOT EXISTS (SELECT 1 FROM @found WHERE atlas_floc_id = @floc) SET @txt += N' the FLOC is not found by its code;';
        IF @txt = N'' PRINT 'OK   N2 parent search: short text 50820, found by code';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N2' + @txt; END

        /* ---- N3 refusals ------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @tech))
                     AS x (field_code, value) FOR JSON PATH);
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @ghost, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50801 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @vals = N'[{"field_code":"NO_SUCH_FIELD","value":"1"},{"field_code":"EQUIP_CLASS","value":"' + @cls + N'"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50810 SET @txt += N' unknown field gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater')) AS x (field_code, value) FOR JSON PATH);
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50813 SET @txt += N' no tag gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', N'SYN-NOCLASS'), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @tech))
                     AS x (field_code, value) FOR JSON PATH);
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50812 SET @txt += N' unknown class gave ' + CAST(@err AS nvarchar(12)) + N';';
        -- a user status that is active but not allowed on create (DECM in the handoff), when the list has one
        DECLARE @bad_status nvarchar(40) = (SELECT TOP (1) d.code FROM app.vw_ref_domain_value AS d
                                            JOIN app.field_catalog AS c ON c.field_code = N'EQUIPMENT_USER_STATUS' AND c.domain_name = d.domain
                                            WHERE d.is_active = 1 AND d.allowed_on_create = 0 ORDER BY d.code);
        IF @bad_status IS NOT NULL
        BEGIN
            SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @tech),
                                               (N'EQUIPMENT_USER_STATUS', @bad_status)) AS x (field_code, value) FOR JSON PATH);
            SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50812 SET @txt += N' a status not allowed on create gave ' + CAST(@err AS nvarchar(12)) + N';';
        END
        ELSE PRINT 'INFO N3 no active user status is barred on create: that refusal was not tried';
        DECLARE @nosap int = (SELECT TOP (1) f.atlas_floc_id FROM app.vw_gold_floc AS f WHERE f.functional_location_id IS NULL ORDER BY f.atlas_floc_id);
        IF @nosap IS NOT NULL
        BEGIN
            SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @tech))
                         AS x (field_code, value) FOR JSON PATH);
            SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @nosap, @values_json = @vals, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50804 SET @txt += N' a FLOC not in SAP gave ' + CAST(@err AS nvarchar(12)) + N';';
        END
        ELSE PRINT 'INFO N3 every FLOC of the seed exists in SAP: the "not in SAP" refusal was not tried';
        IF EXISTS (SELECT 1 FROM app.change_request WHERE requested_by IN (@u, @ghost)) SET @txt += N' a refusal left a request;';
        IF @txt = N'' PRINT 'OK   N3 refusals: 50801, 50810, 50813, 50812 (and the optional ones above), nothing written';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N3' + @txt; END

        /* ---- N4 submit (desktop) ----------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @tech),
                                           (N'MANUFACTURER', N'SYN maker')) AS x (field_code, value) FOR JSON PATH);
        EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @submission_id = @s1,
             @emit_result = @zero, @o_request_id = @rid OUTPUT, @o_request_ref = @rref OUTPUT, @o_outcome = @rout OUTPUT,
             @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
        IF ISNULL(@rout, N'') <> N'CREATED' SET @txt += N' outcome ' + ISNULL(@rout, N'NULL') + N';';
        IF NOT EXISTS (SELECT 1 FROM app.change_request AS r
                       WHERE r.request_id = @rid AND r.source_type = N'NEW_RECORD' AND r.request_action = N'CREATE' AND r.change_action = N'CREATE_EQUIPMENT'
                         AND r.atlas_entity_id IS NULL AND r.new_value = @tech AND r.class_code = @cls AND r.target_table = N'equipment'
                         AND r.functional_location = @floc_code AND r.request_status = N'PENDING_RESPONSIBLE')
            SET @txt += N' the request row is not as expected;';
        IF NOT EXISTS (SELECT 1 FROM app.new_record_value WHERE request_id = @rid AND field_code = N'H:equipment.functional_location' AND value = @floc_code)
            SET @txt += N' no parent FLOC value row;';
        IF NOT EXISTS (SELECT 1 FROM app.new_record_value AS v JOIN app.fn_new_record_fields() AS f ON f.field_code = v.field_code
                       WHERE v.request_id = @rid AND f.column_name = N'maintenance_plant')
            SET @txt += N' the maintenance plant was not pre-filled from the FLOC;';
        IF NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id = @s1 AND submission_kind = N'NEW_EQUIPMENT' AND request_id = @rid
                         AND final_parent_atlas_floc_id = @floc AND existing_equipment = N'NOT_FOUND')
            SET @txt += N' no NEW_EQUIPMENT visit row;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid AND event_type = N'CREATED') SET @txt += N' no CREATED event;';
        IF @txt = N'' PRINT 'OK   N4 submit: CREATED, CREATE_EQUIPMENT with no ATLAS id, parent FLOC and pre-filled plant stored, visit row, event';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N4' + @txt; END
        SELECT @n = COUNT(*) FROM app.new_record_value WHERE request_id = @rid;
        PRINT 'INFO N4 ' + CAST(@n AS varchar(12)) + ' value rows; routed ' + CASE WHEN @rg = N'UNROUTED' OR @ag = N'UNROUTED' THEN 'UNROUTED (no create route for this class and profit centre)' ELSE 'to two groups' END;

        /* ---- N5 the same form id again ----------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT @rid0 = NULL, @rout = NULL;
        EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @submission_id = @s1,
             @emit_result = @zero, @o_request_id = @rid0 OUTPUT, @o_outcome = @rout OUTPUT;
        IF ISNULL(@rout, N'') <> N'EXISTING' OR ISNULL(@rid0, -1) <> @rid SET @txt += N' a retry did not return the same request;';
        IF (SELECT COUNT(*) FROM app.change_request WHERE requested_by = @u) <> 1 SET @txt += N' a second request was made;';
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u2, @parent_atlas_floc_id = @floc, @values_json = @vals, @submission_id = @s1, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50806 SET @txt += N' another person with the form id gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   N5 retry: EXISTING, same request; another person 50806';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N5' + @txt; END

        /* ---- N6 duplicates ----------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @err = 0; SET @emsg = NULL;
        BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u2, @parent_atlas_floc_id = @floc, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50815 SET @txt += N' the same Tech ID on the same FLOC gave ' + CAST(@err AS nvarchar(12)) + N';';
        ELSE IF CHARINDEX(@rref, @emsg) = 0 SET @txt += N' 50815 does not name the open request;';
        INSERT INTO @cand EXEC app.usp_new_record_candidates @parent_atlas_floc_id = @floc, @tech_id = @tech, @include_at_floc = @one;
        IF NOT EXISTS (SELECT 1 FROM @cand WHERE source = N'REQUEST' AND request_id = @rid AND is_blocking = 1) SET @txt += N' the candidates do not list the open request as blocking;';
        IF NOT EXISTS (SELECT 1 FROM @cand WHERE source = N'GOLD' AND match_on = N'AT_FLOC') SET @txt += N' the candidates do not list the equipment at the FLOC;';
        -- gold: an equipment with a Tech ID at a FLOC that exists in SAP
        DECLARE @g_floc int, @g_tech nvarchar(25);
        SELECT TOP (1) @g_floc = e.atlas_floc_id, @g_tech = e.equipment_tag_number
        FROM app.vw_gold_equipment AS e JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
        WHERE NULLIF(e.equipment_tag_number, N'') IS NOT NULL AND f.functional_location_id IS NOT NULL AND ISNULL(f.is_deleted, 0) = 0
          AND NULLIF(f.profit_center_name, N'') IS NOT NULL
        ORDER BY e.atlas_equipment_id;
        IF @g_floc IS NOT NULL
        BEGIN
            SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN new heater'), (N'EQUIPMENT_TAG_NUMBER', @g_tech))
                         AS x (field_code, value) FOR JSON PATH);
            SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u2, @parent_atlas_floc_id = @g_floc, @values_json = @vals, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err NOT IN (50814, 50812) SET @txt += N' a Tech ID of gold at its FLOC gave ' + CAST(@err AS nvarchar(12)) + N';';
            IF @err = 50812 PRINT 'INFO N6 the gold Tech ID is longer or not acceptable as typed: 50812 instead of 50814';
        END
        ELSE BEGIN SET @skips += 1; PRINT 'SKIP N6b no equipment with a Tech ID at a FLOC in SAP'; END
        IF @txt = N'' PRINT 'OK   N6 duplicates: open request 50815 named, listed as blocking; gold duplicate refused';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N6' + @txt; END

        /* ---- N7 Details for SAP and the final approval ------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SET @vals = N'[{"field_code":"H:equipment.startup_date","value":"2026-01-15"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_complete @actor_email = @u2, @request_id = @rid, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50835 SET @txt += N' an outsider gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @vals = N'[{"field_code":"EQUIPMENT_DESCRIPTION","value":"SYN other"}]';
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_complete @actor_email = @adm, @request_id = @rid, @values_json = @vals, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50836 SET @txt += N' an identity field gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF EXISTS (SELECT 1 FROM app.fn_new_record_fields() WHERE field_code = N'H:equipment.startup_date')
        BEGIN
            SET @vals = N'[{"field_code":"H:equipment.startup_date","value":"2026-13-45"}]';
            SET @err = 0; BEGIN TRY EXEC app.usp_new_record_complete @actor_email = @adm, @request_id = @rid, @values_json = @vals, @emit_result = @zero;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50837 SET @txt += N' a bad date gave ' + CAST(@err AS nvarchar(12)) + N';';
        END
        -- responsible stage: may approve while incomplete
        SET @err = 0; BEGIN TRY EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT;
        END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 SET @txt += N' the responsible approval gave ' + CAST(@err AS nvarchar(12)) + N';';
        SELECT @n = COUNT(*) FROM app.fn_new_record_missing(@rid);
        IF @n > 0
        BEGIN
            SET @err = 0; BEGIN TRY EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT;
            END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 50145 SET @txt += N' the final approval while incomplete gave ' + CAST(@err AS nvarchar(12)) + N';';
        END
        ELSE PRINT 'INFO N7 nothing was missing after the pre-fill: 50145 not tried';
        -- an admin completes every missing field with an acceptable synthetic value (a list's first code)
        INSERT INTO @fill (field_code, value)
        SELECT m.field_code,
               CASE WHEN f.list_kind = N'DOMAIN' THEN
                        (SELECT TOP (1) d.code FROM app.vw_ref_domain_value AS d
                         WHERE d.domain = f.domain_name AND d.is_active = 1 AND (f.on_create_only = 0 OR d.allowed_on_create = 1)
                           AND ISNULL(d.parent_code, N'') = CASE WHEN f.parent_field_code IS NULL THEN N''
                                                                 ELSE ISNULL((SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = @rid AND v.field_code = f.parent_field_code), N'') END
                         ORDER BY d.sort_order, d.code)
                    WHEN f.data_type = N'DATE' THEN N'2026-01-15'
                    WHEN f.data_type IN (N'INTEGER', N'DECIMAL') THEN N'1'
                    ELSE LEFT(N'SYN', ISNULL(f.max_length, 3)) END
        FROM app.fn_new_record_missing(@rid) AS m
        JOIN app.fn_new_record_fields() AS f ON f.field_code = m.field_code
        ORDER BY m.display_order;
        DELETE FROM @fill WHERE value IS NULL;
        IF EXISTS (SELECT 1 FROM @fill)
        BEGIN
            SET @vals = (SELECT field_code, value FROM @fill ORDER BY seq FOR JSON PATH);
            SET @err = 0; BEGIN TRY EXEC app.usp_new_record_complete @actor_email = @adm, @request_id = @rid, @values_json = @vals, @emit_result = @zero;
            END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 0 SET @txt += N' completing gave ' + CAST(@err AS nvarchar(12)) + N';';
            IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid AND event_type = N'VALUE_PROVIDED' AND actor = @adm)
                SET @txt += N' no VALUE_PROVIDED event;';
        END
        SELECT @n = COUNT(*) FROM app.fn_new_record_missing(@rid);
        IF @n > 0
        BEGIN
            SET @txt += N' ' + CAST(@n AS nvarchar(12)) + N' field(s) still missing (a list without an allowed code?);';
        END
        ELSE
        BEGIN
            SET @err = 0; BEGIN TRY EXEC app.usp_request_decide @request_id = @rid, @actor_email = @adm, @decision = @approve, @emit_result = @zero, @o_new_status = @ns OUTPUT;
            END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
            IF @err <> 0 OR ISNULL(@ns, N'') <> N'APPROVED' SET @txt += N' the final approval gave ' + CAST(@err AS nvarchar(12)) + N';';
            IF NOT EXISTS (SELECT 1 FROM app.approved_change WHERE change_request_id = @rid AND change_action = N'CREATE_EQUIPMENT' AND atlas_entity_id IS NULL AND new_value = @tech)
                SET @txt += N' no app.approved_change CREATE_EQUIPMENT row;';
            IF NOT EXISTS (SELECT 1 FROM app.approved_change_value WHERE change_request_id = @rid AND target_table = N'equipment' AND column_name = N'functional_location' AND new_value = @floc_code)
                SET @txt += N' no functional_location value row;';
            IF NOT EXISTS (SELECT 1 FROM app.approved_change_value WHERE change_request_id = @rid AND target_table = N'equipment_class' AND change_action = N'ADD_CLASS' AND class_name = @cls)
                SET @txt += N' no class value row;';
            -- D-115: every header row names a real gold.equipment column (no "equipment." prefix)
            SELECT @n2 = COUNT(*) FROM app.approved_change_value AS v
            WHERE v.change_request_id = @rid AND v.target_table = N'equipment'
              AND (v.column_name LIKE N'%.%' OR NOT EXISTS (SELECT 1 FROM sys.columns AS c WHERE c.object_id = OBJECT_ID(N'app.vw_gold_equipment') AND c.name = v.column_name));
            IF @n2 > 0 SET @txt += N' ' + CAST(@n2 AS nvarchar(12)) + N' value row(s) name no gold.equipment column;';
            IF EXISTS (SELECT 1 FROM app.approved_change_value WHERE change_request_id = @rid AND column_name IN (N'profit_center', N'profit_center_name'))
                SET @txt += N' the profit centre was sent;';
        END
        IF @txt = N'' PRINT 'OK   N7 Details for SAP: 50835, 50836, 50837; responsible approve incomplete; 50145; completed (VALUE_PROVIDED); final approval writes the contract rows with real columns';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N7' + @txt; END
        SELECT @n = COUNT(*) FROM app.approved_change_value WHERE change_request_id = @rid;
        PRINT 'INFO N7 ' + CAST(@n AS varchar(12)) + ' app.approved_change_value rows';

        /* ---- N8 return and send again ------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN second heater'), (N'EQUIPMENT_TAG_NUMBER', @tech2))
                     AS x (field_code, value) FOR JSON PATH);
        EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @submission_id = @s2,
             @emit_result = @zero, @o_request_id = @rid2 OUTPUT;
        SET @err = 0; BEGIN TRY EXEC app.usp_request_decide @request_id = @rid2, @actor_email = @adm, @decision = @ret, @comment = @cmt, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 SET @txt += N' the return gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @err = 0; BEGIN TRY EXEC app.usp_request_resubmit @request_id = @rid2, @actor_email = @u, @emit_result = @zero;
        END TRY BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 50167 SET @txt += N' the generic resubmit gave ' + CAST(@err AS nvarchar(12)) + N';';
        SET @vals = (SELECT * FROM (VALUES (N'EQUIP_CLASS', @cls), (N'EQUIPMENT_DESCRIPTION', N'SYN second heater'), (N'EQUIPMENT_TAG_NUMBER', @tech3))
                     AS x (field_code, value) FOR JSON PATH);
        SET @rout = NULL;
        SET @err = 0; BEGIN TRY EXEC app.usp_new_record_submit @submitted_by = @u, @parent_atlas_floc_id = @floc, @values_json = @vals, @request_id = @rid2,
             @emit_result = @zero, @o_outcome = @rout OUTPUT;
        END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 OR ISNULL(@rout, N'') <> N'RESUBMITTED' SET @txt += N' sending again gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF NOT EXISTS (SELECT 1 FROM app.change_request WHERE request_id = @rid2 AND request_status = N'PENDING_RESPONSIBLE' AND new_value = @tech3)
            SET @txt += N' the request is not pending with the new Tech ID;';
        IF NOT EXISTS (SELECT 1 FROM app.change_request_event WHERE request_id = @rid2 AND event_type = N'RESUBMITTED') SET @txt += N' no RESUBMITTED event;';
        IF (SELECT COUNT(*) FROM app.new_record_value WHERE request_id = @rid2 AND field_code = N'EQUIPMENT_TAG_NUMBER' AND value = @tech3) <> 1
            SET @txt += N' the values were not replaced;';
        IF @txt = N'' PRINT 'OK   N8 return: generic resubmit 50167; sent again from the form: RESUBMITTED, pending, values replaced';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N8' + @txt; END

        /* ---- N9 a photo of the new heater visit -------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @path nvarchar(400) = N'Files/App/images/' + CAST(@s1 AS nvarchar(36)) + N'/WIDE_VIEW-t.jpg', @slot nvarchar(20) = N'WIDE_VIEW',
                @fname nvarchar(200) = N'syn.jpg', @ctype nvarchar(100) = N'image/jpeg', @size bigint = 1000;
        SET @err = 0;
        BEGIN TRY
            INSERT INTO @reg_out EXEC app.usp_file_register @uploaded_by = @u, @submission_id = @s1, @photo_slot = @slot, @file_path = @path,
                 @file_name = @fname, @content_type = @ctype, @size_bytes = @size;
        END TRY BEGIN CATCH SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        IF @err <> 0 SET @txt += N' registering gave ' + CAST(@err AS nvarchar(12)) + N';';
        IF NOT EXISTS (SELECT 1 FROM app.file_index WHERE submission_id = @s1 AND request_id = @rid AND link_basis = N'FLOC' AND atlas_equipment_id IS NULL AND atlas_floc_id = @floc)
            SET @txt += N' the photo is not indexed on the request and FLOC;';
        INSERT INTO @files EXEC app.usp_file_list @request_id = @rid;
        IF NOT EXISTS (SELECT 1 FROM @files) SET @txt += N' the request does not list the photo;';
        IF @txt = N'' PRINT 'OK   N9 photo of a new heater: indexed on the request and its FLOC, listed with the request';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL N9' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- N10 nothing left ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tn.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tn.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.field_submission WHERE submission_id IN (@s1, @s2, @s3))
        PRINT 'OK   N10 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL N10 test rows are left behind: report it'; END
END TRY
BEGIN CATCH
    SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    PRINT 'FAIL t_new_record stopped: error ' + CAST(@err AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + LEFT(@emsg, 300);
END CATCH;

PRINT 't_new_record RESULT: ' + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@fails AS varchar(12)) + ' failed, ' + CAST(@skips AS varchar(12)) + ' skipped';
