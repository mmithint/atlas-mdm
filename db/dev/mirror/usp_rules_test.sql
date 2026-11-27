/* =====================================================================
   dev.usp_rules_test           MIG-7, MIG-9: rules stand-in of rules.usp_test_rule, with HIS parameters and his
                                preview mode (handoff v0.3 5.3 and 7.2; PLAN_3.0/03 section 4.5). Called by
                                app.usp_rule_test and app.usp_rule_preview. Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Needs dev.usp_rules_exec.

   TEST (@preview = 0), only a DRAFT or TESTED version (50737):
     runs the query (dev.usp_rules_exec over his seed through the first-level views: text, compile, token objects,
     contract columns, always rolled back), then his three checks (handoff 7.2) and the fixtures:
       1  every non-NULL proposed value is allowed: a characteristic with a value list (app.vw_ref_class_characteristic_def
          has_value_list = 1 -> app.vw_ref_class_characteristic_value), an ATLAS-only attribute with a domain
          (app.vw_cfg_atlas_characteristic_def.value_domain), a header column with a code list (app.vw_cfg_column_domain
          -> app.vw_ref_domain_value, active codes), a class proposed by ADD_CLASS / REPLACE_CLASS (a class of the
          object's class type in app.vw_ref_class_characteristic_def) [INFERRED: his text names the three lists only]
       2  at most one row per object and target (entity, ATLAS id, table, column, class, characteristic)
       3  the proposed value differs from the current one (trimmed, upper-case)
       fixtures (dev.rules_rule_fixture, his shape): every VIOLATES object is found, no PASSES object is found; and at
          least one VIOLATES fixture ("empty results are not proof", POC-DE-17, DA-15) [INFERRED: kept from MIG-7]
     stores on the rule version: test_check_status (PASSED / FAILED: the three checks, FAILED when the query did not
     run), test_check_message, fixture_status (PASSED / FAILED; NULL when the query did not run); status TESTED with
     tested_hash = query_hash, test_row_count, tested_by, tested_at_utc when both passed, else DRAFT with no test.
     One dev.rules_rule_run row (mode TEST, trigger APP). Run ids: the highest so far + 1 (positive since MIG-9).
   PREVIEW (@preview = 1): any version; runs the query, no checks, no status change, no results stored; one rule_run row
   (mode TEST) is kept for the audit (handoff 7.2).
   OUTPUT (his names): @o_run_id, @o_status (SUCCEEDED = the query ran, FAILED = it did not), @o_row_count (rows found;
   NULL when it did not run), @o_check_status (PASSED / FAILED: checks AND fixtures; NULL in a preview),
   @o_check_message (why not; the engine's message when the query did not run), @o_results_json (up to 200 rows for a
   test, 1,000 for a preview: the 8 contract columns, note, evidence_json, class_name, change_action, result_hash and the
   engine's class_code, class_type, profit_center_name, functional_location).
   Result sets (@emit_result = 1): TEST: 1 (run_id, status, row_count, check_status, check_message) and 2 (the sample
   rows); PREVIEW: one set, the rows.
   Refusals (THROW): 50736 unknown rule version, 50737 only a draft can be tested.
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_test
    @rule_id          nvarchar(64),
    @rule_version     int,
    @actor            nvarchar(256),
    @preview          bit            = 0,
    @emit_result      bit            = 1,
    @o_run_id         bigint         = NULL OUTPUT,
    @o_status         nvarchar(10)   = NULL OUTPUT,
    @o_row_count      int            = NULL OUTPUT,
    @o_check_status   nvarchar(10)   = NULL OUTPUT,
    @o_check_message  nvarchar(2000) = NULL OUTPUT,
    @o_results_json   nvarchar(max)  = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id))), @by nvarchar(256) = ISNULL(LOWER(NULLIF(LTRIM(RTRIM(@actor)), N'')), N'unknown');
    DECLARE @pv bit = ISNULL(@preview, 0);
    DECLARE @q nvarchar(max), @etype nvarchar(10), @status nvarchar(10), @hash char(64);
    SELECT @q = b.query_text, @etype = b.entity_type, @status = b.status, @hash = b.query_hash
    FROM dev.rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version;
    IF @q IS NULL
        THROW 50736, N'There is no such rule version.', 1;
    IF @pv = 0 AND @status NOT IN (N'DRAFT', N'TESTED')
        THROW 50737, N'Only a draft can be tested: a published or retired version never changes. Save a new draft first.', 1;

    CREATE TABLE #rules_rows
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NULL, note nvarchar(200) NULL, evidence_json nvarchar(4000) NULL, class_name nvarchar(20) NULL,
        change_action nvarchar(16) NULL, profit_center_name nvarchar(40) NULL, class_code nvarchar(20) NULL, class_type nvarchar(30) NULL,
        functional_location nvarchar(40) NULL, result_hash char(64) NULL
    );

    DECLARE @started datetime2(3) = SYSUTCDATETIME();
    DECLARE @rows int, @kind nvarchar(10), @err nvarchar(2000), @ms int;
    EXEC dev.usp_rules_exec @query_text = @q, @entity_type = @etype, @rule_id = @id, @rule_version = @rule_version,
         @o_row_count = @rows OUTPUT, @o_error_kind = @kind OUTPUT, @o_error_message = @err OUTPUT, @o_duration_ms = @ms OUTPUT;

    DECLARE @run_status nvarchar(10) = CASE WHEN @kind IS NULL THEN N'SUCCEEDED' ELSE N'FAILED' END;
    DECLARE @chk_status nvarchar(10) = NULL, @chk_msg nvarchar(2000) = NULL, @fix_status nvarchar(10) = NULL, @n int;
    IF @pv = 0 AND @kind IS NOT NULL
        SELECT @chk_status = N'FAILED', @chk_msg = @err;
    IF @pv = 0 AND @kind IS NULL
    BEGIN
        DECLARE @checks TABLE (k int NOT NULL PRIMARY KEY, txt nvarchar(400) NOT NULL);
        DECLARE @fixes TABLE (k int NOT NULL PRIMARY KEY, txt nvarchar(400) NOT NULL);

        /* 1  a proposed value outside its list */
        SELECT @n = COUNT(*)
        FROM #rules_rows AS r
        CROSS APPLY (SELECT CASE r.entity_type WHEN N'EQUIPMENT' THEN N'002' ELSE N'003' END AS ctype,
                            UPPER(LTRIM(RTRIM(r.proposed_value))) AS pval, ISNULL(r.class_name, r.class_code) AS cls) AS k
        WHERE r.proposed_value IS NOT NULL
          AND (   (r.change_action IN (N'ADD_CLASS', N'REPLACE_CLASS')
                   AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d WHERE d.class_type = k.ctype AND d.class = k.pval))
               OR (r.change_action = N'SET' AND r.characteristic_name IS NOT NULL
                   AND EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                               WHERE d.class_type = k.ctype AND d.class = k.cls AND d.characteristic = r.characteristic_name AND d.has_value_list = 1)
                   AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_value AS v
                                   WHERE v.class_type = k.ctype AND v.class = k.cls AND v.characteristic = r.characteristic_name
                                     AND UPPER(v.characteristic_value) = k.pval))
               OR (r.change_action = N'SET' AND r.characteristic_name IS NOT NULL
                   AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d WHERE d.class_type = k.ctype AND d.characteristic = r.characteristic_name)
                   AND EXISTS (SELECT 1 FROM app.vw_cfg_atlas_characteristic_def AS a
                               WHERE a.characteristic = r.characteristic_name AND a.entity_type = r.entity_type AND a.is_active = 1 AND a.value_domain IS NOT NULL
                                 AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS dv
                                                 WHERE dv.domain = a.value_domain AND dv.is_active = 1 AND UPPER(dv.code) = k.pval)))
               OR (r.change_action = N'SET' AND r.column_name IS NOT NULL AND r.characteristic_name IS NULL
                   AND EXISTS (SELECT 1 FROM app.vw_cfg_column_domain AS cd
                               WHERE cd.target_table = r.target_table AND cd.column_name = r.column_name
                                 AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS dv
                                                 WHERE dv.domain = cd.domain AND dv.is_active = 1 AND UPPER(dv.code) = k.pval))));
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (1, CAST(@n AS nvarchar(12)) + N' proposed value(s) are not in the field''s list of allowed values.');

        /* 2  two rows for one object x target */
        SELECT @n = COUNT(*) FROM (SELECT 1 AS x FROM #rules_rows AS r
                                   GROUP BY r.entity_type, r.atlas_entity_id, r.target_table, ISNULL(r.column_name, N''), ISNULL(r.class_name, N''), ISNULL(r.characteristic_name, N'')
                                   HAVING COUNT(*) > 1) AS g;
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (2, CAST(@n AS nvarchar(12)) + N' object/field pair(s) appear in more than one row: a rule returns one row per object and field.');

        /* 3  proposed = current */
        SELECT @n = COUNT(*) FROM #rules_rows AS r
        WHERE r.proposed_value IS NOT NULL AND UPPER(LTRIM(RTRIM(r.proposed_value))) = UPPER(LTRIM(RTRIM(ISNULL(r.current_value, N''))));
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (3, CAST(@n AS nvarchar(12)) + N' row(s) propose the value the field already has.');

        /* fixtures */
        IF NOT EXISTS (SELECT 1 FROM dev.rules_rule_fixture AS f WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expected_outcome = N'VIOLATES')
            INSERT INTO @fixes (k, txt) VALUES (1, N'Name at least one object the rule must flag (a VIOLATES fixture): an empty result is not proof that the rule works.');
        SELECT @n = COUNT(*) FROM dev.rules_rule_fixture AS f
        WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expected_outcome = N'VIOLATES'
          AND NOT EXISTS (SELECT 1 FROM #rules_rows AS r WHERE r.entity_type = f.entity_type AND r.atlas_entity_id = f.atlas_entity_id);
        IF @n > 0 INSERT INTO @fixes (k, txt) VALUES (2, CAST(@n AS nvarchar(12)) + N' VIOLATES fixture(s) were not flagged.');
        SELECT @n = COUNT(*) FROM dev.rules_rule_fixture AS f
        WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expected_outcome = N'PASSES'
          AND EXISTS (SELECT 1 FROM #rules_rows AS r WHERE r.entity_type = f.entity_type AND r.atlas_entity_id = f.atlas_entity_id);
        IF @n > 0 INSERT INTO @fixes (k, txt) VALUES (3, CAST(@n AS nvarchar(12)) + N' PASSES fixture(s) were flagged.');

        SET @chk_status = CASE WHEN EXISTS (SELECT 1 FROM @checks) THEN N'FAILED' ELSE N'PASSED' END;
        SET @fix_status = CASE WHEN EXISTS (SELECT 1 FROM @fixes) THEN N'FAILED' ELSE N'PASSED' END;
        IF EXISTS (SELECT 1 FROM @checks) OR EXISTS (SELECT 1 FROM @fixes)
            SELECT @chk_msg = LEFT(N'The test found problems: ' + STRING_AGG(x.txt, N' ') WITHIN GROUP (ORDER BY x.g, x.k), 2000)
            FROM (SELECT 1 AS g, c.k, c.txt FROM @checks AS c UNION ALL SELECT 2, f.k, f.txt FROM @fixes AS f) AS x;
    END

    DECLARE @passed bit = CASE WHEN @pv = 0 AND @chk_status = N'PASSED' AND @fix_status = N'PASSED' THEN 1 ELSE 0 END;
    DECLARE @cap int = CASE WHEN @pv = 1 THEN 1000 ELSE 200 END;
    DECLARE @json nvarchar(max) =
        (SELECT TOP (@cap) r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
                r.proposed_value, r.violation_description, r.note, r.evidence_json, r.class_name, r.change_action, r.result_hash,
                r.class_code, r.class_type, r.profit_center_name, r.functional_location
         FROM #rules_rows AS r ORDER BY r.seq
         FOR JSON PATH, INCLUDE_NULL_VALUES);
    DECLARE @run bigint = NULL;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION;
        SELECT @run = ISNULL(MAX(r.run_id), 0) + 1 FROM dev.rules_rule_run AS r WITH (UPDLOCK, HOLDLOCK);
        IF @run < 1 SET @run = 1;
        INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc,
                                        completed_at_utc, status, row_count, duration_ms, error_message)
        VALUES (@run, @id, @rule_version, N'TEST', N'APP', NULL, @by, @started, SYSUTCDATETIME(), @run_status,
                CASE WHEN @kind IS NULL THEN @rows END, @ms, CASE WHEN @pv = 1 THEN @err ELSE ISNULL(@chk_msg, @err) END);
        IF @pv = 0
            UPDATE dev.rules_business_rule
            SET status = CASE WHEN @passed = 1 THEN N'TESTED' ELSE N'DRAFT' END,
                tested_hash = CASE WHEN @passed = 1 THEN @hash END,
                test_row_count = CASE WHEN @passed = 1 THEN @rows END,
                test_check_status = @chk_status,
                test_check_message = @chk_msg,
                fixture_status = @fix_status,
                tested_by = CASE WHEN @passed = 1 THEN @by END,
                tested_at_utc = CASE WHEN @passed = 1 THEN SYSUTCDATETIME() END
            WHERE rule_id = @id AND rule_version = @rule_version AND query_hash = @hash;
        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @o_run_id = @run, @o_status = @run_status, @o_row_count = CASE WHEN @kind IS NULL THEN @rows END,
           @o_check_status = CASE WHEN @pv = 1 THEN NULL WHEN @chk_status = N'PASSED' AND @fix_status = N'FAILED' THEN N'FAILED' ELSE @chk_status END,   -- checks AND fixtures (header)
           @o_check_message = CASE WHEN @pv = 1 THEN @err ELSE @chk_msg END,
           @o_results_json = ISNULL(@json, N'[]');
    IF @emit_result = 1
    BEGIN
        IF @pv = 0
            SELECT @run AS run_id, @run_status AS status, @o_row_count AS row_count, @o_check_status AS check_status, @o_check_message AS check_message;
        SELECT TOP (@cap) r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
               r.proposed_value, r.violation_description, r.note, r.evidence_json, r.class_name, r.change_action, r.result_hash,
               r.class_code, r.class_type, r.profit_center_name, r.functional_location
        FROM #rules_rows AS r ORDER BY r.seq;
    END
END
