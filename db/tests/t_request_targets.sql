/* =====================================================================
   t_request_targets.sql     The target allow-list and the entry checks on the data engineer's seed (MIG-9; PLAN_3.0/03
                             sections 3.2 "Tests run on the seed" and 4.2; decisions D-28, D-30, D-38, D-39, D-75, D-88, D-93)
   Objects: app.fn_request_targets, app.fn_target_current_value, app.fn_value_check, app.usp_request_create (target and
            value refusals, the stored target), app.usp_request_form_options, app.usp_route_resolve, app.usp_request_checks.
   ONE TRANSACTION ROLLED BACK (also on error). Never writes the data engineer's schemas. Everything is found at run time:
   a seed heater (heater population, a profit centre, at least one assigned class, a plain text target, no request yet;
   preferably one whose class type has unassigned classes), and an equipment whose classes define one characteristic twice.
   Synthetic people (@example.test) and synthetic values (SYN-...) only. Prints only OK / FAIL / SKIP / INFO lines with
   codes, case numbers and counts, never a value, a class, a characteristic, a name or an equipment number.
   Final line: `t_request_targets RESULT: ...`

   T1  the list of one heater, checked against his tables: no functional location, no technical or primary-class column;
       every shadowed raw row names its catalogued field; every C:<class>:<char> row is a characteristic of an assigned
       class with the SAP data type; a routing class on every row (when the heater has a primary class); K rows are
       unassigned classes of type 002; H rows only from an active field map; F characteristic rows resolve as the
       catalogue says (ANY_ASSIGNED: ambiguous exactly when two assigned classes define it; ATLAS_ONLY: the primary
       class); F:MANUFACTURER shows gold's value
   T2  admin-only flags follow the setting ADMIN_ONLY_TARGETS (<table>.<column>, ADD_CLASS, REPLACE_CLASS)
   T3  a characteristic two assigned classes define: C:* is ambiguous, the class-named codes are not
   T4  domain lists: object type under the object's category, user status from its domain, with gold's values
   T5  app.fn_value_check: free text, length, blank, domain, value list (exact case), number, decimals, date, class
       additions, R: replacement (new), ambiguous
   T6  app.usp_request_create refusals: 50119 x2, 50118, 50117, 50113 (an admin may), 50110 x2, 50112, 50124, 50120 x2,
       50121, 50115; a different letter case is a real change
   T7  a created request stores the explicit target (09 section 4.1): a catalogued header field, a raw K code that a
       catalogued field shadows (field code and class = value stored, H-05), a class-named characteristic; target keys
   T8  app.usp_request_form_options: no shadowed, ambiguous or functional-location row; admin-only rows blocked for a
       non-admin; drop-down values from the domain and the class list; the object must exist (50332)
   T9  routing: a created request carries the route app.usp_route_resolve gives; the version-1 call answers the same
       responsible group; INFO: how many responsible groups the wildcard route reaches
   T11 R: target list (new, D-75): one R:<class> row per assigned class, REPLACE_CLASS, data type and list CLASS,
       class_name = current_value = the class; none for an unassigned class
   T12 R: target create (new): a non-admin is refused 50113 while ADMIN_ONLY_TARGETS holds REPLACE_CLASS; an assigned class
       or a non-class as the new value 50121; an admin's replacement stores old_value = the class, class_name = new_value =
       the new class, class_code = the new class, target_key equipment_class|~<class>; check 2 PASS; a second replacement
       of the same class with another new class is BLOCKED_INCOMPATIBLE
   T13 R: target form options (new): set 2 lists the unassigned classes for an R: row, never an assigned one
   T10 the rollback left nothing behind
   Dropped from the fixture version: the fixed fixture values (SYN FXT MFR, 10.00, OP RES DB NM ...) and the
   H:equipment.startup_date row (his field map has no active rows yet, D-88: no H target is offered); each check now
   compares with what his tables hold.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;   -- the expected refusals must not doom the test's transaction

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_targets wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.fn_request_targets', N'IF') IS NULL OR OBJECT_ID(N'app.fn_value_check', N'IF') IS NULL
   OR OBJECT_ID(N'app.usp_request_create', N'P') IS NULL OR OBJECT_ID(N'app.usp_request_form_options', N'P') IS NULL
   OR COL_LENGTH(N'app.field_catalog', N'class_rule') IS NULL
   OR NOT EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'ADMIN_ONLY_TARGETS')
BEGIN
    PRINT 'FAIL t_request_targets run mig9_1 (migration 0014, seed 0116) and mig9_2 (objects) first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int;
DECLARE @id bigint, @id2 bigint, @ref nvarchar(12), @out nvarchar(24), @rgo nvarchar(64), @ago nvarchar(64), @zero bit = 0, @one bit = 1;
DECLARE @eq nvarchar(10) = N'EQUIPMENT', @manual nvarchar(20) = N'MANUAL', @why nvarchar(400) = N't_request_targets', @upd nvarchar(10) = N'UPDATE';
DECLARE @code nvarchar(200), @nv nvarchar(400), @null_v nvarchar(400) = NULL, @cancel_cmt nvarchar(100) = N'test cleanup';
DECLARE @u_req nvarchar(256) = N'tt.requester@example.test', @u_admin nvarchar(256) = N'tt.admin@example.test';
DECLARE @h int, @prim nvarchar(20), @fmap_rows int, @has_rc_token bit;
DECLARE @c1 nvarchar(200), @c1_field nvarchar(64), @c1_tab nvarchar(64), @c1_col nvarchar(128), @c1_len int, @c1_cur nvarchar(400),
        @c1_label nvarchar(100), @c1_rcls nvarchar(20);
DECLARE @acls nvarchar(20), @kcls nvarchar(20), @kcls2 nvarchar(20), @rcode nvarchar(200);
DECLARE @e3 int, @amb_char nvarchar(30);
DECLARE @r_code nvarchar(200), @r_field nvarchar(64), @r_tab nvarchar(64), @r_col nvarchar(128), @r_cls nvarchar(20), @r_chr nvarchar(30),
        @r_act nvarchar(16), @r_len int, @r_dec int, @r_cur nvarchar(400), @r_ctype nvarchar(3), @r_res nvarchar(20), @r_val nvarchar(400), @r_kind nvarchar(1);
DECLARE @pre TABLE (seq int IDENTITY(1,1) PRIMARY KEY, aid int NOT NULL);
DECLARE @mine TABLE (request_id bigint PRIMARY KEY);
DECLARE @cls TABLE (class_name nvarchar(20) PRIMARY KEY);
DECLARE @t TABLE (target_code nvarchar(200) PRIMARY KEY, target_kind nvarchar(1), field_code nvarchar(64), label nvarchar(100), target_table nvarchar(64),
                  column_name nvarchar(128), class_name nvarchar(20), characteristic_name nvarchar(30), change_action nvarchar(16), data_type nvarchar(10),
                  max_length int, decimals int, unit nvarchar(20), list_source nvarchar(30), domain_name nvarchar(40), domain_parent_code nvarchar(40),
                  class_type_code nvarchar(3), resolved_class nvarchar(20), routing_class nvarchar(20), current_value nvarchar(400), is_admin_only bit,
                  is_atlas_only bit, is_ambiguous bit, is_shadowed bit, display_order int);
DECLARE @fo1 TABLE (target_code nvarchar(200), target_kind nvarchar(1), field_code nvarchar(64), label nvarchar(100), target_table nvarchar(64), column_name nvarchar(128),
                    class_name nvarchar(20), characteristic_name nvarchar(30), change_action nvarchar(16), data_type nvarchar(10), max_length int, decimals int,
                    unit nvarchar(20), list_source nvarchar(30), current_value nvarchar(400), is_key_field bit, is_admin_only bit, is_blocked bit,
                    blocked_reason nvarchar(200), display_group nvarchar(12), display_order int);
DECLARE @fo2 TABLE (target_code nvarchar(200), value nvarchar(70), description nvarchar(100), sort_order int);
DECLARE @route TABLE (route_id int NULL, route_used nvarchar(12) NULL, responsible_role nvarchar(64) NULL, responsible_group nvarchar(64) NULL,
                      accountable_role nvarchar(64) NULL, accountable_group nvarchar(64) NULL);
DECLARE @chk TABLE (request_id bigint, request_status nvarchar(24), check_order int, check_code nvarchar(40), check_status nvarchar(12), message nvarchar(400), checked_at_utc datetime2(3));

SELECT @has_rc_token = CASE WHEN EXISTS (SELECT 1 FROM app.app_setting AS s CROSS APPLY STRING_SPLIT(s.setting_value, N',') AS a
                                         WHERE s.setting_key = N'ADMIN_ONLY_TARGETS' AND LTRIM(RTRIM(a.value)) = N'REPLACE_CLASS') THEN 1 ELSE 0 END;
SELECT @fmap_rows = COUNT(*) FROM app.vw_cfg_evolve_field_map AS f WHERE f.entity_type = N'EQUIPMENT' AND f.is_active = 1 AND f.is_key = 0;

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000020a1', @u_req,   N'TT requester', 1, N'test:t_request_targets'),
        (N'00000000-0000-4000-8000-0000000020a2', @u_admin, N'TT admin',     1, N'test:t_request_targets');
    INSERT INTO app.principal_role_assignment (principal_type, principal_key, principal_display_name, role_name, scope_type, scope_value, is_active)
    VALUES (N'USER', @u_admin, N'TT admin', N'Admin', N'ALL_ORCM', NULL, 1);

    /* ---- setup: the heater ---------------------------------------------------------------------------------- */
    INSERT INTO @pre (aid)
    SELECT TOP (50) s.atlas_equipment_id
    FROM app.vw_equipment_search AS s
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.in_heater_population = 1 AND NULLIF(e.profit_center_name, N'') IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM app.change_request AS r WHERE r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = s.atlas_equipment_id)
      AND EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = s.atlas_equipment_id AND c.equip_class IS NOT NULL)
    ORDER BY s.atlas_equipment_id;
    SELECT TOP (1) @h = p.aid
    FROM @pre AS p
    WHERE EXISTS (SELECT 1 FROM app.fn_request_targets(N'EQUIPMENT', p.aid) AS t
                  WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
                    AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10)
    ORDER BY CASE WHEN (SELECT COUNT(*) FROM app.fn_request_targets(N'EQUIPMENT', p.aid) AS k WHERE k.target_kind = N'K') >= 2 THEN 0 ELSE 1 END, p.seq;

    /* an equipment (a heater if possible) whose assigned classes define one characteristic twice, with a profit centre */
    SELECT TOP (1) @e3 = c.atlas_equipment_id, @amb_char = d.characteristic
    FROM app.vw_gold_equipment_class AS c
    JOIN app.vw_ref_class_characteristic_def AS d ON d.class = c.equip_class AND d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1
    JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = c.atlas_equipment_id AND p.population_code = N'POV_HEATER'
    JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = c.atlas_equipment_id AND NULLIF(e.profit_center_name, N'') IS NOT NULL
    GROUP BY c.atlas_equipment_id, d.characteristic
    HAVING COUNT(DISTINCT c.equip_class) >= 2
    ORDER BY c.atlas_equipment_id, d.characteristic;
    IF @e3 IS NULL
        SELECT TOP (1) @e3 = c.atlas_equipment_id, @amb_char = d.characteristic
        FROM app.vw_gold_equipment_class AS c
        JOIN app.vw_ref_class_characteristic_def AS d ON d.class = c.equip_class AND d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1
        JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = c.atlas_equipment_id AND NULLIF(e.profit_center_name, N'') IS NOT NULL
        GROUP BY c.atlas_equipment_id, d.characteristic
        HAVING COUNT(DISTINCT c.equip_class) >= 2
        ORDER BY c.atlas_equipment_id, d.characteristic;

    IF @h IS NULL
    BEGIN
        SET @checks += 12; SET @skips += 12;
        PRINT 'SKIP T1-T9 T11-T13 no heater without requests has an assigned class and a plain text target; T10 still runs';
    END
    ELSE
    BEGIN
        INSERT INTO @t
        SELECT target_code, target_kind, field_code, label, target_table, column_name, class_name, characteristic_name, change_action, data_type,
               max_length, decimals, unit, list_source, domain_name, domain_parent_code, class_type_code, resolved_class, routing_class, current_value,
               is_admin_only, is_atlas_only, is_ambiguous, is_shadowed, display_order
        FROM app.fn_request_targets(@eq, @h);
        INSERT INTO @cls (class_name) SELECT DISTINCT c.equip_class FROM app.vw_gold_equipment_class AS c WHERE c.atlas_equipment_id = @h AND c.equip_class IS NOT NULL;
        SELECT @prim = p.primary_class FROM app.vw_primary_class AS p WHERE p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = @h;
        SELECT TOP (1) @c1 = t.target_code, @c1_field = t.field_code, @c1_tab = t.target_table, @c1_col = t.column_name, @c1_len = t.max_length,
               @c1_cur = t.current_value, @c1_label = t.label, @c1_rcls = t.routing_class
        FROM @t AS t
        WHERE t.target_kind = N'F' AND t.change_action = N'SET' AND t.data_type = N'TEXT' AND t.list_source = N'NONE'
          AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.is_shadowed = 0 AND ISNULL(t.max_length, 400) >= 10
        ORDER BY t.display_order, t.target_code;
        SELECT TOP (1) @acls = c.class_name FROM @cls AS c ORDER BY c.class_name;
        SELECT TOP (1) @rcode = t.target_code FROM @t AS t WHERE t.target_kind = N'R' AND t.class_name = @acls;
        SELECT TOP (1) @kcls = t.class_name FROM @t AS t WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL ORDER BY t.class_name;
        SELECT TOP (1) @kcls2 = t.class_name FROM @t AS t WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL AND t.class_name <> @kcls ORDER BY t.class_name;
        SELECT @n = COUNT(*) FROM @t;
        SELECT @n2 = COUNT(*) FROM @cls;
        SET @txt = (SELECT STRING_AGG(CAST(x.target_kind + N' ' + CAST(x.n AS nvarchar(12)) AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY x.target_kind)
                    FROM (SELECT target_kind, COUNT(*) AS n FROM @t GROUP BY target_kind) AS x);
        PRINT 'INFO the heater offers ' + CAST(@n AS varchar(12)) + ' targets (' + ISNULL(@txt, N'none') + '); assigned classes: '
              + CAST(@n2 AS varchar(12)) + '; active field-map rows: ' + CAST(@fmap_rows AS varchar(12));

        /* ---- T1 the list of one heater ------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        IF EXISTS (SELECT 1 FROM @t WHERE column_name = N'functional_location' OR target_code = N'F:FUNCTIONAL_LOCATION')
            SET @txt += N' the functional location is offered (F-03);';
        IF EXISTS (SELECT 1 FROM @t WHERE LEFT(column_name, 1) = N'_' OR column_name IN (N'primary_equip_class', N'primary_floc_class'))
            SET @txt += N' a technical or primary-class column is offered;';
        SELECT @n = COUNT(*) FROM @t WHERE is_shadowed = 1 AND (field_code IS NULL OR target_kind = N'F');
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' shadowed row(s) without the catalogued field;';
        SELECT @n = COUNT(*) FROM @t AS t
        WHERE t.target_kind = N'C' AND t.class_name IS NOT NULL
          AND (   NOT EXISTS (SELECT 1 FROM @cls AS c WHERE c.class_name = t.class_name)
               OR NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                              WHERE d.class_type = N'002' AND d.class = t.class_name AND d.characteristic = t.characteristic_name AND ISNULL(d.is_currently_valid, 1) = 1
                                AND t.data_type = CASE WHEN d.char_data_type = N'NUM' THEN N'DECIMAL' WHEN d.char_data_type = N'DATE' THEN N'DATE'
                                                       WHEN d.has_value_list = 1 THEN N'CODE' ELSE N'TEXT' END));
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' C:<class>:<char> row(s) not of an assigned class or not with the SAP data type;';
        IF @prim IS NOT NULL AND EXISTS (SELECT 1 FROM @t WHERE routing_class IS NULL)
            SET @txt += N' a target has no routing class;';
        SELECT @n = COUNT(*) FROM @t AS t
        WHERE t.target_kind = N'K'
          AND (   EXISTS (SELECT 1 FROM @cls AS c WHERE c.class_name = t.class_name)
               OR NOT EXISTS (SELECT 1 FROM app.vw_ref_class AS d WHERE d.class_type = N'002' AND d.class = t.class_name));
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' K row(s) for an assigned class or not of class type 002;';
        IF @fmap_rows = 0 AND EXISTS (SELECT 1 FROM @t WHERE target_kind = N'H')
            SET @txt += N' H targets offered although his field map has no active rows;';
        IF @fmap_rows > 0 AND EXISTS (SELECT 1 FROM @t AS t WHERE t.target_kind = N'H'
                                      AND NOT EXISTS (SELECT 1 FROM app.vw_cfg_evolve_field_map AS f WHERE f.entity_type = N'EQUIPMENT' AND (f.source_table = N'equipment' OR f.source_table LIKE N'%.equipment')
                                                      AND f.source_column = t.column_name AND f.is_active = 1 AND f.is_key = 0))
            SET @txt += N' an H row is not an active, non-key column of his field map;';
        -- V4-5 (D-153): his map names the table with its schema (gold.equipment); once it has active rows, H targets must exist
        IF @fmap_rows > 0 AND NOT EXISTS (SELECT 1 FROM @t WHERE target_kind = N'H')
            SET @txt += N' his field map has active rows but no H target is offered (source_table not matched?);';
        SELECT @n = COUNT(*)
        FROM @t AS t
        JOIN app.field_catalog AS fc ON fc.field_code = t.field_code
        OUTER APPLY (SELECT COUNT(DISTINCT d.class) AS n FROM app.vw_ref_class_characteristic_def AS d JOIN @cls AS c ON c.class_name = d.class
                     WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1 AND d.characteristic = t.characteristic_name) AS dn
        WHERE t.target_kind = N'F' AND t.target_table = N'equipment_characteristic'
          AND (   (fc.class_rule = N'ANY_ASSIGNED'
                   AND (   t.is_ambiguous <> CASE WHEN dn.n >= 2 THEN 1 ELSE 0 END
                        OR (dn.n = 1 AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d2
                                                     WHERE d2.class_type = N'002' AND d2.class = t.resolved_class AND d2.characteristic = t.characteristic_name))))
               OR (fc.class_rule = N'ATLAS_ONLY' AND (t.is_atlas_only <> 1 OR ISNULL(t.resolved_class, N'~') <> ISNULL(@prim, N'~'))));
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' F characteristic row(s) resolve otherwise than the catalogue says;';
        -- APP-7a: an ATLAS attribute (class rule ATTRIBUTE) names no class, resolves none, and shows app.vw_equipment_attribute's value
        SELECT @n = COUNT(*)
        FROM @t AS t
        JOIN app.field_catalog AS fc ON fc.field_code = t.field_code AND fc.class_rule = N'ATTRIBUTE'
        LEFT JOIN app.vw_equipment_attribute AS a ON a.atlas_equipment_id = @h AND a.attribute_code = fc.characteristic_name
        WHERE t.target_kind = N'F'
          AND (t.class_name IS NOT NULL OR t.resolved_class IS NOT NULL OR ISNULL(t.characteristic_name, N'') <> fc.characteristic_name
               OR ISNULL(t.current_value, N'~') <> ISNULL(CAST(a.attribute_value AS nvarchar(400)), N'~'));
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' ATTRIBUTE row(s) name a class or do not show the attribute''s value;';
        IF EXISTS (SELECT 1 FROM @t AS t JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = @h
                   WHERE t.target_code = N'F:MANUFACTURER' AND ISNULL(t.current_value, N'~') <> ISNULL(CAST(e.manufacturer AS nvarchar(400)), N'~'))
            SET @txt += N' F:MANUFACTURER does not show gold''s value;';
        IF @txt = N'' PRINT 'OK   T1 the list of one heater agrees with his tables: no functional location or technical column, shadowing, characteristics, routing class, K and H rows, resolution';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T1' + @txt; END

        /* ---- T11 R: target list (new, D-75) ------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT @n = COUNT(*) FROM @cls AS c WHERE (SELECT COUNT(*) FROM @t AS t WHERE t.target_kind = N'R' AND t.class_name = c.class_name) <> 1;
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' assigned class(es) without exactly one R: row;';
        SELECT @n = COUNT(*) FROM @t AS t
        WHERE t.target_kind = N'R'
          AND (   NOT EXISTS (SELECT 1 FROM @cls AS c WHERE c.class_name = t.class_name)
               OR t.target_code <> N'R:' + t.class_name OR t.change_action <> N'REPLACE_CLASS' OR t.data_type <> N'CLASS' OR t.list_source <> N'CLASS'
               OR t.target_table <> N'equipment_class' OR ISNULL(t.current_value, N'~') <> t.class_name OR t.column_name IS NOT NULL
               OR t.characteristic_name IS NOT NULL OR t.is_shadowed <> 0 OR t.is_ambiguous <> 0);
        IF @n > 0 SET @txt += N' ' + CAST(@n AS nvarchar(5)) + N' R: row(s) of the wrong shape or for an unassigned class;';
        IF @txt = N'' PRINT 'OK   T11 R: target list: one R:<class> row per assigned class (REPLACE_CLASS, CLASS list, current value = the class)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T11 R: target list' + @txt; END

        /* ---- T2 admin-only ---------------------------------------------------------------------------------------- */
        SET @checks += 1;
        SELECT @n = COUNT(*)
        FROM @t AS t
        CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM app.app_setting AS s CROSS APPLY STRING_SPLIT(s.setting_value, N',') AS a
                                              WHERE s.setting_key = N'ADMIN_ONLY_TARGETS'
                                                AND (   LTRIM(RTRIM(a.value)) = t.target_table + N'.' + ISNULL(t.column_name, N'')
                                                     OR LTRIM(RTRIM(a.value)) = t.change_action AND t.change_action IN (N'ADD_CLASS', N'REPLACE_CLASS')))
                                 THEN 1 ELSE 0 END AS want) AS x
        WHERE t.is_admin_only <> x.want;
        SELECT @n2 = COUNT(*) FROM @t WHERE is_admin_only = 1;
        IF @n = 0 PRINT 'OK   T2 admin-only flags follow ADMIN_ONLY_TARGETS (' + CAST(@n2 AS varchar(12)) + ' admin-only rows; REPLACE_CLASS token '
                        + CASE WHEN @has_rc_token = 1 THEN 'present' ELSE 'absent' END + ')';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T2 ' + CAST(@n AS varchar(12)) + ' row(s) whose admin-only flag does not follow ADMIN_ONLY_TARGETS'; END

        /* ---- T3 ambiguous class ----------------------------------------------------------------------------------- */
        SET @checks += 1;
        IF @e3 IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP T3 no equipment of the seed has two assigned classes that define the same characteristic';
        END
        ELSE
        BEGIN
            SET @code = N'C:*:' + @amb_char;
            SELECT @n = COUNT(*) FROM app.fn_request_targets(@eq, @e3) AS t
            WHERE t.target_kind = N'C' AND t.class_name IS NOT NULL AND t.characteristic_name = @amb_char AND t.is_ambiguous = 0;
            IF EXISTS (SELECT 1 FROM app.fn_request_targets(@eq, @e3) AS t WHERE t.target_code = @code AND t.is_ambiguous = 1 AND t.resolved_class IS NULL)
               AND @n >= 2
                PRINT 'OK   T3 a characteristic two assigned classes define: C:* is ambiguous, the ' + CAST(@n AS varchar(5)) + ' class-named codes are not';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL T3 ambiguous characteristic rows wrong (' + CAST(@n AS varchar(5)) + ' class-named codes)'; END
        END

        /* ---- T4 domains ----------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N''; SET @n = 0;
        IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:OBJECT_TYPE')
        BEGIN
            SET @n += 1;
            IF NOT EXISTS (SELECT 1 FROM @t AS t JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = @h
                           WHERE t.target_code = N'F:OBJECT_TYPE' AND t.list_source = N'DOMAIN' AND t.domain_name = N'OBJECT_TYPE'
                             AND t.domain_parent_code = ISNULL(CAST(e.category_code AS nvarchar(40)), N'')
                             AND ISNULL(t.current_value, N'~') = ISNULL(CAST(e.object_type AS nvarchar(400)), N'~'))
                SET @txt += N' F:OBJECT_TYPE is not the OBJECT_TYPE list under the heater''s category with gold''s value;';
        END
        IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:EQUIPMENT_USER_STATUS')
        BEGIN
            SET @n += 1;
            IF NOT EXISTS (SELECT 1 FROM @t AS t JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = @h
                           WHERE t.target_code = N'F:EQUIPMENT_USER_STATUS' AND t.list_source = N'DOMAIN' AND t.domain_name = N'EQUIPMENT_USER_STATUS'
                             AND t.domain_parent_code IS NULL AND ISNULL(t.current_value, N'~') = ISNULL(CAST(e.user_status_primary AS nvarchar(400)), N'~'))
                SET @txt += N' F:EQUIPMENT_USER_STATUS is not its domain list with gold''s value;';
        END
        IF @n = 0 BEGIN SET @skips += 1; PRINT 'SKIP T4 the heater offers neither F:OBJECT_TYPE nor F:EQUIPMENT_USER_STATUS'; END
        ELSE IF @txt = N'' PRINT 'OK   T4 domain lists (' + CAST(@n AS varchar(5)) + ' of 2 offered): object type under the category, user status from its domain, gold''s values';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T4' + @txt; END

        /* ---- T5 fn_value_check ---------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @vc TABLE (k nvarchar(40) PRIMARY KEY, want_ok bit, problem nvarchar(400));
        INSERT INTO @vc SELECT N'text ok', 1, v.problem FROM app.fn_value_check(@eq, @h, @c1_field, @c1_tab, @c1_col, NULL, NULL, N'SET', N'SYN-T5') AS v;
        INSERT INTO @vc SELECT N'text blank', 0, v.problem FROM app.fn_value_check(@eq, @h, @c1_field, @c1_tab, @c1_col, NULL, NULL, N'SET', N'  ') AS v;
        IF @c1_len IS NOT NULL
            INSERT INTO @vc SELECT N'text too long', 0, v.problem FROM app.fn_value_check(@eq, @h, @c1_field, @c1_tab, @c1_col, NULL, NULL, N'SET', REPLICATE(N'M', @c1_len + 1)) AS v;
        -- domain
        SET @r_code = NULL;
        DECLARE @r_dom nvarchar(40), @r_par nvarchar(40);
        SELECT TOP (1) @r_code = t.target_code, @r_field = t.field_code, @r_tab = t.target_table, @r_col = t.column_name, @r_cur = t.current_value,
               @r_dom = t.domain_name, @r_par = t.domain_parent_code
        FROM @t AS t WHERE t.list_source = N'DOMAIN' AND t.target_kind = N'F' ORDER BY t.display_order;
        IF @r_code IS NOT NULL
        BEGIN
            SET @r_val = NULL;
            SELECT TOP (1) @r_val = CAST(d.code AS nvarchar(400)) FROM app.vw_ref_domain_value AS d
            WHERE d.domain = @r_dom AND d.parent_code = ISNULL(@r_par, N'') AND d.is_active = 1 AND d.allowed_in_template = 1 ORDER BY d.code;
            IF @r_val IS NOT NULL
                INSERT INTO @vc SELECT N'domain ok', 1, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, NULL, NULL, N'SET', @r_val) AS v;
            INSERT INTO @vc SELECT N'domain not a code', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, NULL, NULL, N'SET', N'ZZQ9') AS v;
            SET @r_val = NULL;
            SELECT TOP (1) @r_val = CAST(d.code AS nvarchar(400)) FROM app.vw_ref_domain_value AS d
            WHERE d.domain = @r_dom AND d.parent_code = ISNULL(@r_par, N'') AND (d.is_active = 0 OR d.allowed_in_template = 0)
              AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d2 WHERE d2.domain = d.domain AND d2.parent_code = d.parent_code
                              AND d2.is_active = 1 AND d2.allowed_in_template = 1 AND d2.code COLLATE Latin1_General_BIN2 = d.code COLLATE Latin1_General_BIN2)
            ORDER BY d.code;
            IF @r_val IS NOT NULL
                INSERT INTO @vc SELECT N'domain not settable', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, NULL, NULL, N'SET', @r_val) AS v;
        END
        -- value list of a characteristic
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_field = t.field_code, @r_tab = t.target_table, @r_col = t.column_name, @r_cls = t.class_name,
               @r_chr = t.characteristic_name, @r_ctype = t.class_type_code, @r_res = t.resolved_class
        FROM @t AS t
        WHERE t.list_source = N'CLASS_CHARACTERISTIC' AND t.change_action = N'SET' AND t.is_ambiguous = 0 AND t.resolved_class IS NOT NULL
        ORDER BY CASE t.target_kind WHEN N'F' THEN 0 ELSE 1 END, t.display_order, t.target_code;
        IF @r_code IS NOT NULL
        BEGIN
            SET @r_val = NULL;
            SELECT TOP (1) @r_val = CAST(v.characteristic_value AS nvarchar(400)) FROM app.vw_ref_class_characteristic_value AS v
            WHERE v.class_type = @r_ctype AND v.class = @r_res AND v.characteristic = @r_chr ORDER BY v.characteristic_value;
            IF @r_val IS NOT NULL
            BEGIN
                INSERT INTO @vc SELECT N'list ok', 1, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', @r_val) AS v;
                IF LOWER(@r_val) COLLATE Latin1_General_BIN2 <> @r_val COLLATE Latin1_General_BIN2
                   AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_value AS v WHERE v.class_type = @r_ctype AND v.class = @r_res AND v.characteristic = @r_chr
                                   AND v.characteristic_value COLLATE Latin1_General_BIN2 = LOWER(@r_val) COLLATE Latin1_General_BIN2)
                    INSERT INTO @vc SELECT N'list other case', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', LOWER(@r_val)) AS v;
            END
            INSERT INTO @vc SELECT N'list not in list', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', N'SYN NOT IN LIST') AS v;
        END
        -- number
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_field = t.field_code, @r_tab = t.target_table, @r_col = t.column_name, @r_cls = t.class_name,
               @r_chr = t.characteristic_name, @r_dec = t.decimals
        FROM @t AS t WHERE t.data_type = N'DECIMAL' AND t.change_action = N'SET' AND t.is_ambiguous = 0
        ORDER BY CASE t.target_kind WHEN N'F' THEN 0 ELSE 1 END, t.display_order, t.target_code;
        IF @r_code IS NOT NULL
        BEGIN
            SET @r_val = N'1.' + REPLICATE(N'1', ISNULL(@r_dec, 4) + 1);
            INSERT INTO @vc SELECT N'number ok', 1, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', N'1') AS v;
            INSERT INTO @vc SELECT N'number text', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', N'12,5') AS v;
            INSERT INTO @vc SELECT N'number decimals', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', @r_val) AS v;
        END
        -- date
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_field = t.field_code, @r_tab = t.target_table, @r_col = t.column_name, @r_cls = t.class_name,
               @r_chr = t.characteristic_name, @r_len = t.max_length
        FROM @t AS t WHERE t.data_type = N'DATE' AND t.change_action = N'SET' AND t.is_ambiguous = 0
        ORDER BY CASE t.target_kind WHEN N'F' THEN 0 ELSE 1 END, t.display_order, t.target_code;
        IF @r_code IS NOT NULL
        BEGIN
            IF ISNULL(@r_len, 400) >= 10
                INSERT INTO @vc SELECT N'date ok', 1, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', N'2020-01-31') AS v;
            ELSE PRINT 'INFO T5 a DATE target has a length under 10, so no yyyy-mm-dd value can pass it (the date case is not tested)';
            INSERT INTO @vc SELECT N'date bad', 0, v.problem FROM app.fn_value_check(@eq, @h, @r_field, @r_tab, @r_col, @r_cls, @r_chr, N'SET', N'31/01/2020') AS v;
        END
        -- class additions (raw K rows) and R: replacement (new)
        IF @kcls IS NOT NULL
        BEGIN
            INSERT INTO @vc SELECT N'class add ok', 1, v.problem FROM app.fn_value_check(@eq, @h, NULL, N'equipment_class', NULL, @kcls, NULL, N'ADD_CLASS', @kcls) AS v;
            INSERT INTO @vc SELECT N'R: replace ok', 1, v.problem FROM app.fn_value_check(@eq, @h, NULL, N'equipment_class', NULL, @acls, NULL, N'REPLACE_CLASS', @kcls) AS v;
        END
        INSERT INTO @vc SELECT N'class add assigned', 0, v.problem FROM app.fn_value_check(@eq, @h, NULL, N'equipment_class', NULL, @acls, NULL, N'ADD_CLASS', @acls) AS v;
        INSERT INTO @vc SELECT N'R: replace by assigned', 0, v.problem FROM app.fn_value_check(@eq, @h, NULL, N'equipment_class', NULL, @acls, NULL, N'REPLACE_CLASS', @acls) AS v;
        INSERT INTO @vc SELECT N'R: replace by no class', 0, v.problem FROM app.fn_value_check(@eq, @h, NULL, N'equipment_class', NULL, @acls, NULL, N'REPLACE_CLASS', N'SYN_NO_CLASS') AS v;
        IF EXISTS (SELECT 1 FROM @t WHERE target_code = N'F:EQUIP_CLASS')
        BEGIN
            INSERT INTO @vc SELECT N'class add unknown', 0, v.problem FROM app.fn_value_check(@eq, @h, N'EQUIP_CLASS', N'equipment_class', NULL, N'SYN_NO_CLASS', NULL, N'ADD_CLASS', N'SYN_NO_CLASS') AS v;
            INSERT INTO @vc SELECT N'class add F assigned', 0, v.problem FROM app.fn_value_check(@eq, @h, N'EQUIP_CLASS', N'equipment_class', NULL, @acls, NULL, N'ADD_CLASS', @acls) AS v;
        END
        IF @e3 IS NOT NULL
            INSERT INTO @vc SELECT N'ambiguous', 0, v.problem FROM app.fn_value_check(@eq, @e3, NULL, N'equipment_characteristic', NULL, NULL, @amb_char, N'SET', N'5') AS v;
        SELECT @n = COUNT(*) FROM @vc;
        SELECT @txt = ISNULL(STRING_AGG(CAST(k AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY k), N'')
        FROM @vc WHERE (want_ok = 1 AND problem IS NOT NULL) OR (want_ok = 0 AND problem IS NULL);
        IF @txt = N'' PRINT 'OK   T5 fn_value_check: ' + CAST(@n AS varchar(5)) + ' cases (text, length, blank, domain, value list, number, date, class additions, R: replacement, ambiguous, as the seed offers them)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T5 wrong answer for: ' + LEFT(@txt, 1500); END

        /* ---- T6 create refusals ------------------------------------------------------------------------------------------ */
        SET @checks += 1; SET @txt = N'';
        DECLARE @cases TABLE (seq int PRIMARY KEY, who nvarchar(256), aid int, code nvarchar(200), val nvarchar(400), expect int);
        DECLARE @missing int = (SELECT ISNULL(MAX(e.atlas_equipment_id), 0) + 1 FROM app.vw_gold_equipment AS e);
        DECLARE @c_unass nvarchar(200) = NULL, @c_admin nvarchar(200) = NULL, @bad_list nvarchar(200) = NULL, @num_code nvarchar(200) = NULL, @num_val nvarchar(400) = NULL;
        SELECT TOP (1) @c_unass = N'C:' + d.class + N':' + d.characteristic
        FROM app.vw_ref_class_characteristic_def AS d
        WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1 AND d.class = @kcls ORDER BY d.characteristic;
        SET @c_unass = ISNULL(@c_unass, N'C:SYN_NO_CLASS:SYN_NO_CHAR');
        SELECT TOP (1) @c_admin = t.target_code FROM @t AS t WHERE t.is_admin_only = 1 AND t.is_ambiguous = 0 ORDER BY t.display_order, t.target_code;
        SELECT TOP (1) @bad_list = t.target_code FROM @t AS t WHERE t.target_kind = N'F' AND t.list_source IN (N'DOMAIN', N'CLASS_CHARACTERISTIC')
                                                              AND t.is_admin_only = 0 AND t.is_ambiguous = 0 AND t.change_action = N'SET' ORDER BY t.display_order;
        SELECT TOP (1) @num_code = t.target_code, @num_val = N'0' + t.current_value
        FROM @t AS t
        WHERE t.data_type = N'DECIMAL' AND t.change_action = N'SET' AND t.is_ambiguous = 0 AND t.is_admin_only = 0
          AND TRY_CONVERT(decimal(38, 10), t.current_value) IS NOT NULL AND LEFT(LTRIM(t.current_value), 1) <> N'-'
          AND LEN(t.current_value) + 1 <= ISNULL(t.max_length, 400) AND t.current_value NOT LIKE N'%[^0-9.]%'
          AND (CHARINDEX(N'.', t.current_value) = 0 OR LEN(t.current_value) - CHARINDEX(N'.', t.current_value) <= ISNULL(t.decimals, 4))
        ORDER BY t.display_order, t.target_code;
        INSERT INTO @cases VALUES
            (1,  @u_req, @h, N'F:FUNCTIONAL_LOCATION',            N'SYN-T6', 50119),
            (2,  @u_req, @h, N'H:equipment.functional_location',  N'SYN-T6', 50119),
            (3,  @u_req, @h, @c_unass,                            N'SYN-T6', 50118),
            (6,  @u_req, @h, N'X:anything',                       N'1',      50110),
            (7,  @u_req, @h, N'F:NO_SUCH_FIELD',                  N'1',      50110),
            (8,  @u_req, @h, N'F:FLOC_CLASS',                     N'SYN-T6', 50112),
            (9,  @u_req, @h, @c1,                                 NULL,      50124),
            (13, @u_req, @missing, @c1,                           N'SYN-T6', 50115);
        IF @e3 IS NOT NULL INSERT INTO @cases VALUES (4, @u_req, @e3, N'C:*:' + @amb_char, N'5', 50117);
        IF @c_admin IS NOT NULL INSERT INTO @cases VALUES (5, @u_req, @h, @c_admin, N'SYN-T6', 50113);
        IF NULLIF(LTRIM(RTRIM(@c1_cur)), N'') IS NOT NULL
        BEGIN
            INSERT INTO @cases VALUES (11, @u_req, @h, @c1, @c1_cur, 50120);
            -- a different letter case is a real change: created, then withdrawn so it does not block later cases
            IF LOWER(@c1_cur) COLLATE Latin1_General_BIN2 <> @c1_cur COLLATE Latin1_General_BIN2
                INSERT INTO @cases VALUES (10, @u_req, @h, @c1, LOWER(@c1_cur), 0);
        END
        IF @bad_list IS NOT NULL INSERT INTO @cases VALUES (12, @u_req, @h, @bad_list, N'ZZQ9', 50121);
        IF @num_code IS NOT NULL INSERT INTO @cases VALUES (14, @u_req, @h, @num_code, @num_val, 50120);
        DECLARE @i int = 0, @who nvarchar(256), @caid int, @expect int, @done int = 0;
        WHILE EXISTS (SELECT 1 FROM @cases WHERE seq > @i)
        BEGIN
            SELECT TOP (1) @i = seq, @who = who, @caid = aid, @code = code, @nv = val, @expect = expect FROM @cases WHERE seq > @i ORDER BY seq;
            SELECT @err = 0, @id = NULL;
            BEGIN TRY
                EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @caid, @target_code = @code,
                     @new_value = @nv, @reason = @why, @requested_by = @who, @emit_result = @zero,
                     @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                     @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            END TRY
            BEGIN CATCH
                SET @err = ERROR_NUMBER();
            END CATCH;
            SET @done += 1;
            IF @err <> @expect SET @txt += N' case ' + CAST(@i AS nvarchar(3)) + N' gave ' + CAST(@err AS nvarchar(12)) + N', expected ' + CAST(@expect AS nvarchar(12)) + N';';
            IF @expect = 0 AND @id IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
                EXEC app.usp_request_cancel @request_id = @id, @actor_email = @who, @comment = @cancel_cmt, @emit_result = @zero;
            END
        END
        -- an admin may request an admin-only target (free text if there is one, else a class to add)
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_val = CASE WHEN t.target_kind = N'K' THEN t.class_name ELSE N'SYN-T6' END
        FROM @t AS t
        WHERE t.is_admin_only = 1
          AND (   (t.change_action = N'SET' AND t.list_source = N'NONE' AND t.data_type IN (N'TEXT', N'CODE') AND ISNULL(t.max_length, 400) >= 6)
               OR (t.target_kind = N'K' AND t.class_name IS NOT NULL))
        ORDER BY CASE WHEN t.target_kind = N'K' THEN 1 ELSE 0 END, t.display_order, t.target_code;
        IF @r_code IS NOT NULL
        BEGIN
            SELECT @err = 0, @id = NULL, @out = NULL;
            BEGIN TRY
                EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @r_code,
                     @new_value = @r_val, @reason = @why, @requested_by = @u_admin, @emit_result = @zero,
                     @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT, @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            END TRY
            BEGIN CATCH
                SET @err = ERROR_NUMBER();
            END CATCH;
            IF @err <> 0 OR ISNULL(@out, N'') <> N'CREATED' SET @txt += N' the admin could not request an admin-only target (' + CAST(@err AS nvarchar(12)) + N');';
            IF @id IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
                EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_admin, @comment = @cancel_cmt, @emit_result = @zero;
            END
        END
        IF @txt = N'' PRINT 'OK   T6 create refuses as expected in ' + CAST(@done AS varchar(5)) + ' cases (50119 x2, 50118, 50117, 50113, 50110 x2, 50112, 50124, 50120, 50121, 50115'
                            + ' as the seed offers them); a different letter case is created; an admin may request an admin-only target';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T6' + LEFT(@txt, 1500); END

        /* ---- T12 R: target create (new, D-75) ------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF @rcode IS NULL OR @kcls IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP T12 R: target create: the heater has no R: row (T11 says why) or its class type has no unassigned class';
        END
        ELSE
        BEGIN
            -- a non-admin: refused while ADMIN_ONLY_TARGETS holds REPLACE_CLASS, else created (and withdrawn)
            SELECT @err = 0, @id = NULL;
            BEGIN TRY
                EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @rcode, @new_value = @kcls,
                     @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                     @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @has_rc_token = 1 AND @err <> 50113 SET @txt += N' a non-admin''s replacement gave ' + CAST(@err AS nvarchar(12)) + N' (expected 50113);';
            IF @has_rc_token = 0 AND @err <> 0 SET @txt += N' a non-admin''s replacement gave ' + CAST(@err AS nvarchar(12)) + N' (no REPLACE_CLASS token: expected created);';
            IF @id IS NOT NULL
            BEGIN
                IF NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
                EXEC app.usp_request_cancel @request_id = @id, @actor_email = @u_req, @comment = @cancel_cmt, @emit_result = @zero;
            END
            -- an admin: an assigned class or a non-class as the new value is refused
            SET @err = 0;
            BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @rcode, @new_value = @acls, @reason = @why, @requested_by = @u_admin, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err <> 50121 SET @txt += N' an assigned class as the new class gave ' + CAST(@err AS nvarchar(12)) + N';';
            SET @nv = N'SYN_NO_CLASS'; SET @err = 0;
            BEGIN TRY EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @rcode, @new_value = @nv, @reason = @why, @requested_by = @u_admin, @emit_result = @zero; END TRY
            BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
            IF @err <> 50121 SET @txt += N' a non-class as the new class gave ' + CAST(@err AS nvarchar(12)) + N';';
            -- an admin replaces the class: the stored row
            SET @id = NULL;
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @rcode, @new_value = @kcls,
                 @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
            IF ISNULL(@out, N'') <> N'CREATED' SET @txt += N' the admin''s replacement gave ' + ISNULL(@out, N'NULL') + N';';
            IF NOT EXISTS (SELECT 1 FROM app.change_request
                           WHERE request_id = @id AND target_table = N'equipment_class' AND change_action = N'REPLACE_CLASS' AND column_name IS NULL
                             AND characteristic_name IS NULL AND field_code IS NULL AND request_status = N'PENDING_RESPONSIBLE'
                             AND old_value COLLATE Latin1_General_BIN2 = @acls COLLATE Latin1_General_BIN2
                             AND class_name COLLATE Latin1_General_BIN2 = @kcls COLLATE Latin1_General_BIN2
                             AND new_value COLLATE Latin1_General_BIN2 = @kcls COLLATE Latin1_General_BIN2
                             AND class_code COLLATE Latin1_General_BIN2 = @kcls COLLATE Latin1_General_BIN2
                             AND target_key = N'equipment_class|~' + @acls)
                SET @txt += N' the replacement is not stored as old = the class, class = value = class_code = the new class, key equipment_class|~<class>;';
            DELETE FROM @chk;
            INSERT INTO @chk EXEC app.usp_request_checks @request_id = @id, @actor_email = @u_admin;
            IF NOT EXISTS (SELECT 1 FROM @chk WHERE check_code = N'OLD_VALUE_CURRENT' AND check_status = N'PASS')
                SET @txt += N' check 2 is not PASS;';
            IF @kcls2 IS NOT NULL
            BEGIN
                EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @rcode, @new_value = @kcls2,
                     @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id2 OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                     @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
                IF ISNULL(@out, N'') <> N'BLOCKED_INCOMPATIBLE' OR @id2 <> @id SET @txt += N' a second replacement of the same class gave ' + ISNULL(@out, N'NULL') + N';';
            END
            ELSE PRINT 'INFO T12 one unassigned class only: the conflict of two replacements is not tested';
            IF @txt = N'' PRINT 'OK   T12 R: target create: non-admin ' + CASE WHEN @has_rc_token = 1 THEN 'refused (50113)' ELSE 'allowed (no token)' END
                                + '; assigned or non-class value 50121; stored as old = class, class = value = new class, key |~; check 2 PASS'
                                + CASE WHEN @kcls2 IS NOT NULL THEN '; a second replacement BLOCKED_INCOMPATIBLE' ELSE '' END;
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL T12 R: target create' + @txt; END
        END

        /* ---- T7 the stored target ---------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N''; SET @n = 1;
        SET @nv = N'SYN-T7';
        EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @c1, @new_value = @nv,
             @reason = @why, @requested_by = @u_req, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
             @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
        IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
        DECLARE @t7 bigint = @id;
        IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = r.atlas_entity_id
                       WHERE r.request_id = @id AND r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = @h
                         AND r.target_table = @c1_tab AND ISNULL(r.column_name, N'') = ISNULL(@c1_col, N'') AND r.class_name IS NULL AND r.characteristic_name IS NULL
                         AND r.change_action = N'SET' AND ISNULL(r.field_code, N'~') = ISNULL(@c1_field, N'~')
                         AND ISNULL(r.old_value, N'~') = ISNULL(@c1_cur, N'~') AND r.new_value = N'SYN-T7'
                         AND ISNULL(r.class_code, N'~') = ISNULL(@c1_rcls, N'~') AND r.target_key = @c1_tab + N'|' + ISNULL(@c1_col, N'') + N'|'
                         AND ISNULL(r.equipment_number, -1) = ISNULL(e.equipment_number, -1)
                         AND ISNULL(r.functional_location, N'~') = ISNULL(e.functional_location, N'~')
                         AND r.profit_center_name = e.profit_center_name AND r.request_status = N'PENDING_RESPONSIBLE' AND r.target_label = @c1_label)
            SET @txt += N' a catalogued header field stored wrongly;';
        -- a raw K code (a catalogued field shadows it when F:EQUIP_CLASS is offered): field code, class = value (H-05)
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_cls = t.class_name, @r_field = t.field_code
        FROM @t AS t WHERE t.target_kind = N'K' AND t.class_name IS NOT NULL
        ORDER BY t.is_shadowed DESC, CASE WHEN t.class_name = @kcls THEN 1 ELSE 0 END, t.class_name;
        IF @r_code IS NOT NULL
        BEGIN
            SET @n += 1; SET @id = NULL;
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @r_code, @new_value = @null_v,
                 @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
            IF NOT EXISTS (SELECT 1 FROM app.change_request
                           WHERE request_id = @id AND target_table = N'equipment_class' AND change_action = N'ADD_CLASS' AND old_value IS NULL
                             AND class_name = @r_cls AND new_value = @r_cls AND class_code = @r_cls AND target_key = N'equipment_class|+' + @r_cls
                             AND ISNULL(field_code, N'~') = ISNULL(@r_field, N'~'))
                SET @txt += N' a K code stored wrongly (class = value, the shadowing field code, H-05);';
        END
        -- a class-named characteristic
        SET @r_code = NULL;
        SELECT TOP (1) @r_code = t.target_code, @r_cls = t.class_name, @r_chr = t.characteristic_name, @r_field = t.field_code, @r_cur = t.current_value,
               @r_val = CASE WHEN t.data_type = N'TEXT' AND t.list_source = N'NONE' THEN N'SYN-T7'
                             WHEN t.data_type = N'DECIMAL' THEN CASE WHEN TRY_CONVERT(decimal(38, 10), t.current_value) = 1 THEN N'2' ELSE N'1' END END
        FROM @t AS t
        WHERE t.target_kind = N'C' AND t.class_name IS NOT NULL AND t.is_ambiguous = 0
          AND (   (t.data_type = N'TEXT' AND t.list_source = N'NONE' AND ISNULL(t.max_length, 400) >= 6)
               OR (t.data_type = N'DECIMAL' AND ISNULL(t.max_length, 400) >= 1))
        ORDER BY t.is_shadowed, CASE WHEN t.data_type = N'TEXT' THEN 0 ELSE 1 END, t.display_order, t.target_code;
        IF @r_code IS NOT NULL
        BEGIN
            SET @n += 1; SET @id = NULL;
            EXEC app.usp_request_create @source_type = @manual, @entity_type = @eq, @atlas_entity_id = @h, @target_code = @r_code, @new_value = @r_val,
                 @reason = @why, @requested_by = @u_admin, @emit_result = @zero, @o_request_id = @id OUTPUT, @o_request_ref = @ref OUTPUT, @o_outcome = @out OUTPUT,
                 @o_responsible_group = @rgo OUTPUT, @o_accountable_group = @ago OUTPUT;
            IF @id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM @mine WHERE request_id = @id) INSERT INTO @mine VALUES (@id);
            IF NOT EXISTS (SELECT 1 FROM app.change_request
                           WHERE request_id = @id AND target_table = N'equipment_characteristic' AND class_name = @r_cls AND characteristic_name = @r_chr
                             AND column_name IS NULL AND ISNULL(field_code, N'~') = ISNULL(@r_field, N'~') AND ISNULL(old_value, N'~') = ISNULL(@r_cur, N'~')
                             AND class_code = @r_cls AND target_key = N'equipment_characteristic||' + @r_chr)
                SET @txt += N' a class-named characteristic stored wrongly;';
        END
        IF @txt = N'' PRINT 'OK   T7 created requests store the explicit target and key (' + CAST(@n AS varchar(5)) + ' of 3 kinds the heater offers: header field, K code, class-named characteristic)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T7' + @txt; END

        /* ---- T8 form options --------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @set1 tinyint = 1, @set2 tinyint = 2;
        INSERT INTO @fo1 EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = @h, @only_set = @set1;
        INSERT INTO @fo2 EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = @h, @only_set = @set2;
        IF EXISTS (SELECT 1 FROM @fo1 AS f JOIN @t AS t ON t.target_code = f.target_code WHERE t.is_shadowed = 1 OR t.is_ambiguous = 1)
           OR EXISTS (SELECT 1 FROM @fo1 WHERE column_name = N'functional_location')
            SET @txt += N' set 1 offers a shadowed or ambiguous row or the functional location;';
        IF EXISTS (SELECT 1 FROM @fo1 WHERE is_blocked <> is_admin_only OR (is_blocked = 1 AND blocked_reason IS NULL))
            SET @txt += N' admin-only rows are not exactly the blocked ones for a non-admin;';
        IF NOT EXISTS (SELECT 1 FROM @fo1 WHERE target_code = @c1 AND is_blocked = 0 AND ISNULL(current_value, N'~') = ISNULL(@c1_cur, N'~'))
            SET @txt += N' the plain text target is missing from set 1;';
        IF EXISTS (SELECT 1 FROM @fo1 WHERE target_code = N'F:EQUIPMENT_USER_STATUS')
        BEGIN
            SELECT @n = COUNT(*) FROM @fo2 WHERE target_code = N'F:EQUIPMENT_USER_STATUS';
            SELECT @n2 = COUNT(*) FROM app.vw_ref_domain_value AS d
            WHERE d.domain = N'EQUIPMENT_USER_STATUS' AND d.parent_code = N'' AND d.is_active = 1 AND d.allowed_in_template = 1;
            IF @n <> @n2 OR EXISTS (SELECT 1 FROM @fo2 AS f WHERE f.target_code = N'F:EQUIPMENT_USER_STATUS'
                                    AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d WHERE d.domain = N'EQUIPMENT_USER_STATUS' AND d.parent_code = N''
                                                    AND d.is_active = 1 AND d.allowed_in_template = 1 AND CAST(d.code AS nvarchar(70)) = f.value))
                SET @txt += N' user status values are not the allowed codes of the domain (' + CAST(@n AS nvarchar(5)) + N' of ' + CAST(@n2 AS nvarchar(5)) + N');';
        END
        IF EXISTS (SELECT 1 FROM @fo1 WHERE target_code = N'F:EQUIP_CLASS')
        BEGIN
            SELECT @n = COUNT(*) FROM @fo2 WHERE target_code = N'F:EQUIP_CLASS';
            SELECT @n2 = COUNT(*) FROM @t WHERE target_kind = N'K';
            IF @n <> @n2 OR EXISTS (SELECT 1 FROM @fo2 AS f JOIN @cls AS c ON c.class_name = f.value WHERE f.target_code = N'F:EQUIP_CLASS')
                SET @txt += N' class values are not the unassigned classes (' + CAST(@n AS nvarchar(5)) + N' of ' + CAST(@n2 AS nvarchar(5)) + N');';
        END
        SET @err = 0;
        BEGIN TRY
            EXEC app.usp_request_form_options @actor_email = @u_req, @entity_type = @eq, @atlas_entity_id = @missing, @only_set = @set1;
        END TRY
        BEGIN CATCH
            SET @err = ERROR_NUMBER();
        END CATCH;
        IF @err <> 50332 SET @txt += N' unknown object gave ' + CAST(@err AS nvarchar(12)) + N', expected 50332;';
        IF @txt = N'' PRINT 'OK   T8 form options: no shadowed / ambiguous / functional-location row; admin-only blocked; drop-downs from the domain and the class list; 50332';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T8' + @txt; END

        /* ---- T13 R: target form options (new) ---------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF @rcode IS NULL
        BEGIN
            SET @skips += 1;
            PRINT 'SKIP T13 R: target form options: the heater has no R: row';
        END
        ELSE
        BEGIN
            SELECT @n = COUNT(*) FROM @fo2 WHERE target_code = @rcode;
            SELECT @n2 = COUNT(*) FROM @t WHERE target_kind = N'K';
            IF NOT EXISTS (SELECT 1 FROM @fo1 WHERE target_code = @rcode AND change_action = N'REPLACE_CLASS' AND list_source = N'CLASS')
                SET @txt += N' set 1 lacks the R: row;';
            IF @n <> @n2 OR EXISTS (SELECT 1 FROM @fo2 AS f JOIN @cls AS c ON c.class_name = f.value WHERE f.target_code = @rcode)
                SET @txt += N' set 2 for the R: row is not the unassigned classes (' + CAST(@n AS nvarchar(5)) + N' of ' + CAST(@n2 AS nvarchar(5)) + N');';
            IF @txt = N'' PRINT 'OK   T13 R: target form options: the R: row in set 1; set 2 lists the ' + CAST(@n AS varchar(5)) + ' unassigned classes, no assigned one';
            ELSE BEGIN SET @fails += 1; PRINT 'FAIL T13 R: target form options' + @txt; END
        END

        /* ---- T9 routing ----------------------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        DECLARE @pc nvarchar(40), @rg9 nvarchar(64), @ag9 nvarchar(64), @route9 int;
        SELECT @pc = r.profit_center_name, @rg9 = r.responsible_group, @ag9 = r.accountable_group, @route9 = r.route_id FROM app.change_request AS r WHERE r.request_id = @t7;
        DELETE FROM @route;
        INSERT INTO @route EXEC app.usp_route_resolve @entity_type = @eq, @request_action = @upd, @profit_center_name = @pc,
             @field_code = @c1_field, @class_code = @c1_rcls, @column_name = @c1_col;
        IF NOT EXISTS (SELECT 1 FROM @route AS r WHERE r.responsible_group = @rg9 AND r.accountable_group = @ag9 AND ISNULL(r.route_id, -1) = ISNULL(@route9, -1))
            SET @txt += N' the created request does not carry the route usp_route_resolve gives;';
        DELETE FROM @route;
        INSERT INTO @route EXEC app.usp_route_resolve @entity_type = @eq, @request_action = @upd, @profit_center_name = @pc, @field_code = @c1_field, @class_code = @c1_rcls;
        IF NOT EXISTS (SELECT 1 FROM @route AS r WHERE r.responsible_group = @rg9)
            SET @txt += N' the version-1 call of usp_route_resolve answers differently;';
        SELECT @n = COUNT(DISTINCT v.responsible_group) FROM app.vw_route_check AS v
        WHERE v.entity_type = N'EQUIPMENT' AND v.request_action = N'UPDATE' AND v.field_or_characteristic = N'*' AND v.class_scope = N'ANY' AND v.is_resolved = 1;
        PRINT 'INFO T9 the equipment wildcard route reaches ' + CAST(@n AS varchar(12)) + ' different responsible group(s) across the profit centres'
              + CASE WHEN @rg9 = N'UNROUTED' THEN '; the test heater is UNROUTED' ELSE '' END;
        IF @txt = N'' PRINT 'OK   T9 routing: the created request carries the route usp_route_resolve gives; the version-1 call answers the same';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL T9' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- T10 nothing left ---------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.change_request AS r JOIN @mine AS m ON m.request_id = r.request_id)
       AND NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email LIKE N'tt.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.principal_role_assignment WHERE principal_key LIKE N'tt.%@example.test')
       AND NOT EXISTS (SELECT 1 FROM app.change_request WHERE requested_by LIKE N'tt.%@example.test')
        PRINT 'OK   T10 the rollback left no test person or request behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL T10 rows of the test are still there after the rollback'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    -- the message is not printed: a refusal can quote a value of the seed (hard rule 3)
    PRINT 'FAIL t_request_targets stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' in ' + ISNULL(ERROR_PROCEDURE(), 'the test')
          + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ' (message withheld; everything was rolled back)';
END CATCH;

PRINT 't_request_targets RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END + ' (' + CAST(@checks - @fails AS varchar(12)) + ' of '
      + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@skips AS varchar(12)) + ' skipped)';
