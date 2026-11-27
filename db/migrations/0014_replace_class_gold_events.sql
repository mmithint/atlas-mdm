/* =====================================================================
   0014_replace_class_gold_events.sql   MIG-9 (PLAN_3.0/04 "Goal 3 phases"), migration 14
   PLAN_3.0/09 sections 12.1 and 12.2 (moved into 4.1, 4.4, 2.2, 4.6, 8.2 by this phase); decisions D-75, D-98;
   PLAN_3.0/01 DL-07, DL-16, DL-17; handoff v0.3 G-21, section 5.2, section 13.3.

   1  Replace class (REPLACE_CLASS, the data engineer's change action G-21):
        app.change_request      the change-action CHECK accepts it; target_key is re-created so that a replacement's key
                                is target_table|~<the class being replaced> (two open replacements of the same class
                                conflict; a replacement never collides with an addition or a SET)
        app.approved_change     the change-action CHECK accepts it (row shape: old_value = the current class,
                                class_name = new_value = the new class)
        app.field_catalog       change_action widened from nvarchar(10) to nvarchar(16); its CHECK accepts it
   2  Gold events (D-98):
        app.change_request_event  event types EXPORT_HELD and MATCH_CANDIDATE
        app.gold_event_ingest     event types CREATED, EXPORT_HELD, MATCH_CANDIDATE (all 12 of handoff 13.3); two columns
                                  appended: related_atlas_entity_id, related_equipment_number (MATCH_CANDIDATE, DA-59)
   target_key moves to the end of app.change_request (a computed column is dropped and added again); nothing reads the
   columns by position. Run db/maintenance/refresh_app_modules.sql afterwards (the MIG-9 bundle does).
   Re-runnable: yes (each step checks the current definition first). Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0014 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.change_request', N'atlas_entity_id') IS NULL OR OBJECT_ID(N'app.gold_event_ingest', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0014 run 0008 and 0010 first. Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @def nvarchar(max), @stat sysname, @sql nvarchar(400);

/* ---- 1a app.change_request: the change-action CHECK ------------------------------------------------------ */
BEGIN TRY
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_change_request_change_action'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%REPLACE[_]CLASS%'
        EXEC (N'ALTER TABLE app.change_request DROP CONSTRAINT ck_change_request_change_action;');
    IF OBJECT_ID(N'app.ck_change_request_change_action', N'C') IS NULL
        EXEC (N'ALTER TABLE app.change_request ADD CONSTRAINT ck_change_request_change_action CHECK (change_action IS NULL OR change_action IN (N''SET'', N''ADD_CLASS'', N''REPLACE_CLASS'', N''CREATE_EQUIPMENT''));');
    PRINT 'OK  0014 change_request accepts REPLACE_CLASS';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0014 change_request change-action check, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 1b app.change_request: target_key re-created with the replacement branch ------------------------------- */
BEGIN TRY
    SET @def = (SELECT cc.definition FROM sys.computed_columns AS cc
                WHERE cc.object_id = OBJECT_ID(N'app.change_request') AND cc.name = N'target_key');
    IF @def IS NOT NULL AND @def NOT LIKE N'%REPLACE[_]CLASS%'
    BEGIN
        BEGIN TRANSACTION;
        IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_entity_target' AND object_id = OBJECT_ID(N'app.change_request'))
            EXEC (N'DROP INDEX ix_change_request_entity_target ON app.change_request;');
        /* statistics that are not an index's own would block the drop */
        WHILE EXISTS (SELECT 1 FROM sys.stats AS s
                      JOIN sys.stats_columns AS sc ON sc.object_id = s.object_id AND sc.stats_id = s.stats_id
                      JOIN sys.columns AS c ON c.object_id = sc.object_id AND c.column_id = sc.column_id
                      LEFT JOIN sys.indexes AS i ON i.object_id = s.object_id AND i.index_id = s.stats_id
                      WHERE s.object_id = OBJECT_ID(N'app.change_request') AND c.name = N'target_key' AND i.index_id IS NULL)
        BEGIN
            SELECT TOP (1) @stat = s.name
            FROM sys.stats AS s
            JOIN sys.stats_columns AS sc ON sc.object_id = s.object_id AND sc.stats_id = s.stats_id
            JOIN sys.columns AS c ON c.object_id = sc.object_id AND c.column_id = sc.column_id
            LEFT JOIN sys.indexes AS i ON i.object_id = s.object_id AND i.index_id = s.stats_id
            WHERE s.object_id = OBJECT_ID(N'app.change_request') AND c.name = N'target_key' AND i.index_id IS NULL;
            SET @sql = N'DROP STATISTICS app.change_request.' + QUOTENAME(@stat) + N';';
            EXEC (@sql);
        END
        EXEC (N'ALTER TABLE app.change_request DROP COLUMN target_key;');
        COMMIT TRANSACTION;
    END
    IF COL_LENGTH(N'app.change_request', N'target_key') IS NULL
        EXEC (N'ALTER TABLE app.change_request ADD target_key AS ISNULL(CONVERT(nvarchar(200), CASE WHEN change_action = N''ADD_CLASS'' THEN ISNULL(target_table, N'''') + N''|+'' + ISNULL(class_name, N'''') WHEN change_action = N''REPLACE_CLASS'' THEN ISNULL(target_table, N'''') + N''|~'' + ISNULL(old_value, N'''') ELSE ISNULL(target_table, N'''') + N''|'' + ISNULL(column_name, N'''') + N''|'' + ISNULL(characteristic_name, N'''') END), N'''') PERSISTED;');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_change_request_entity_target' AND object_id = OBJECT_ID(N'app.change_request'))
        EXEC (N'CREATE INDEX ix_change_request_entity_target ON app.change_request (entity_type, atlas_entity_id, target_key) INCLUDE (request_status, new_value);');
    PRINT 'OK  0014 change_request.target_key has the replacement branch (table|~class)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0014 change_request.target_key, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 1c app.approved_change: the change-action CHECK ----------------------------------------------------- */
