/* =====================================================================
   t_equipment_search.sql    APP-2 test, MIG-3 rewrite: app.vw_equipment_search (FINAL_PLAN_2.0/09 section 9.2; D-34)
   Fixture mode: session flag, fixture REQUESTS, one test person and request, ONE TRANSACTION ROLLED BACK.
   Final line: `t_equipment_search RESULT: ...`

   E1  the view: key atlas_equipment_id not nullable, no (max) column, the 09 columns present
   E2  a fixture heater: Tech ID, FLOC and its description, primary class, class count, population, fired / unfired
   E3  an equipment outside the population (-900031) is in the view with in_heater_population = 0 (all ORCM, D-34)
   E4  open_request_count counts a decision-open request on the equipment (pending_sap_count stays 0)
   E5  invalid_rule_count is NULL only while no rule in force has run, else 0 or more (APP-5; values in t_rule_reads);
       verification_pct is NULL until APP-9a, never 0
   E6  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_equipment_search wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END
IF COL_LENGTH(N'app.vw_equipment_search', N'atlas_equipment_id') IS NULL OR OBJECT_ID(N'dev.usp_test_fixture', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_equipment_search run mig3_1_reads first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @txt nvarchar(4000), @n int;
DECLARE @d TABLE (name sysname NULL, system_type_name nvarchar(256) NULL, is_nullable bit NULL, error_message nvarchar(4000) NULL);
DECLARE @must nvarchar(2000) = N'equipment_number,equipment_number_text,equipment_description,equipment_tag_number,functional_location,atlas_floc_id,floc_description,parent_functional_location,primary_equip_class,class_count,class_type,object_type,primary_floc_class,manufacturer,model_number,manufacturer_serial_number,equipment_user_status,user_status_primary,profit_center_name,planner_group,planning_plant,criticality,record_origin,sap_sync_status,is_deleted,is_inactive,in_heater_population,population_subgroup,fired_unfired,heat_duty,open_request_count,pending_sap_count,invalid_rule_count,verification_pct,rebuilt_at_utc';

/* E1 */
SET @checks += 1; SET @txt = N'';
INSERT INTO @d SELECT name, system_type_name, is_nullable, error_message FROM sys.dm_exec_describe_first_result_set(N'SELECT * FROM app.vw_equipment_search', NULL, 0);
IF EXISTS (SELECT 1 FROM @d WHERE error_message IS NOT NULL) SET @txt += N' cannot be described;';
IF NOT EXISTS (SELECT 1 FROM @d WHERE name = N'atlas_equipment_id' AND is_nullable = 0) SET @txt += N' key nullable or missing;';
IF EXISTS (SELECT 1 FROM @d WHERE system_type_name LIKE N'%(max)%') SET @txt += N' a (max) column;';
SELECT @txt += N' missing ' + LTRIM(RTRIM(s.value)) + N';' FROM STRING_SPLIT(@must, N',') AS s WHERE NOT EXISTS (SELECT 1 FROM @d WHERE name = LTRIM(RTRIM(s.value)));
IF @txt = N'' PRINT 'OK   E1 vw_equipment_search: key not nullable, no (max) column, the 09 columns present';
ELSE BEGIN SET @fails += 1; PRINT 'FAIL E1' + LEFT(@txt, 1500); END

DECLARE @u nvarchar(256) = N'te.requester@example.test', @id bigint, @ref nvarchar(12), @out nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @zero bit = 0;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @code nvarchar(200) = N'F:MANUFACTURER', @nv nvarchar(400) = N'TE MFR', @why nvarchar(400) = N't_equipment_search';
BEGIN TRY
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = 1;
    BEGIN TRANSACTION;
    EXEC dev.usp_test_fixture @fixture = N'REQUESTS';
    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by)
    VALUES (N'00000000-0000-4000-8000-0000000025a1', @u, N'TE requester', 1, N'test:t_equipment_search');

    /* E2 */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = -900011 AND equipment_tag_number = N'SYN-FXT-TAG900011'
               AND equipment_number_text = N'990000900011' AND functional_location = N'SYN-FXT-FL-11' AND atlas_floc_id = -900011
               AND floc_description = N'SYN FXT SLOT 11' AND primary_equip_class = N'FXT_HEATER' AND class_count = 1
               AND primary_floc_class = N'FXT_SITE' AND in_heater_population = 1 AND population_subgroup = N'line_heater'
               AND fired_unfired = N'UNFIRED' AND heat_duty IS NULL)
        PRINT 'OK   E2 a fixture heater: Tech ID, FLOC, classes, population, fired / unfired';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E2 the row of -900011 is wrong'; END

    /* E3 */
    SET @checks += 1;
    IF EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = -900031 AND in_heater_population = 0 AND profit_center_name = N'OP EOR')
        PRINT 'OK   E3 equipment outside the heater population is in the view with in_heater_population = 0';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E3 -900031 missing or flagged as a heater'; END

    /* E4 */
    SET @checks += 1;
    EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = -900011, @target_code = @code, @new_value = @nv,
         @reason = @why, @requested_by = @u, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
         @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
    IF EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id = -900011 AND open_request_count = 1 AND pending_sap_count = 0)
        PRINT 'OK   E4 open_request_count counts the decision-open request (pending_sap_count 0)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E4 the counts of -900011 are wrong'; END

    /* E5 (APP-5: invalid_rule_count is computed; its values are checked in t_rule_reads) */
    SET @checks += 1;
    DECLARE @any_run bit = CASE WHEN EXISTS (SELECT 1 FROM app.vw_rule_current WHERE entity_type = N'EQUIPMENT' AND last_run_id IS NOT NULL) THEN 1 ELSE 0 END;
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id BETWEEN -900099 AND -900001
                   AND (verification_pct IS NOT NULL OR invalid_rule_count < 0
                        OR (@any_run = 1 AND invalid_rule_count IS NULL) OR (@any_run = 0 AND invalid_rule_count IS NOT NULL)))
        PRINT 'OK   E5 invalid_rule_count is NULL only while no rule in force has run (APP-5); verification_pct is NULL until APP-9a';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E5 invalid_rule_count or verification_pct is wrong for a fixture heater'; END

    ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.vw_equipment_search WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'te.%@example.test')
        PRINT 'OK   E6 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL E6 rows of the test are still there'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    EXEC sys.sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_equipment_search stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0 PRINT 't_equipment_search RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE PRINT 't_equipment_search RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
