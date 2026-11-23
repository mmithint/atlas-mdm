/* =====================================================================
   0111_gold_settings.sql       MIG-2 seed: the settings of the gold integration and the two watermark rows
   Source    : FINAL_PLAN_2.0/09 sections 2.1 ("Rows added by seed 0111") and 8.1; 03 sections 3.2, 4.4, 6.2.
   Writes to : app.app_setting (6 rows), app.gold_event_watermark (GOLD and DEV at 0)
   Needs     : migrations 0002 and 0010.
   Re-runnable: yes, INSERT-ONLY. A value an admin (or the switch file, for GOLD_SOURCE) changed is never
   overwritten. ADMIN_ONLY_FIELDS (seed 0109) stays but is no longer read: field codes are labels now, so the
   admin-only rule reads ADMIN_ONLY_TARGETS (V-24).
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0111.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.app_setting', N'U') IS NULL OR OBJECT_ID(N'app.gold_event_watermark', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0111.1 app.app_setting or app.gold_event_watermark not found: run migrations 0002 and 0010 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    DECLARE @s TABLE (setting_key nvarchar(64) NOT NULL PRIMARY KEY, setting_value nvarchar(400) NOT NULL, description nvarchar(400) NOT NULL,
                      is_assumption bit NOT NULL, related_question nvarchar(40) NULL);
    INSERT INTO @s (setting_key, setting_value, description, is_assumption, related_question) VALUES
        (N'GOLD_SOURCE', N'DEV',
         N'Which copy of gold the first-level views and the build call use: DEV (the dev mirror) until cutover, then GOLD. Set by the switch file mig6_switch_to_*.sql, never by hand (03 section 3.2).', 0, NULL),
        (N'ADMIN_ONLY_TARGETS', N'equipment.class_type,equipment.object_type,floc.class_type,ADD_CLASS',
         N'Targets a person may request only with can_manage_admin: <table>.<column>, or ADD_CLASS for any class addition. Rules and imports are not restricted (V-24; replaces ADMIN_ONLY_FIELDS).', 0, NULL),
        (N'APPLY_BATCH_BUDGET_SECONDS', N'120',
         N'Seconds a bulk approval may spend calling the gold build; the rest answers DEFERRED and is applied by the nightly build (H-16).', 0, NULL),
        (N'INGEST_BATCH_SIZE', N'5000',
         N'Gold sync events read per call of app.usp_ingest_gold_events.', 0, NULL),
        (N'RULE_REQUEST_NOTIFY', N'DIGEST',
         N'Requests created by the nightly rule run notify one digest per responsible group (DIGEST), not one message per request.', 0, NULL),
        (N'HEATER_POPULATION_CODE', N'POV_HEATER',
         N'Population used by the heater default of search, scorecard and DQ summary (D-34).', 0, NULL);

    DECLARE @new_settings int, @new_marks int;
    BEGIN TRANSACTION;

    INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
    SELECT s.setting_key, s.setting_value, s.description, s.is_assumption, s.related_question, N'system:seed', SYSUTCDATETIME()
    FROM @s AS s
    WHERE NOT EXISTS (SELECT 1 FROM app.app_setting AS a WHERE a.setting_key = s.setting_key);
    SET @new_settings = @@ROWCOUNT;

    INSERT INTO app.gold_event_watermark (source_key, last_event_id, events_ingested, updated_by, updated_at_utc)
    SELECT v.k, 0, 0, N'system:seed', SYSUTCDATETIME()
    FROM (VALUES (N'GOLD'), (N'DEV')) AS v (k)
    WHERE NOT EXISTS (SELECT 1 FROM app.gold_event_watermark AS w WHERE w.source_key = v.k);
    SET @new_marks = @@ROWCOUNT;

    COMMIT TRANSACTION;

    DECLARE @src nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'GOLD_SOURCE');
    PRINT 'OK  0111 gold settings: ' + CAST(@new_settings AS varchar(12)) + ' new setting(s) of 6; watermark rows new: '
        + CAST(@new_marks AS varchar(12)) + ' of 2; GOLD_SOURCE is ' + ISNULL(@src, N'(missing)');
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL 0111.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
