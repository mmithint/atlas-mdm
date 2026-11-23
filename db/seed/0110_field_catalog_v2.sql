/* =====================================================================
   0110_field_catalog_v2.sql    MIG-2 seed: the 13 catalogue fields get their version-2 targets
   Source    : FINAL_PLAN_2.0/09 section 2.2, table "Rows after seed 0110" (handoff 5.2, 8.1, 8.2); decisions
               D-28 (no equipment moves: FUNCTIONAL_LOCATION inactive, F-03), D-39 (lists from ref.*),
               D-40 / D-51 (label "Tech ID"). [INFERRED] where 09 marks it: FIRED_UNFIRED -> VE_FIRED_OR_UNFIRED
               (V-10, DA-22), HEAT_DUTY ATLAS-only (WA-14), EQUIPMENT_USER_STATUS -> user_status_primary (DA-20).
   Writes to : app.field_catalog (UPDATE of the 13 version-1 rows; no new rows: the form's rows are seed 0113)
   Needs     : migration 0009 (target columns), seeds 0106 and 0108.
   Re-runnable: yes. A row is updated only while its target_table is still NULL, i.e. once; a later admin edit
   is never overwritten. The label of EQUIPMENT_TAG_NUMBER changes only while it is still "Engineering tag".
   Lengths follow gold (handoff 8.3): Tech ID 25, class 20, object type 10, user status 4.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0110.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.field_catalog', N'domain_parent_column') IS NULL
BEGIN
    PRINT 'FAIL 0110.1 app.field_catalog has no target columns: run migration 0009 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    DECLARE @f TABLE
    (
        field_code nvarchar(64) NOT NULL PRIMARY KEY, data_type nvarchar(10) NOT NULL, max_length int NULL,
        allowed_values_source nvarchar(30) NOT NULL, target_table nvarchar(64) NOT NULL, column_name nvarchar(128) NULL,
        characteristic_name nvarchar(30) NULL, class_rule nvarchar(12) NOT NULL, change_action nvarchar(10) NOT NULL,
        domain_name nvarchar(40) NULL, domain_parent_column nvarchar(128) NULL, is_editable bit NOT NULL, is_active bit NOT NULL
    );
    INSERT INTO @f (field_code, data_type, max_length, allowed_values_source, target_table, column_name, characteristic_name,
                    class_rule, change_action, domain_name, domain_parent_column, is_editable, is_active) VALUES
        (N'MANUFACTURER',          N'TEXT',    30,   N'NONE',                 N'equipment',                N'manufacturer',               NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'MODEL_NUMBER',          N'TEXT',    20,   N'NONE',                 N'equipment',                N'model_number',               NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'SERIAL_NUMBER',         N'TEXT',    30,   N'NONE',                 N'equipment',                N'manufacturer_serial_number', NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'FIRED_UNFIRED',         N'CODE',    30,   N'CLASS_CHARACTERISTIC', N'equipment_characteristic', NULL,                          N'VE_FIRED_OR_UNFIRED', N'ANY_ASSIGNED', N'SET',       NULL,                    NULL,            1, 1),
        (N'HEAT_DUTY',             N'DECIMAL', NULL, N'NONE',                 N'equipment_characteristic', NULL,                          N'HEAT_DUTY',           N'ATLAS_ONLY',   N'SET',       NULL,                    NULL,            1, 1),
        (N'EQUIPMENT_TAG_NUMBER',  N'TEXT',    25,   N'NONE',                 N'equipment',                N'equipment_tag_number',       NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'EQUIPMENT_DESCRIPTION', N'TEXT',    40,   N'NONE',                 N'equipment',                N'equipment_description',      NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'EQUIP_CLASS',           N'CODE',    20,   N'CLASS_CHARACTERISTIC', N'equipment_class',          NULL,                          NULL,                   N'NONE',         N'ADD_CLASS', NULL,                    NULL,            1, 1),
        (N'CLASS_TYPE',            N'CODE',    30,   N'NONE',                 N'equipment',                N'class_type',                 NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            1, 1),
        (N'OBJECT_TYPE',           N'CODE',    10,   N'DOMAIN',               N'equipment',                N'object_type',                NULL,                   N'NONE',         N'SET',       N'OBJECT_TYPE',          N'category_code', 1, 1),
        (N'EQUIPMENT_USER_STATUS', N'CODE',    4,    N'DOMAIN',               N'equipment',                N'user_status_primary',        NULL,                   N'NONE',         N'SET',       N'EQUIPMENT_USER_STATUS', NULL,           1, 1),
        (N'FUNCTIONAL_LOCATION',   N'TEXT',    40,   N'NONE',                 N'equipment',                N'functional_location',        NULL,                   N'NONE',         N'SET',       NULL,                    NULL,            0, 0),
        (N'FLOC_CLASS',            N'CODE',    20,   N'CLASS_CHARACTERISTIC', N'floc_class',               NULL,                          NULL,                   N'NONE',         N'ADD_CLASS', NULL,                    NULL,            1, 1);

    DECLARE @updated int, @relabelled int, @missing int;

    BEGIN TRANSACTION;

    UPDATE c
    SET c.data_type = f.data_type, c.max_length = f.max_length, c.allowed_values_source = f.allowed_values_source,
        c.target_table = f.target_table, c.column_name = f.column_name, c.characteristic_name = f.characteristic_name,
        c.class_rule = f.class_rule, c.change_action = f.change_action, c.domain_name = f.domain_name,
        c.domain_parent_column = f.domain_parent_column, c.is_editable = f.is_editable, c.is_active = f.is_active,
        c.label = CASE c.field_code WHEN N'EQUIP_CLASS' THEN N'Add equipment class' WHEN N'FLOC_CLASS' THEN N'Add FLOC class'
                                    WHEN N'CLASS_TYPE' THEN N'Class type (Oxy subtype)' ELSE c.label END
    FROM app.field_catalog AS c
    JOIN @f AS f ON f.field_code = c.field_code
    WHERE c.target_table IS NULL;
    SET @updated = @@ROWCOUNT;

    UPDATE app.field_catalog SET label = N'Tech ID' WHERE field_code = N'EQUIPMENT_TAG_NUMBER' AND label = N'Engineering tag';
    SET @relabelled = @@ROWCOUNT;

    COMMIT TRANSACTION;

    SELECT @missing = COUNT(*) FROM @f AS f WHERE NOT EXISTS (SELECT 1 FROM app.field_catalog AS c WHERE c.field_code = f.field_code);
    DECLARE @with_target int = (SELECT COUNT(*) FROM app.field_catalog WHERE target_table IS NOT NULL);
    DECLARE @active int = (SELECT COUNT(*) FROM app.field_catalog WHERE is_active = 1);
    IF @missing > 0
        PRINT 'FAIL 0110.2 ' + CAST(@missing AS varchar(12)) + ' of the 13 version-1 fields are not in the catalogue: run seed 0106 first, then this seed again';
    ELSE
        PRINT 'OK  0110 field catalogue v2: ' + CAST(@updated AS varchar(12)) + ' row(s) given a target now, ' + CAST(@with_target AS varchar(12))
            + ' with a target in total (expected 13); ' + CAST(@active AS varchar(12)) + ' active (expected 12, FUNCTIONAL_LOCATION off, F-03); Tech ID label set: '
            + CAST(@relabelled AS varchar(12));
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL 0110.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
