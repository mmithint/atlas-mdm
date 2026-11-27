/* =====================================================================
   dev.usp_rules_publish        MIG-7, MIG-9: rules stand-in of rules.usp_publish_rule, with HIS parameters
                                (handoff v0.3 5.3 and 7.2; PLAN_3.0/03 section 4.5). Called by app.usp_rule_publish.
                                Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.

   Publishes one TESTED version, only if query_hash = tested_hash, test_check_status = PASSED and fixture_status =
   PASSED (handoff 5.3, 7.2):
     - status PUBLISHED, effective_from_utc = @effective_from_utc or now, published_by / published_at_utc
     - the version in force before (PUBLISHED, no end or an end after the new start) gets effective_to_utc = the new start
       (AC-5: "v1 closed at v2's start"); it keeps its rows and status
     - a version that is already PUBLISHED changes nothing: @o_status PUBLISHED, @o_message says so (two clicks, one v2)
   Refusals (THROW; DA-58 asks whether his engine refuses with an error or a status) [INFERRED: an error, as MIG-7]:
   50736 unknown version; 50738 not tested, the query changed since the test, or a check or fixture did not pass;
   50739 the version is retired, or older than the one in force; 50740 a start in the future (the POC publishes from
   now on [INFERRED]).
   OUTPUT (his names): @o_status (PUBLISHED), @o_message. No result set (his 5.3 lists no @emit_result here).
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_publish
    @rule_id            nvarchar(64),
    @rule_version       int,
    @effective_from_utc datetime2(3)  = NULL,
    @actor              nvarchar(256),
    @o_status           nvarchar(10)  = NULL OUTPUT,
    @o_message          nvarchar(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id))), @by nvarchar(256) = ISNULL(LOWER(NULLIF(LTRIM(RTRIM(@actor)), N'')), N'unknown');
    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @from datetime2(3) = ISNULL(@effective_from_utc, @now);
    IF @from > DATEADD(minute, 1, @now)
        THROW 50740, N'A rule is published from now on in the POC; a start date in the future is not supported.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END, @msg nvarchar(400);
    DECLARE @status nvarchar(10), @hash char(64), @tested char(64), @chk nvarchar(10), @fix nvarchar(10), @in_force int;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;
        SELECT @status = b.status, @hash = b.query_hash, @tested = b.tested_hash, @chk = b.test_check_status, @fix = b.fixture_status
        FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK)
        WHERE b.rule_id = @id AND b.rule_version = @rule_version;
        IF @status IS NULL
            THROW 50736, N'There is no such rule version.', 1;

        IF @status = N'PUBLISHED'
            SET @msg = N'The version is already published; nothing changed.';
        ELSE
        BEGIN
            IF @status = N'RETIRED'
                THROW 50739, N'A retired version cannot be published again; save a new draft.', 1;
            IF @status <> N'TESTED' OR @tested IS NULL OR @tested <> @hash OR ISNULL(@chk, N'') <> N'PASSED' OR ISNULL(@fix, N'') <> N'PASSED'
                THROW 50738, N'Only a tested version can be published: its query unchanged since the test, the three checks and the fixtures PASSED. Test it again.', 1;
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
            SET @msg = N'Published.';
        END
        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @o_status = N'PUBLISHED', @o_message = @msg;
END
