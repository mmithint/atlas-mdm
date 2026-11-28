/* =====================================================================
   0118_field_cascade_pc.sql    APP-7a seed: the Field view's sub asset is the profit centre (decision D-111)
   Source    : the counts K8 and K9 of 27 Nov (PLAN_3.0/08): level 2 is mostly leases (up to 2007 under one business unit,
               1.7 facilities each); the 9 heater profit centres each sit under exactly one level-1 value; their names
               read as sub assets (OP RES MB, OP EOR, ROCKIES-DJ BASIN). [INFERRED] until the data engineer answers DA-47.
   Writes to : app.app_setting FIELD_CASCADE_LEVELS: BU=L1;SUB_ASSET=PC;FACILITY=D3;WELL=D5, only while it still holds seed
               0117's starting value (a value changed since is left alone).
   Needs     : seed 0117.
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0118.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'FIELD_CASCADE_LEVELS')
BEGIN
    PRINT 'FAIL 0118.1 the setting FIELD_CASCADE_LEVELS is missing: run seed 0117 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    UPDATE app.app_setting
    SET setting_value = N'BU=L1;SUB_ASSET=PC;FACILITY=D3;WELL=D5',
        description = N'Field view location cascade (D-107, D-111): L<n> = the FLOC named in level<n>_id; D<n> = a FLOC at hierarchy depth n; PC = the profit centre. Business unit = level 1, sub asset = profit centre (counts K8, K9), facility = depth 3, well = depth 5. To confirm with the data engineer (DA-47).',
        updated_by = N'system:seed', updated_at_utc = SYSUTCDATETIME()
    WHERE setting_key = N'FIELD_CASCADE_LEVELS' AND setting_value = N'BU=L1;SUB_ASSET=L2;FACILITY=D3;WELL=D5';
    DECLARE @changed int = @@ROWCOUNT;
    DECLARE @v nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'FIELD_CASCADE_LEVELS');
    PRINT 'OK  0118 FIELD_CASCADE_LEVELS: ' + CAST(@changed AS varchar(12)) + ' row(s) changed; value is ' + ISNULL(@v, N'(missing)');
END TRY
BEGIN CATCH
    PRINT 'FAIL 0118.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
