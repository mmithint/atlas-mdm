/* =====================================================================
   cutover_counts.sql        Read cutover counts (PLAN_3.0 step 2.2; decisions of 26 Nov in PLAN_3.0/08 section 4)
   AGGREGATES ONLY (hard rule 3): counts, class codes and our own object names; never a row of heater data.
   Run after cutover_1_objects (it reads the new first-level views). Reads only; changes nothing.
   Copy the Messages tab and the result grids back.

   K1 what is in schema dev now (for the dev clean-up step, D-92): objects by type; tables with their row counts
   K2 empty reference columns (DL-12): ref.class_characteristic_def rows with NULL char_data_type, is_currently_valid,
      has_value_list
   K3 heaters with each characteristic of handoff section 8 filled (DL-24): how many heaters have a class that defines it,
      and how many have a value
   K4 FLOC coordinates (DA-50, counted ourselves): FLOCs with latitude / longitude, numeric or text, and GIS-validated
   K5 FLOC levels (DA-47, counted ourselves): per hierarchy depth, the number of FLOCs and the most common FLOC classes;
      and at which depth the heaters' installed FLOCs sit
   K6 equipment without a profit centre (D-34, 10 section 5.5): all, and heaters
   K7 search speed on the seed: the heater list and an all-ORCM search with a text filter, in milliseconds
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL cutover_counts wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END

DECLARE @n int, @m int, @k int, @j int, @t0 datetime2(7), @ms int, @line nvarchar(4000);

/* ---- K1 schema dev -------------------------------------------------------------------------------------------------------- */
SELECT N'K1 dev objects by type' AS k1, o.type_desc, COUNT(*) AS objects
FROM sys.objects AS o WHERE o.schema_id = SCHEMA_ID(N'dev') AND o.is_ms_shipped = 0 AND o.parent_object_id = 0
GROUP BY o.type_desc ORDER BY o.type_desc;
SELECT N'K1 dev tables' AS k1, t.name AS dev_table, SUM(p.rows) AS row_count
FROM sys.tables AS t JOIN sys.partitions AS p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
WHERE t.schema_id = SCHEMA_ID(N'dev')
GROUP BY t.name ORDER BY t.name;

/* ---- K2 empty reference columns ------------------------------------------------------------------------------------------- */
SELECT @n = COUNT(*),
       @m = SUM(CASE WHEN d.char_data_type IS NULL THEN 1 ELSE 0 END),
       @k = SUM(CASE WHEN d.is_currently_valid IS NULL THEN 1 ELSE 0 END),
       @j = SUM(CASE WHEN d.has_value_list IS NULL THEN 1 ELSE 0 END)
FROM app.vw_ref_class_characteristic_def AS d;
PRINT 'K2 ref.class_characteristic_def rows ' + CAST(@n AS varchar(12)) + '; NULL char_data_type ' + CAST(@m AS varchar(12))
    + ', NULL is_currently_valid ' + CAST(@k AS varchar(12)) + ', NULL has_value_list ' + CAST(@j AS varchar(12));

/* ---- K3 heaters per characteristic of handoff section 8 -------------------------------------------------------------------- */
SELECT N'K3 heaters per characteristic' AS k3, x.characteristic,
       (SELECT COUNT(DISTINCT c.atlas_equipment_id)
        FROM app.vw_gold_equipment_class AS c
        JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = c.atlas_equipment_id AND p.population_code = N'POV_HEATER'
        JOIN app.vw_ref_class_characteristic_def AS d ON d.class_type = N'002' AND d.class = c.equip_class AND d.characteristic = x.characteristic) AS heaters_whose_class_defines_it,
       (SELECT COUNT(DISTINCT v.atlas_equipment_id)
        FROM app.vw_gold_equipment_characteristic AS v
        JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = v.atlas_equipment_id AND p.population_code = N'POV_HEATER'
        WHERE v.characteristic = x.characteristic AND NULLIF(LTRIM(RTRIM(v.characteristic_value)), N'') IS NOT NULL) AS heaters_with_a_value
FROM (VALUES (N'VE_FIRED_OR_UNFIRED'), (N'HB_TYPE'), (N'VE_HEAT_DUTY'), (N'HB_DUTY'), (N'VE_SERVICE'), (N'HB_SERVICE'), (N'VE_DESIGN_PRESS')) AS x (characteristic)
ORDER BY x.characteristic;

