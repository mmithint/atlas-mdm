/* =====================================================================
   copy_demo_rules_to_de.sql    V4-5 (decision D-150 E): our two demo rules into the data engineer's rules engine
   Run once in the Fabric query editor of ATLAS_SQL_DB, after switch_rules_to_de.sql.
   For HEATER_CLASS_FIRED and Heater_Rule_0017: reads the LATEST version in the rules stand-in's storage
   (dev.rules_business_rule, its classes and fixtures) and saves it as a DRAFT through rules.usp_save_rule_draft
   (handoff v0.4 8.2). The rule text stays in the database: it never comes to the laptop.
   Not copied: HEATER_DUTY and ENGINEERING_TAG_UNIQUE (his rule ids; DA-51).
   Skipped with a note: a rule id that his engine already holds (a save would change his rule), or one not in dev.
   After it: Test and Publish both rules in the app (Rules page). His engine may refuse a rule text (no comments, tables
   only through tokens, at least one VIOLATES fixture to publish): the FAIL line names the reason; tell Claude.
   Prints only rule ids, versions, counts and his refusal messages.
   Re-runnable: yes (a copied rule is skipped as "already in his engine").
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL copy_demo_rules_to_de wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'rules.usp_save_rule_draft', N'P') IS NULL OR OBJECT_ID(N'dev.rules_business_rule', N'U') IS NULL
BEGIN
    PRINT 'FAIL copy_demo_rules_to_de rules.usp_save_rule_draft or dev.rules_business_rule not found. Nothing was changed.';
    RETURN;
END

DECLARE @wanted TABLE (rule_id nvarchar(64) PRIMARY KEY);
INSERT INTO @wanted VALUES (N'HEATER_CLASS_FIRED'), (N'Heater_Rule_0017');

DECLARE @rule_id nvarchar(64), @ver int, @line nvarchar(2000);
DECLARE @rule_name nvarchar(200), @description nvarchar(2000), @entity_type nvarchar(10), @severity nvarchar(5),
        @request_mode nvarchar(14), @query_text nvarchar(max), @owner_group nvarchar(64), @resolution_group nvarchar(64),
        @classes_json nvarchar(max), @fixtures_json nvarchar(max), @actor nvarchar(256),
        @change_reason nvarchar(400) = N'Copied from the app''s rules stand-in for the 3 Dec review (D-150 E)',
        @new_ver int, @new_status nvarchar(10), @n_fix int, @n_cls int;

DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT rule_id FROM @wanted ORDER BY rule_id;
OPEN c;
FETCH NEXT FROM c INTO @rule_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF EXISTS (SELECT 1 FROM rules.business_rule WHERE rule_id = @rule_id)
        PRINT 'SKIP ' + @rule_id + ': already in his engine (not changed)';
    ELSE IF NOT EXISTS (SELECT 1 FROM dev.rules_business_rule WHERE rule_id = @rule_id)
        PRINT 'SKIP ' + @rule_id + ': not found in the stand-in';
    ELSE
    BEGIN
        SELECT @ver = MAX(rule_version) FROM dev.rules_business_rule WHERE rule_id = @rule_id;
        SELECT @rule_name = b.rule_name, @description = b.description, @entity_type = b.entity_type, @severity = b.severity,
               @request_mode = b.request_mode, @query_text = b.query_text, @owner_group = b.owner_group,
               @resolution_group = b.resolution_group, @actor = COALESCE(b.updated_by, b.created_by)
        FROM dev.rules_business_rule AS b
        WHERE b.rule_id = @rule_id AND b.rule_version = @ver;

        SELECT @classes_json = N'[' + STRING_AGG(CAST(N'"' + STRING_ESCAPE(k.class_code, 'json') + N'"' AS nvarchar(max)), N', ') + N']',
               @n_cls = COUNT(*)
        FROM dev.rules_business_rule_class AS k WHERE k.rule_id = @rule_id AND k.rule_version = @ver;
        SET @classes_json = ISNULL(@classes_json, N'["*"]');

        SELECT @fixtures_json = (SELECT f.entity_type, f.atlas_entity_id, f.expected_outcome, f.note
                                 FROM dev.rules_rule_fixture AS f
                                 WHERE f.rule_id = @rule_id AND f.rule_version = @ver
                                 FOR JSON PATH, INCLUDE_NULL_VALUES);
        SELECT @n_fix = COUNT(*) FROM dev.rules_rule_fixture WHERE rule_id = @rule_id AND rule_version = @ver;
        SET @fixtures_json = ISNULL(@fixtures_json, N'[]');

        BEGIN TRY
            SET @new_ver = NULL; SET @new_status = NULL;
            EXEC rules.usp_save_rule_draft
                 @rule_id = @rule_id, @rule_name = @rule_name, @description = @description, @entity_type = @entity_type,
                 @severity = @severity, @request_mode = @request_mode, @query_text = @query_text,
                 @owner_group = @owner_group, @resolution_group = @resolution_group,
                 @classes_json = @classes_json, @fixtures_json = @fixtures_json,
                 @change_reason = @change_reason, @actor = @actor,
                 @o_rule_version = @new_ver OUTPUT, @o_status = @new_status OUTPUT;
            SET @line = 'OK   ' + @rule_id + ': stand-in version ' + CAST(@ver AS varchar(12)) + ' saved in his engine as version '
                      + ISNULL(CAST(@new_ver AS varchar(12)), '?') + ' (' + ISNULL(@new_status, '?') + '), '
                      + CAST(@n_cls AS varchar(12)) + ' class row(s), ' + CAST(@n_fix AS varchar(12)) + ' fixture(s)';
            PRINT @line;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 AND XACT_STATE() = -1 ROLLBACK TRANSACTION;
            SET @line = 'FAIL ' + @rule_id + ': his engine refused it, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
            PRINT @line;
        END CATCH;
    END
    FETCH NEXT FROM c INTO @rule_id;
END
CLOSE c; DEALLOCATE c;
PRINT 'INFO copy_demo_rules_to_de done: now Test and Publish the copied rules on the Rules page';
