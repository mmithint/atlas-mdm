/* =====================================================================
   0010_gold_integration.sql   MIG-2 (FINAL_PLAN_2.0/04), migration 10
   Tables: app.gold_event_watermark, app.gold_event_ingest (09 section 8), app.rule_result_request (09 section 6.1)
   They carry the two procedures the data engineer's nightly pipeline calls (03 section 6.2; built in MIG-4):
   how far the app has read gold's sync events (one row per source, GOLD or DEV), every event it has read
   (primary key on source and event id, so reading one twice does nothing), and which rule result became which
   request (a rerun of the same rule run creates nothing new, handoff G-08).
   The watermark rows themselves are seed 0111. Re-runnable: yes (IF OBJECT_ID ... IS NULL).
   Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0010 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.change_request', N'U') IS NULL OR COL_LENGTH(N'app.change_request', N'atlas_entity_id') IS NULL
BEGIN
    PRINT 'FAIL 0010 app.change_request is missing or still in the version-1 shape: run 0008 first. Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0;

/* ---- 8.1 app.gold_event_watermark -------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.gold_event_watermark', N'U') IS NULL
        EXEC (N'CREATE TABLE app.gold_event_watermark
(
    source_key      nvarchar(10)  NOT NULL,
    last_event_id   bigint        NOT NULL CONSTRAINT df_gold_event_watermark_last DEFAULT (0),
    events_ingested bigint        NOT NULL CONSTRAINT df_gold_event_watermark_count DEFAULT (0),
    updated_by      nvarchar(256) NOT NULL,
    updated_at_utc  datetime2(3)  NOT NULL CONSTRAINT df_gold_event_watermark_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_gold_event_watermark PRIMARY KEY (source_key),
    CONSTRAINT ck_gold_event_watermark_source CHECK (source_key IN (N''GOLD'', N''DEV''))
);');
    PRINT 'OK  0010 app.gold_event_watermark ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0010 app.gold_event_watermark, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 8.2 app.gold_event_ingest ------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.gold_event_ingest', N'U') IS NULL
        EXEC (N'CREATE TABLE app.gold_event_ingest
(
    source_key          nvarchar(10)  NOT NULL,
    gold_event_id       bigint        NOT NULL,
    event_type          nvarchar(24)  NOT NULL,
    change_request_id   bigint        NULL,
    entity_type         nvarchar(10)  NULL,
    atlas_entity_id     int           NULL,
    target_table        nvarchar(64)  NULL,
    column_name         nvarchar(128) NULL,
    class_name          nvarchar(20)  NULL,
    characteristic_name nvarchar(30)  NULL,
    old_value           nvarchar(400) NULL,
    new_value           nvarchar(400) NULL,
    build_run_id        int           NULL,
    export_batch_id     int           NULL,
    occurred_at_utc     datetime2(3)  NOT NULL,
    outcome             nvarchar(20)  NOT NULL,
    request_event_id    bigint        NULL,
    ingested_at_utc     datetime2(3)  NOT NULL CONSTRAINT df_gold_event_ingest_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_gold_event_ingest PRIMARY KEY (source_key, gold_event_id),
    CONSTRAINT ck_gold_event_ingest_source CHECK (source_key IN (N''GOLD'', N''DEV'')),
    CONSTRAINT ck_gold_event_ingest_type CHECK (event_type IN (N''APPLIED'', N''STALE'', N''SUPERSEDED'', N''SUBMITTED'', N''SAP_VERIFIED'', N''SAP_MISMATCH'', N''SAP_REJECTED'', N''SAP_DATA_CHANGED'', N''ERROR'')),
    CONSTRAINT ck_gold_event_ingest_outcome CHECK (outcome IN (N''STATUS_CHANGED'', N''RECORDED'', N''DUPLICATE'', N''NO_REQUEST'', N''UNKNOWN_REQUEST'', N''IGNORED_TRANSITION''))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_gold_event_ingest_request' AND object_id = OBJECT_ID(N'app.gold_event_ingest'))
        EXEC (N'CREATE INDEX ix_gold_event_ingest_request ON app.gold_event_ingest (change_request_id, occurred_at_utc) WHERE change_request_id IS NOT NULL;');
    PRINT 'OK  0010 app.gold_event_ingest ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0010 app.gold_event_ingest, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 6.1 app.rule_result_request ----------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.rule_result_request', N'U') IS NULL
        EXEC (N'CREATE TABLE app.rule_result_request
(
    source_key       nvarchar(10)  NOT NULL,
    result_id        bigint        NOT NULL,
    run_id           bigint        NOT NULL,
    rule_id          nvarchar(64)  NOT NULL,
    rule_version     int           NOT NULL,
    result_hash      char(64)      NOT NULL,
    outcome          nvarchar(24)  NOT NULL,
    request_id       bigint        NULL,
    message          nvarchar(400) NULL,
    processed_at_utc datetime2(3)  NOT NULL CONSTRAINT df_rule_result_request_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_rule_result_request PRIMARY KEY (source_key, result_id),
    CONSTRAINT fk_rule_result_request_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_rule_result_request_source CHECK (source_key IN (N''GOLD'', N''DEV'')),
    CONSTRAINT ck_rule_result_request_outcome CHECK (outcome IN (N''CREATED'', N''NEEDS_VALUE_CREATED'', N''DUPLICATE_SUPPRESSED'', N''REJECTION_MEMORY'', N''BLOCKED_INCOMPATIBLE'', N''INVALID_TARGET'', N''ERROR''))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_rule_result_request_run' AND object_id = OBJECT_ID(N'app.rule_result_request'))
        EXEC (N'CREATE INDEX ix_rule_result_request_run ON app.rule_result_request (source_key, run_id);');
    PRINT 'OK  0010 app.rule_result_request ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0010 app.rule_result_request, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0010_gold_integration RESULT: ALL 3 TABLES READY';
ELSE PRINT '0010_gold_integration RESULT: ' + CAST(@failed AS varchar(12)) + ' TABLE(S) FAILED';
