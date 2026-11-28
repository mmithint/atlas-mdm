/* =====================================================================
   app.usp_field_nearest        APP-7a Field view, FV-03 List view (decisions D-107, D-109)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql (F2)

   The nearest facilities (or wells) to the device's position, for the two geolocation modes. No map tiles (D-109): the
   screen shows this list, sorted by distance. A facility or well is a FLOC of the cascade part FACILITY or WELL
   (app.fn_field_cascade_levels: a FLOC at depth n, or for kind L a FLOC at depth n too) with numeric coordinates
   (latitude_num, longitude_num), not deleted. Distance: great-circle (haversine) in miles, two decimals.
   Each row also gives the business unit and sub asset codes of the FLOC (its level column, or its profit centre for kind
   P; D-111), so the visit records the same cascade as a manual pick.
   Input: @part FACILITY or WELL; the position in decimal degrees; @top 1 to 50 (default 25).
   Refusals: 50501 unknown part, 50503 no or impossible position.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_nearest
    @part      nvarchar(20),
    @latitude  decimal(9,6),
    @longitude decimal(9,6),
    @top       int = 25
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @n int, @bu_n int, @sa_n int, @bu_kind nvarchar(1), @sa_kind nvarchar(1);
    SET @part = UPPER(LTRIM(RTRIM(@part)));
    IF @part NOT IN (N'FACILITY', N'WELL')
        THROW 50501, N'Unknown location level: the nearest search takes FACILITY or WELL.', 1;
    IF @latitude IS NULL OR @longitude IS NULL OR @latitude NOT BETWEEN -90 AND 90 OR @longitude NOT BETWEEN -180 AND 180
        THROW 50503, N'The device gave no usable position. Allow location access, or use a manual mode.', 1;
    SET @top = CASE WHEN @top IS NULL OR @top < 1 THEN 25 WHEN @top > 50 THEN 50 ELSE @top END;
    SELECT @n = c.n FROM app.fn_field_cascade_levels() AS c WHERE c.part = @part;
    SELECT @bu_n = c.n, @bu_kind = c.kind FROM app.fn_field_cascade_levels() AS c WHERE c.part = N'BU';
    SELECT @sa_n = c.n, @sa_kind = c.kind FROM app.fn_field_cascade_levels() AS c WHERE c.part = N'SUB_ASSET';

    DECLARE @lat1 float = RADIANS(CAST(@latitude AS float)), @lon1 float = RADIANS(CAST(@longitude AS float));

    SELECT TOP (@top)
           CAST(g.functional_location AS nvarchar(40))                          AS code,
           CAST(COALESCE(g.functional_location_description, g.functional_location) AS nvarchar(40)) AS label,
           g.atlas_floc_id,
           CAST(g.primary_floc_class AS nvarchar(20))                           AS primary_floc_class,
           CAST(CASE WHEN @bu_kind = N'P' THEN g.profit_center
                     ELSE CASE @bu_n WHEN 1 THEN g.level1_id WHEN 2 THEN g.level2_id WHEN 3 THEN g.level3_id WHEN 4 THEN g.level4_id
                                     WHEN 5 THEN g.level5_id WHEN 6 THEN g.level6_id WHEN 7 THEN g.level7_id END END AS nvarchar(40)) AS bu_code,
           CAST(CASE WHEN @sa_kind = N'P' THEN g.profit_center
                     ELSE CASE @sa_n WHEN 1 THEN g.level1_id WHEN 2 THEN g.level2_id WHEN 3 THEN g.level3_id WHEN 4 THEN g.level4_id
                                     WHEN 5 THEN g.level5_id WHEN 6 THEN g.level6_id WHEN 7 THEN g.level7_id END END AS nvarchar(40)) AS sub_asset_code,
           g.latitude_num                                                       AS latitude,
           g.longitude_num                                                      AS longitude,
           CAST(ROUND(d.miles, 2) AS decimal(9,2))                              AS distance_miles
    FROM app.vw_gold_floc AS g
    CROSS APPLY (SELECT RADIANS(CAST(g.latitude_num AS float)) AS lat2, RADIANS(CAST(g.longitude_num AS float)) AS lon2) AS r
    CROSS APPLY (SELECT POWER(SIN((r.lat2 - @lat1) / 2), 2) + COS(@lat1) * COS(r.lat2) * POWER(SIN((r.lon2 - @lon1) / 2), 2) AS a) AS h
    CROSS APPLY (SELECT 3958.8 * 2 * ASIN(SQRT(CASE WHEN h.a > 1 THEN 1 WHEN h.a < 0 THEN 0 ELSE h.a END)) AS miles) AS d
    WHERE g.hierarchy_depth = @n AND ISNULL(g.is_deleted, 0) = 0
      AND g.latitude_num IS NOT NULL AND g.longitude_num IS NOT NULL
    ORDER BY d.miles, g.functional_location;
END;
