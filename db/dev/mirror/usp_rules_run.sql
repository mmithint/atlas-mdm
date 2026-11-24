/* =====================================================================
   dev.usp_rules_run            MIG-7: rules stand-in of rules.usp_run_rules (DA-17; handoff 4 step 5, 7, 8.4;
                                FINAL_PLAN_2.0/03 section 4.5 "As built"). Called by app.usp_rules_run_now ("Run rules
                                now", admin). Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Needs dev.usp_rules_exec.

   DETECT over the mirror: every rule version IN FORCE (status PUBLISHED, no end or an end later than now; the highest
   such version per rule, as app.vw_rule_current), or only @rule_id.
     - ONE run id for the whole call, shared by every rule in it (the rule_run key is run_id + rule + version; told to
       Devansh in 02 section 6). Mirror run ids are negative: the lowest so far - 1. Result ids likewise.
     - per rule: dev.usp_rules_exec, then one dev.rules_rule_run row (DETECT, SUCCEEDED or FAILED with the message) and,
       when it ran, one dev.rules_rule_result row per finding (the 8 contract columns, the D-48 columns, the engine
       columns). One failing rule never stops the others.
   Refusals (THROW): 50742 mode other than DETECT (TEST and VALIDATE have their own procedures); 50743 trigger source
   other than NIGHTLY, APP or MANUAL; 50744 @rule_id names no rule in force.
   Result: one row per rule (run_id, rule_id, rule_version, status, row_count, duration_ms, error_message) when
   @emit_result = 1; always the OUTPUT parameters (@o_run_id NULL when no rule is in force).
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_run
    @mode            nvarchar(10)  = N'DETECT',
    @rule_id         nvarchar(64)  = NULL,
    @trigger_source  nvarchar(10)  = N'APP',
    @actor           nvarchar(256),
    @emit_result     bit           = 1,
    @o_run_id        bigint        = NULL OUTPUT,
    @o_rules_run     int           = NULL OUTPUT,
    @o_rules_failed  int           = NULL OUTPUT,
    @o_row_count     int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    IF ISNULL(@mode, N'') <> N'DETECT'
        THROW 50742, N'The run procedure runs DETECT only; TEST and VALIDATE have their own procedures.', 1;
    IF ISNULL(@trigger_source, N'') NOT IN (N'NIGHTLY', N'APP', N'MANUAL')
        THROW 50743, N'Trigger source must be NIGHTLY, APP or MANUAL.', 1;
    DECLARE @by nvarchar(256) = ISNULL(LOWER(NULLIF(LTRIM(RTRIM(@actor)), N'')), N'unknown');
    DECLARE @only nvarchar(64) = UPPER(NULLIF(LTRIM(RTRIM(@rule_id)), N''));
    DECLARE @now datetime2(3) = SYSUTCDATETIME();

    DECLARE @rules TABLE (k int IDENTITY(1,1) NOT NULL PRIMARY KEY, rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL,
                          entity_type nvarchar(10) NOT NULL, severity nvarchar(5) NOT NULL, request_mode nvarchar(14) NOT NULL,
                          query_text nvarchar(max) NOT NULL);
    INSERT INTO @rules (rule_id, rule_version, entity_type, severity, request_mode, query_text)
    SELECT v.rule_id, v.rule_version, v.entity_type, v.severity, v.request_mode, v.query_text
    FROM (SELECT b.rule_id, b.rule_version, b.entity_type, b.severity, b.request_mode, b.query_text,
                 ROW_NUMBER() OVER (PARTITION BY b.rule_id ORDER BY b.rule_version DESC) AS rn
          FROM dev.rules_business_rule AS b
          WHERE b.status = N'PUBLISHED' AND (b.effective_to_utc IS NULL OR b.effective_to_utc > @now)
            AND (@only IS NULL OR b.rule_id = @only)) AS v
    WHERE v.rn = 1
    ORDER BY v.rule_id;
    IF @only IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @rules)
        THROW 50744, N'That rule has no version in force.', 1;

    DECLARE @out TABLE (rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL, status nvarchar(10) NOT NULL, row_count int NULL,
                        duration_ms int NULL, error_message nvarchar(2000) NULL);
    DECLARE @run bigint = NULL, @own bit, @failed int = 0, @total int = 0;

    IF EXISTS (SELECT 1 FROM @rules)
    BEGIN
        -- one run id for the call (reserved by its first rule_run row, written at the end of the first rule)
        SELECT @run = ISNULL(MIN(r.run_id), 0) - 1 FROM dev.rules_rule_run AS r;
        IF @run >= 0 SET @run = -1;

        CREATE TABLE #rules_rows
        (
            seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
            column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
            violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
            change_action nvarchar(16) NULL, profit_center_name nvarchar(40) NULL, class_code nvarchar(20) NULL, class_type nvarchar(30) NULL,
            functional_location nvarchar(40) NULL, result_hash char(64) NULL
        );

        DECLARE @k int = 1, @kn int = (SELECT MAX(k) FROM @rules);
        DECLARE @rid nvarchar(64), @ver int, @etype nvarchar(10), @sev nvarchar(5), @rmode nvarchar(14), @q nvarchar(max);
        DECLARE @rows int, @kind nvarchar(10), @err nvarchar(2000), @ms int, @started datetime2(3), @base bigint, @status nvarchar(10);
        WHILE @k <= @kn
        BEGIN
            SELECT @rid = r.rule_id, @ver = r.rule_version, @etype = r.entity_type, @sev = r.severity, @rmode = r.request_mode, @q = r.query_text
            FROM @rules AS r WHERE r.k = @k;
            SET @k += 1;
            TRUNCATE TABLE #rules_rows;
            SET @started = SYSUTCDATETIME();
            SELECT @rows = NULL, @kind = NULL, @err = NULL, @ms = NULL;
            EXEC dev.usp_rules_exec @query_text = @q, @entity_type = @etype, @rule_id = @rid, @rule_version = @ver,
                 @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT, @o_error_message = @err OUTPUT, @o_duration_ms = @ms OUTPUT;
            SET @status = CASE WHEN @kind IS NULL THEN N'SUCCEEDED' ELSE N'FAILED' END;

            SET @own = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
            BEGIN TRY
                IF @own = 1 BEGIN TRANSACTION;
                -- a concurrent run took this id: move below it
                IF EXISTS (SELECT 1 FROM dev.rules_rule_run AS x WITH (UPDLOCK, HOLDLOCK) WHERE x.run_id = @run AND x.started_at_utc < @now)
                BEGIN
                    SELECT @run = MIN(x.run_id) - 1 FROM dev.rules_rule_run AS x WITH (UPDLOCK, HOLDLOCK);
                END
                INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc,
                                                completed_at_utc, status, row_count, duration_ms, error_message)
                VALUES (@run, @rid, @ver, N'DETECT', @trigger_source, NULL, @by, @now, SYSUTCDATETIME(), @status,
                        CASE WHEN @kind IS NULL THEN @rows END, @ms, @err);
                IF @kind IS NULL
                BEGIN
                    SELECT @base = ISNULL(MIN(x.result_id), 0) FROM dev.rules_rule_result AS x WITH (UPDLOCK, HOLDLOCK);
                    IF @base > 0 SET @base = 0;
                    INSERT INTO dev.rules_rule_result
                        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
                         current_value, proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type,
                         functional_location, result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
                    SELECT @base - r.seq, @run, @rid, @ver, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name,
                           r.current_value, r.proposed_value, r.violation_description, @sev, @rmode, r.profit_center_name, r.class_code, r.class_type,
                           r.functional_location, r.result_hash, SYSUTCDATETIME(), r.note,
                           CASE WHEN ISJSON(r.evidence_json) = 1 THEN r.evidence_json END, r.class_name, ISNULL(r.change_action, N'SET')
                    FROM #rules_rows AS r;
                END
                IF @own = 1 COMMIT TRANSACTION;
            END TRY
            BEGIN CATCH
                IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
                THROW;
            END CATCH;

            SET @total += 1;
            IF @kind IS NOT NULL SET @failed += 1;
            INSERT INTO @out (rule_id, rule_version, status, row_count, duration_ms, error_message)
            VALUES (@rid, @ver, @status, CASE WHEN @kind IS NULL THEN @rows END, @ms, @err);
        END
    END

    SELECT @o_run_id = @run, @o_rules_run = @total, @o_rules_failed = @failed,
           @o_row_count = ISNULL((SELECT SUM(o.row_count) FROM @out AS o), 0);
    IF @emit_result = 1
        SELECT @run AS run_id, o.rule_id, o.rule_version, o.status, o.row_count, o.duration_ms, o.error_message
        FROM @out AS o ORDER BY o.rule_id;
END
