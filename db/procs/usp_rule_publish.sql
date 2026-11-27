/* =====================================================================
   app.usp_rule_publish         MIG-7 / APP-6 (FINAL_PLAN_2.0/03 section 4.5; AC-4, AC-5, AC-9); function publishRule
                                Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rule_rights, app.fn_rules_source and the publish procedure it names (dev.usp_rules_publish until G3).

   Publishes one tested version. Who: can_publish_business_rules (Admin, SAPBusinessSupport; REF-46) - else 50275, the
   refusal AC-9 asks of the app wrapper. 50273 no such rule; 50277 never inside an open transaction on the real engine.
   The engine decides the rest (stand-in: 50736 no version, 50738 not tested, changed since the test, or a check or
   fixture not PASSED, 50739 retired or older than the one in force, 50740 a future start).
   MIG-9: the engine is called with HIS parameters and OUTPUTs (handoff v0.3 5.3: @o_status, @o_message; no
   @emit_result). The outcome keeps its MIG-7 values for the function publishRule: a version that app.vw_rules_business_rule
   already shows PUBLISHED answers ALREADY_PUBLISHED without calling the engine (his @o_status is nvarchar(10));
   otherwise the engine's @o_status (PUBLISHED).
   Result: ONE row (rule_id, rule_version, outcome) when @emit_result = 1; always @o_outcome.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_publish
    @actor_email  nvarchar(256),
    @rule_id      nvarchar(64),
    @rule_version int,
    @emit_result  bit          = 1,
    @o_outcome    nvarchar(20) = NULL OUTPUT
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
    SELECT @proc = s.publish_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @outcome nvarchar(20), @from datetime2(3) = NULL, @st nvarchar(10), @msg nvarchar(400);
    IF EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version AND b.status = N'PUBLISHED')
        SET @outcome = N'ALREADY_PUBLISHED';
    ELSE
    BEGIN
        EXEC @proc @rule_id = @id, @rule_version = @rule_version, @effective_from_utc = @from, @actor = @by,
                   @o_status = @st OUTPUT, @o_message = @msg OUTPUT;
        SET @outcome = @st;
    END

    SET @o_outcome = @outcome;
    IF @emit_result = 1
        SELECT @id AS rule_id, @rule_version AS rule_version, @outcome AS outcome;
END
