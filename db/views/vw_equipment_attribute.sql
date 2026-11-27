/* =====================================================================
   app.vw_equipment_attribute   Read cutover (PLAN_3.0 step 2.2, 26 Nov; decision D-80; PLAN_3.0/03 section 3.3, 09 section 9.2)
   Single statement per file; CREATE OR ALTER, safe to run again. Second-level view: reads first-level views only.

   One row per equipment and ATLAS attribute (the data engineer's logical attributes, handoff v0.3 section 8) that has a
   value. For each equipment and attribute, the first source that has a value wins:
     1 MAP        his cfg.atlas_characteristic_map has rows for the attribute: the SAP characteristic it names for one of
                  the equipment's classes (class type 002)
     2 FALLBACK   otherwise handoff section 8's list, in order (D-80, until his map is filled at GS9):
                    FIRED_UNFIRED   <- VE_FIRED_OR_UNFIRED, then HB_TYPE
                    HEAT_DUTY       <- VE_HEAT_DUTY, then HB_DUTY
                    SERVICE         <- VE_SERVICE, then HB_SERVICE
                    DESIGN_PRESSURE <- VE_DESIGN_PRESS
                  The other attributes have no SAP characteristic named yet ("checked in GS1(d)"). The list is ignored for
                  an attribute as soon as his map has a row for it.
     3 ATLAS_ONLY a value stored under the pseudo-class #ATLAS (G-24) under the attribute's own name
   Where several classes give a value: the equipment's primary class first, then the list order, then the class name.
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
                                         x.list_order, x.class_name) AS rn
      FROM (/* 1 his map */
            SELECT c.atlas_equipment_id, m.characteristic AS attribute_code, c.characteristic_value AS attribute_value,
                   N'MAP' AS value_source, 1 AS source_rank, 1 AS list_order, c.equip_class AS class_name, c.characteristic AS characteristic_name
            FROM app.vw_gold_equipment_characteristic AS c
            JOIN app.vw_cfg_atlas_characteristic_map AS m
              ON m.class_type = N'002' AND m.class = c.equip_class AND m.sap_characteristic = c.characteristic
            WHERE c.value_seq = 1 AND NULLIF(LTRIM(RTRIM(c.characteristic_value)), N'') IS NOT NULL
            UNION ALL
            /* 2 the fallback list of handoff section 8 */
            SELECT c.atlas_equipment_id, fb.attribute_code, c.characteristic_value, N'FALLBACK', 2, fb.list_order, c.equip_class, c.characteristic
            FROM app.vw_gold_equipment_characteristic AS c
            JOIN (VALUES (N'FIRED_UNFIRED', N'VE_FIRED_OR_UNFIRED', 1), (N'FIRED_UNFIRED', N'HB_TYPE', 2),
                         (N'HEAT_DUTY', N'VE_HEAT_DUTY', 1), (N'HEAT_DUTY', N'HB_DUTY', 2),
                         (N'SERVICE', N'VE_SERVICE', 1), (N'SERVICE', N'HB_SERVICE', 2),
                         (N'DESIGN_PRESSURE', N'VE_DESIGN_PRESS', 1)) AS fb (attribute_code, sap_characteristic, list_order)
              ON fb.sap_characteristic = c.characteristic
            WHERE c.value_seq = 1 AND NULLIF(LTRIM(RTRIM(c.characteristic_value)), N'') IS NOT NULL
              AND NOT EXISTS (SELECT 1 FROM app.vw_cfg_atlas_characteristic_map AS m2 WHERE m2.characteristic = fb.attribute_code)
            UNION ALL
            /* 3 AtlasOnly values under the pseudo-class #ATLAS */
            SELECT c.atlas_equipment_id, c.characteristic, c.characteristic_value, N'ATLAS_ONLY', 3, 1, c.equip_class, c.characteristic
            FROM app.vw_gold_equipment_characteristic AS c
            WHERE c.equip_class = N'#ATLAS' AND c.value_seq = 1 AND NULLIF(LTRIM(RTRIM(c.characteristic_value)), N'') IS NOT NULL
           ) AS x
      LEFT JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = x.atlas_equipment_id) AS r
WHERE r.rn = 1;
