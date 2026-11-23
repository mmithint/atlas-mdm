/* =====================================================================
   app.vw_primary_class         MIG-2; FINAL_PLAN_2.0/09 section 9.2 (second-level view: reads first-level views only)
   Single statement per file; CREATE OR ALTER, safe to run again.

   One row per equipment and per FLOC that has at least one class: its primary class and how many classes it has.
   Primary class (H-20 working assumption, handoff section 6): the class marked std_class_ind = 'X', else the one
   with the lowest class_seq. Used for routing a request whose target has no class of its own (header columns,
   ATLAS-only characteristics) and by the search and detail screens.
   Key: entity_key ('EQUIPMENT|<id>' or 'FLOC|<id>'), reported not nullable (ISNULL outermost, FINAL PLAN/01 section 5
   rule 4).
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_primary_class
AS
SELECT ISNULL(CAST(N'EQUIPMENT|' + CAST(x.atlas_equipment_id AS nvarchar(12)) AS nvarchar(30)), N'') AS entity_key,
       CAST(N'EQUIPMENT' AS nvarchar(10)) AS entity_type,
       x.atlas_equipment_id                 AS atlas_entity_id,
       CAST(x.primary_class AS nvarchar(20)) AS primary_class,
       CAST(x.class_count AS int)            AS class_count
FROM (SELECT c.atlas_equipment_id,
             MAX(CASE WHEN c.rn = 1 THEN c.equip_class END) AS primary_class,
             COUNT(*) AS class_count
      FROM (SELECT g.atlas_equipment_id, g.equip_class,
                   ROW_NUMBER() OVER (PARTITION BY g.atlas_equipment_id
                                      ORDER BY CASE WHEN g.std_class_ind = N'X' THEN 0 ELSE 1 END, g.class_seq) AS rn
            FROM app.vw_gold_equipment_class AS g
            WHERE g.equip_class IS NOT NULL) AS c
      GROUP BY c.atlas_equipment_id) AS x
UNION ALL
SELECT ISNULL(CAST(N'FLOC|' + CAST(y.atlas_floc_id AS nvarchar(12)) AS nvarchar(30)), N''),
       CAST(N'FLOC' AS nvarchar(10)),
       y.atlas_floc_id,
       CAST(y.primary_class AS nvarchar(20)),
       CAST(y.class_count AS int)
FROM (SELECT c.atlas_floc_id,
             MAX(CASE WHEN c.rn = 1 THEN c.floc_class END) AS primary_class,
             COUNT(*) AS class_count
      FROM (SELECT g.atlas_floc_id, g.floc_class,
                   ROW_NUMBER() OVER (PARTITION BY g.atlas_floc_id
                                      ORDER BY CASE WHEN g.std_class_ind = N'X' THEN 0 ELSE 1 END, g.class_seq) AS rn
            FROM app.vw_gold_floc_class AS g
            WHERE g.floc_class IS NOT NULL) AS c
      GROUP BY c.atlas_floc_id) AS y;
