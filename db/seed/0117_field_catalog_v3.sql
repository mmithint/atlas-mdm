/* =====================================================================
   0117_field_catalog_v3.sql    APP-7a seed: the field form's rows of the catalogue, and the cascade setting
   Source    : 09 section 2.3 "Rows" (version 3); PLAN_3.0/11 section 8 (FV-08, FV-09, FV-11); the client's form
               TeamsFolder/Field_View_Form/04_VERIFICATION_... (nine groups, form labels) and 02_FIELD_CATALOG_... (fields
               42-49, units from the labels, D-82); lengths of the attributes from handoff v0.3 section 8 (provisional);
               decisions D-80, D-82, D-84, D-107.
   Writes to : app.field_catalog
                 the nine CHECKED fields (form_section CHECKED, key verification field, form label): user status, FLOC
                 class, equipment class, Tech ID, manufacturer, model, serial number, size / dimensions (new row),
                 class type
                 the eight ATTRIBUTE fields (class rule ATTRIBUTE, the data engineer's attribute code): heat duty (was
                 ATLAS_ONLY), burner count, service, length, design pressure, design temperature, material of
                 construction, National Board number (seven new rows)
                 FIRED_UNFIRED: no longer a key verification field (D-84); otherwise unchanged
               app.app_setting FIELD_CASCADE_LEVELS (insert only; D-107, [INFERRED])
   Kept as built (09 section 2.3 note, APP-7a): EQUIP_CLASS and FLOC_CLASS stay ADD_CLASS rows (the Request change dialog's
   "Add ... class"); the field form asks for a REPLACE of the current class (R:<class>) through its submit procedure.
   Needs     : migration 0016 (form_label, INTEGER, ATTRIBUTE), seeds 0106 and 0110.
   Re-runnable: yes. An existing row is changed only while its form_label is still NULL (once), so a later admin edit
   is never overwritten; missing rows are inserted.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0117.0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF COL_LENGTH(N'app.field_catalog', N'form_label') IS NULL
   OR OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_class_rule')) NOT LIKE N'%ATTRIBUTE%'
BEGIN
    PRINT 'FAIL 0117.1 run migration 0016 first (form_label, class rule ATTRIBUTE). Nothing was changed.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM app.field_catalog WHERE field_code = N'MANUFACTURER' AND target_table IS NOT NULL)
BEGIN
    PRINT 'FAIL 0117.2 the version-2 catalogue is missing: run seeds 0106 and 0110 first. Nothing was changed.';
    RETURN;
END

BEGIN TRY
    DECLARE @f TABLE
    (
        field_code nvarchar(64) NOT NULL PRIMARY KEY, form_label nvarchar(100) NOT NULL, label nvarchar(100) NOT NULL,
        entity_type nvarchar(10) NOT NULL, data_type nvarchar(10) NOT NULL, max_length int NULL, unit nvarchar(20) NULL,
        target_table nvarchar(64) NOT NULL, column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL,
        class_rule nvarchar(12) NOT NULL, form_section nvarchar(12) NOT NULL, applies_to nvarchar(8) NOT NULL,
        is_key bit NOT NULL, allows_dne bit NOT NULL, display_group nvarchar(12) NOT NULL, display_order int NOT NULL
    );
    INSERT INTO @f (field_code, form_label, label, entity_type, data_type, max_length, unit, target_table, column_name, characteristic_name,
                    class_rule, form_section, applies_to, is_key, allows_dne, display_group, display_order) VALUES
        -- the nine checked fields (04_VERIFICATION groups 1-9), in the form's order
        (N'EQUIPMENT_USER_STATUS', N'Equipment User Status',   N'User status',                N'EQUIPMENT', N'CODE',    4,  NULL,       N'equipment',                N'user_status_primary',        NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 0, N'KEY',        1),
        (N'FLOC_CLASS',            N'FLOC Class',              N'Add FLOC class',             N'FLOC',      N'CODE',    20, NULL,       N'floc_class',               NULL,                          NULL, N'NONE', N'CHECKED',   N'EXISTING', 1, 0, N'KEY',        2),
        (N'EQUIP_CLASS',           N'Equipment Class',         N'Add equipment class',        N'EQUIPMENT', N'CODE',    20, NULL,       N'equipment_class',          NULL,                          NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 0, N'KEY',        3),
        (N'EQUIPMENT_TAG_NUMBER',  N'Equipment Tag Number',    N'Tech ID',                    N'EQUIPMENT', N'TEXT',    25, NULL,       N'equipment',                N'equipment_tag_number',       NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 0, N'KEY',        4),
        (N'MANUFACTURER',          N'Equipment Manufacturer',  N'Manufacturer',               N'EQUIPMENT', N'TEXT',    30, NULL,       N'equipment',                N'manufacturer',               NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 1, N'KEY',        5),
        (N'MODEL_NUMBER',          N'Equipment Model Number',  N'Model number',               N'EQUIPMENT', N'TEXT',    20, NULL,       N'equipment',                N'model_number',               NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 1, N'KEY',        6),
        (N'SERIAL_NUMBER',         N'Equipment Serial Number', N'Serial number',              N'EQUIPMENT', N'TEXT',    30, NULL,       N'equipment',                N'manufacturer_serial_number', NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 0, N'KEY',        7),
        (N'SIZE_DIMENSION',        N'Equipment Size / Dimensions (diameter x length in ft)', N'Size / dimensions', N'EQUIPMENT', N'TEXT', 18, NULL, N'equipment', N'equip_size_dimen',    NULL, N'NONE', N'CHECKED',   N'BOTH',     1, 0, N'KEY',        8),
        (N'CLASS_TYPE',            N'Class Type',              N'Class type (Oxy subtype)',   N'EQUIPMENT', N'CODE',    30, NULL,       N'equipment',                N'class_type',                 NULL, N'NONE', N'CHECKED',   N'EXISTING', 1, 0, N'KEY',        9),
        -- the eight attributes (fields 42-49), no check marks; the data engineer's attribute codes (handoff section 8)
        (N'BURNER_COUNT',          N'Burner Count (Internals)', N'Burner count',              N'EQUIPMENT', N'INTEGER', 5,  NULL,       N'equipment_characteristic', NULL, N'BURNER_COUNT',          N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 21),
        (N'HEAT_DUTY',             N'Heat Duty (MMBTU/hr) (Total Capacity for all burners in package)', N'Heat duty (MMBTU/hr)', N'EQUIPMENT', N'DECIMAL', 14, N'MMBTU/hr', N'equipment_characteristic', NULL, N'HEAT_DUTY', N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 22),
        (N'SERVICE',               N'Service',                 N'Service',                    N'EQUIPMENT', N'TEXT',    30, NULL,       N'equipment_characteristic', NULL, N'SERVICE',               N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 23),
        (N'LENGTH_FT',             N'Length (ft)',             N'Length (ft)',                N'EQUIPMENT', N'DECIMAL', 12, N'FT',      N'equipment_characteristic', NULL, N'LENGTH_FT',             N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 24),
        (N'DESIGN_PRESSURE',       N'Design Pressure (PSIG)',  N'Design pressure (PSIG)',     N'EQUIPMENT', N'DECIMAL', 12, N'PSIG',    N'equipment_characteristic', NULL, N'DESIGN_PRESSURE',       N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 25),
        (N'DESIGN_TEMPERATURE',    N'Design Temperature (Deg F)', N'Design temperature (°F)', N'EQUIPMENT', N'DECIMAL', 12, N'°F',      N'equipment_characteristic', NULL, N'DESIGN_TEMPERATURE',    N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 26),
        (N'MATERIAL_CONSTRUCTION', N'Material of Construction', N'Material of construction',  N'EQUIPMENT', N'TEXT',    30, NULL,       N'equipment_characteristic', NULL, N'MATERIAL_CONSTRUCTION', N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 27),
        (N'NATIONAL_BOARD_NUMBER', N'National Board Number',   N'National Board number',      N'EQUIPMENT', N'TEXT',    30, NULL,       N'equipment_characteristic', NULL, N'NATIONAL_BOARD_NUMBER', N'ATTRIBUTE', N'ATTRIBUTE', N'BOTH', 0, 0, N'ADDITIONAL', 28);

    DECLARE @changed int, @inserted int, @fired int, @settings int;

    BEGIN TRANSACTION;

    -- existing rows (the version-2 thirteen, HEAT_DUTY among them): the form columns, once
    UPDATE c
    SET c.form_label = f.form_label, c.form_section = f.form_section, c.applies_to = f.applies_to,
        c.is_key_verification_field = f.is_key, c.allows_does_not_exist = f.allows_dne,
        c.display_group = f.display_group, c.display_order = f.display_order,
        c.data_type = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN f.data_type ELSE c.data_type END,
        c.max_length = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN f.max_length ELSE c.max_length END,
        c.unit = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN f.unit ELSE c.unit END,
        c.class_rule = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN N'ATTRIBUTE' ELSE c.class_rule END,
        c.characteristic_name = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN f.characteristic_name ELSE c.characteristic_name END,
        c.allowed_values_source = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN N'NONE' ELSE c.allowed_values_source END,
        c.class_name = CASE WHEN f.class_rule = N'ATTRIBUTE' THEN NULL ELSE c.class_name END
    FROM app.field_catalog AS c
    JOIN @f AS f ON f.field_code = c.field_code
    WHERE c.form_label IS NULL;
    SET @changed = @@ROWCOUNT;

    -- new rows: SIZE_DIMENSION and seven attributes
    INSERT INTO app.field_catalog
        (field_code, label, entity_type, data_type, max_length, unit, allowed_values_source, is_key_verification_field, is_editable,
         display_group, display_order, is_mandatory_for_submission, characteristic_name, is_active, target_table, column_name,
         class_rule, class_name, change_action, domain_name, domain_parent_column, form_section, applies_to, allows_does_not_exist,
         submit_tier, form_label)
    SELECT f.field_code, f.label, f.entity_type, f.data_type, f.max_length, f.unit, N'NONE', f.is_key, 1,
           f.display_group, f.display_order, 0, f.characteristic_name, 1, f.target_table, f.column_name,
           f.class_rule, NULL, N'SET', NULL, NULL, f.form_section, f.applies_to, f.allows_dne,
           NULL, f.form_label
    FROM @f AS f
    WHERE NOT EXISTS (SELECT 1 FROM app.field_catalog AS c WHERE c.field_code = f.field_code);
    SET @inserted = @@ROWCOUNT;

    -- FIRED_UNFIRED is not one of the nine (D-84)
    UPDATE app.field_catalog SET is_key_verification_field = 0, display_group = N'ADDITIONAL', display_order = 20
    WHERE field_code = N'FIRED_UNFIRED' AND is_key_verification_field = 1;
    SET @fired = @@ROWCOUNT;

    INSERT INTO app.app_setting (setting_key, setting_value, description, is_assumption, related_question, updated_by, updated_at_utc)
    SELECT N'FIELD_CASCADE_LEVELS', N'BU=L1;SUB_ASSET=L2;FACILITY=D3;WELL=D5',
           N'Field view location cascade (D-107): L<n> = the FLOC named in level<n>_id; D<n> = a FLOC at hierarchy depth n under the sub asset. A reading of the seed, to confirm with the data engineer (DA-47).',
           1, N'DA-47', N'system:seed', SYSUTCDATETIME()
    WHERE NOT EXISTS (SELECT 1 FROM app.app_setting AS a WHERE a.setting_key = N'FIELD_CASCADE_LEVELS');
    SET @settings = @@ROWCOUNT;

    COMMIT TRANSACTION;

    DECLARE @checked int = (SELECT COUNT(*) FROM app.field_catalog WHERE form_section = N'CHECKED' AND is_key_verification_field = 1 AND is_active = 1);
    DECLARE @attrs int = (SELECT COUNT(*) FROM app.field_catalog WHERE class_rule = N'ATTRIBUTE' AND form_section = N'ATTRIBUTE' AND is_active = 1);
    DECLARE @keys int = (SELECT COUNT(*) FROM app.field_catalog WHERE is_key_verification_field = 1);
    DECLARE @cascade nvarchar(400) = (SELECT setting_value FROM app.app_setting WHERE setting_key = N'FIELD_CASCADE_LEVELS');
    IF @checked = 9 AND @attrs = 8 AND @keys = 9
        PRINT 'OK  0117 field catalogue v3: ' + CAST(@changed AS varchar(12)) + ' row(s) changed, ' + CAST(@inserted AS varchar(12))
            + ' inserted, FIRED_UNFIRED key flag cleared ' + CAST(@fired AS varchar(12)) + '; 9 checked fields, 8 attributes; '
            + 'FIELD_CASCADE_LEVELS ' + ISNULL(@cascade, N'(missing)') + ' (' + CAST(@settings AS varchar(12)) + ' new)';
    ELSE
        PRINT 'FAIL 0117.3 expected 9 checked key fields, 8 attributes and 9 key fields; found ' + CAST(@checked AS varchar(12)) + ', '
            + CAST(@attrs AS varchar(12)) + ', ' + CAST(@keys AS varchar(12)) + ' (an admin may have changed a row: report it)';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL 0117.9 error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;
