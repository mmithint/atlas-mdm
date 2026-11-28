/* =====================================================================
   app.usp_field_equipment      APP-7a Field view, FV-06 (Select Existing Equipment; decisions D-107, F-03)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql (F3)

   The equipment installed at the Final Parent Location or anywhere below it in the FLOC hierarchy (followed through
   parent_atlas_floc_id, so it does not depend on what the level columns hold). The location only finds equipment; it
   never moves it (F-03).
   @all = 0 (default): the heater population only. @all = 1: every equipment below, heaters first. At most 500 rows.
   Each row: the equipment's identity and the values the field person recognises it by (Tech ID, description, class,
   manufacturer), its own FLOC, whether it is a heater, and its verification % (app.vw_verification_score).
   Refusal: 50504 the location is not in gold.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_equipment
    @atlas_floc_id int,
    @all           bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF @atlas_floc_id IS NULL OR NOT EXISTS (SELECT 1 FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @atlas_floc_id)
        THROW 50504, N'That location is not in gold.', 1;

    DECLARE @pop nvarchar(400) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');
    DECLARE @below TABLE (atlas_floc_id int NOT NULL PRIMARY KEY);

    WITH tree AS
    (
        SELECT f.atlas_floc_id, 0 AS lvl FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @atlas_floc_id
        UNION ALL
        SELECT c.atlas_floc_id, t.lvl + 1
        FROM tree AS t
        JOIN app.vw_gold_floc AS c ON c.parent_atlas_floc_id = t.atlas_floc_id
        WHERE t.lvl < 10
    )
    INSERT INTO @below (atlas_floc_id)
    SELECT DISTINCT tree.atlas_floc_id FROM tree
    OPTION (MAXRECURSION 12);

    SELECT TOP (500)
           e.atlas_equipment_id,
           e.equipment_number,
           CAST(e.equipment_tag_number AS nvarchar(25))   AS equipment_tag_number,
           CAST(e.equipment_description AS nvarchar(40))  AS equipment_description,
           CAST(e.primary_equip_class AS nvarchar(20))    AS primary_equip_class,
           CAST(e.manufacturer AS nvarchar(30))           AS manufacturer,
           CAST(e.functional_location AS nvarchar(40))    AS functional_location,
           e.atlas_floc_id,
           CAST(CASE WHEN pm.atlas_entity_id IS NULL THEN 0 ELSE 1 END AS bit) AS in_heater_population,
           vs.verification_pct
    FROM app.vw_gold_equipment AS e
    JOIN @below AS b ON b.atlas_floc_id = e.atlas_floc_id
    LEFT JOIN app.vw_gold_population_member AS pm
           ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = @pop
    LEFT JOIN app.vw_verification_score AS vs ON vs.atlas_equipment_id = e.atlas_equipment_id
    WHERE ISNULL(e.is_deleted, 0) = 0
      AND (@all = 1 OR pm.atlas_entity_id IS NOT NULL)
    ORDER BY CASE WHEN pm.atlas_entity_id IS NULL THEN 1 ELSE 0 END, e.equipment_tag_number, e.equipment_number;
END;
