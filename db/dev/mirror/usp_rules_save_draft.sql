/* =====================================================================
   dev.usp_rules_save_draft     MIG-7, MIG-9: rules stand-in of rules.usp_save_rule_draft, with HIS parameters
                                (handoff v0.3 5.3 and 7.2; PLAN_3.0/03 section 4.5 "One signature for both engines").
                                Called by app.usp_rule_save_draft. Tests: db/tests/t_rules_standin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.

   Saves the one open draft of a rule (handoff 7.2: "One DRAFT per rule_id"; PUBLISHED rows never change):
     - a DRAFT or TESTED version above every PUBLISHED / RETIRED one is updated in place;
     - otherwise a new version (highest + 1; 1 for a new rule) is inserted as DRAFT.
   A change of the query text or of the fixtures clears the test (status DRAFT; tested_hash, test_row_count,
   test_check_status, test_check_message, fixture_status NULL), so publishing needs a new test (AC-4). Any other change
   keeps the test result.
   @fixtures_json (DA-57, his rules.rule_fixture): a JSON array of at most 50
     {"entity_type": "EQUIPMENT" | "FLOC", "atlas_entity_id": <int>, "expected_outcome": "VIOLATES" | "PASSES", "note": "..."}
   (entity_type may be left out: the rule's), stored in dev.rules_rule_fixture per rule version with created_by /
   created_at_utc. NULL or '' = no fixtures.
   Checks (THROW): 50731 rule id (letters, digits, _ . -; 1 to 64), 50732 entity type, severity or request mode,
   50733 name, query, owner group, reason or actor missing, 50734 classes (JSON array of 1 to 50 class codes of up to 20
   characters, or "*"), 50735 fixtures (shape above; one row per object).
   The trust model is the handoff's (DA-25): the caller (the app's wrapper) has already checked who may save.
   No result set (his 5.3 lists no @emit_result here; DA-58). OUTPUT: @o_rule_version, @o_status (DRAFT, or TESTED when
   only the wording changed after a passing test).
   ===================================================================== */
