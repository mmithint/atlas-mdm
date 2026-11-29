/* =====================================================================
   app.usp_new_record_form      APP-7b: what the new heater form needs to open (NEW-01, NEW-03 to NEW-05; D-85, D-113,
                                D-117)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   Input: @parent_atlas_floc_id (optional: the parent picked so far), @equip_class (optional: the class picked so far).
   Three result sets:
     1 the parent FLOC (no row when not given or unknown): atlas_floc_id, functional_location, description,
       profit_center_name, primary_floc_class, in_sap (functional_location_id present; only such a FLOC can be the parent)
     2 the fields (app.fn_new_record_fields) in display order, with prefill_value: from the parent FLOC (maintenance plant,
       planning plant, planner group, cost centre) and from the class defaults (category, object type, ref.class_header_default)
     3 the lists: list_kind CLASS (equipment classes, class type 002, currently valid) and, per domain the form uses,
       DOMAIN rows (domain_name, parent_code, code, label, sort_order); the user status only codes allowed_on_create
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_form
    @parent_atlas_floc_id int          = NULL,
    @equip_class          nvarchar(20) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cls nvarchar(20) = NULLIF(LTRIM(RTRIM(@equip_class)), N'');
    DECLARE @mplant nvarchar(4), @pplant nvarchar(4), @pgroup nvarchar(3), @cc bigint, @cat nvarchar(1), @otype nvarchar(10);

    SELECT f.atlas_floc_id,
           CAST(f.functional_location AS nvarchar(40))              AS functional_location,
           CAST(f.functional_location_description AS nvarchar(100)) AS description,
           CAST(f.profit_center_name AS nvarchar(40))               AS profit_center_name,
           CAST(f.primary_floc_class AS nvarchar(20))               AS primary_floc_class,
           CAST(CASE WHEN f.functional_location_id IS NOT NULL AND ISNULL(f.is_deleted, 0) = 0 THEN 1 ELSE 0 END AS bit) AS in_sap
    FROM app.vw_gold_floc AS f
    WHERE f.atlas_floc_id = @parent_atlas_floc_id;

    SELECT @mplant = f.maintenance_plant, @pplant = f.planning_plant, @pgroup = f.planner_group, @cc = f.cost_center
    FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @parent_atlas_floc_id;
    SELECT @cat = d.category_code, @otype = d.object_type FROM app.vw_ref_class_header_default AS d WHERE d.equip_class = @cls;

    SELECT fd.field_code, fd.section, fd.label, fd.data_type, fd.max_length, fd.decimals, fd.unit, fd.list_kind, fd.domain_name,
           fd.parent_field_code, fd.on_create_only, fd.is_required_submit, fd.is_required_final, fd.prefill_source, fd.required_source,
           CAST(CASE fd.column_name WHEN N'maintenance_plant' THEN @mplant WHEN N'planning_plant' THEN @pplant
                                    WHEN N'planner_group' THEN @pgroup WHEN N'cost_center' THEN CAST(@cc AS nvarchar(20))
                                    WHEN N'category_code' THEN @cat WHEN N'object_type' THEN @otype END AS nvarchar(400)) AS prefill_value,
           fd.display_order
    FROM app.fn_new_record_fields() AS fd
    ORDER BY fd.display_order, fd.field_code;

    SELECT x.list_kind, x.domain_name, x.parent_code, x.code, x.label, x.sort_order
    FROM (
        SELECT CAST(N'CLASS' AS nvarchar(10)) AS list_kind, CAST(NULL AS nvarchar(40)) AS domain_name, CAST(N'' AS nvarchar(40)) AS parent_code,
               CAST(k.class AS nvarchar(40)) AS code, CAST(ISNULL(k.class_description, k.class) AS nvarchar(100)) AS label, 0 AS sort_order
        FROM (SELECT d.class, MIN(d.class_description) AS class_description
              FROM app.vw_ref_class_characteristic_def AS d
              WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1
              GROUP BY d.class) AS k
        UNION ALL
        SELECT N'DOMAIN', CAST(d.domain AS nvarchar(40)), CAST(ISNULL(d.parent_code, N'') AS nvarchar(40)), CAST(d.code AS nvarchar(40)),
               CAST(ISNULL(d.description, d.code) AS nvarchar(100)), CAST(ISNULL(d.sort_order, 0) AS int)
        FROM app.vw_ref_domain_value AS d
        JOIN (SELECT DISTINCT f.domain_name, f.on_create_only FROM app.fn_new_record_fields() AS f WHERE f.list_kind = N'DOMAIN') AS u
          ON u.domain_name = d.domain
        WHERE d.is_active = 1 AND (u.on_create_only = 0 OR d.allowed_on_create = 1)
    ) AS x
    ORDER BY x.list_kind, x.domain_name, x.parent_code, x.sort_order, x.code;
END
