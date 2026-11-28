/* =====================================================================
   0016_field_view.sql       APP-7a Field view (PLAN_3.0/04 "Goal 3 phases"; 09 sections 2.2, 5.0, 5.1, 5.2;
                             decisions D-80, D-82, D-84, D-107 to D-110), migration 16
   Changes, each re-runnable:
     app.field_catalog       data_type gains INTEGER (burner count); class_rule gains ATTRIBUTE (the data engineer's
                             ATLAS attributes, handoff section 8: the build resolves the SAP characteristic); new column
                             form_label (the client form's own label, shown on the field form)
     app.field_submission    new columns search_mode (the form's four location modes), final_parent_atlas_floc_id;
                             CHECKs on the form's answers (existing_equipment, on_site_verified, facility_or_well)
     app.field_verification  mark gains VALUE_ENTERED (an attribute value typed in the field: no check mark, never
                             counted in the verification %); new column request_outcome (what app.usp_request_create
                             answered for a correction or a value); an index for the verification % view
     app.file_index          an index on submission_id (photos of a visit)
   DDL only. The catalogue rows and the setting FIELD_CASCADE_LEVELS are seed 0117.
   Re-runnable: yes. Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0016 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.field_submission', N'U') IS NULL OR COL_LENGTH(N'app.field_catalog', N'form_section') IS NULL
   OR OBJECT_ID(N'app.ck_field_catalog_change_action', N'C') IS NULL
   OR OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_change_action')) NOT LIKE N'%REPLACE[_]CLASS%'
BEGIN
    PRINT 'FAIL 0016 run 0012 and 0014 first (the field form tables; Replace class in the catalogue). Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @step nvarchar(200) = N'start', @def nvarchar(max);

/* ---- 1 app.field_catalog ---------------------------------------------------------------------------------- */
BEGIN TRY
    SET @step = N'data_type gains INTEGER';
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_data_type'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%INTEGER%'
        ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_data_type;
    IF OBJECT_ID(N'app.ck_field_catalog_data_type', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_data_type CHECK (data_type IN (N''TEXT'', N''DECIMAL'', N''CODE'', N''INTEGER''));');

    SET @step = N'class_rule gains ATTRIBUTE';
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_class_rule'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%ATTRIBUTE%'
        ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_class_rule;
    IF OBJECT_ID(N'app.ck_field_catalog_class_rule', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_class_rule CHECK (class_rule IN (N''NONE'', N''ANY_ASSIGNED'', N''NAMED'', N''ATLAS_ONLY'', N''ATTRIBUTE''));');

    SET @step = N'add form_label';
    IF COL_LENGTH(N'app.field_catalog', N'form_label') IS NULL
        ALTER TABLE app.field_catalog ADD form_label nvarchar(100) NULL;

    PRINT 'OK  0016 app.field_catalog: INTEGER, ATTRIBUTE, form_label ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0016 app.field_catalog at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2 app.field_submission -------------------------------------------------------------------------------- */
BEGIN TRY
    SET @step = N'add search_mode';
    IF COL_LENGTH(N'app.field_submission', N'search_mode') IS NULL
        ALTER TABLE app.field_submission ADD search_mode nvarchar(20) NULL;
    SET @step = N'add final_parent_atlas_floc_id';
    IF COL_LENGTH(N'app.field_submission', N'final_parent_atlas_floc_id') IS NULL
        ALTER TABLE app.field_submission ADD final_parent_atlas_floc_id int NULL;

    SET @step = N'checks';
    IF OBJECT_ID(N'app.ck_field_submission_search_mode', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_search_mode CHECK (search_mode IS NULL OR search_mode IN (N''MANUAL_FACILITY'', N''MANUAL_WELL'', N''GEO_FACILITY'', N''GEO_WELL''));');
    IF OBJECT_ID(N'app.ck_field_submission_existing', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_existing CHECK (existing_equipment IS NULL OR existing_equipment IN (N''FOUND'', N''NOT_FOUND''));');
    IF OBJECT_ID(N'app.ck_field_submission_on_site', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_on_site CHECK (on_site_verified IS NULL OR on_site_verified IN (N''YES'', N''NO''));');
    IF OBJECT_ID(N'app.ck_field_submission_facility_or_well', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_submission ADD CONSTRAINT ck_field_submission_facility_or_well CHECK (facility_or_well IS NULL OR facility_or_well IN (N''FACILITY'', N''WELL''));');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_field_submission_by' AND object_id = OBJECT_ID(N'app.field_submission'))
        EXEC (N'CREATE INDEX ix_field_submission_by ON app.field_submission (submitted_by, submitted_at_utc);');

    PRINT 'OK  0016 app.field_submission: search_mode, final_parent_atlas_floc_id, checks ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0016 app.field_submission at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 3 app.field_verification ------------------------------------------------------------------------------- */
BEGIN TRY
    SET @step = N'mark gains VALUE_ENTERED';
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_verification_mark'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%VALUE[_]ENTERED%'
        ALTER TABLE app.field_verification DROP CONSTRAINT ck_field_verification_mark;
    IF OBJECT_ID(N'app.ck_field_verification_mark', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_verification ADD CONSTRAINT ck_field_verification_mark CHECK (mark IN (N''VERIFIED_CORRECT'', N''CORRECTION_REQUIRED'', N''DID_NOT_VERIFY'', N''VALUE_ENTERED''));');

    SET @step = N'add request_outcome';
    IF COL_LENGTH(N'app.field_verification', N'request_outcome') IS NULL
        ALTER TABLE app.field_verification ADD request_outcome nvarchar(24) NULL;
    IF OBJECT_ID(N'app.ck_field_verification_outcome', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_verification ADD CONSTRAINT ck_field_verification_outcome CHECK (request_outcome IS NULL OR request_outcome IN (N''CREATED'', N''DUPLICATE_SUPPRESSED'', N''BLOCKED_INCOMPATIBLE''));');

    SET @step = N'index for the verification %';
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_field_verification_latest' AND object_id = OBJECT_ID(N'app.field_verification'))
        EXEC (N'CREATE INDEX ix_field_verification_latest ON app.field_verification (atlas_equipment_id, field_code, verified_at_utc) INCLUDE (mark, request_id);');

    PRINT 'OK  0016 app.field_verification: VALUE_ENTERED, request_outcome, index ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0016 app.field_verification at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4 app.file_index ----------------------------------------------------------------------------------------- */
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_submission' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_submission ON app.file_index (submission_id) WHERE submission_id IS NOT NULL;');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_equipment' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_equipment ON app.file_index (atlas_equipment_id, uploaded_at_utc) WHERE atlas_equipment_id IS NOT NULL;');
    PRINT 'OK  0016 app.file_index: indexes ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0016 app.file_index, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0016_field_view RESULT: OK';
ELSE PRINT '0016_field_view RESULT: ' + CAST(@failed AS varchar(12)) + ' PART(S) FAILED';