BEGIN TRY
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_approved_change_action'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%REPLACE[_]CLASS%'
        EXEC (N'ALTER TABLE app.approved_change DROP CONSTRAINT ck_approved_change_action;');
    IF OBJECT_ID(N'app.ck_approved_change_action', N'C') IS NULL
        EXEC (N'ALTER TABLE app.approved_change ADD CONSTRAINT ck_approved_change_action CHECK (change_action IN (N''SET'', N''ADD_CLASS'', N''REPLACE_CLASS'', N''CREATE_EQUIPMENT''));');
    PRINT 'OK  0014 approved_change accepts REPLACE_CLASS';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0014 approved_change change-action check, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 1d app.field_catalog: change_action nvarchar(16) and REPLACE_CLASS ------------------------------------- */
BEGIN TRY
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(N'app.field_catalog') AND name = N'change_action' AND max_length < 32)
    BEGIN
        BEGIN TRANSACTION;
        IF OBJECT_ID(N'app.ck_field_catalog_change_action', N'C') IS NOT NULL
            EXEC (N'ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_change_action;');
        IF OBJECT_ID(N'app.df_field_catalog_change_action', N'D') IS NOT NULL
            EXEC (N'ALTER TABLE app.field_catalog DROP CONSTRAINT df_field_catalog_change_action;');
        EXEC (N'ALTER TABLE app.field_catalog ALTER COLUMN change_action nvarchar(16) NOT NULL;');
        COMMIT TRANSACTION;
    END
    IF OBJECT_ID(N'app.df_field_catalog_change_action', N'D') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT df_field_catalog_change_action DEFAULT (N''SET'') FOR change_action;');
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_change_action'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%REPLACE[_]CLASS%'
        EXEC (N'ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_change_action;');
    IF OBJECT_ID(N'app.ck_field_catalog_change_action', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_change_action CHECK (change_action IN (N''SET'', N''ADD_CLASS'', N''REPLACE_CLASS''));');
    PRINT 'OK  0014 field_catalog.change_action is nvarchar(16) and accepts REPLACE_CLASS';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0014 field_catalog.change_action, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2a app.change_request_event: EXPORT_HELD, MATCH_CANDIDATE ------------------------------------------- */
BEGIN TRY
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_change_request_event_type'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%MATCH[_]CANDIDATE%'
        EXEC (N'ALTER TABLE app.change_request_event DROP CONSTRAINT ck_change_request_event_type;');
    IF OBJECT_ID(N'app.ck_change_request_event_type', N'C') IS NULL
        EXEC (N'ALTER TABLE app.change_request_event ADD CONSTRAINT ck_change_request_event_type CHECK (event_type IN (N''CREATED'', N''VALUE_PROVIDED'', N''RESPONSIBLE_APPROVED'', N''ACCOUNTABLE_APPROVED'', N''REJECTED'', N''RETURNED'', N''RESUBMITTED'', N''CANCELLED'', N''COMMENTED'', N''APPLIED'', N''APPLY_FAILED'', N''STALE'', N''SUPERSEDED'', N''SUBMITTED'', N''SAP_VERIFIED'', N''SAP_MISMATCH'', N''SAP_REJECTED'', N''SAP_DATA_CHANGED'', N''GOLD_ERROR'', N''EXPORT_HELD'', N''MATCH_CANDIDATE''));');
    PRINT 'OK  0014 change_request_event accepts EXPORT_HELD and MATCH_CANDIDATE';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0014 change_request_event type check, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2b app.gold_event_ingest: the 12 event types, the two related-id columns ------------------------------- */
BEGIN TRY
    SET @def = OBJECT_DEFINITION(OBJECT_ID(N'app.ck_gold_event_ingest_type'));
    IF @def IS NOT NULL AND @def NOT LIKE N'%MATCH[_]CANDIDATE%'
        EXEC (N'ALTER TABLE app.gold_event_ingest DROP CONSTRAINT ck_gold_event_ingest_type;');
    IF OBJECT_ID(N'app.ck_gold_event_ingest_type', N'C') IS NULL
        EXEC (N'ALTER TABLE app.gold_event_ingest ADD CONSTRAINT ck_gold_event_ingest_type CHECK (event_type IN (N''CREATED'', N''APPLIED'', N''STALE'', N''SUPERSEDED'', N''SUBMITTED'', N''EXPORT_HELD'', N''SAP_VERIFIED'', N''SAP_MISMATCH'', N''SAP_REJECTED'', N''SAP_DATA_CHANGED'', N''MATCH_CANDIDATE'', N''ERROR''));');
    IF COL_LENGTH(N'app.gold_event_ingest', N'related_atlas_entity_id') IS NULL
        EXEC (N'ALTER TABLE app.gold_event_ingest ADD related_atlas_entity_id int NULL, related_equipment_number bigint NULL;');
    PRINT 'OK  0014 gold_event_ingest accepts the 12 event types and has the related-id columns';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0014 gold_event_ingest, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0
    PRINT '0014_replace_class_gold_events RESULT: OK';
ELSE
    PRINT '0014_replace_class_gold_events RESULT: ' + CAST(@failed AS varchar(12)) + ' step(s) FAILED';
