/* =====================================================================
   app7a_cascade_counts.sql  K8: the Field view location cascade (PLAN_3.0 APP-7a; decision D-107, DA-47)
   AGGREGATES ONLY (hard rule 3): counts and class codes; never a FLOC id, a name or a row of heater data.
   Reads only; changes nothing. Copy the Messages tab and every result grid back.

   The question: which FLOC level is business unit, sub asset, facility and well? The working reading (D-107,
   [INFERRED] from K5 of 26 Nov) is business unit = level1_id, sub asset = level2_id, facility = a FLOC at depth 3,
   well = a FLOC at depth 5. These counts check it.

   K8a per hierarchy depth: FLOCs; distinct values of level1_id .. level5_id among them; how many FLOCs name
       themselves in their own level column (level<depth>_id = functional_location), i.e. whether level<n>_id holds the
       FLOC text of the ancestor at depth n
   K8b per level column 1, 2, 3, 5: its distinct values, and how many of them are the functional_location of a FLOC row
       at that same depth (and at any depth)
   K8c the heaters: distinct level1/2/3/5 values and profit centres among their FLOCs; how many heaters have a depth-3
       ancestor whose primary class is FAC_* or PROD_FACILITY, and a depth-5 ancestor (or own FLOC) of class WELL_*
   K8d list sizes the field person would see: depth-3 and depth-5 FLOCs per level2 value (max and average), and
       level2 values per level1 value
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL app7a_cascade_counts wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END

DECLARE @n int, @m int, @k int, @j int, @line nvarchar(4000);

/* ---- K8a per depth --------------------------------------------------------------------------------------------------------- */
SELECT N'K8a per depth' AS k8a, ISNULL(f.hierarchy_depth, 0) AS hierarchy_depth, COUNT(*) AS flocs,
       COUNT(DISTINCT f.level1_id) AS distinct_l1, COUNT(DISTINCT f.level2_id) AS distinct_l2,
       COUNT(DISTINCT f.level3_id) AS distinct_l3, COUNT(DISTINCT f.level4_id) AS distinct_l4,
       COUNT(DISTINCT f.level5_id) AS distinct_l5, COUNT(DISTINCT f.profit_center) AS distinct_profit_centres,
       SUM(CASE WHEN f.functional_location = CASE f.hierarchy_depth WHEN 1 THEN f.level1_id WHEN 2 THEN f.level2_id
                     WHEN 3 THEN f.level3_id WHEN 4 THEN f.level4_id WHEN 5 THEN f.level5_id WHEN 6 THEN f.level6_id
                     WHEN 7 THEN f.level7_id END THEN 1 ELSE 0 END) AS names_itself_at_own_depth
FROM app.vw_gold_floc AS f
GROUP BY ISNULL(f.hierarchy_depth, 0)
ORDER BY ISNULL(f.hierarchy_depth, 0);

/* ---- K8b level values that are FLOC rows ------------------------------------------------------------------------------------ */
-- the flags are worked out per value first (an aggregate over a subquery is refused, Msg 130)
SELECT N'K8b level column' AS k8b, y.lvl AS level_column, COUNT(*) AS distinct_values,
       SUM(y.at_that_depth) AS is_a_floc_at_that_depth, SUM(y.at_any_depth) AS is_a_floc_at_any_depth
FROM (SELECT x.lvl,
             CASE WHEN EXISTS (SELECT 1 FROM app.vw_gold_floc AS g WHERE g.functional_location = x.v AND g.hierarchy_depth = x.depth)
                  THEN 1 ELSE 0 END AS at_that_depth,
             CASE WHEN EXISTS (SELECT 1 FROM app.vw_gold_floc AS g WHERE g.functional_location = x.v)
                  THEN 1 ELSE 0 END AS at_any_depth
      FROM (SELECT DISTINCT N'level1_id' AS lvl, 1 AS depth, f.level1_id AS v FROM app.vw_gold_floc AS f WHERE f.level1_id IS NOT NULL
            UNION ALL SELECT DISTINCT N'level2_id', 2, f.level2_id FROM app.vw_gold_floc AS f WHERE f.level2_id IS NOT NULL
            UNION ALL SELECT DISTINCT N'level3_id', 3, f.level3_id FROM app.vw_gold_floc AS f WHERE f.level3_id IS NOT NULL
            UNION ALL SELECT DISTINCT N'level5_id', 5, f.level5_id FROM app.vw_gold_floc AS f WHERE f.level5_id IS NOT NULL) AS x) AS y
GROUP BY y.lvl
ORDER BY y.lvl;

/* ---- K8c the heaters ---------------------------------------------------------------------------------------------------------- */
SELECT @n = COUNT(*),
       @m = COUNT(DISTINCT f.level1_id),
       @k = COUNT(DISTINCT f.level2_id),
       @j = COUNT(DISTINCT f.level3_id)
