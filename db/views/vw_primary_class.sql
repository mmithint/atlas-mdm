/* =====================================================================
   app.vw_primary_class         MIG-2; read cutover (PLAN_3.0 step 2.2, 26 Nov): reads the data engineer's primary class
                                (PLAN_3.0/09 section 9.2; second-level view: reads first-level views only)
   Single statement per file; CREATE OR ALTER, safe to run again.

   One row per equipment and per FLOC that has a primary class or at least one class: its primary class and how many
   classes it has. The primary class is his column gold.equipment.primary_equip_class / gold.floc.primary_floc_class,
   stored by his build (DA-19; PLAN_3.0/01 DL-03). The app's own H-20 rule (std_class_ind 'X', else the lowest class_seq)
   is retired. class_count counts the assigned classes (a NULL class, an unclassified marker, is not counted).
   Used for routing a request whose target has no class of its own and by the search and detail screens.
   Key: entity_key ('EQUIPMENT|<id>' or 'FLOC|<id>'), reported not nullable (ISNULL outermost).
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_primary_class
AS
SELECT ISNULL(CAST(N'EQUIPMENT|' + CAST(e.atlas_equipment_id AS nvarchar(12)) AS nvarchar(30)), N'') AS entity_key,
       CAST(N'EQUIPMENT' AS nvarchar(10))         AS entity_type,
       e.atlas_equipment_id                       AS atlas_entity_id,
       CAST(e.primary_equip_class AS nvarchar(20)) AS primary_class,
       CAST(ISNULL(c.n, 0) AS int)                AS class_count
FROM app.vw_gold_equipment AS e
LEFT JOIN (SELECT g.atlas_equipment_id, COUNT(*) AS n
           FROM app.vw_gold_equipment_class AS g
           WHERE g.equip_class IS NOT NULL
           GROUP BY g.atlas_equipment_id) AS c ON c.atlas_equipment_id = e.atlas_equipment_id
WHERE e.primary_equip_class IS NOT NULL OR c.n > 0
UNION ALL
SELECT ISNULL(CAST(N'FLOC|' + CAST(f.atlas_floc_id AS nvarchar(12)) AS nvarchar(30)), N''),
       CAST(N'FLOC' AS nvarchar(10)),
       f.atlas_floc_id,
       CAST(f.primary_floc_class AS nvarchar(20)),
       CAST(ISNULL(c.n, 0) AS int)
FROM app.vw_gold_floc AS f
LEFT JOIN (SELECT g.atlas_floc_id, COUNT(*) AS n
           FROM app.vw_gold_floc_class AS g
           WHERE g.floc_class IS NOT NULL
           GROUP BY g.atlas_floc_id) AS c ON c.atlas_floc_id = f.atlas_floc_id
WHERE f.primary_floc_class IS NOT NULL OR c.n > 0;
