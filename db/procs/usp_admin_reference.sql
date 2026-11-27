/* =====================================================================
   app.usp_admin_reference      APP-9a; ADM-08, ADM-09 (PLAN_3.0/11 section 5; D-39, D-66, D-78); function getAdminReference
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_access.sql

   Read-only lists that belong to the data engineer (only he writes them; F-15). Read through the first-level views.
   Who: an admin - else 50400. @area (else 50470):
     DOMAINS       set 1: which field uses which list (app.vw_cfg_column_domain): target_table, column_name, domain,
                   parent_column. Set 2: the list values (app.vw_ref_domain_value) of @domain, or of every list when
                   @domain is empty (first 2,000 rows): domain, parent_code, code, description, sort_order, is_active,
                   allowed_in_template, allowed_on_create. Set 3: row_count, truncated
     CLASSES       one row per class: class_type, class, class_description, characteristic_count
                   (app.vw_ref_class_characteristic_def, currently valid characteristics)
     CLASS_VALUES  the characteristic value lists of class @class (required, else 50471): characteristic,
                   characteristic_value, characteristic_value_description (app.vw_ref_class_characteristic_value)
     FIELD_MAP     set 1: the SAP upload sheets' columns (app.vw_cfg_evolve_field_map): template_name, sheet_name,
                   column_order, column_header, entity_type, source_table, source_column, is_key, is_required_on_create,
                   is_active. Set 2: is_configured (0 = "not configured by the data engineer yet", until his step GS9)
   Reads only; values only, no person's data.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_reference
    @actor_email nvarchar(256),
    @area        nvarchar(20),
    @domain      nvarchar(40) = NULL,
    @class       nvarchar(20) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @a nvarchar(20) = UPPER(LTRIM(RTRIM(@area)));
    DECLARE @d nvarchar(40) = NULLIF(LTRIM(RTRIM(@domain)), N'');
    DECLARE @c nvarchar(20) = NULLIF(LTRIM(RTRIM(@class)), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;
    IF @a IS NULL OR @a NOT IN (N'DOMAINS', N'CLASSES', N'CLASS_VALUES', N'FIELD_MAP')
        THROW 50470, N'The list must be DOMAINS, CLASSES, CLASS_VALUES or FIELD_MAP.', 1;

    IF @a = N'DOMAINS'
    BEGIN
        DECLARE @n int = (SELECT COUNT(*) FROM app.vw_ref_domain_value AS v WHERE @d IS NULL OR v.domain = @d);
        SELECT CAST(cd.target_table AS nvarchar(64)) AS target_table, CAST(cd.column_name AS nvarchar(128)) AS column_name,
               CAST(cd.domain AS nvarchar(40)) AS domain, CAST(cd.parent_column AS nvarchar(128)) AS parent_column
        FROM app.vw_cfg_column_domain AS cd
        ORDER BY cd.domain, cd.target_table, cd.column_name;
        SELECT TOP (2000)
               CAST(v.domain AS nvarchar(40)) AS domain, CAST(v.parent_code AS nvarchar(40)) AS parent_code, CAST(v.code AS nvarchar(40)) AS code,
               CAST(v.description AS nvarchar(100)) AS description, CAST(v.sort_order AS smallint) AS sort_order,
               v.is_active, v.allowed_in_template, v.allowed_on_create
        FROM app.vw_ref_domain_value AS v
        WHERE @d IS NULL OR v.domain = @d
        ORDER BY v.domain, v.parent_code, v.sort_order, v.code;
        SELECT @n AS row_count, CAST(CASE WHEN @n > 2000 THEN 1 ELSE 0 END AS bit) AS truncated;
    END
    ELSE IF @a = N'CLASSES'
        SELECT CAST(d.class_type AS nvarchar(3)) AS class_type, CAST(d.class AS nvarchar(20)) AS class,
               CAST(MAX(d.class_description) AS nvarchar(40)) AS class_description,
               CAST(SUM(CASE WHEN d.is_currently_valid = 1 THEN 1 ELSE 0 END) AS int) AS characteristic_count
        FROM app.vw_ref_class_characteristic_def AS d
        GROUP BY d.class_type, d.class
        ORDER BY d.class_type, d.class;
    ELSE IF @a = N'CLASS_VALUES'
    BEGIN
        IF @c IS NULL
            THROW 50471, N'Pick a class to see its value lists.', 1;
        SELECT CAST(v.characteristic AS nvarchar(30)) AS characteristic, CAST(v.characteristic_value AS nvarchar(70)) AS characteristic_value,
               CAST(v.characteristic_value_description AS nvarchar(70)) AS characteristic_value_description
        FROM app.vw_ref_class_characteristic_value AS v
        WHERE v.class = @c
        ORDER BY v.characteristic, v.characteristic_value;
    END
    ELSE
    BEGIN
        SELECT CAST(f.template_name AS nvarchar(60)) AS template_name, CAST(f.sheet_name AS nvarchar(40)) AS sheet_name,
               CAST(f.column_order AS smallint) AS column_order, CAST(f.column_header AS nvarchar(100)) AS column_header,
               CAST(f.entity_type AS nvarchar(10)) AS entity_type, CAST(f.source_table AS nvarchar(64)) AS source_table,
               CAST(f.source_column AS nvarchar(128)) AS source_column, f.is_key, f.is_required_on_create, f.is_active
        FROM app.vw_cfg_evolve_field_map AS f
        ORDER BY f.template_name, f.sheet_name, f.column_order;
        SELECT CAST(CASE WHEN EXISTS (SELECT 1 FROM app.vw_cfg_evolve_field_map AS f WHERE f.is_active = 1) THEN 1 ELSE 0 END AS bit) AS is_configured;
    END
END
