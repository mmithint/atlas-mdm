/* =====================================================================
   app.usp_rule_get             APP-5 (FINAL_PLAN_2.0/04 section 4 APP-5; POC-APP-15: the SQL is readable by everyone);
                                screen S-9 (one rule); function getRuleDefinition. Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.fn_rules_source, app.fn_rule_rights (MIG-7), app.vw_rules_business_rule, app.vw_rules_business_rule_class,
   app.vw_rule_current, app.vw_rule_catalog, app.vw_dq_exception_summary, app.vw_rules_rule_fixture (MIG-9).

   One rule version with its SQL. @rule_version NULL = the version the catalogue shows (in force, else the highest).
   @actor_email: who asks. Reading needs no right; set 5 says what this person may do with the rule (MIG-7).
   Six result sets, always in this order:
     1  the version: every column of rules.business_rule in his order (query_text in full: this is why the screen reads
        it through a function and never through the connector; MIG-9 adds test_check_status, test_check_message,
        fixture_status after test_row_count), plus is_in_force (the version app.vw_rule_current names) and
        test_is_current (tested_hash = query_hash: the test was of exactly this text), rules_source (DEV = the rules
        stand-in, RULES = the data engineer's engine; app.fn_rules_source since MIG-7)
     2  its classes: entity_type, class_code ('*' = every class)
     3  every version of the rule, highest first: rule_version, status, change_reason, updated_by, updated_at_utc,
        published_by, published_at_utc, effective_from_utc, effective_to_utc, query_hash, is_in_force
     4  its last 20 DETECT runs, latest first (app.vw_dq_exception_summary)
     5  (MIG-7) one row: what the caller may do with this rule (app.fn_rule_rights): may_edit, may_preview, may_publish,
        is_admin, and open_draft_version (the DRAFT / TESTED version above the published ones, NULL = none)
     6  (MIG-9) the shown version's test fixtures in his rules.rule_fixture shape (DL-22, DA-57): entity_type,
        atlas_entity_id, expected_outcome (VIOLATES | PASSES), note; read from app.vw_rules_rule_fixture (the stand-in's
        storage until his engine lands)
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read it with INSERT ... EXEC.
   Refusals (THROW): 50260 no rule id, or no such rule; 50261 the rule has no such version.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_get
    @actor_email  nvarchar(256),
    @rule_id      nvarchar(64),
    @rule_version int = NULL,
    @only_set     tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @id nvarchar(64) = LTRIM(RTRIM(@rule_id));
    IF @id IS NULL OR @id = N'' OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id)
        THROW 50260, N'There is no rule with that id.', 1;

    DECLARE @in_force int = (SELECT rc.rule_version FROM app.vw_rule_current AS rc WHERE rc.rule_id = @id);
    DECLARE @ver int = ISNULL(@rule_version, (SELECT c.shown_version FROM app.vw_rule_catalog AS c WHERE c.rule_id = @id));
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @ver)
        THROW 50261, N'The rule has no such version.', 1;

    /* 1 */
    IF @only_set IS NULL OR @only_set = 1
    SELECT b.rule_id, b.rule_version, b.rule_name, b.description, b.entity_type, b.severity, b.request_mode, b.query_text,
           b.query_hash, b.status, b.tested_hash, b.test_row_count, b.test_check_status, b.test_check_message, b.fixture_status,
           b.tested_by, b.tested_at_utc, b.effective_from_utc,
           b.effective_to_utc, b.owner_group, b.resolution_group, b.change_reason, b.created_by, b.created_at_utc,
           b.updated_by, b.updated_at_utc, b.published_by, b.published_at_utc,
           CAST(CASE WHEN b.rule_version = @in_force THEN 1 ELSE 0 END AS bit)          AS is_in_force,
           CAST(CASE WHEN b.tested_hash = b.query_hash THEN 1 ELSE 0 END AS bit)       AS test_is_current,
           g.rules_source                                                              AS rules_source
    FROM app.vw_rules_business_rule AS b
    CROSS JOIN app.fn_rules_source() AS g
    WHERE b.rule_id = @id AND b.rule_version = @ver;

    /* 2 */
    IF @only_set IS NULL OR @only_set = 2
    SELECT c.entity_type, c.class_code
    FROM app.vw_rules_business_rule_class AS c
    WHERE c.rule_id = @id AND c.rule_version = @ver
    ORDER BY c.entity_type, c.class_code;

    /* 3 */
    IF @only_set IS NULL OR @only_set = 3
    SELECT b.rule_version, b.status, b.change_reason, b.updated_by, b.updated_at_utc, b.published_by, b.published_at_utc,
           b.effective_from_utc, b.effective_to_utc, b.query_hash,
           CAST(CASE WHEN b.rule_version = @in_force THEN 1 ELSE 0 END AS bit) AS is_in_force
    FROM app.vw_rules_business_rule AS b
    WHERE b.rule_id = @id
    ORDER BY b.rule_version DESC;

    /* 4 */
    IF @only_set IS NULL OR @only_set = 4
    SELECT TOP (20) s.run_id, s.rule_version, s.trigger_source, s.run_status, s.started_at_utc, s.completed_at_utc, s.duration_ms,
           s.error_message, s.result_count, s.object_count, s.in_population, s.outside_population, s.requests_created,
           s.requests_suppressed, s.not_turned, s.not_processed, s.sample_atlas_ids
    FROM app.vw_dq_exception_summary AS s
    WHERE s.rule_id = @id AND s.mode = N'DETECT'
    ORDER BY s.started_at_utc DESC, s.run_id DESC;

    /* 5 */
    IF @only_set IS NULL OR @only_set = 5
    SELECT r.may_edit, r.may_preview, r.may_publish, r.is_admin,
           (SELECT MAX(d.rule_version) FROM app.vw_rules_business_rule AS d
            WHERE d.rule_id = @id AND d.status IN (N'DRAFT', N'TESTED')
              AND d.rule_version > ISNULL((SELECT MAX(p.rule_version) FROM app.vw_rules_business_rule AS p
                                           WHERE p.rule_id = @id AND p.status IN (N'PUBLISHED', N'RETIRED')), 0)) AS open_draft_version
    FROM app.fn_rule_rights(@actor_email, @id) AS r;

    /* 6 */
    IF @only_set IS NULL OR @only_set = 6
    SELECT f.entity_type, f.atlas_entity_id, f.expected_outcome, f.note
    FROM app.vw_rules_rule_fixture AS f
    WHERE f.rule_id = @id AND f.rule_version = @ver
    ORDER BY CASE f.expected_outcome WHEN N'VIOLATES' THEN 0 ELSE 1 END, f.entity_type, f.atlas_entity_id;
END
