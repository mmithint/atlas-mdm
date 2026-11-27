/* =====================================================================
   app.usp_request_validate     MIG-7 (FINAL_PLAN_2.0/03 sections 4.5 and 4.6, decision D-38; DA-27, DA-30);
                                function validateChanges. Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_requester_rights, app.fn_rules_source and the validate procedure it names
   (dev.usp_rules_validate_change until gate G3).

   The ADVISORY check of the submit dialog: what the published rules would say about the changes a person is about to
   submit. Never blocks anything (the entry checks of app.usp_request_create do, D-38).
     - a registered person (50278); the real engine is never called inside an open transaction (50277)
     - @changes_json as the handoff's validate procedure takes it: an array of {entity_type, atlas_entity_id,
       target_table, column_name, class_name, characteristic_name, change_action, new_value}; the engine's refusal
       (50745 in the stand-in) comes back unchanged
   MIG-9: the engine is called with HIS parameters and OUTPUTs (handoff v0.3 5.3: @o_violation_count, @o_results_json).
   Result (@emit_result = 1): one row per finding: rule_id, rule_version, rule_name, severity, the 8 contract columns,
   and (MIG-9, after them) note, class_name, change_action.
   Always @o_finding_count (= his @o_violation_count; MIG-9 drops @o_rule_count, which his engine does not give);
   @o_results_json holds the same rows as JSON, for callers that cannot use INSERT ... EXEC (the stand-in rolls back
   inside, error 3915; DA-01).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_validate
    @actor_email     nvarchar(256),
    @changes_json    nvarchar(max),
    @emit_result     bit = 1,
    @o_finding_count int = NULL OUTPUT,
    @o_results_json  nvarchar(max) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.is_registered FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50278, N'Only a registered person can check changes against the rules.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.validate_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @json nvarchar(max), @count int, @zero bit = 0;
    EXEC @proc @changes_json = @changes_json, @actor = @by, @emit_result = @zero, @o_violation_count = @count OUTPUT, @o_results_json = @json OUTPUT;

    DECLARE @f TABLE
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, rule_id nvarchar(64) NULL, rule_version int NULL, severity nvarchar(5) NULL,
        entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL, column_name nvarchar(128) NULL,
        characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NULL, note nvarchar(200) NULL, class_name nvarchar(20) NULL, change_action nvarchar(16) NULL
    );
    INSERT INTO @f (rule_id, rule_version, severity, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
                    current_value, proposed_value, violation_description, note, class_name, change_action)
    SELECT j.rule_id, j.rule_version, j.severity, j.entity_type, j.atlas_entity_id, j.target_table, j.column_name, j.characteristic_name,
           j.current_value, j.proposed_value, j.violation_description, j.note, j.class_name, j.change_action
    FROM OPENJSON(ISNULL(@json, N'[]'))
         WITH (rule_id nvarchar(64), rule_version int, severity nvarchar(5), entity_type nvarchar(10), atlas_entity_id int,
               target_table nvarchar(64), column_name nvarchar(128), characteristic_name nvarchar(30), current_value nvarchar(400),
               proposed_value nvarchar(400), violation_description nvarchar(400), note nvarchar(200), class_name nvarchar(20),
               change_action nvarchar(16)) AS j;

    SET @o_finding_count = ISNULL(@count, (SELECT COUNT(*) FROM @f));
    SET @o_results_json = ISNULL((
        SELECT f.rule_id, f.rule_version, b.rule_name, f.severity, f.entity_type, f.atlas_entity_id, f.target_table, f.column_name,
               f.characteristic_name, f.current_value, f.proposed_value, f.violation_description, f.note, f.class_name, f.change_action
        FROM @f AS f
        LEFT JOIN app.vw_rules_business_rule AS b ON b.rule_id = f.rule_id AND b.rule_version = f.rule_version
        ORDER BY f.seq
        FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]');
    IF @emit_result = 1
        SELECT f.rule_id, f.rule_version, b.rule_name, f.severity, f.entity_type, f.atlas_entity_id, f.target_table, f.column_name,
               f.characteristic_name, f.current_value, f.proposed_value, f.violation_description, f.note, f.class_name, f.change_action
        FROM @f AS f
        LEFT JOIN app.vw_rules_business_rule AS b ON b.rule_id = f.rule_id AND b.rule_version = f.rule_version
        ORDER BY f.seq;
END