CREATE OR ALTER PROCEDURE dev.usp_rules_save_draft
    @rule_id          nvarchar(64),
    @rule_name        nvarchar(200),
    @description      nvarchar(2000) = NULL,
    @entity_type      nvarchar(10),
    @severity         nvarchar(5),
    @request_mode     nvarchar(14),
    @query_text       nvarchar(max),
    @owner_group      nvarchar(64),
    @resolution_group nvarchar(64)   = NULL,
    @classes_json     nvarchar(4000),
    @fixtures_json    nvarchar(4000) = NULL,
    @change_reason    nvarchar(400),
    @actor            nvarchar(256),
    @o_rule_version   int            = NULL OUTPUT,
    @o_status         nvarchar(10)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id)));
    IF @id IS NULL OR @id = N'' OR @id LIKE N'%[^A-Z0-9_.-]%'
        THROW 50731, N'The rule id may hold letters, digits, _ . and - only (1 to 64 characters).', 1;
    IF @entity_type NOT IN (N'EQUIPMENT', N'FLOC') OR @severity NOT IN (N'ERROR', N'WARN') OR @request_mode NOT IN (N'CREATE_REQUEST', N'REPORT_ONLY')
       OR @entity_type IS NULL OR @severity IS NULL OR @request_mode IS NULL
        THROW 50732, N'Entity type must be EQUIPMENT or FLOC, severity ERROR or WARN, request mode CREATE_REQUEST or REPORT_ONLY.', 1;
    DECLARE @name nvarchar(200) = NULLIF(LTRIM(RTRIM(@rule_name)), N''), @why nvarchar(400) = NULLIF(LTRIM(RTRIM(@change_reason)), N''),
            @owner nvarchar(64) = NULLIF(LTRIM(RTRIM(@owner_group)), N''), @res nvarchar(64) = NULLIF(LTRIM(RTRIM(@resolution_group)), N''),
            @by nvarchar(256) = LOWER(NULLIF(LTRIM(RTRIM(@actor)), N''));
    IF @name IS NULL OR NULLIF(LTRIM(RTRIM(@query_text)), N'') IS NULL OR @owner IS NULL OR @why IS NULL OR @by IS NULL
        THROW 50733, N'Name, query, owner group, reason for the change and actor are required.', 1;

    DECLARE @cls TABLE (class_code nvarchar(20) NOT NULL PRIMARY KEY);
    IF ISJSON(@classes_json) = 0 OR LEFT(LTRIM(@classes_json), 1) <> N'['
        THROW 50734, N'Classes must be a JSON array of class codes, e.g. ["HEATER_TREATER"] or ["*"].', 1;
    BEGIN TRY
        INSERT INTO @cls (class_code)
        SELECT DISTINCT UPPER(LTRIM(RTRIM(j.value))) FROM OPENJSON(@classes_json) AS j
        WHERE j.type = 1 AND LEN(LTRIM(RTRIM(j.value))) BETWEEN 1 AND 20;
    END TRY
    BEGIN CATCH
        THROW 50734, N'Classes must be a JSON array of distinct class codes of up to 20 characters.', 1;
    END CATCH;
    IF NOT EXISTS (SELECT 1 FROM @cls) OR (SELECT COUNT(*) FROM @cls) > 50
       OR (SELECT COUNT(*) FROM OPENJSON(@classes_json)) <> (SELECT COUNT(*) FROM @cls)
        THROW 50734, N'Name 1 to 50 distinct classes, each a code of up to 20 characters, or "*" for every class.', 1;

    -- fixtures in his shape (DA-57)
    DECLARE @fix TABLE (entity_type nvarchar(10) NOT NULL, atlas_entity_id int NOT NULL, expected_outcome nvarchar(8) NOT NULL,
                        note nvarchar(200) NULL, PRIMARY KEY (entity_type, atlas_entity_id));
    IF NULLIF(LTRIM(RTRIM(@fixtures_json)), N'') IS NOT NULL
    BEGIN
        IF ISJSON(@fixtures_json) = 0 OR LEFT(LTRIM(@fixtures_json), 1) <> N'['
            THROW 50735, N'Fixtures must be a JSON array like [{"entity_type": "EQUIPMENT", "atlas_entity_id": 123, "expected_outcome": "VIOLATES", "note": "..."}].', 1;
        DECLARE @raw TABLE (entity_type nvarchar(10) NULL, atlas_entity_id int NULL, expected_outcome nvarchar(8) NULL, note nvarchar(200) NULL);
        BEGIN TRY
            INSERT INTO @raw (entity_type, atlas_entity_id, expected_outcome, note)
            SELECT UPPER(ISNULL(NULLIF(LTRIM(RTRIM(j.entity_type)), N''), @entity_type)), j.atlas_entity_id, UPPER(LTRIM(RTRIM(j.expected_outcome))),
                   NULLIF(LTRIM(RTRIM(j.note)), N'')
            FROM OPENJSON(@fixtures_json)
                 WITH (entity_type nvarchar(10), atlas_entity_id int, expected_outcome nvarchar(8), note nvarchar(200)) AS j;
        END TRY
        BEGIN CATCH
            THROW 50735, N'Each fixture is {"entity_type", "atlas_entity_id" (a whole number), "expected_outcome": VIOLATES or PASSES, "note" (up to 200 characters)}.', 1;
        END CATCH;
        IF EXISTS (SELECT 1 FROM @raw WHERE atlas_entity_id IS NULL OR entity_type NOT IN (N'EQUIPMENT', N'FLOC') OR entity_type IS NULL
                                            OR expected_outcome IS NULL OR expected_outcome NOT IN (N'VIOLATES', N'PASSES'))
           OR (SELECT COUNT(*) FROM @raw) > 50
           OR EXISTS (SELECT 1 FROM @raw GROUP BY entity_type, atlas_entity_id HAVING COUNT(*) > 1)
            THROW 50735, N'Each fixture needs an entity type, an ATLAS id and VIOLATES or PASSES; each object once; at most 50.', 1;
        INSERT INTO @fix (entity_type, atlas_entity_id, expected_outcome, note)
        SELECT r.entity_type, r.atlas_entity_id, r.expected_outcome, r.note FROM @raw AS r;
    END

    DECLARE @hash char(64) = CONVERT(char(64), HASHBYTES('SHA2_256', @query_text), 2);
    DECLARE @now datetime2(3) = SYSUTCDATETIME();
    DECLARE @ver int, @status nvarchar(10), @old_hash char(64), @fix_changed bit = 0, @is_new bit = 0;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
    IF @own = 1 BEGIN TRANSACTION;
    -- the open draft: a DRAFT / TESTED version above every published or retired one
    SELECT TOP (1) @ver = b.rule_version, @status = b.status, @old_hash = b.query_hash
    FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK)
    WHERE b.rule_id = @id AND b.status IN (N'DRAFT', N'TESTED')
      AND b.rule_version > ISNULL((SELECT MAX(p.rule_version) FROM dev.rules_business_rule AS p
                                   WHERE p.rule_id = @id AND p.status IN (N'PUBLISHED', N'RETIRED')), 0)
    ORDER BY b.rule_version DESC;

    IF @ver IS NOT NULL
    BEGIN
        IF EXISTS (SELECT f.entity_type, f.atlas_entity_id, f.expected_outcome, ISNULL(f.note, N'') FROM dev.rules_rule_fixture AS f
                   WHERE f.rule_id = @id AND f.rule_version = @ver
                   EXCEPT SELECT x.entity_type, x.atlas_entity_id, x.expected_outcome, ISNULL(x.note, N'') FROM @fix AS x)
           OR EXISTS (SELECT x.entity_type, x.atlas_entity_id, x.expected_outcome, ISNULL(x.note, N'') FROM @fix AS x
                      EXCEPT SELECT f.entity_type, f.atlas_entity_id, f.expected_outcome, ISNULL(f.note, N'') FROM dev.rules_rule_fixture AS f
                      WHERE f.rule_id = @id AND f.rule_version = @ver)
            SET @fix_changed = 1;
        SET @status = CASE WHEN @old_hash = @hash AND @fix_changed = 0 THEN @status ELSE N'DRAFT' END;
        UPDATE dev.rules_business_rule
        SET rule_name = @name, description = @description, entity_type = @entity_type, severity = @severity,
            request_mode = @request_mode, query_text = @query_text, query_hash = @hash, status = @status,
            tested_hash = CASE WHEN @status = N'TESTED' THEN tested_hash END,
            test_row_count = CASE WHEN @status = N'TESTED' THEN test_row_count END,
            test_check_status = CASE WHEN @status = N'TESTED' THEN test_check_status END,
            test_check_message = CASE WHEN @status = N'TESTED' THEN test_check_message END,
            fixture_status = CASE WHEN @status = N'TESTED' THEN fixture_status END,
            tested_by = CASE WHEN @status = N'TESTED' THEN tested_by END,
            tested_at_utc = CASE WHEN @status = N'TESTED' THEN tested_at_utc END,
            owner_group = @owner, resolution_group = @res, change_reason = @why, updated_by = @by, updated_at_utc = @now
        WHERE rule_id = @id AND rule_version = @ver;
    END
    ELSE
    BEGIN
        SET @ver = ISNULL((SELECT MAX(b.rule_version) FROM dev.rules_business_rule AS b WITH (UPDLOCK, HOLDLOCK) WHERE b.rule_id = @id), 0) + 1;
        SELECT @status = N'DRAFT', @is_new = 1;
        INSERT INTO dev.rules_business_rule
            (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
             tested_hash, test_row_count, test_check_status, test_check_message, fixture_status, tested_by, tested_at_utc,
             effective_from_utc, effective_to_utc, owner_group, resolution_group, change_reason, created_by, created_at_utc,
             updated_by, updated_at_utc, published_by, published_at_utc)
        VALUES (@id, @ver, @name, @description, @entity_type, @severity, @request_mode, @query_text, @hash, @status,
                NULL, NULL, NULL, NULL, NULL, NULL, NULL,
                NULL, NULL, @owner, @res, @why, @by, @now,
                @by, @now, NULL, NULL);
    END

    DELETE FROM dev.rules_business_rule_class WHERE rule_id = @id AND rule_version = @ver;
    INSERT INTO dev.rules_business_rule_class (rule_id, rule_version, entity_type, class_code)
    SELECT @id, @ver, @entity_type, c.class_code FROM @cls AS c;

    -- the fixtures are rewritten only when they changed, so created_by / created_at_utc stay true
    IF @is_new = 1 OR @fix_changed = 1
    BEGIN
        DELETE FROM dev.rules_rule_fixture WHERE rule_id = @id AND rule_version = @ver;
        INSERT INTO dev.rules_rule_fixture (rule_id, rule_version, entity_type, atlas_entity_id, expected_outcome, note, created_by, created_at_utc)
        SELECT @id, @ver, f.entity_type, f.atlas_entity_id, f.expected_outcome, f.note, @by, @now FROM @fix AS f;
    END
    IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    SELECT @o_rule_version = @ver, @o_status = @status;
END
