/* =====================================================================
   0008_request_rekey.sql    MIG-2 (FINAL_PLAN_2.0/04), migration 8
   The request side moves to the version-2 shape: requests keyed on the ATLAS id and an explicit target
   (handoff G-09, G-13; decisions D-26, D-30, D-31, D-33), the contract table app.approved_change (+ its
   attribute table for new equipment, D-43), and the app's own rule tables retired (D-29).
   Columns and meanings: FINAL_PLAN_2.0/09_App_Data_Dictionary.md sections 4, 5, 7 and 10.

   What it does, in order
     1  GUARD. Runs the re-key only while app.change_request still has equipment_id (the version-1 shape).
        On the version-2 shape it skips steps 2 and 3 and only creates what is missing (re-runnable).
     2  BACKUP. Copies every request-side table and the six version-1 rule tables, with their rows, to
        dev.bak0008_<table> (SELECT INTO; an existing copy is kept, never overwritten). The row counts of
        copy and source must agree, or nothing is dropped. You confirmed on 21 Nov (MIG-0 A2) that these
        tables hold test rows only (decision D-33).
     3  DROP, in foreign-key order: app.notification, app.subscription, app.ai_extraction, app.file_index,
        app.field_verification, app.characteristic_request, app.change_request_event, then the foreign key
        from app.change_request to app.business_rules, app.business_rule_result, app.change_request,
        app.business_rule_run, app.business_rule_publication_log, app.business_rule_allowed_target,
        app.business_rule_applicability, app.business_rules, sequence app.seq_business_rule_run_id.
        The views and procedures that read these tables stay; they are re-created by MIG-2 (mig2_2) and
        MIG-3 (mig3_1) in the same sitting, so the deployed app is never left calling a changed signature.
     4  CREATE (each only if missing): app.change_request, app.change_request_event,
        app.characteristic_request, app.field_verification, app.file_index, app.ai_extraction,
        app.notification, app.subscription, app.approved_change, app.approved_change_value, and the
        INSTEAD OF UPDATE, DELETE triggers that make the last two append-only (50901, 03 section 7 rule 6;
        the MIG-0 probe P1 proved such a trigger works in Fabric).

   Every CREATE runs through EXEC (N'...'): this file is compiled as one batch while the version-1 tables
   still exist, and a statement naming a version-2 column would fail to compile against them.
   Re-runnable: yes. Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0008 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.field_catalog', N'U') IS NULL OR OBJECT_ID(N'app.approval_route', N'U') IS NULL OR SCHEMA_ID(N'dev') IS NULL
BEGIN
    PRINT 'FAIL 0008 app.field_catalog, app.approval_route or schema dev is missing: run 0001 to 0007 first. Nothing was changed.';
    RETURN;
END

DECLARE @old_shape bit = CASE WHEN COL_LENGTH(N'app.change_request', N'equipment_id') IS NOT NULL THEN 1 ELSE 0 END;
DECLARE @failed int = 0, @step nvarchar(200) = N'start', @n_src int, @n_bak int, @t sysname, @sql nvarchar(max);

/* ---- 1 and 2: backup of the version-1 tables ------------------------------------------------------------ */
IF @old_shape = 1
BEGIN
    PRINT 'INFO 0008 version-1 shape found (app.change_request.equipment_id): backing up, then re-keying';
    DECLARE @bak TABLE (seq int NOT NULL PRIMARY KEY, tbl sysname NOT NULL);
    INSERT INTO @bak (seq, tbl) VALUES
        (1, N'change_request'), (2, N'change_request_event'), (3, N'characteristic_request'), (4, N'field_verification'),
        (5, N'file_index'), (6, N'ai_extraction'), (7, N'notification'), (8, N'subscription'),
        (9, N'business_rules'), (10, N'business_rule_allowed_target'), (11, N'business_rule_applicability'),
        (12, N'business_rule_run'), (13, N'business_rule_result'), (14, N'business_rule_publication_log');
    DECLARE @i int = 1;
    BEGIN TRY
        WHILE @i <= 14
        BEGIN
            SELECT @t = tbl FROM @bak WHERE seq = @i;
            SET @step = N'backup app.' + @t;
            IF OBJECT_ID(N'app.' + @t, N'U') IS NOT NULL
            BEGIN
                IF OBJECT_ID(N'dev.bak0008_' + @t, N'U') IS NULL
                BEGIN
                    SET @sql = N'SELECT * INTO dev.' + QUOTENAME(N'bak0008_' + @t) + N' FROM app.' + QUOTENAME(@t) + N';';
                    EXEC sys.sp_executesql @sql;
                END
                SET @sql = N'SELECT @s = (SELECT COUNT(*) FROM app.' + QUOTENAME(@t) + N'), @b = (SELECT COUNT(*) FROM dev.' + QUOTENAME(N'bak0008_' + @t) + N');';
                EXEC sys.sp_executesql @sql, N'@s int OUTPUT, @b int OUTPUT', @s = @n_src OUTPUT, @b = @n_bak OUTPUT;
                IF @n_src <> @n_bak
                BEGIN
                    SET @sql = N'backup dev.bak0008_' + @t + N' has ' + CAST(@n_bak AS nvarchar(12)) + N' rows, app.' + @t + N' has ' + CAST(@n_src AS nvarchar(12))
                             + N' (an older copy?). Rename or drop the dev copy and run again.';
                    THROW 50801, @sql, 1;
                END
                PRINT 'OK  0008 backup dev.bak0008_' + @t + ': ' + CAST(@n_bak AS varchar(12)) + ' row(s)';
            END
            SET @i += 1;
        END
    END TRY
    BEGIN CATCH
        PRINT 'FAIL 0008 at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Nothing was dropped.';
        RETURN;
    END CATCH;

    /* ---- 3: drop, in foreign-key order --------------------------------------------------------------------- */
    BEGIN TRY
        BEGIN TRANSACTION;
        SET @step = N'drop app.notification';               IF OBJECT_ID(N'app.notification', N'U') IS NOT NULL DROP TABLE app.notification;
        SET @step = N'drop app.subscription';               IF OBJECT_ID(N'app.subscription', N'U') IS NOT NULL DROP TABLE app.subscription;
        SET @step = N'drop app.ai_extraction';              IF OBJECT_ID(N'app.ai_extraction', N'U') IS NOT NULL DROP TABLE app.ai_extraction;
        SET @step = N'drop app.file_index';                 IF OBJECT_ID(N'app.file_index', N'U') IS NOT NULL DROP TABLE app.file_index;
        SET @step = N'drop app.field_verification';         IF OBJECT_ID(N'app.field_verification', N'U') IS NOT NULL DROP TABLE app.field_verification;
        SET @step = N'drop app.characteristic_request';     IF OBJECT_ID(N'app.characteristic_request', N'U') IS NOT NULL DROP TABLE app.characteristic_request;
        SET @step = N'drop app.change_request_event';       IF OBJECT_ID(N'app.change_request_event', N'U') IS NOT NULL DROP TABLE app.change_request_event;
        SET @step = N'drop fk_change_request_rule';
        IF OBJECT_ID(N'app.fk_change_request_rule', N'F') IS NOT NULL EXEC (N'ALTER TABLE app.change_request DROP CONSTRAINT fk_change_request_rule;');
        SET @step = N'drop app.business_rule_result';       IF OBJECT_ID(N'app.business_rule_result', N'U') IS NOT NULL DROP TABLE app.business_rule_result;
        SET @step = N'drop app.change_request';             IF OBJECT_ID(N'app.change_request', N'U') IS NOT NULL DROP TABLE app.change_request;
        SET @step = N'drop app.business_rule_run';          IF OBJECT_ID(N'app.business_rule_run', N'U') IS NOT NULL DROP TABLE app.business_rule_run;
        SET @step = N'drop app.business_rule_publication_log'; IF OBJECT_ID(N'app.business_rule_publication_log', N'U') IS NOT NULL DROP TABLE app.business_rule_publication_log;
        SET @step = N'drop app.business_rule_allowed_target';  IF OBJECT_ID(N'app.business_rule_allowed_target', N'U') IS NOT NULL DROP TABLE app.business_rule_allowed_target;
        SET @step = N'drop app.business_rule_applicability';   IF OBJECT_ID(N'app.business_rule_applicability', N'U') IS NOT NULL DROP TABLE app.business_rule_applicability;
        SET @step = N'drop app.business_rules';             IF OBJECT_ID(N'app.business_rules', N'U') IS NOT NULL DROP TABLE app.business_rules;
        SET @step = N'drop app.seq_business_rule_run_id';   IF OBJECT_ID(N'app.seq_business_rule_run_id', N'SO') IS NOT NULL DROP SEQUENCE app.seq_business_rule_run_id;
        COMMIT TRANSACTION;
        PRINT 'OK  0008 version-1 request and rule tables dropped (copies in dev.bak0008_*)';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        PRINT 'FAIL 0008 at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Nothing was dropped (rolled back).';
        RETURN;
    END CATCH;
