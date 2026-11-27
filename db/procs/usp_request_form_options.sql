/* =====================================================================
   app.usp_request_form_options  APP-4; MIG-2 rewrite: the targets of ONE object (FINAL_PLAN_2.0/03 section 4.2, D-30, D-39)
                                 read path C (D-17); the request dialog on S-5; function getRequestFormOptions (MIG-3)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.fn_request_targets, app.fn_requester_rights, app.vw_ref_domain_value, app.vw_ref_class_characteristic_value,
   app.vw_ref_class_characteristic_def. Test: db/tests/t_request_targets.sql

   What the "Request change" dialog needs for one equipment or FLOC: the targets the person may pick (grouped by the
   screen: header / characteristics / classes), the drop-down values of each, and whether the person may submit at all.
   Showing this saves a person from filling in a form app.usp_request_create would refuse; the procedure still enforces
   every rule (the target code must be in app.fn_request_targets at the moment of creation).

   Three result sets, always in this order:
     1  targets   one row per target the dialog offers: the rows of app.fn_request_targets that are not shadowed by a
                  catalogued field and not ambiguous (C:<class>:<char> rows are offered instead), with
                  target_code, target_kind, field_code, label, target_table, column_name, class_name, characteristic_name,
                  change_action, data_type, max_length, decimals, unit, list_source, current_value, is_key_field,
                  is_admin_only, is_blocked (admin-only and the person is not an admin), blocked_reason, display_group,
                  display_order. FUNCTIONAL_LOCATION never appears (inactive, F-03).
     2  values    target_code, value, description, sort_order: the drop-down values of every target of set 1 whose
                  list_source is DOMAIN (ref.domain_value: active, allowed_in_template, under the object's parent code),
                  CLASS_CHARACTERISTIC (ref.class_characteristic_value of its class) or CLASS (classes of the object's
                  class type not yet assigned: for an F:..CLASS row and for every R:<class> row, "replace with", MIG-9)
     3  one row   can_submit, is_admin
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read each with INSERT ... EXEC.

   Refusals (THROW): 50331 the options are for a person (blank, no @, or a system: address); 50332 the object is not in
   gold (or the entity type is not EQUIPMENT / FLOC).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_form_options
    @actor_email     nvarchar(256),
    @entity_type     nvarchar(10),
    @atlas_entity_id int,
    @only_set        tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF @actor IS NULL OR CHARINDEX(N'@', @actor) < 2 OR LEFT(@actor, 7) = N'system:'
        THROW 50331, N'The request options belong to a person (an e-mail address).', 1;
    IF NOT (   (@entity_type = N'EQUIPMENT' AND EXISTS (SELECT 1 FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_entity_id))
            OR (@entity_type = N'FLOC' AND EXISTS (SELECT 1 FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @atlas_entity_id)))
        THROW 50332, N'That equipment or functional location is not in gold.', 1;

    DECLARE @submit bit = 0, @admin bit = 0;
    SELECT @submit = rr.can_submit_requests, @admin = rr.can_manage_admin
    FROM app.fn_requester_rights(@actor) AS rr;

    DECLARE @t TABLE
    (
        target_code nvarchar(200) NOT NULL PRIMARY KEY, target_kind nvarchar(1) NOT NULL, field_code nvarchar(64) NULL, label nvarchar(100) NULL,
        target_table nvarchar(64) NULL, column_name nvarchar(128) NULL, class_name nvarchar(20) NULL, characteristic_name nvarchar(30) NULL,
        change_action nvarchar(16) NULL, data_type nvarchar(10) NULL, max_length int NULL, decimals int NULL, unit nvarchar(20) NULL,
        list_source nvarchar(30) NULL, domain_name nvarchar(40) NULL, domain_parent_code nvarchar(40) NULL, class_type_code nvarchar(3) NULL,
        resolved_class nvarchar(20) NULL, current_value nvarchar(400) NULL, is_key_field bit NULL, is_admin_only bit NULL,
        display_group nvarchar(12) NULL, display_order int NULL
    );
    DECLARE @all TABLE
    (
        target_code nvarchar(200) NOT NULL PRIMARY KEY, target_kind nvarchar(1) NOT NULL, field_code nvarchar(64) NULL, label nvarchar(100) NULL,
        target_table nvarchar(64) NULL, column_name nvarchar(128) NULL, class_name nvarchar(20) NULL, characteristic_name nvarchar(30) NULL,
        change_action nvarchar(16) NULL, data_type nvarchar(10) NULL, max_length int NULL, decimals int NULL, unit nvarchar(20) NULL,
        list_source nvarchar(30) NULL, domain_name nvarchar(40) NULL, domain_parent_code nvarchar(40) NULL, class_type_code nvarchar(3) NULL,
        resolved_class nvarchar(20) NULL, current_value nvarchar(400) NULL, is_key_field bit NULL, is_admin_only bit NULL,
        display_group nvarchar(12) NULL, display_order int NULL, is_shadowed bit NOT NULL, is_ambiguous bit NOT NULL
    );
    INSERT INTO @all
    SELECT t.target_code, t.target_kind, t.field_code, t.label, t.target_table, t.column_name, t.class_name, t.characteristic_name,
           t.change_action, t.data_type, t.max_length, t.decimals, t.unit, t.list_source, t.domain_name, t.domain_parent_code,
           t.class_type_code, t.resolved_class, t.current_value, t.is_key_field, t.is_admin_only, t.display_group, t.display_order,
           t.is_shadowed, t.is_ambiguous
    FROM app.fn_request_targets(@entity_type, @atlas_entity_id) AS t;

    INSERT INTO @t
    SELECT a.target_code, a.target_kind, a.field_code, a.label, a.target_table, a.column_name, a.class_name, a.characteristic_name,
           a.change_action, a.data_type, a.max_length, a.decimals, a.unit, a.list_source, a.domain_name, a.domain_parent_code,
           a.class_type_code, a.resolved_class, a.current_value, a.is_key_field, a.is_admin_only, a.display_group, a.display_order
    FROM @all AS a
    WHERE a.is_shadowed = 0 AND a.is_ambiguous = 0;

    /* the classes that may be added: the K rows (classes of the object's class type not assigned yet) */
    DECLARE @k TABLE (class_name nvarchar(20) NOT NULL PRIMARY KEY);
    INSERT INTO @k (class_name) SELECT a.class_name FROM @all AS a WHERE a.target_kind = N'K' AND a.class_name IS NOT NULL;

    IF @only_set IS NULL OR @only_set = 1
    SELECT t.target_code, t.target_kind, t.field_code, t.label, t.target_table, t.column_name, t.class_name, t.characteristic_name,
           t.change_action, t.data_type, t.max_length, t.decimals, t.unit, t.list_source, t.current_value, t.is_key_field, t.is_admin_only,
           CAST(CASE WHEN t.is_admin_only = 1 AND ISNULL(@admin, 0) = 0 THEN 1 ELSE 0 END AS bit) AS is_blocked,
           CAST(CASE WHEN t.is_admin_only = 1 AND ISNULL(@admin, 0) = 0 THEN N'Only an admin may ask to change this by hand.' END AS nvarchar(200)) AS blocked_reason,
           t.display_group, t.display_order
    FROM @t AS t
    ORDER BY CASE t.target_kind WHEN N'F' THEN 0 WHEN N'H' THEN 1 WHEN N'C' THEN 2 ELSE 3 END, t.display_order, t.target_code;

    IF @only_set IS NULL OR @only_set = 2
    SELECT x.target_code, x.value, x.description, x.sort_order
    FROM
    (
        SELECT t.target_code, CAST(d.code AS nvarchar(70)) AS value, CAST(d.description AS nvarchar(100)) AS description,
               CAST(ISNULL(d.sort_order, 0) AS int) AS sort_order
        FROM @t AS t
        JOIN app.vw_ref_domain_value AS d
          ON t.list_source = N'DOMAIN' AND d.domain = t.domain_name AND d.parent_code = ISNULL(t.domain_parent_code, N'')
         AND d.is_active = 1 AND d.allowed_in_template = 1
        UNION ALL
        SELECT t.target_code, CAST(v.characteristic_value AS nvarchar(70)), CAST(v.characteristic_value_description AS nvarchar(100)), 0
        FROM @t AS t
        JOIN app.vw_ref_class_characteristic_value AS v
          ON t.list_source = N'CLASS_CHARACTERISTIC' AND v.class_type = t.class_type_code AND v.class = t.resolved_class
         AND v.characteristic = t.characteristic_name
        UNION ALL
        SELECT t.target_code, CAST(k.class_name AS nvarchar(70)), CAST(cd.class_description AS nvarchar(100)), 0
        FROM @t AS t
        JOIN @k AS k ON t.list_source = N'CLASS' AND (t.class_name IS NULL OR t.change_action = N'REPLACE_CLASS')
        OUTER APPLY (SELECT TOP (1) d.class_description FROM app.vw_ref_class_characteristic_def AS d
                     WHERE d.class_type = t.class_type_code AND d.class = k.class_name) AS cd
    ) AS x
    ORDER BY x.target_code, x.sort_order, x.value;

    IF @only_set IS NULL OR @only_set = 3
    SELECT CAST(ISNULL(@submit, 0) AS bit) AS can_submit, CAST(ISNULL(@admin, 0) AS bit) AS is_admin;
END
