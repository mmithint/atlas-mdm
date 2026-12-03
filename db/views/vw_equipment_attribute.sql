/* =====================================================================
   app.vw_equipment_attribute   Read cutover (PLAN_3.0 step 2.2, 26 Nov; decision D-80; PLAN_3.0/03 section 3.3, 09 section 9.2)
                                Resolution as his build (D-158, 2 Dec; handoff v0.4 section 5.4, DA-61)
   Single statement per file; CREATE OR ALTER, safe to run again. Second-level view: reads first-level views only.

   One row per equipment and ATLAS attribute (the data engineer's logical attributes, handoff v0.3 section 8) that has a
   value. The value is read where his gold build reads it for the STALE check ("the SAP characteristic where the class
   has a map row, else the #ATLAS row", v0.4 DA-61):
     1 MAP        his cfg.atlas_characteristic_map names a SAP characteristic for one of the equipment's classes (class
                  type 002): the value of that characteristic
     2 ATLAS_ONLY otherwise a value stored under the pseudo-class #ATLAS (G-24) under the attribute's own name. Not used
                  when one of the equipment's classes has a map row for the attribute: his build then compares with the
                  mapped characteristic even when it is blank, so the attribute has no value here (no row)
   The fallback list of handoff v0.3 section 8 (FIRED_UNFIRED <- VE_FIRED_OR_UNFIRED, then HB_TYPE; HEAT_DUTY,
   SERVICE, DESIGN_PRESSURE) is removed (D-158): his map is loaded (v0.4, 1 Dec) and his build never reads that list.
   Where several classes give a value: the equipment's primary class first, then the class name.
   An empty or blank value counts as no value. value_seq 1 only (single-value attributes).
   Key: attribute_key ('<atlas_equipment_id>|<attribute_code>'), reported not nullable.
   ===================================================================== */
CREATE OR ALTER VIEW app.vw_equipment_attribute
AS
SELECT ISNULL(CAST(CAST(r.atlas_equipment_id AS nvarchar(12)) + N'|' + r.attribute_code AS nvarchar(50)), N'') AS attribute_key,
       r.atlas_equipment_id,
       CAST(r.attribute_code AS nvarchar(30))      AS attribute_code,
       CAST(r.attribute_value AS nvarchar(70))     AS attribute_value,
       CAST(r.value_source AS nvarchar(10))        AS value_source,
       CAST(r.class_name AS nvarchar(20))          AS class_name,
       CAST(r.characteristic_name AS nvarchar(30)) AS characteristic_name
FROM (SELECT x.atlas_equipment_id, x.attribute_code, x.attribute_value, x.value_source, x.class_name, x.characteristic_name,
             ROW_NUMBER() OVER (PARTITION BY x.atlas_equipment_id, x.attribute_code
                                ORDER BY x.source_rank,
                                         CASE WHEN x.class_name = e.primary_equip_class THEN 0 ELSE 1 END,
                                         x.class_name) AS rn
      FROM (/* 1 his map */
            SELECT c.atlas_equipment_id, m.characteristic AS attribute_code, c.characteristic_value AS attribute_value,
                   N'MAP' AS value_source, 1 AS source_rank, c.equip_class AS class_name, c.characteristic AS characteristic_name
            FROM app.vw_gold_equipment_characteristic AS c
            JOIN app.vw_cfg_atlas_characteristic_map AS m
              ON m.class_type = N'002' AND m.class = c.equip_class AND m.sap_characteristic = c.characteristic
            WHERE c.value_seq = 1 AND NULLIF(LTRIM(RTRIM(c.characteristic_value)), N'') IS NOT NULL
            UNION ALL
            /* 2 AtlasOnly values under the pseudo-class #ATLAS, only where no class of the equipment is mapped (D-158) */
            SELECT c.atlas_equipment_id, c.characteristic, c.characteristic_value, N'ATLAS_ONLY', 2, c.equip_class, c.characteristic
            FROM app.vw_gold_equipment_characteristic AS c
            WHERE c.equip_class = N'#ATLAS' AND c.value_seq = 1 AND NULLIF(LTRIM(RTRIM(c.characteristic_value)), N'') IS NOT NULL
              AND NOT EXISTS (SELECT 1
                              FROM app.vw_gold_equipment_class AS k
                              JOIN app.vw_cfg_atlas_characteristic_map AS m
                                ON m.class_type = N'002' AND m.class = k.equip_class AND m.characteristic = c.characteristic
                              WHERE k.atlas_equipment_id = c.atlas_equipment_id)
           ) AS x
      LEFT JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = x.atlas_equipment_id) AS r
WHERE r.rn = 1;