END
ELSE
    PRINT 'INFO 0008 app.change_request is already in the version-2 shape (or absent): no backup, no drop; creating what is missing';

/* ---- 4.1 app.change_request (09 section 4.1) --------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.change_request', N'U') IS NULL
        EXEC (N'CREATE TABLE app.change_request
(
    request_id            bigint IDENTITY(1,1) NOT NULL,
    request_ref           AS ISNULL(CONVERT(nvarchar(12), N''CR-'' + CASE WHEN request_id < 1000000 THEN RIGHT(N''000000'' + CONVERT(nvarchar(20), request_id), 6) ELSE CONVERT(nvarchar(20), request_id) END), N''''),
    entity_type           nvarchar(10)  NOT NULL,
    atlas_entity_id       int           NULL,
    equipment_number      bigint        NULL,
    functional_location   nvarchar(40)  NULL,
    profit_center_name    nvarchar(40)  NOT NULL,
    class_code            nvarchar(20)  NULL,
    request_action        nvarchar(10)  NOT NULL CONSTRAINT df_change_request_action DEFAULT (N''UPDATE''),
    target_table          nvarchar(64)  NULL,
    column_name           nvarchar(128) NULL,
    class_name            nvarchar(20)  NULL,
    characteristic_name   nvarchar(30)  NULL,
    change_action         nvarchar(16)  NULL,
    target_key            AS ISNULL(CONVERT(nvarchar(200), CASE WHEN change_action = N''ADD_CLASS'' THEN ISNULL(target_table, N'''') + N''|+'' + ISNULL(class_name, N'''') ELSE ISNULL(target_table, N'''') + N''|'' + ISNULL(column_name, N'''') + N''|'' + ISNULL(characteristic_name, N'''') END), N'''') PERSISTED,
    field_code            nvarchar(64)  NULL,
    target_label          nvarchar(100) NOT NULL,
    source_type           nvarchar(20)  NOT NULL,
    source_rule_id        nvarchar(64)  NULL,
    source_rule_version   int           NULL,
    source_run_id         bigint        NULL,
    source_result_id      bigint        NULL,
    source_result_hash    char(64)      NULL,
    detected_at_utc       datetime2(3)  NULL,
    old_value             nvarchar(400) NULL,
    new_value             nvarchar(400) NULL,
    reason                nvarchar(400) NOT NULL,
    note                  nvarchar(200) NULL,
    requested_by          nvarchar(256) NOT NULL,
    requested_at_utc      datetime2(3)  NOT NULL CONSTRAINT df_change_request_requested_at DEFAULT (SYSUTCDATETIME()),
    request_status        nvarchar(24)  NOT NULL CONSTRAINT df_change_request_status DEFAULT (N''PENDING_RESPONSIBLE''),
    responsible_group     nvarchar(64)  NOT NULL,
    accountable_group     nvarchar(64)  NOT NULL,
    route_id              int           NULL,
    return_recipient_type nvarchar(10)  NULL,
    return_recipient      nvarchar(256) NULL,
    deduplication_key     char(64)      NOT NULL,
    approved_at_utc       datetime2(3)  NULL,
    closed_at_utc         datetime2(3)  NULL,
    last_build_run_id     int           NULL,
    updated_at_utc        datetime2(3)  NOT NULL CONSTRAINT df_change_request_updated_at DEFAULT (SYSUTCDATETIME()),
    row_version           rowversion    NOT NULL,
    CONSTRAINT pk_change_request PRIMARY KEY (request_id),
    CONSTRAINT fk_change_request_field FOREIGN KEY (field_code) REFERENCES app.field_catalog (field_code),
    CONSTRAINT fk_change_request_route FOREIGN KEY (route_id) REFERENCES app.approval_route (route_id),
    CONSTRAINT ck_change_request_entity CHECK (entity_type IN (N''EQUIPMENT'', N''FLOC'')),
    CONSTRAINT ck_change_request_action CHECK (request_action IN (N''UPDATE'', N''CREATE'')),
    CONSTRAINT ck_change_request_source CHECK (source_type IN (N''BUSINESS_RULE'', N''FIELD'', N''MANUAL'', N''CORRECTION_IMPORT'', N''NEW_CHARACTERISTIC'', N''NEW_RECORD'')),
    CONSTRAINT ck_change_request_status CHECK (request_status IN (N''NEEDS_VALUE'', N''PENDING_RESPONSIBLE'', N''PENDING_ACCOUNTABLE'', N''RETURNED'', N''APPROVED'', N''APPLIED'', N''SUBMITTED'', N''SAP_MISMATCH'', N''SAP_REJECTED'', N''REJECTED'', N''CANCELLED'', N''STALE'', N''SUPERSEDED'', N''SAP_VERIFIED'', N''ATLAS_ONLY'')),
    CONSTRAINT ck_change_request_target_table CHECK (target_table IS NULL OR target_table IN (N''equipment'', N''equipment_class'', N''equipment_characteristic'', N''floc'', N''floc_class'', N''floc_characteristic'')),
    CONSTRAINT ck_change_request_change_action CHECK (change_action IS NULL OR change_action IN (N''SET'', N''ADD_CLASS'', N''CREATE_EQUIPMENT'')),
    CONSTRAINT ck_change_request_no_move CHECK (column_name IS NULL OR column_name <> N''functional_location''),
    CONSTRAINT ck_change_request_target CHECK (source_type = N''NEW_CHARACTERISTIC'' OR (target_table IS NOT NULL AND change_action IS NOT NULL)),
    CONSTRAINT ck_change_request_entity_id CHECK (atlas_entity_id IS NOT NULL OR source_type IN (N''NEW_CHARACTERISTIC'', N''NEW_RECORD'')),
    CONSTRAINT ck_change_request_value CHECK (new_value IS NOT NULL OR request_status = N''NEEDS_VALUE'' OR source_type = N''NEW_CHARACTERISTIC''),
    CONSTRAINT ck_change_request_rule_pair CHECK ((source_rule_id IS NULL AND source_rule_version IS NULL) OR (source_rule_id IS NOT NULL AND source_rule_version IS NOT NULL)),
    CONSTRAINT ck_change_request_return_pair CHECK ((return_recipient_type IS NULL AND return_recipient IS NULL) OR (return_recipient_type IN (N''USER'', N''GROUP'') AND return_recipient IS NOT NULL))
);');
    /* de-duplication set = decision-open + in flight: not one of the six closed and two attention statuses.
       Eight <> joined by AND: a filtered index may not use IN or OR (Fabric engine rule 1; probe P5). */
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ux_change_request_dedup' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE UNIQUE INDEX ux_change_request_dedup ON app.change_request (deduplication_key)
    WHERE request_status <> N''REJECTED'' AND request_status <> N''CANCELLED'' AND request_status <> N''STALE'' AND request_status <> N''SUPERSEDED''
      AND request_status <> N''SAP_VERIFIED'' AND request_status <> N''ATLAS_ONLY'' AND request_status <> N''SAP_MISMATCH'' AND request_status <> N''SAP_REJECTED'';');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_queue' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_queue ON app.change_request (request_status, responsible_group, requested_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_accountable' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_accountable ON app.change_request (request_status, accountable_group, requested_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_entity_target' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_entity_target ON app.change_request (entity_type, atlas_entity_id, target_key) INCLUDE (request_status, new_value);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_requested_by' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_requested_by ON app.change_request (requested_by, requested_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_result_hash' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_result_hash ON app.change_request (source_result_hash) WHERE source_result_hash IS NOT NULL;');
    PRINT 'OK  0008 app.change_request ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.change_request, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4.2 app.change_request_event (09 section 4.2) ---------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.change_request_event', N'U') IS NULL
        EXEC (N'CREATE TABLE app.change_request_event
(
    event_id           bigint IDENTITY(1,1) NOT NULL,
    request_id         bigint         NOT NULL,
    event_type         nvarchar(24)   NOT NULL,
    approval_stage     nvarchar(12)   NULL,
    actor              nvarchar(256)  NOT NULL,
    actor_group        nvarchar(64)   NULL,
    occurred_at_utc    datetime2(3)   NOT NULL CONSTRAINT df_change_request_event_at DEFAULT (SYSUTCDATETIME()),
    comments           nvarchar(1000) NULL,
    status_from        nvarchar(24)   NULL,
    status_to          nvarchar(24)   NULL,
    gold_build_run_id  int            NULL,
    gold_event_id      bigint         NULL,
    event_details_json nvarchar(max)  NULL,
    CONSTRAINT pk_change_request_event PRIMARY KEY (event_id),
    CONSTRAINT fk_change_request_event_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_change_request_event_type CHECK (event_type IN (N''CREATED'', N''VALUE_PROVIDED'', N''RESPONSIBLE_APPROVED'', N''ACCOUNTABLE_APPROVED'', N''REJECTED'', N''RETURNED'', N''RESUBMITTED'', N''CANCELLED'', N''COMMENTED'', N''APPLIED'', N''APPLY_FAILED'', N''STALE'', N''SUPERSEDED'', N''SUBMITTED'', N''SAP_VERIFIED'', N''SAP_MISMATCH'', N''SAP_REJECTED'', N''SAP_DATA_CHANGED'', N''GOLD_ERROR'')),
    CONSTRAINT ck_change_request_event_stage CHECK (approval_stage IS NULL OR approval_stage IN (N''RESPONSIBLE'', N''ACCOUNTABLE'')),
    CONSTRAINT ck_change_request_event_json CHECK (event_details_json IS NULL OR ISJSON(event_details_json) = 1)
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_event_request' AND object_id = OBJECT_ID(N'app.change_request_event'))
        EXEC (N'CREATE INDEX ix_change_request_event_request ON app.change_request_event (request_id, occurred_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_event_type' AND object_id = OBJECT_ID(N'app.change_request_event'))
        EXEC (N'CREATE INDEX ix_change_request_event_type ON app.change_request_event (event_type, occurred_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_event_build' AND object_id = OBJECT_ID(N'app.change_request_event'))
        EXEC (N'CREATE INDEX ix_change_request_event_build ON app.change_request_event (request_id, event_type, gold_build_run_id);');
    PRINT 'OK  0008 app.change_request_event ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.change_request_event, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4.3 app.characteristic_request (09 section 4.3, same columns as version 1) ---------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.characteristic_request', N'U') IS NULL
        EXEC (N'CREATE TABLE app.characteristic_request
(
    characteristic_request_id int IDENTITY(1,1) NOT NULL,
    request_id                bigint         NOT NULL,
    object_type               nvarchar(10)   NOT NULL,
    applicable_classes        nvarchar(400)  NOT NULL,
    proposed_name             nvarchar(30)   NOT NULL,
    description               nvarchar(400)  NOT NULL,
    data_type                 nvarchar(20)   NOT NULL,
    unit                      nvarchar(20)   NULL,
    allowed_values            nvarchar(2000) NULL,
    requirement               nvarchar(20)   NOT NULL,
    justification             nvarchar(1000) NOT NULL,
    sample_data               nvarchar(400)  NULL,
    CONSTRAINT pk_characteristic_request PRIMARY KEY (characteristic_request_id),
    CONSTRAINT ux_characteristic_request_request UNIQUE (request_id),
    CONSTRAINT fk_characteristic_request_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_characteristic_request_object CHECK (object_type IN (N''EQUIPMENT'', N''FLOC'')),
    CONSTRAINT ck_characteristic_request_type CHECK (data_type IN (N''FREE_TEXT'', N''DROPDOWN'', N''NUMBER'')),
    CONSTRAINT ck_characteristic_request_requirement CHECK (requirement IN (N''REQUIRED'', N''OPTIONAL'')),
    CONSTRAINT ck_characteristic_request_name CHECK (proposed_name NOT LIKE N''%[^A-Za-z0-9_]%'')
);');
    PRINT 'OK  0008 app.characteristic_request ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.characteristic_request, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4.4 app.approved_change (09 section 4.4; columns and order exactly handoff 5.2) ----------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.approved_change', N'U') IS NULL
        EXEC (N'CREATE TABLE app.approved_change
(
    change_request_id   bigint        NOT NULL,
    entity_type         nvarchar(10)  NOT NULL,
    atlas_entity_id     int           NULL,
    target_table        nvarchar(64)  NOT NULL,
    column_name         nvarchar(128) NULL,
    class_name          nvarchar(20)  NULL,
    characteristic_name nvarchar(30)  NULL,
    change_action       nvarchar(16)  NOT NULL,
    old_value           nvarchar(400) NULL,
    new_value           nvarchar(400) NULL,
    approved_by         nvarchar(256) NOT NULL,
    approved_at_utc     datetime2(3)  NOT NULL,
    CONSTRAINT pk_approved_change PRIMARY KEY (change_request_id),
    CONSTRAINT fk_approved_change_request FOREIGN KEY (change_request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_approved_change_entity CHECK (entity_type IN (N''EQUIPMENT'', N''FLOC'')),
    CONSTRAINT ck_approved_change_action CHECK (change_action IN (N''SET'', N''ADD_CLASS'', N''CREATE_EQUIPMENT'')),
    CONSTRAINT ck_approved_change_entity_id CHECK (atlas_entity_id IS NOT NULL OR change_action = N''CREATE_EQUIPMENT''),
    CONSTRAINT ck_approved_change_no_move CHECK (column_name IS NULL OR column_name <> N''functional_location'')
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_approved_change_entity' AND object_id = OBJECT_ID(N'app.approved_change'))
        EXEC (N'CREATE INDEX ix_approved_change_entity ON app.approved_change (entity_type, atlas_entity_id, approved_at_utc);');
    IF OBJECT_ID(N'app.tr_approved_change_append_only', N'TR') IS NULL
        EXEC (N'CREATE TRIGGER app.tr_approved_change_append_only ON app.approved_change
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50901, N''app.approved_change is append-only: a row is written once, at final approval, and never changed or removed (FINAL_PLAN_2.0/03 section 7 rule 6).'', 1;
END;');
    PRINT 'OK  0008 app.approved_change ready (append-only trigger in place)';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.approved_change, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4.4.1 app.approved_change_value (09 section 4.4.1; D-43) ----------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.approved_change_value', N'U') IS NULL
        EXEC (N'CREATE TABLE app.approved_change_value
(
    change_request_id   bigint        NOT NULL,
    seq                 int           NOT NULL,
    target_table        nvarchar(64)  NOT NULL,
    column_name         nvarchar(128) NULL,
    class_name          nvarchar(20)  NULL,
    characteristic_name nvarchar(30)  NULL,
    change_action       nvarchar(16)  NOT NULL,
    new_value           nvarchar(400) NULL,
    CONSTRAINT pk_approved_change_value PRIMARY KEY (change_request_id, seq),
    CONSTRAINT fk_approved_change_value_change FOREIGN KEY (change_request_id) REFERENCES app.approved_change (change_request_id),
    CONSTRAINT ck_approved_change_value_table CHECK (target_table IN (N''equipment'', N''equipment_class'', N''equipment_characteristic'')),
    CONSTRAINT ck_approved_change_value_action CHECK (change_action IN (N''SET'', N''ADD_CLASS''))
);');
    IF OBJECT_ID(N'app.tr_approved_change_value_append_only', N'TR') IS NULL
        EXEC (N'CREATE TRIGGER app.tr_approved_change_value_append_only ON app.approved_change_value
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50901, N''app.approved_change_value is append-only: its rows are written once, at final approval, and never changed or removed (FINAL_PLAN_2.0/03 section 7 rule 6).'', 1;
END;');
    PRINT 'OK  0008 app.approved_change_value ready (append-only trigger in place)';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.approved_change_value, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 5.1 app.field_verification (09 section 5.1) ------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.field_verification', N'U') IS NULL
        EXEC (N'CREATE TABLE app.field_verification
(
    verification_id    bigint IDENTITY(1,1) NOT NULL,
    submission_id      uniqueidentifier NOT NULL,
    atlas_equipment_id int            NOT NULL,
    field_code         nvarchar(64)   NOT NULL,
    mark               nvarchar(24)   NOT NULL,
    value_shown        nvarchar(400)  NULL,
    observed_value     nvarchar(400)  NULL,
    reason_code        nvarchar(30)   NULL,
    comment            nvarchar(1000) NULL,
    request_id         bigint         NULL,
    verified_by        nvarchar(256)  NOT NULL,
    verified_at_utc    datetime2(3)   NOT NULL CONSTRAINT df_field_verification_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_field_verification PRIMARY KEY (verification_id),
    CONSTRAINT fk_field_verification_field FOREIGN KEY (field_code) REFERENCES app.field_catalog (field_code),
    CONSTRAINT fk_field_verification_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_field_verification_mark CHECK (mark IN (N''VERIFIED_CORRECT'', N''CORRECTION_REQUIRED'', N''DID_NOT_VERIFY'')),
    CONSTRAINT ck_field_verification_reason CHECK (reason_code IS NULL OR reason_code IN (N''ILLEGIBLE'', N''NOT_FOUND'', N''DOES_NOT_EXIST''))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_field_verification_equipment' AND object_id = OBJECT_ID(N'app.field_verification'))
        EXEC (N'CREATE INDEX ix_field_verification_equipment ON app.field_verification (atlas_equipment_id, field_code, verified_at_utc);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_field_verification_submission' AND object_id = OBJECT_ID(N'app.field_verification'))
        EXEC (N'CREATE INDEX ix_field_verification_submission ON app.field_verification (submission_id);');
    PRINT 'OK  0008 app.field_verification ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.field_verification, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 5.2 app.file_index (09 section 5.2) ---------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.file_index', N'U') IS NULL
        EXEC (N'CREATE TABLE app.file_index
(
    file_id              bigint IDENTITY(1,1) NOT NULL,
    file_type            nvarchar(10)  NOT NULL,
    photo_slot           nvarchar(20)  NULL,
    storage_area         nvarchar(20)  NOT NULL,
    file_path            nvarchar(400) NOT NULL,
    file_name            nvarchar(200) NOT NULL,
    content_type         nvarchar(100) NOT NULL,
    size_bytes           bigint        NOT NULL,
    entity_type          nvarchar(10)  NULL,
    atlas_equipment_id   int           NULL,
    atlas_floc_id        int           NULL,
    functional_location  nvarchar(40)  NULL,
    equipment_tag_number nvarchar(25)  NULL,
    pid_tag              nvarchar(60)  NULL,
    request_id           bigint        NULL,
    submission_id        uniqueidentifier NULL,
    document_number      nvarchar(60)  NULL,
    sheet                nvarchar(10)  NULL,
    revision             nvarchar(10)  NULL,
    link_basis           nvarchar(20)  NOT NULL,
    captured_at_utc      datetime2(3)  NULL,
    uploaded_by          nvarchar(256) NOT NULL,
    uploaded_at_utc      datetime2(3)  NOT NULL CONSTRAINT df_file_index_uploaded_at DEFAULT (SYSUTCDATETIME()),
    is_active            bit           NOT NULL CONSTRAINT df_file_index_is_active DEFAULT (1),
    CONSTRAINT pk_file_index PRIMARY KEY (file_id),
    CONSTRAINT fk_file_index_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_file_index_type CHECK (file_type IN (N''PHOTO'', N''PID'', N''DOCUMENT'')),
    CONSTRAINT ck_file_index_slot CHECK (photo_slot IS NULL OR photo_slot IN (N''VESSEL_NAMEPLATE'', N''BURNER_NAMEPLATES'', N''FACILITY_SIGNAGE'', N''WIDE_VIEW'')),
    CONSTRAINT ck_file_index_area CHECK (storage_area IN (N''APP_STORAGE'', N''LAKEHOUSE_FILES'')),
    CONSTRAINT ck_file_index_entity CHECK (entity_type IS NULL OR entity_type IN (N''EQUIPMENT'', N''FLOC'')),
    CONSTRAINT ck_file_index_basis CHECK (link_basis IN (N''EQUIPMENT'', N''FLOC'', N''TAG_VERIFIED'', N''FACILITY_RELATED''))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_equipment' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_equipment ON app.file_index (atlas_equipment_id, file_type) WHERE atlas_equipment_id IS NOT NULL;');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_floc' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_floc ON app.file_index (atlas_floc_id, file_type) WHERE atlas_floc_id IS NOT NULL;');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_request' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_request ON app.file_index (request_id) WHERE request_id IS NOT NULL;');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_file_index_submission' AND object_id = OBJECT_ID(N'app.file_index'))
        EXEC (N'CREATE INDEX ix_file_index_submission ON app.file_index (submission_id) WHERE submission_id IS NOT NULL;');
    PRINT 'OK  0008 app.file_index ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.file_index, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 5.3 app.ai_extraction (09 section 5.3) -------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.ai_extraction', N'U') IS NULL
        EXEC (N'CREATE TABLE app.ai_extraction
(
    extraction_id          bigint IDENTITY(1,1) NOT NULL,
    file_id                bigint        NOT NULL,
    atlas_equipment_id     int           NULL,
    status                 nvarchar(12)  NOT NULL,
    extracted_manufacturer nvarchar(100) NULL,
    extracted_model        nvarchar(100) NULL,
    extracted_serial       nvarchar(100) NULL,
    extracted_tag          nvarchar(60)  NULL,
    confidence             decimal(5,4)  NULL,
    raw_text               nvarchar(max) NULL,
    candidates_json        nvarchar(max) NULL,
    agent_model_id         nvarchar(100) NULL,
    error_category         nvarchar(60)  NULL,
    requested_by           nvarchar(256) NOT NULL,
    requested_at_utc       datetime2(3)  NOT NULL CONSTRAINT df_ai_extraction_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_ai_extraction PRIMARY KEY (extraction_id),
    CONSTRAINT fk_ai_extraction_file FOREIGN KEY (file_id) REFERENCES app.file_index (file_id),
    CONSTRAINT ck_ai_extraction_status CHECK (status IN (N''SUCCEEDED'', N''FAILED'', N''TIMEOUT'')),
    CONSTRAINT ck_ai_extraction_json CHECK (candidates_json IS NULL OR ISJSON(candidates_json) = 1)
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_ai_extraction_file' AND object_id = OBJECT_ID(N'app.ai_extraction'))
        EXEC (N'CREATE INDEX ix_ai_extraction_file ON app.ai_extraction (file_id);');
    PRINT 'OK  0008 app.ai_extraction ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.ai_extraction, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 7.1 app.notification (09 section 7.1; v2 topics) ---------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.notification', N'U') IS NULL
        EXEC (N'CREATE TABLE app.notification
(
    notification_id   bigint IDENTITY(1,1) NOT NULL,
    recipient_email   nvarchar(256)  NOT NULL,
    topic             nvarchar(30)   NOT NULL,
    request_id        bigint         NULL,
    title             nvarchar(200)  NOT NULL,
    body              nvarchar(1000) NOT NULL,
    created_at_utc    datetime2(3)   NOT NULL CONSTRAINT df_notification_created_at DEFAULT (SYSUTCDATETIME()),
    read_at_utc       datetime2(3)   NULL,
    email_status      nvarchar(12)   NOT NULL CONSTRAINT df_notification_email_status DEFAULT (N''NOT_REQUIRED''),
    email_sent_at_utc datetime2(3)   NULL,
    dedup_key         nvarchar(100)  NOT NULL,
    CONSTRAINT pk_notification PRIMARY KEY (notification_id),
    CONSTRAINT ux_notification_dedup UNIQUE (dedup_key),
    CONSTRAINT fk_notification_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
    CONSTRAINT ck_notification_topic CHECK (topic IN (N''REQUEST_PENDING_RESPONSIBLE'', N''REQUEST_PENDING_ACCOUNTABLE'', N''REQUEST_APPROVED'', N''REQUEST_REJECTED'', N''REQUEST_RETURNED'', N''SUBSCRIBED_CHANGE'', N''REQUEST_NEEDS_VALUE'', N''REQUEST_STALE'', N''REQUEST_SAP_VERIFIED'', N''REQUEST_SAP_ISSUE'', N''RULE_REQUESTS_DIGEST'')),
    CONSTRAINT ck_notification_request CHECK (request_id IS NOT NULL OR topic IN (N''RULE_REQUESTS_DIGEST'', N''SUBSCRIBED_CHANGE'')),
    CONSTRAINT ck_notification_email_status CHECK (email_status IN (N''NOT_REQUIRED'', N''PENDING'', N''SENT'', N''FAILED''))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_notification_recipient' AND object_id = OBJECT_ID(N'app.notification'))
        EXEC (N'CREATE INDEX ix_notification_recipient ON app.notification (recipient_email, read_at_utc, created_at_utc);');
    PRINT 'OK  0008 app.notification ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.notification, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 7.2 app.subscription (09 section 7.2) ---------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.subscription', N'U') IS NULL
        EXEC (N'CREATE TABLE app.subscription
(
    subscription_id     int IDENTITY(1,1) NOT NULL,
    subscriber_email    nvarchar(256) NOT NULL,
    topic               nvarchar(30)  NOT NULL,
    profit_center_name  nvarchar(40)  NULL,
    entity_type         nvarchar(10)  NULL,
    atlas_entity_id     int           NULL,
    field_code          nvarchar(64)  NULL,
    characteristic_name nvarchar(30)  NULL,
    population_code     nvarchar(30)  NULL,
    rule_id             nvarchar(64)  NULL,
    is_active           bit           NOT NULL CONSTRAINT df_subscription_is_active DEFAULT (1),
    created_at_utc      datetime2(3)  NOT NULL CONSTRAINT df_subscription_created_at DEFAULT (SYSUTCDATETIME()),
    CONSTRAINT pk_subscription PRIMARY KEY (subscription_id),
    CONSTRAINT ck_subscription_topic CHECK (topic IN (N''ALL_CHANGES'', N''APPROVED_CHANGES'', N''SAP_CHANGES'', N''RULE_EXCEPTION'')),
    CONSTRAINT ck_subscription_rule CHECK (rule_id IS NULL OR topic = N''RULE_EXCEPTION''),
    CONSTRAINT ck_subscription_entity CHECK ((entity_type IS NULL AND atlas_entity_id IS NULL) OR (entity_type IN (N''EQUIPMENT'', N''FLOC'')))
);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_subscription_subscriber' AND object_id = OBJECT_ID(N'app.subscription'))
        EXEC (N'CREATE INDEX ix_subscription_subscriber ON app.subscription (subscriber_email, is_active);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_subscription_topic' AND object_id = OBJECT_ID(N'app.subscription'))
        EXEC (N'CREATE INDEX ix_subscription_topic ON app.subscription (topic, is_active);');
    PRINT 'OK  0008 app.subscription ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0008 app.subscription, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0008_request_rekey RESULT: ALL 10 TABLES READY (version-2 request side; rule tables retired)';
ELSE PRINT '0008_request_rekey RESULT: ' + CAST(@failed AS varchar(12)) + ' TABLE(S) FAILED';