FROM app.vw_gold_equipment AS e
JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id;
SET @line = N'K8c heaters ' + CAST(@n AS nvarchar(12)) + N'; distinct level1 ' + CAST(@m AS nvarchar(12)) + N', level2 '
    + CAST(@k AS nvarchar(12)) + N', level3 ' + CAST(@j AS nvarchar(12));
SELECT @m = COUNT(DISTINCT f.level5_id), @k = COUNT(DISTINCT e.profit_center)
FROM app.vw_gold_equipment AS e
JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id;
SET @line += N', level5 ' + CAST(@m AS nvarchar(12)) + N'; distinct profit centres ' + CAST(@k AS nvarchar(12));
PRINT @line;

SELECT @n = SUM(CASE WHEN f3.primary_floc_class LIKE N'FAC[_]%' OR f3.primary_floc_class = N'PROD_FACILITY' THEN 1 ELSE 0 END),
       @m = SUM(CASE WHEN f3.atlas_floc_id IS NOT NULL THEN 1 ELSE 0 END),
       @k = SUM(CASE WHEN f5.primary_floc_class LIKE N'WELL[_]%' THEN 1 ELSE 0 END),
       @j = SUM(CASE WHEN f5.atlas_floc_id IS NOT NULL THEN 1 ELSE 0 END)
FROM app.vw_gold_equipment AS e
JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
LEFT JOIN app.vw_gold_floc AS f3 ON f3.functional_location = f.level3_id
LEFT JOIN app.vw_gold_floc AS f5 ON f5.functional_location = f.level5_id;
PRINT 'K8c heaters with a level3 FLOC row ' + CAST(ISNULL(@m, 0) AS varchar(12)) + ', of class FAC_* or PROD_FACILITY '
    + CAST(ISNULL(@n, 0) AS varchar(12)) + '; with a level5 FLOC row ' + CAST(ISNULL(@j, 0) AS varchar(12))
    + ', of class WELL_* ' + CAST(ISNULL(@k, 0) AS varchar(12));

SELECT N'K8c heaters by class of their level3 FLOC' AS k8c, TOP_CLASS.cls AS level3_floc_class, TOP_CLASS.heaters
FROM (SELECT TOP (8) ISNULL(f3.primary_floc_class, N'(no level3 FLOC row)') AS cls, COUNT(*) AS heaters
      FROM app.vw_gold_equipment AS e
      JOIN app.vw_gold_population_member AS p ON p.entity_type = N'EQUIPMENT' AND p.atlas_entity_id = e.atlas_equipment_id AND p.population_code = N'POV_HEATER'
      LEFT JOIN app.vw_gold_floc AS f ON f.atlas_floc_id = e.atlas_floc_id
      LEFT JOIN app.vw_gold_floc AS f3 ON f3.functional_location = f.level3_id
      GROUP BY ISNULL(f3.primary_floc_class, N'(no level3 FLOC row)') ORDER BY COUNT(*) DESC) AS TOP_CLASS
ORDER BY TOP_CLASS.heaters DESC;

/* ---- K8d list sizes ----------------------------------------------------------------------------------------------------------- */
SELECT N'K8d list sizes' AS k8d, x.list_name, COUNT(*) AS parents, MAX(x.n) AS max_items, AVG(CAST(x.n AS decimal(10,1))) AS avg_items
FROM (SELECT N'level2 values per level1' AS list_name, f.level1_id AS parent, COUNT(DISTINCT f.level2_id) AS n
      FROM app.vw_gold_floc AS f WHERE f.level1_id IS NOT NULL GROUP BY f.level1_id
      UNION ALL
      SELECT N'depth-3 FLOCs per level2', f.level2_id, COUNT(*) FROM app.vw_gold_floc AS f
      WHERE f.hierarchy_depth = 3 AND f.level2_id IS NOT NULL GROUP BY f.level2_id
      UNION ALL
      SELECT N'depth-5 FLOCs per level2', f.level2_id, COUNT(*) FROM app.vw_gold_floc AS f
      WHERE f.hierarchy_depth = 5 AND f.level2_id IS NOT NULL GROUP BY f.level2_id
      UNION ALL
      SELECT N'depth-5 WELL_* FLOCs per level2', f.level2_id, COUNT(*) FROM app.vw_gold_floc AS f
      WHERE f.hierarchy_depth = 5 AND f.primary_floc_class LIKE N'WELL[_]%' AND f.level2_id IS NOT NULL GROUP BY f.level2_id) AS x
GROUP BY x.list_name
ORDER BY x.list_name;

PRINT 'K8 done';
