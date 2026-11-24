/* =====================================================================
   dev.usp_rules_test           MIG-7: rules stand-in of rules.usp_test_rule, with the preview mode of DA-13
                                (handoff 5.3, 7.2; FINAL_PLAN_2.0/03 section 4.5 "As built"). Called by app.usp_rule_test
                                and app.usp_rule_preview. Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Needs dev.usp_rules_exec.

   TEST (@preview = 0), only a DRAFT or TESTED version (50737):
     runs the query (dev.usp_rules_exec: text, compile, token tables, contract columns, rolled back), then the checks
     Devansh accepted (DA-14, run at TEST and required at PUBLISH; DA-15 fixtures):
       a  a proposed value outside its list: a characteristic whose class definition has a value list
          (dev.ref_class_characteristic_value), or a header column with a code list (ref.domain_value, is_active and
          allowed_in_template): user_status_primary, object_type, category_code, criticality_code, planning_plant,
          maintenance_plant, planner_group, datum, profit_center [INFERRED until DA-20 names the column -> domain list]
       b  two rows for one object x target (entity, ATLAS id, table, column, class, characteristic)
       c  a proposed value equal to the current one (trimmed, upper-case)
       d  fixtures (dev.rules_rule_fixture): at least one BAD id; every BAD id is found; no GOOD id is found
     writes one dev.rules_rule_run row (mode TEST, trigger APP; run id: the lowest mirror run id - 1) and sets the
     version TESTED with tested_hash = query_hash when everything passes, else DRAFT with no test.
   PREVIEW (@preview = 1): any version; runs the query, stores NOTHING (no run row, no status change); the checks above
   are not applied (it shows what the rule finds).
   Result: set 1 (run_id, status SUCCEEDED | FAILED, row_count, duration_ms, error_message) and set 2 (up to 200 rows:
   the 8 contract columns, note, class_name, change_action, class_code, profit_center_name, functional_location,
   result_hash) when @emit_result = 1. Always the OUTPUT parameters; @o_results_json holds the same columns for up to
   200 rows (TEST) or 1,000 rows (PREVIEW).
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
    @o_duration_ms    int            = NULL OUTPUT,
    @o_error_message  nvarchar(2000) = NULL OUTPUT,
    @o_results_json   nvarchar(max)  = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id))), @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    DECLARE @q nvarchar(max), @etype nvarchar(10), @status nvarchar(10), @hash char(64);
    SELECT @q = b.query_text, @etype = b.entity_type, @status = b.status, @hash = b.query_hash
    FROM dev.rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version;
    IF @q IS NULL
        THROW 50736, N'There is no such rule version.', 1;
    IF ISNULL(@preview, 0) = 0 AND @status NOT IN (N'DRAFT', N'TESTED')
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

    DECLARE @msg nvarchar(2000) = @err, @n int;
    IF @kind IS NULL AND ISNULL(@preview, 0) = 0
    BEGIN
        DECLARE @checks TABLE (k int NOT NULL PRIMARY KEY, txt nvarchar(400) NOT NULL);

        /* a  outside the list */
        SELECT @n = COUNT(*)
        FROM #rules_rows AS r
        WHERE r.proposed_value IS NOT NULL
          AND (   (r.characteristic_name IS NOT NULL
                   AND EXISTS (SELECT 1 FROM dev.ref_class_characteristic_def AS d
                               WHERE d.class = ISNULL(r.class_name, r.class_code) AND d.characteristic = r.characteristic_name AND d.has_value_list = 1)
                   AND NOT EXISTS (SELECT 1 FROM dev.ref_class_characteristic_value AS v
                                   WHERE v.class = ISNULL(r.class_name, r.class_code) AND v.characteristic = r.characteristic_name
                                     AND UPPER(v.characteristic_value) = UPPER(LTRIM(RTRIM(r.proposed_value)))))
               OR (r.column_name IS NOT NULL AND r.characteristic_name IS NULL
                   AND EXISTS (SELECT 1 FROM (VALUES (N'equipment', N'user_status_primary', N'EQUIPMENT_USER_STATUS'), (N'floc', N'user_status_primary', N'FLOC_USER_STATUS'),
                                                     (N'equipment', N'object_type', N'OBJECT_TYPE'), (N'equipment', N'category_code', N'EQUIPMENT_CATEGORY'),
                                                     (N'equipment', N'criticality_code', N'CRITICALITY'), (N'floc', N'criticality_code', N'CRITICALITY'),
                                                     (N'equipment', N'planning_plant', N'PLANNING_PLANT'), (N'floc', N'planning_plant', N'PLANNING_PLANT'),
                                                     (N'equipment', N'maintenance_plant', N'PLANNING_PLANT'), (N'floc', N'maintenance_plant', N'PLANNING_PLANT'),
                                                     (N'equipment', N'planner_group', N'PLANNER_GROUP'), (N'floc', N'planner_group', N'PLANNER_GROUP'),
                                                     (N'floc', N'datum', N'DATUM'), (N'equipment', N'profit_center', N'PROFIT_CENTER'),
                                                     (N'floc', N'profit_center', N'PROFIT_CENTER')) AS m(tbl, col, dom)
                               WHERE m.tbl = r.target_table AND m.col = r.column_name
                                 AND NOT EXISTS (SELECT 1 FROM dev.ref_domain_value AS dv
                                                 WHERE dv.domain = m.dom AND dv.is_active = 1 AND dv.allowed_in_template = 1
                                                   AND UPPER(dv.code) = UPPER(LTRIM(RTRIM(r.proposed_value)))))));
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (1, CAST(@n AS nvarchar(12)) + N' proposed value(s) are not in the field''s list of allowed values.');

        /* b  two rows for one object x target */
        SELECT @n = COUNT(*) FROM (SELECT 1 AS x FROM #rules_rows AS r
                                   GROUP BY r.entity_type, r.atlas_entity_id, r.target_table, ISNULL(r.column_name, N''), ISNULL(r.class_name, N''), ISNULL(r.characteristic_name, N'')
                                   HAVING COUNT(*) > 1) AS g;
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (2, CAST(@n AS nvarchar(12)) + N' object/field pair(s) appear in more than one row: a rule returns one row per object and field.');

        /* c  proposed = current */
        SELECT @n = COUNT(*) FROM #rules_rows AS r
        WHERE r.proposed_value IS NOT NULL AND UPPER(LTRIM(RTRIM(r.proposed_value))) = UPPER(LTRIM(RTRIM(ISNULL(r.current_value, N''))));
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (3, CAST(@n AS nvarchar(12)) + N' row(s) propose the value the field already has.');

        /* d  fixtures */
        IF NOT EXISTS (SELECT 1 FROM dev.rules_rule_fixture AS f WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expect = N'BAD')
            INSERT INTO @checks (k, txt) VALUES (4, N'Name at least one known-bad object (a BAD fixture): an empty result is not proof that the rule works.');
        SELECT @n = COUNT(*) FROM dev.rules_rule_fixture AS f
        WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expect = N'BAD'
          AND NOT EXISTS (SELECT 1 FROM #rules_rows AS r WHERE r.atlas_entity_id = f.atlas_entity_id);
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (5, CAST(@n AS nvarchar(12)) + N' known-bad object(s) were not found.');
        SELECT @n = COUNT(*) FROM dev.rules_rule_fixture AS f
        WHERE f.rule_id = @id AND f.rule_version = @rule_version AND f.expect = N'GOOD'
          AND EXISTS (SELECT 1 FROM #rules_rows AS r WHERE r.atlas_entity_id = f.atlas_entity_id);
        IF @n > 0 INSERT INTO @checks (k, txt) VALUES (6, CAST(@n AS nvarchar(12)) + N' known-good object(s) were found.');

        IF EXISTS (SELECT 1 FROM @checks)
            SELECT @msg = LEFT(N'The test found problems: ' + STRING_AGG(c.txt, N' ') WITHIN GROUP (ORDER BY c.k), 2000) FROM @checks AS c;
    END

    DECLARE @result nvarchar(10) = CASE WHEN @msg IS NULL THEN N'SUCCEEDED' ELSE N'FAILED' END;
    DECLARE @cap int = CASE WHEN ISNULL(@preview, 0) = 1 THEN 1000 ELSE 200 END;
    DECLARE @json nvarchar(max) =
        (SELECT TOP (@cap) r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
                r.proposed_value, r.violation_description, r.note, r.class_name, r.change_action, r.class_code, r.profit_center_name,
                r.functional_location, r.result_hash
         FROM #rules_rows AS r ORDER BY r.seq
         FOR JSON PATH, INCLUDE_NULL_VALUES);
    DECLARE @run bigint = NULL;

    IF ISNULL(@preview, 0) = 0
    BEGIN
        DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
        BEGIN TRY
            IF @own = 1 BEGIN TRANSACTION;
            SELECT @run = ISNULL(MIN(r.run_id), 0) - 1 FROM dev.rules_rule_run AS r WITH (UPDLOCK, HOLDLOCK);
            IF @run >= 0 SET @run = -1;
            INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc,
                                            completed_at_utc, status, row_count, duration_ms, error_message)
            VALUES (@run, @id, @rule_version, N'TEST', N'APP', NULL, ISNULL(@by, N'unknown'), @started, SYSUTCDATETIME(), @result,
                    CASE WHEN @kind IS NULL THEN @rows END, @ms, @msg);
            UPDATE dev.rules_business_rule
            SET status = CASE WHEN @result = N'SUCCEEDED' THEN N'TESTED' ELSE N'DRAFT' END,
                tested_hash = CASE WHEN @result = N'SUCCEEDED' THEN @hash END,
                test_row_count = CASE WHEN @result = N'SUCCEEDED' THEN @rows END,
                tested_by = CASE WHEN @result = N'SUCCEEDED' THEN @by END,
                tested_at_utc = CASE WHEN @result = N'SUCCEEDED' THEN SYSUTCDATETIME() END
            WHERE rule_id = @id AND rule_version = @rule_version AND query_hash = @hash;
            IF @own = 1 COMMIT TRANSACTION;
        END TRY
        BEGIN CATCH
            IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
            THROW;
        END CATCH;
    END

    SELECT @o_run_id = @run, @o_status = @result, @o_row_count = CASE WHEN @kind IS NULL THEN @rows END, @o_duration_ms = @ms,
           @o_error_message = @msg, @o_results_json = ISNULL(@json, N'[]');
    IF @emit_result = 1
    BEGIN
        SELECT @run AS run_id, @result AS status, @o_row_count AS row_count, @ms AS duration_ms, @msg AS error_message;
        SELECT TOP (200) r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name, r.current_value,
               r.proposed_value, r.violation_description, r.note, r.class_name, r.change_action, r.class_code, r.profit_center_name,
               r.functional_location, r.result_hash
        FROM #rules_rows AS r ORDER BY r.seq;
    END
END
