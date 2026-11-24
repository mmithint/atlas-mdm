/* =====================================================================
   app.usp_rule_retire          MIG-7 / APP-6 (FINAL_PLAN_2.0/03 section 4.5); function retireRule
                                Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rule_rights, app.fn_rules_source and the retire procedure it names (dev.usp_rules_retire until G3).

   Retires the version in force (it keeps its rows). Who: can_publish_business_rules - else 50275. 50273 no such rule;
   50277 never inside an open transaction on the real engine. The engine's refusals (stand-in: 50733 no reason, 50741
   nothing in force) come back unchanged.
   Result: ONE row (rule_id, rule_version, status) when @emit_result = 1; always @o_rule_version.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_retire
    @actor_email    nvarchar(256),
    @rule_id        nvarchar(64),
    @change_reason  nvarchar(400),
    @emit_result    bit = 1,
    @o_rule_version int = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id)));
    DECLARE @exists bit, @may bit;
    SELECT @exists = r.rule_exists, @may = r.may_publish FROM app.fn_rule_rights(@by, @id) AS r;
    IF ISNULL(@may, 0) = 0
        THROW 50275, N'Only a person whose role may publish business rules can publish or retire a rule.', 1;
    IF @exists = 0
        THROW 50273, N'There is no rule with that id.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.retire_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @ver int, @to datetime2(3) = NULL, @zero bit = 0;
    EXEC @proc @rule_id = @id, @effective_to_utc = @to, @change_reason = @change_reason, @actor = @by, @emit_result = @zero,
               @o_rule_version = @ver OUTPUT;

    SET @o_rule_version = @ver;
    IF @emit_result = 1
        SELECT @id AS rule_id, @ver AS rule_version, N'RETIRED' AS status;
END