/* ---- K4 FLOC coordinates ------------------------------------------------------------------------------------------------------ */
SELECT @n = COUNT(*),
       @m = SUM(CASE WHEN f.latitude_num IS NOT NULL AND f.longitude_num IS NOT NULL THEN 1 ELSE 0 END),
       @k = SUM(CASE WHEN NULLIF(LTRIM(RTRIM(f.latitude)), N'') IS NOT NULL AND NULLIF(LTRIM(RTRIM(f.longitude)), N'') IS NOT NULL THEN 1 ELSE 0 END),
       @j = SUM(CASE WHEN f.gis_validated_flag = 1 THEN 1 ELSE 0 END)
FROM app.vw_gold_floc AS f;
PRINT 'K4 FLOCs ' + CAST(@n AS varchar(12)) + '; with numeric latitude and longitude ' + CAST(@m AS varchar(12)) + '; with text latitude and longitude '
    + CAST(@k AS varchar(12)) + '; GIS-validated ' + CAST(@j AS varchar(12));
SELECT @n = COUNT(*), @m = SUM(CASE WHEN f.latitude_num IS NOT NULL AND f.longitude_num IS NOT NULL THEN 1 ELSE 0 END)
FROM app.vw_gold_equipment AS e
JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id;
PRINT 'K4 heaters ' + CAST(@n AS varchar(12)) + '; installed at a FLOC with numeric coordinates ' + CAST(@m AS varchar(12));

/* ---- K5 FLOC levels -------------------------------------------------------------------------------------------------------- */
SELECT N'K5 FLOCs per depth' AS k5, d.hierarchy_depth, d.flocs, d.classes,
       (SELECT STRING_AGG(CAST(z.cls + N' ' + CAST(z.n AS nvarchar(12)) AS nvarchar(max)), N'; ') WITHIN GROUP (ORDER BY z.n DESC)
        FROM (SELECT TOP (6) ISNULL(f2.primary_floc_class, N'(none)') AS cls, COUNT(*) AS n
              FROM app.vw_gold_floc AS f2 WHERE ISNULL(f2.hierarchy_depth, 0) = d.hierarchy_depth
              GROUP BY ISNULL(f2.primary_floc_class, N'(none)') ORDER BY COUNT(*) DESC) AS z) AS top_floc_classes
FROM (SELECT ISNULL(f.hierarchy_depth, 0) AS hierarchy_depth, COUNT(*) AS flocs, COUNT(DISTINCT f.primary_floc_class) AS classes
      FROM app.vw_gold_floc AS f GROUP BY ISNULL(f.hierarchy_depth, 0)) AS d
ORDER BY d.hierarchy_depth;
SELECT N'K5 heaters by depth of their FLOC' AS k5, ISNULL(f.hierarchy_depth, 0) AS hierarchy_depth, COUNT(*) AS heaters
FROM app.vw_gold_equipment AS e
JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
GROUP BY ISNULL(f.hierarchy_depth, 0) ORDER BY ISNULL(f.hierarchy_depth, 0);

/* ---- K6 no profit centre ---------------------------------------------------------------------------------------------------- */
SELECT @n = COUNT(*), @m = SUM(CASE WHEN p.atlas_entity_id IS NOT NULL THEN 1 ELSE 0 END)
FROM app.vw_gold_equipment AS e
LEFT JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
WHERE NULLIF(LTRIM(RTRIM(e.profit_center_name)), N'') IS NULL;
PRINT 'K6 equipment without a profit centre ' + CAST(@n AS varchar(12)) + '; of them heaters ' + CAST(ISNULL(@m, 0) AS varchar(12));

/* ---- K7 search speed -------------------------------------------------------------------------------------------------------- */
SET @t0 = SYSDATETIME();
SELECT @n = COUNT(*) FROM (SELECT TOP (50) s.atlas_equipment_id, s.fired_unfired, s.heat_duty, s.invalid_rule_count
                           FROM app.vw_equipment_search AS s WHERE s.in_heater_population = 1 ORDER BY s.atlas_equipment_id) AS q;
SET @ms = DATEDIFF(millisecond, @t0, SYSDATETIME());
PRINT 'K7 first page of the heater list (50 rows of the search view): ' + CAST(@ms AS varchar(12)) + ' ms';
SET @t0 = SYSDATETIME();
SELECT @n = COUNT(*) FROM (SELECT TOP (50) s.atlas_equipment_id, s.fired_unfired, s.heat_duty
                           FROM app.vw_equipment_search AS s WHERE s.equipment_description LIKE N'%HEATER%' ORDER BY s.atlas_equipment_id) AS q;
SET @ms = DATEDIFF(millisecond, @t0, SYSDATETIME());
PRINT 'K7 first page of an all-ORCM search with a text filter: ' + CAST(@ms AS varchar(12)) + ' ms (' + CAST(@n AS varchar(12)) + ' rows)';
PRINT 'cutover_counts done';
