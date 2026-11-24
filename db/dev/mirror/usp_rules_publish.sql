/* =====================================================================
   dev.usp_rules_publish        MIG-7: rules stand-in of rules.usp_publish_rule (handoff 5.3, 7.2; DA-14;
                                FINAL_PLAN_2.0/03 section 4.5 "As built"). Called by app.usp_rule_publish.
                                Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.

   Publishes one TESTED version whose query is exactly the tested one (query_hash = tested_hash, handoff 7.2): the test
   that set tested_hash already passed the DA-14 and DA-15 checks (dev.usp_rules_test).
     - status PUBLISHED, effective_from_utc = @effective_from_utc or now, published_by / published_at_utc
     - the version in force before (PUBLISHED, no end or an end after the new start) gets effective_to_utc = the new start
       (AC-5: "v1 closed at v2's start"); it keeps its rows and status
     - publishing a version that is already PUBLISHED changes nothing and answers ALREADY_PUBLISHED (two clicks, one v2)
   Refusals (THROW): 50736 unknown version; 50738 not tested, or the query changed since the test; 50739 the version
   is retired, or older than the one in force; 50740 a start in the future (the POC publishes from now on [INFERRED]).
   Result: ONE row (rule_id, rule_version, outcome, effective_from_utc) when @emit_result = 1; always the OUTPUT.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_publish
    @rule_id            nvarchar(64),
    @rule_version       int,
    @effective_from_utc datetime2(3)  = NULL,
    @actor              nvarchar(256),
    @emit_result        bit           = 1,
    @o_outcome          nvarchar(20)  = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id))), @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @from datetime2(3) = ISNULL(@effective_from_utc, @now);
    IF @from > DATEADD(minute, 1, @now)
        THROW 50740, N'A rule is published from now on in the POC; a start date in the future is not supported.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END, @outcome nvarchar(20);
    DECLARE @status nvarchar(10), @hash char(64), @tested char(64), @in_force int;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;
        SELECT @status = b.status, @hash = b.query_hash, @tested = b.tested_hash
        FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK)
        WHERE b.rule_id = @id AND b.rule_version = @rule_version;
        IF @status IS NULL
            THROW 50736, N'There is no such rule version.', 1;

        IF @status = N'PUBLISHED'
            SET @outcome = N'ALREADY_PUBLISHED';
        ELSE
        BEGIN
            IF @status = N'RETIRED'
                THROW 50739, N'A retired version cannot be published again; save a new draft.', 1;
            IF @status <> N'TESTED' OR @tested IS NULL OR @tested <> @hash
                THROW 50738, N'Only a tested version whose query has not changed since the test can be published. Test it again.', 1;
            SELECT @in_force = MAX(b.rule_version)
            FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK)
            WHERE b.rule_id = @id AND b.status = N'PUBLISHED' AND (b.effective_to_utc IS NULL OR b.effective_to_utc > @from);
            IF @in_force > @rule_version
                THROW 50739, N'A newer version is already in force.', 1;

            UPDATE dev.rules_business_rule
            SET effective_to_utc = @from, updated_by = @by, updated_at_utc = @now
            WHERE rule_id = @id AND status = N'PUBLISHED' AND rule_version <> @rule_version
              AND (effective_to_utc IS NULL OR effective_to_utc > @from);
            UPDATE dev.rules_business_rule
            SET status = N'PUBLISHED', effective_from_utc = @from, effective_to_utc = NULL, published_by = @by, published_at_utc = @now,
                updated_by = @by, updated_at_utc = @now
            WHERE rule_id = @id AND rule_version = @rule_version;
            SET @outcome = N'PUBLISHED';
        END
        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SET @o_outcome = @outcome;
    IF @emit_result = 1
        SELECT @id AS rule_id, @rule_version AS rule_version, @outcome AS outcome,
               (SELECT b.effective_from_utc FROM dev.rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version) AS effective_from_utc;
END
