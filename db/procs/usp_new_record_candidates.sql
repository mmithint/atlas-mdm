/* =====================================================================
   app.usp_new_record_candidates  APP-7b "What already exists" (NEW-02, POC-APP-23; decisions D-85, D-116, D-120)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   "Is it one of these?": equipment in gold, and open new-heater requests, that match what the person typed.
     GOLD     same Tech ID (equipment_tag_number), same P&ID tag (the ATLAS attribute PID_TAG, app.vw_equipment_attribute;
              empty until the data engineer's GS9, D-120) or same serial number, anywhere; and (desktop, @include_at_floc = 1)
              every equipment at the chosen parent FLOC
     REQUEST  an open new-heater request (source NEW_RECORD, not in a closed or attention status) with the same Tech ID or
              P&ID tag in its values, anywhere
   is_blocking = 1 when the match is on the same parent FLOC and the same Tech ID or P&ID tag: the submit refuses it
   (50814 gold, 50815 request; D-116, as the data engineer's build: DA-43).
   Inputs may be NULL; values are compared trimmed, letter case ignored. @exclude_request_id leaves out the request being
   resubmitted. At most 50 rows: blocking first.
   Output: source, match_on, is_blocking, atlas_equipment_id, equipment_number, equipment_description, equip_class,
   equipment_tag_number, pid_tag, serial_number, functional_location, atlas_floc_id, request_id, request_ref,
   request_status.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_candidates
    @parent_atlas_floc_id int           = NULL,
    @pid_tag              nvarchar(60)  = NULL,
    @tech_id              nvarchar(25)  = NULL,
    @serial               nvarchar(30)  = NULL,
    @include_at_floc      bit           = 0,
    @exclude_request_id   bigint        = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @pid nvarchar(60) = UPPER(NULLIF(LTRIM(RTRIM(@pid_tag)), N''));
    DECLARE @tech nvarchar(25) = UPPER(NULLIF(LTRIM(RTRIM(@tech_id)), N''));
    DECLARE @ser nvarchar(30) = UPPER(NULLIF(LTRIM(RTRIM(@serial)), N''));

    DECLARE @c TABLE
    (
        source nvarchar(8) NOT NULL, match_on nvarchar(12) NOT NULL, is_blocking bit NOT NULL, atlas_equipment_id int NULL,
        request_id bigint NULL, atlas_floc_id int NULL
    );

    -- one pass per criterion (each can use its own filter), then one row per equipment: the strongest match
    DECLARE @g TABLE (atlas_equipment_id int NOT NULL, atlas_floc_id int NULL, match_on nvarchar(12) NOT NULL, rnk int NOT NULL);
    IF @tech IS NOT NULL
        INSERT INTO @g SELECT e.atlas_equipment_id, e.atlas_floc_id, N'TECH_ID', 0 FROM app.vw_gold_equipment AS e WHERE e.equipment_tag_number = @tech;
    IF @pid IS NOT NULL
        INSERT INTO @g SELECT a.atlas_equipment_id, e.atlas_floc_id, N'PID_TAG', 1
        FROM app.vw_equipment_attribute AS a JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = a.atlas_equipment_id
        WHERE a.attribute_code = N'PID_TAG' AND a.attribute_value = @pid;
    IF @ser IS NOT NULL
        INSERT INTO @g SELECT e.atlas_equipment_id, e.atlas_floc_id, N'SERIAL', 2 FROM app.vw_gold_equipment AS e WHERE e.manufacturer_serial_number = @ser;
    IF @include_at_floc = 1 AND @parent_atlas_floc_id IS NOT NULL
        INSERT INTO @g SELECT e.atlas_equipment_id, e.atlas_floc_id, N'AT_FLOC', 3 FROM app.vw_gold_equipment AS e WHERE e.atlas_floc_id = @parent_atlas_floc_id;

    INSERT INTO @c (source, match_on, is_blocking, atlas_equipment_id, atlas_floc_id)
    SELECT N'GOLD', b.match_on,
           CASE WHEN b.atlas_floc_id = @parent_atlas_floc_id
                     AND EXISTS (SELECT 1 FROM @g AS x WHERE x.atlas_equipment_id = b.atlas_equipment_id AND x.match_on IN (N'TECH_ID', N'PID_TAG'))
                THEN 1 ELSE 0 END,
           b.atlas_equipment_id, b.atlas_floc_id
    FROM (SELECT g.atlas_equipment_id, g.atlas_floc_id, g.match_on,
                 ROW_NUMBER() OVER (PARTITION BY g.atlas_equipment_id ORDER BY g.rnk) AS rn
          FROM @g AS g) AS b
    WHERE b.rn = 1;

    INSERT INTO @c (source, match_on, is_blocking, request_id, atlas_floc_id)
    SELECT N'REQUEST',
           CASE WHEN @tech IS NOT NULL AND UPPER(vt.value) = @tech THEN N'TECH_ID' ELSE N'PID_TAG' END,
           CASE WHEN ff.atlas_floc_id = @parent_atlas_floc_id THEN 1 ELSE 0 END,
           r.request_id, ff.atlas_floc_id
    FROM app.change_request AS r
    OUTER APPLY (SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = r.request_id AND v.field_code = N'EQUIPMENT_TAG_NUMBER') AS vt
    OUTER APPLY (SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = r.request_id AND v.field_code = N'PID_TAG') AS vp
    OUTER APPLY (SELECT TOP (1) f.atlas_floc_id FROM app.vw_gold_floc AS f WHERE f.functional_location = r.functional_location) AS ff
    WHERE r.source_type = N'NEW_RECORD'
      AND r.request_status NOT IN (N'REJECTED', N'CANCELLED', N'STALE', N'SUPERSEDED', N'SAP_VERIFIED', N'ATLAS_ONLY', N'SAP_MISMATCH', N'SAP_REJECTED')
      AND (@exclude_request_id IS NULL OR r.request_id <> @exclude_request_id)
      AND ((@tech IS NOT NULL AND UPPER(vt.value) = @tech) OR (@pid IS NOT NULL AND UPPER(vp.value) = @pid));

    SELECT TOP (50)
           CAST(c.source AS nvarchar(8))   AS source,
           CAST(c.match_on AS nvarchar(12)) AS match_on,
           c.is_blocking,
           c.atlas_equipment_id,
           e.equipment_number,
           CAST(COALESCE(e.equipment_description, rd.value) AS nvarchar(40)) AS equipment_description,
           CAST(COALESCE(e.primary_equip_class, r.class_code) AS nvarchar(20)) AS equip_class,
           CAST(COALESCE(e.equipment_tag_number, rt.value) AS nvarchar(25)) AS equipment_tag_number,
           CAST(COALESCE(pa.attribute_value, rp.value) AS nvarchar(60)) AS pid_tag,
           CAST(e.manufacturer_serial_number AS nvarchar(30)) AS serial_number,
           CAST(COALESCE(e.functional_location, r.functional_location) AS nvarchar(40)) AS functional_location,
           c.atlas_floc_id,
           c.request_id,
           CAST(r.request_ref AS nvarchar(12)) AS request_ref,
           CAST(r.request_status AS nvarchar(24)) AS request_status
    FROM @c AS c
    LEFT JOIN app.vw_gold_equipment AS e ON e.atlas_equipment_id = c.atlas_equipment_id
    LEFT JOIN app.change_request AS r ON r.request_id = c.request_id
    OUTER APPLY (SELECT TOP (1) a.attribute_value FROM app.vw_equipment_attribute AS a
                 WHERE a.atlas_equipment_id = c.atlas_equipment_id AND a.attribute_code = N'PID_TAG') AS pa
    OUTER APPLY (SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = c.request_id AND v.field_code = N'EQUIPMENT_DESCRIPTION') AS rd
    OUTER APPLY (SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = c.request_id AND v.field_code = N'EQUIPMENT_TAG_NUMBER') AS rt
    OUTER APPLY (SELECT TOP (1) v.value FROM app.new_record_value AS v WHERE v.request_id = c.request_id AND v.field_code = N'PID_TAG') AS rp
    ORDER BY c.is_blocking DESC, CASE c.match_on WHEN N'TECH_ID' THEN 0 WHEN N'PID_TAG' THEN 1 WHEN N'SERIAL' THEN 2 ELSE 3 END,
             c.source, e.equipment_number, c.request_id;
END
