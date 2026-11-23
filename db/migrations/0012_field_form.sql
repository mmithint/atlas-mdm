/* =====================================================================
   0012_field_form.sql       MIG-2 item 3a (FINAL_PLAN_2.0/04; decisions D-41 to D-46), migration 12
   The tables of the client's TrueContext heater form and of new equipment (09 sections 2.3, 5.0, 5.4):
     app.field_submission   one field visit (VERIFY an existing heater, or NEW_EQUIPMENT)
     app.new_record_value   the draft attributes of a new-equipment request, until final approval copies them to
                            app.approved_change_value (0008)
     app.field_catalog      + form_section, applies_to, allows_does_not_exist, submit_tier (appended after the
                            0009 columns, the physical order 09 section 2.2 lists)
     app.field_verification + foreign key submission_id -> app.field_submission
   DDL only. The procedures that write these tables (usp_field_verification_submit, usp_new_record_*) and the
   catalogue rows of the form (seed 0113) are built in the buffer, Thu 26 - Fri 27 Nov (D-47). The DDL is in
   MIG-2 so that the whole app schema matches 09 when MIG-2 runs (t_app_schema, tools/schema_check.py).
   Re-runnable: yes. Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0012 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.field_catalog', N'domain_parent_column') IS NULL OR OBJECT_ID(N'app.field_verification', N'U') IS NULL
   OR COL_LENGTH(N'app.field_verification', N'atlas_equipment_id') IS NULL
BEGIN
    PRINT 'FAIL 0012 run 0008 and 0009 first (the version-2 request tables and catalogue columns). Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @step nvarchar(200) = N'start';

/* ---- 5.0 app.field_submission ----------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.field_submission', N'U') IS NULL
        EXEC (N'CREATE TABLE app.field_submission
(
    submission_id         uniqueidentifier NOT NULL,
    submission_kind       nvarchar(12)  NOT NULL,
    atlas_equipment_id    int           NULL,
    request_id            bigint        NULL,
    on_site_verified      nvarchar(12)  NULL,
    existing_equipment    nvarchar(12)  NULL,
    business_unit         nvarchar(100) NULL,
    sub_asset             nvarchar(100) NULL,
    facility              nvarchar(100) NULL,
    well                  nvarchar(100) NULL,
    final_parent_location nvarchar(100) NULL,
    facility_or_well      nvarchar(12)  NULL,
    latitude              decimal(9,6)  NULL,
    longitude             decimal(9,6)  NULL,
    form_version          nvarchar(20)  NOT NULL,
    device_entry_utc      datetime2(3)  NULL,
    submitted_by          nvarchar(256) NOT NULL,
    submitted_at_utc      datetime2(3)  NOT NULL CONSTRAINT df_field_submission_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_field_submission PRIMARY KEY (submission_id),
    CONSTRAINT fk_field_submission_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_field_submission_kind CHECK (submission_kind IN (N''VERIFY'', N''NEW_EQUIPMENT'')),
    CONSTRAINT ck_field_submission_equipment CHECK (submission_kind = N''NEW_EQUIPMENT'' OR atlas_equipment_id IS NOT NULL)
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_field_submission_equipment' AND object_id = OBJECT_ID(N'app.field_submission'))
        EXEC (N'CREATE INDEX ix_field_submission_equipment ON app.field_submission (atlas_equipment_id, submitted_at_utc) WHERE atlas_equipment_id IS NOT NULL;');
    SET @step = N'fk field_verification -> field_submission';
    IF OBJECT_ID(N'app.fk_field_verification_submission', N'F') IS NULL
        EXEC (N'ALTER TABLE app.field_verification ADD CONSTRAINT fk_field_verification_submission FOREIGN KEY (submission_id) REFERENCES app.field_submission (submission_id);');
    PRINT 'OK  0012 app.field_submission ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0012 app.field_submission (' + @step + '), error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 5.4 app.new_record_value ------------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.new_record_value', N'U') IS NULL
        EXEC (N'CREATE TABLE app.new_record_value
(
    request_id     bigint        NOT NULL,
    field_code     nvarchar(64)  NOT NULL,
    value          nvarchar(400) NULL,
    reason_code    nvarchar(30)  NULL,
    updated_by     nvarchar(256) NOT NULL,
    updated_at_utc datetime2(3)  NOT NULL CONSTRAINT df_new_record_value_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_new_record_value PRIMARY KEY (request_id, field_code),
    CONSTRAINT fk_new_record_value_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_new_record_value_reason CHECK (reason_code IS NULL OR reason_code = N''DOES_NOT_EXIST''),
    CONSTRAINT ck_new_record_value_filled CHECK (value IS NOT NULL OR reason_code IS NOT NULL)
);');
    PRINT 'OK  0012 app.new_record_value ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0012 app.new_record_value, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2.2 app.field_catalog: the four form columns ------------------------------------------------------ */
BEGIN TRY
    SET @step = N'add form_section';
    IF COL_LENGTH(N'app.field_catalog', N'form_section') IS NULL ALTER TABLE app.field_catalog ADD form_section nvarchar(12) NOT NULL CONSTRAINT df_field_catalog_form_section DEFAULT (N'CHECKED');
    SET @step = N'add applies_to';
    IF COL_LENGTH(N'app.field_catalog', N'applies_to') IS NULL ALTER TABLE app.field_catalog ADD applies_to nvarchar(8) NOT NULL CONSTRAINT df_field_catalog_applies_to DEFAULT (N'BOTH');
    SET @step = N'add allows_does_not_exist';
    IF COL_LENGTH(N'app.field_catalog', N'allows_does_not_exist') IS NULL ALTER TABLE app.field_catalog ADD allows_does_not_exist bit NOT NULL CONSTRAINT df_field_catalog_dne DEFAULT (0);
    SET @step = N'add submit_tier';
    IF COL_LENGTH(N'app.field_catalog', N'submit_tier') IS NULL ALTER TABLE app.field_catalog ADD submit_tier tinyint NULL;
    SET @step = N'checks';
    IF OBJECT_ID(N'app.ck_field_catalog_form_section', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_form_section CHECK (form_section IN (N''CHECKED'', N''ATTRIBUTE'', N''IDENTITY'', N''LOCATION''));');
    IF OBJECT_ID(N'app.ck_field_catalog_applies_to', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_applies_to CHECK (applies_to IN (N''EXISTING'', N''NEW'', N''BOTH''));');
    IF OBJECT_ID(N'app.ck_field_catalog_submit_tier', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_submit_tier CHECK (submit_tier IS NULL OR submit_tier IN (1, 2));');
    PRINT 'OK  0012 app.field_catalog form columns ready (rows: seed 0113, built in the buffer)';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0012 app.field_catalog at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0012_field_form RESULT: ALL 2 TABLES AND 4 CATALOGUE COLUMNS READY';
ELSE PRINT '0012_field_form RESULT: ' + CAST(@failed AS varchar(12)) + ' PART(S) FAILED';
