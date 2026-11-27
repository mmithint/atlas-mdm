/* =====================================================================
   0116_replace_class_admin_only.sql   MIG-9 seed (PLAN_3.0/03 section 4.2; 09 section 2.1; decision D-75)
   Writes to : app.app_setting, row ADMIN_ONLY_TARGETS
   "Replace class" (target code R:<class>, REPLACE_CLASS) follows "Add class" until the Field view design settles who
   may request class changes (03 section 4.2, open point): the token REPLACE_CLASS is added to ADMIN_ONLY_TARGETS
   when the list holds ADD_CLASS and not REPLACE_CLASS yet. An admin who took ADD_CLASS off the list keeps that choice
   (nothing is added then), and nothing else in the list changes.
   Needs     : migration 0002, seed 0111.
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0116.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'ADMIN_ONLY_TARGETS')
BEGIN
    PRINT 'FAIL 0116.1 the setting ADMIN_ONLY_TARGETS is missing: run seed 0111 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    UPDATE s
    SET setting_value = s.setting_value + N',REPLACE_CLASS',
        description = N'Targets a person may request only with can_manage_admin: <table>.<column>, ADD_CLASS for any class addition, REPLACE_CLASS for any class replacement. Rules and imports are not restricted (V-24; MIG-9).',
        updated_by = N'system:seed', updated_at_utc = SYSUTCDATETIME()
    FROM app.app_setting AS s
    WHERE s.setting_key = N'ADMIN_ONLY_TARGETS'
      AND EXISTS (SELECT 1 FROM STRING_SPLIT(s.setting_value, N',') AS a WHERE LTRIM(RTRIM(a.value)) = N'ADD_CLASS')
      AND NOT EXISTS (SELECT 1 FROM STRING_SPLIT(s.setting_value, N',') AS a WHERE LTRIM(RTRIM(a.value)) = N'REPLACE_CLASS');
    DECLARE @changed int = @@ROWCOUNT;
    DECLARE @value nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'ADMIN_ONLY_TARGETS');
    PRINT 'OK  0116 ADMIN_ONLY_TARGETS: ' + CAST(@changed AS varchar(12)) + ' row(s) changed; value is ' + ISNULL(@value, N'(missing)');
END TRY
BEGIN CATCH
    PRINT 'FAIL 0116.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
