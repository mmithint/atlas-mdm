/* =====================================================================
   app.usp_rule_test            MIG-7 / APP-6 (FINAL_PLAN_2.0/03 section 4.5; AC-2, AC-3, AC-4); function testRule
                                Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rule_rights, app.fn_rules_source and the test procedure it names (dev.usp_rules_test until gate G3).

   Tests one draft version: who may (as saving: 50270 no edit right, 50271 not in the owner group; admins may), then the
   engine's test (@preview = 0), which stores the run and, when everything passes, marks the version TESTED.
   50273 no such rule; 50277 never inside an open transaction on the real engine. The engine's refusals (50736,
   50737 in the stand-in) come back unchanged. A rule that FAILS its test is not a refusal: status FAILED with the message.
   MIG-9: the engine is called with HIS parameters and OUTPUTs (handoff v0.3 5.3: @o_run_id, @o_status, @o_row_count,
   @o_check_status, @o_check_message, @o_results_json). The answer keeps its MIG-7 shape for the function testRule:
   status SUCCEEDED only when the query ran (@o_status SUCCEEDED) AND the checks and fixtures passed (@o_check_status
   PASSED); error_message = the engine's check message (or why the query did not run); duration_ms from
   app.vw_rules_rule_run of the test run.
   Result (@emit_result = 1), always both sets:
     1  run_id, status (SUCCEEDED | FAILED), row_count, duration_ms, error_message, and (MIG-9, after them) check_status
        (PASSED | FAILED), fixture_status (PASSED | FAILED | NULL: app.vw_rules_business_rule of the version)
     2  up to 200 sample rows: the 8 contract columns, note, class_name, change_action, class_code, profit_center_name,
        functional_location, result_hash
   Always the OUTPUT parameters.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_test
    @actor_email     nvarchar(256),
    @rule_id         nvarchar(64),
    @rule_version    int,
    @emit_result     bit            = 1,
    @o_run_id        bigint         = NULL OUTPUT,
    @o_status        nvarchar(10)   = NULL OUTPUT,
    @o_row_count     int            = NULL OUTPUT,
    @o_error_message nvarchar(2000) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id)));
    DECLARE @exists bit, @may bit, @edit bit, @admin bit;
    SELECT @exists = r.rule_exists, @may = r.may_edit, @edit = r.can_edit_rules, @admin = r.is_admin FROM app.fn_rule_rights(@by, @id) AS r;
    IF ISNULL(@edit, 0) = 0 AND ISNULL(@admin, 0) = 0
        THROW 50270, N'Only a person whose role may edit business rules can test a rule.', 1;
    IF @exists = 0
        THROW 50273, N'There is no rule with that id.', 1;
    IF @may = 0
        THROW 50271, N'Only a member of the rule''s owner group (or an admin) may test it.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.test_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @run bigint, @run_status nvarchar(10), @rows int, @cstatus nvarchar(10), @cmsg nvarchar(2000), @json nvarchar(max),
            @zero bit = 0;
    EXEC @proc @rule_id = @id, @rule_version = @rule_version, @actor = @by, @preview = @zero, @emit_result = @zero,
               @o_run_id = @run OUTPUT, @o_status = @run_status OUTPUT, @o_row_count = @rows OUTPUT,
               @o_check_status = @cstatus OUTPUT, @o_check_message = @cmsg OUTPUT, @o_results_json = @json OUTPUT;

    DECLARE @ms int = (SELECT TOP (1) r.duration_ms FROM app.vw_rules_rule_run AS r WHERE r.run_id = @run AND r.rule_id = @id AND r.rule_version = @rule_version);
    DECLARE @fstatus nvarchar(10) = (SELECT b.fixture_status FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version);
    -- V4-5 (D-150 C): the stand-in answers SUCCEEDED / FAILED with the fixtures inside its check status; his engine answers
    -- TESTED (checks and fixtures passed) or DRAFT, and his check status covers C1-C4 only (handoff v0.4 8.2, DA-58).
    DECLARE @status nvarchar(10) = CASE
        WHEN @src = N'RULES' AND @run_status = N'TESTED' AND @cstatus = N'PASSED' AND @fstatus = N'PASSED' THEN N'SUCCEEDED'
        WHEN @src <> N'RULES' AND @run_status = N'SUCCEEDED' AND @cstatus = N'PASSED' THEN N'SUCCEEDED'
        ELSE N'FAILED' END;
    SELECT @o_run_id = @run, @o_status = @status, @o_row_count = @rows, @o_error_message = @cmsg;
    IF @emit_result = 1
    BEGIN
        SELECT @run AS run_id, @status AS status, @rows AS row_count, @ms AS duration_ms, @cmsg AS error_message,
               @cstatus AS check_status, @fstatus AS fixture_status;
        SELECT TOP (200) j.entity_type, j.atlas_entity_id, j.target_table, j.column_name, j.characteristic_name, j.current_value,
               j.proposed_value, j.violation_description, j.note, j.class_name, j.change_action, j.class_code, j.profit_center_name,
               j.functional_location, j.result_hash
        FROM OPENJSON(ISNULL(@json, N'[]'))
             WITH (entity_type nvarchar(10), atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128),
                   characteristic_name nvarchar(30), current_value nvarchar(400), proposed_value nvarchar(400),
                   violation_description nvarchar(400), note nvarchar(200), class_name nvarchar(20), change_action nvarchar(16),
                   class_code nvarchar(20), profit_center_name nvarchar(40), functional_location nvarchar(40), result_hash char(64)) AS j;
    END
END
