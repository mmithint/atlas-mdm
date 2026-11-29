/* =====================================================================
   app.usp_new_record_parent_search  APP-7b: the desktop parent FLOC picker of the new heater form (NEW-01)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   Search by FLOC code (starts with) or description (contains), at least 2 characters. Only a FLOC that exists in SAP
   (functional_location_id NOT NULL; handoff section 9: FLOC creation is not in the POV) and is not deleted. At most @top
   rows (1 to 50, default 25), code order. The cascade (Business Unit > Sub Asset > Facility / Well) is the Field view's
   app.usp_field_locations, reused by the screen.
   Output: atlas_floc_id, functional_location, description, primary_floc_class, profit_center_name, equipment_count.
   Refusal: 50820 search text shorter than 2 characters.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_parent_search
    @q   nvarchar(100),
    @top int = 25
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t nvarchar(100) = LTRIM(RTRIM(@q));
    IF @t IS NULL OR LEN(@t) < 2
        THROW 50820, N'Type at least 2 characters of the FLOC code or description.', 1;
    SET @top = CASE WHEN @top IS NULL OR @top < 1 THEN 25 WHEN @top > 50 THEN 50 ELSE @top END;
    DECLARE @esc nvarchar(220) = REPLACE(REPLACE(REPLACE(@t, N'[', N'[[]'), N'%', N'[%]'), N'_', N'[_]');

    SELECT TOP (@top)
           f.atlas_floc_id,
           CAST(f.functional_location AS nvarchar(40))              AS functional_location,
           CAST(f.functional_location_description AS nvarchar(100)) AS description,
           CAST(f.primary_floc_class AS nvarchar(20))               AS primary_floc_class,
           CAST(f.profit_center_name AS nvarchar(40))               AS profit_center_name,
           (SELECT COUNT(*) FROM app.vw_gold_equipment AS e WHERE e.atlas_floc_id = f.atlas_floc_id) AS equipment_count
    FROM app.vw_gold_floc AS f
    WHERE f.functional_location_id IS NOT NULL
      AND ISNULL(f.is_deleted, 0) = 0
      AND (f.functional_location LIKE @esc + N'%' OR f.functional_location_description LIKE N'%' + @esc + N'%')
    ORDER BY f.functional_location;
END
