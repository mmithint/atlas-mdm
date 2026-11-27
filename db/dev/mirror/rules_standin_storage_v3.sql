/* =====================================================================
   rules_standin_storage_v3.sql   MIG-9: the rules stand-in's storage takes the data engineer's table shapes
                                  (PLAN_3.0/03 section 4.5 "The stand-in on the seed"; 09 section 12.8; decisions D-77,
                                  D-92, D-97; DL-09, DL-22; handoff v0.3 section 11.4 rules.business_rule, rules.rule_fixture)
   Re-runnable. Run it BEFORE the stand-in procedures dev.usp_rules_* and the first-level views vw_rules_* of MIG-9.
   Touches only the stand-in's storage in schema dev; reads app.rule_result_request for a count, writes no app table.

   On storage still in the MIG-7 shape (dev.rules_rule_fixture has the column expect, or dev.rules_business_rule lacks
   test_check_status), in ONE transaction:
     1  deletes ALL MIG-7 content (D-97): the mock rules on the synthetic mirror and anything made with them, in
        dev.rules_rule_result, dev.rules_rule_run, dev.rules_rule_fixture, dev.rules_business_rule_class,
        dev.rules_business_rule (counts printed)
     2  dev.rules_business_rule: adds test_check_status nvarchar(10), test_check_message nvarchar(2000),
        fixture_status nvarchar(10) (all NULL, as his); description, change_reason, updated_by, updated_at_utc become
        NULL-able, as his
     3  dev.rules_rule_fixture: dropped and re-created in his rules.rule_fixture shape: rule_id, rule_version,
        entity_type, atlas_entity_id, expected_outcome (VIOLATES / PASSES), note, created_by, created_at_utc;
        key (rule_id, rule_version, entity_type, atlas_entity_id)
   Always (also on a re-run): dev.rules_rule_result loses the MIG-1 CHECK (atlas_entity_id < 0): the stand-in now
   writes results on the seed's (positive) ATLAS ids. From MIG-9 on, stand-in run ids and result ids are positive
   (1, 2, ...), so they never meet the MIG-7 rows (negative ids) that app.rule_result_request may still point at.
   A re-run on storage already in the v3 shape deletes nothing.
   Prints OK / FAIL / INFO lines with counts only.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL rules_standin_storage_v3 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'dev.rules_business_rule', N'U') IS NULL OR OBJECT_ID(N'dev.rules_business_rule_class', N'U') IS NULL
   OR OBJECT_ID(N'dev.rules_rule_run', N'U') IS NULL OR OBJECT_ID(N'dev.rules_rule_result', N'U') IS NULL
BEGIN
    PRINT 'FAIL rules_standin_storage_v3 the rules stand-in''s storage (dev.rules_business_rule, _class, _rule_run, _rule_result) is missing. Nothing was run.';
    RETURN;
END

DECLARE @old bit = CASE WHEN OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NULL
                          OR COL_LENGTH(N'dev.rules_rule_fixture', N'expect') IS NOT NULL
                          OR COL_LENGTH(N'dev.rules_rule_fixture', N'expected_outcome') IS NULL
                          OR COL_LENGTH(N'dev.rules_business_rule', N'test_check_status') IS NULL
                          OR COL_LENGTH(N'dev.rules_business_rule', N'test_check_message') IS NULL
                          OR COL_LENGTH(N'dev.rules_business_rule', N'fixture_status') IS NULL
                        THEN 1 ELSE 0 END;
DECLARE @n_res int = 0, @n_run int = 0, @n_fix int = 0, @n_cls int = 0, @n_rule int = 0, @links int = 0, @step nvarchar(60) = N'start';
DECLARE @line varchar(400);

BEGIN TRY
    IF @old = 1
    BEGIN
        BEGIN TRANSACTION;

        /* ---- 1 the MIG-7 content (D-97) ------------------------------------------------------------------------------ */
        SET @step = N'delete dev.rules_rule_result';
        DELETE FROM dev.rules_rule_result;       SET @n_res = @@ROWCOUNT;
        SET @step = N'delete dev.rules_rule_run';
        DELETE FROM dev.rules_rule_run;          SET @n_run = @@ROWCOUNT;
        SET @step = N'delete dev.rules_rule_fixture';
        IF OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NOT NULL
        BEGIN
            DELETE FROM dev.rules_rule_fixture;  SET @n_fix = @@ROWCOUNT;
        END
        SET @step = N'delete dev.rules_business_rule_class';
        DELETE FROM dev.rules_business_rule_class; SET @n_cls = @@ROWCOUNT;
        SET @step = N'delete dev.rules_business_rule';
        DELETE FROM dev.rules_business_rule;     SET @n_rule = @@ROWCOUNT;

        /* ---- 2 dev.rules_business_rule in his shape ------------------------------------------------------------------- */
        SET @step = N'add test_check_status';
        IF COL_LENGTH(N'dev.rules_business_rule', N'test_check_status') IS NULL
            EXEC (N'ALTER TABLE dev.rules_business_rule ADD test_check_status nvarchar(10) NULL;');
        SET @step = N'add test_check_message';
        IF COL_LENGTH(N'dev.rules_business_rule', N'test_check_message') IS NULL
            EXEC (N'ALTER TABLE dev.rules_business_rule ADD test_check_message nvarchar(2000) NULL;');
        SET @step = N'add fixture_status';
        IF COL_LENGTH(N'dev.rules_business_rule', N'fixture_status') IS NULL
            EXEC (N'ALTER TABLE dev.rules_business_rule ADD fixture_status nvarchar(10) NULL;');
        SET @step = N'NULL-able columns as his';
        EXEC (N'ALTER TABLE dev.rules_business_rule ALTER COLUMN description nvarchar(2000) NULL;');
        EXEC (N'ALTER TABLE dev.rules_business_rule ALTER COLUMN change_reason nvarchar(400) NULL;');
        EXEC (N'ALTER TABLE dev.rules_business_rule ALTER COLUMN updated_by nvarchar(256) NULL;');
        EXEC (N'ALTER TABLE dev.rules_business_rule ALTER COLUMN updated_at_utc datetime2(3) NULL;');

        /* ---- 3 dev.rules_rule_fixture in his shape (rules.rule_fixture) ------------------------------------------------- */
        SET @step = N'drop dev.rules_rule_fixture';
        IF OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NOT NULL
            DROP TABLE dev.rules_rule_fixture;
        SET @step = N'create dev.rules_rule_fixture';
        CREATE TABLE dev.rules_rule_fixture
        (
            rule_id nvarchar(64) NOT NULL,
            rule_version int NOT NULL,
            entity_type nvarchar(10) NOT NULL,
            atlas_entity_id int NOT NULL,
            expected_outcome nvarchar(8) NOT NULL,
            note nvarchar(200) NULL,
            created_by nvarchar(256) NOT NULL,
            created_at_utc datetime2(3) NOT NULL,
            CONSTRAINT ck_rules_rule_fixture_outcome CHECK (expected_outcome IN (N'VIOLATES', N'PASSES')),
            CONSTRAINT ck_rules_rule_fixture_entity CHECK (entity_type IN (N'EQUIPMENT', N'FLOC')),
            CONSTRAINT pk_rules_rule_fixture PRIMARY KEY (rule_id, rule_version, entity_type, atlas_entity_id)
        );

        COMMIT TRANSACTION;
        SET @line = 'OK   storage v3: MIG-7 content deleted (D-97): ' + CAST(@n_rule AS varchar(12)) + ' rule version(s), '
                  + CAST(@n_cls AS varchar(12)) + ' class row(s), ' + CAST(@n_run AS varchar(12)) + ' run row(s), '
                  + CAST(@n_res AS varchar(12)) + ' result(s), ' + CAST(@n_fix AS varchar(12)) + ' fixture(s)';
        PRINT @line;
        PRINT 'OK   storage v3: dev.rules_business_rule has test_check_status, test_check_message, fixture_status; dev.rules_rule_fixture is in his rules.rule_fixture shape';
    END
    ELSE
        PRINT 'OK   storage v3: already in the v3 shape; nothing deleted';

    /* ---- always: results on the seed's positive ids ------------------------------------------------------------------- */
    SET @step = N'drop the negative-id check on dev.rules_rule_result';
    IF OBJECT_ID(N'dev.ck_rules_rule_result_atlas_entity_id_neg', N'C') IS NOT NULL
    BEGIN
        EXEC (N'ALTER TABLE dev.rules_rule_result DROP CONSTRAINT ck_rules_rule_result_atlas_entity_id_neg;');
        PRINT 'OK   storage v3: dev.rules_rule_result accepts the seed''s ATLAS ids (the MIG-1 CHECK atlas_entity_id < 0 is dropped)';
    END
    ELSE
        PRINT 'OK   storage v3: dev.rules_rule_result has no negative-id check';

    /* ---- what is left (counts) ----------------------------------------------------------------------------------------- */
    SET @step = N'counts';
    SELECT @n_rule = COUNT(*) FROM dev.rules_business_rule;
    SELECT @n_run = COUNT(*) FROM dev.rules_rule_run;
    SELECT @n_res = COUNT(*) FROM dev.rules_rule_result;
    SELECT @n_fix = COUNT(*) FROM dev.rules_rule_fixture;
    IF OBJECT_ID(N'app.rule_result_request', N'U') IS NOT NULL
        SELECT @links = COUNT(*) FROM app.rule_result_request WHERE source_key = N'DEV' AND result_id < 0;
    SET @line = 'INFO storage v3 now holds ' + CAST(@n_rule AS varchar(12)) + ' rule version(s), ' + CAST(@n_run AS varchar(12)) + ' run row(s), '
              + CAST(@n_res AS varchar(12)) + ' result(s), ' + CAST(@n_fix AS varchar(12)) + ' fixture(s); app.rule_result_request still has '
              + CAST(@links AS varchar(12)) + ' DEV link(s) to MIG-7 results (negative ids; left for the purge, never reused)';
    PRINT @line;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @line = 'FAIL rules_standin_storage_v3 at step "' + CAST(@step AS varchar(60)) + '", error ' + CAST(ERROR_NUMBER() AS varchar(12))
              + ' line ' + CAST(ERROR_LINE() AS varchar(12)) + '. Everything of this run was rolled back.';
    PRINT @line;
END CATCH;
