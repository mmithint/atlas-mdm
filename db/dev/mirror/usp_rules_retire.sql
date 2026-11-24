/* =====================================================================
   dev.usp_rules_retire         MIG-7: rules stand-in of rules.usp_retire_rule (handoff 5.3, 7.2; FINAL_PLAN_2.0/03
                                section 4.5 "As built"). Called by app.usp_rule_retire. Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.

   Retires the version in force: status RETIRED, effective_to_utc = @effective_to_utc or now, the reason recorded.
   Never deletes (handoff 7.2: "RETIRED rules keep their rows"). An open draft of the rule stays a draft.
   Refusals (THROW): 50741 no version in force; 50733 no reason.
   Result: ONE row (rule_id, rule_version, status) when @emit_result = 1; always @o_rule_version.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_retire
    @rule_id          nvarchar(64),
    @effective_to_utc datetime2(3)  = NULL,
    @change_reason    nvarchar(400),
    @actor            nvarchar(256),
    @emit_result      bit           = 1,
    @o_rule_version   int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id))), @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    DECLARE @why nvarchar(400) = NULLIF(LTRIM(RTRIM(@change_reason)), N'');
    IF @why IS NULL
        THROW 50733, N'Say why the rule is retired.', 1;
    DECLARE @now datetime2(3) = SYSUTCDATETIME(), @ver int;
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;
        SELECT @ver = MAX(b.rule_version)
        FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK)
        WHERE b.rule_id = @id AND b.status = N'PUBLISHED' AND (b.effective_to_utc IS NULL OR b.effective_to_utc > @now);
        IF @ver IS NULL
            THROW 50741, N'The rule has no version in force to retire.', 1;
        UPDATE dev.rules_business_rule
        SET status = N'RETIRED', effective_to_utc = ISNULL(@effective_to_utc, @now), change_reason = @why, updated_by = @by, updated_at_utc = @now
        WHERE rule_id = @id AND rule_version = @ver;
        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SET @o_rule_version = @ver;
    IF @emit_result = 1
        SELECT @id AS rule_id, @ver AS rule_version, N'RETIRED' AS status;
END
