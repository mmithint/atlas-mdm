/* =====================================================================
   0009_field_catalog_targets.sql   MIG-2 (FINAL_PLAN_2.0/04), migration 9
   app.field_catalog becomes a label + target map (09 section 2.2; decisions D-28, D-30, D-39):
     drops  sap_object, sap_table, sap_column, gold_column (the data engineer's cfg.evolve_field_map holds the SAP
            target now, handoff F-04, F-06) and the CHECK that went with sap_object
     adds   target_table, column_name, class_rule, class_name, change_action, domain_name, domain_parent_column,
            after is_active, in that order (09 lists them in this physical order; tools/schema_check.py checks it)
     CHECKs allowed_values_source gains DOMAIN; class_rule, change_action and target_table get their value lists
   The rows get their targets from seed 0110. Guarded per column and per constraint: re-runnable.
   The CHECKs run through EXEC (N'...'): they name columns this same batch adds.
   Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0009 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.field_catalog', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0009 app.field_catalog is missing: run 0002 first. Nothing was changed.';
    RETURN;
END

DECLARE @step nvarchar(200) = N'start';
BEGIN TRY
    /* ---- drop the version-1 SAP mapping columns ------------------------------------------------- */
    SET @step = N'drop ck_field_catalog_sap_object';
    IF OBJECT_ID(N'app.ck_field_catalog_sap_object', N'C') IS NOT NULL ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_sap_object;
    SET @step = N'drop sap_object';
    IF COL_LENGTH(N'app.field_catalog', N'sap_object') IS NOT NULL ALTER TABLE app.field_catalog DROP COLUMN sap_object;
    SET @step = N'drop sap_table';
    IF COL_LENGTH(N'app.field_catalog', N'sap_table') IS NOT NULL ALTER TABLE app.field_catalog DROP COLUMN sap_table;
    SET @step = N'drop sap_column';
    IF COL_LENGTH(N'app.field_catalog', N'sap_column') IS NOT NULL ALTER TABLE app.field_catalog DROP COLUMN sap_column;
    SET @step = N'drop gold_column';
    IF COL_LENGTH(N'app.field_catalog', N'gold_column') IS NOT NULL ALTER TABLE app.field_catalog DROP COLUMN gold_column;

    /* ---- add the target columns, in the order of 09 section 2.2 ------------------------------------- */
    SET @step = N'add target_table';
    IF COL_LENGTH(N'app.field_catalog', N'target_table') IS NULL ALTER TABLE app.field_catalog ADD target_table nvarchar(64) NULL;
    SET @step = N'add column_name';
    IF COL_LENGTH(N'app.field_catalog', N'column_name') IS NULL ALTER TABLE app.field_catalog ADD column_name nvarchar(128) NULL;
    SET @step = N'add class_rule';
    IF COL_LENGTH(N'app.field_catalog', N'class_rule') IS NULL ALTER TABLE app.field_catalog ADD class_rule nvarchar(12) NOT NULL CONSTRAINT df_field_catalog_class_rule DEFAULT (N'NONE');
    SET @step = N'add class_name';
    IF COL_LENGTH(N'app.field_catalog', N'class_name') IS NULL ALTER TABLE app.field_catalog ADD class_name nvarchar(20) NULL;
    SET @step = N'add change_action';
    IF COL_LENGTH(N'app.field_catalog', N'change_action') IS NULL ALTER TABLE app.field_catalog ADD change_action nvarchar(10) NOT NULL CONSTRAINT df_field_catalog_change_action DEFAULT (N'SET');
    SET @step = N'add domain_name';
    IF COL_LENGTH(N'app.field_catalog', N'domain_name') IS NULL ALTER TABLE app.field_catalog ADD domain_name nvarchar(40) NULL;
    SET @step = N'add domain_parent_column';
    IF COL_LENGTH(N'app.field_catalog', N'domain_parent_column') IS NULL ALTER TABLE app.field_catalog ADD domain_parent_column nvarchar(128) NULL;

    /* ---- the value lists ------------------------------------------------------------------------------- */
    SET @step = N'replace ck_field_catalog_allowed_src (adds DOMAIN)';
    IF OBJECT_ID(N'app.ck_field_catalog_allowed_src', N'C') IS NOT NULL
       AND OBJECT_DEFINITION(OBJECT_ID(N'app.ck_field_catalog_allowed_src')) NOT LIKE N'%DOMAIN%'
        ALTER TABLE app.field_catalog DROP CONSTRAINT ck_field_catalog_allowed_src;
    IF OBJECT_ID(N'app.ck_field_catalog_allowed_src', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_allowed_src CHECK (allowed_values_source IN (N''NONE'', N''DOMAIN'', N''CLASS_CHARACTERISTIC'', N''LIST''));');
    SET @step = N'add ck_field_catalog_class_rule';
    IF OBJECT_ID(N'app.ck_field_catalog_class_rule', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_class_rule CHECK (class_rule IN (N''NONE'', N''ANY_ASSIGNED'', N''NAMED'', N''ATLAS_ONLY''));');
    SET @step = N'add ck_field_catalog_change_action';
    IF OBJECT_ID(N'app.ck_field_catalog_change_action', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_change_action CHECK (change_action IN (N''SET'', N''ADD_CLASS''));');
    SET @step = N'add ck_field_catalog_target_table';
    IF OBJECT_ID(N'app.ck_field_catalog_target_table', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_target_table CHECK (target_table IS NULL OR target_table IN (N''equipment'', N''equipment_class'', N''equipment_characteristic'', N''floc'', N''floc_class'', N''floc_characteristic''));');
    SET @step = N'add ck_field_catalog_no_move';
    IF OBJECT_ID(N'app.ck_field_catalog_no_move', N'C') IS NULL
        EXEC (N'ALTER TABLE app.field_catalog ADD CONSTRAINT ck_field_catalog_no_move CHECK (column_name IS NULL OR column_name <> N''functional_location'' OR is_active = 0);');

    PRINT '0009_field_catalog_targets RESULT: app.field_catalog has its version-2 target columns (rows: seed 0110)';
END TRY
BEGIN CATCH
    PRINT 'FAIL 0009 at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE()
        + ' The steps before it are done; fix the cause and run 0009 again (it skips what is done).';
END CATCH;
