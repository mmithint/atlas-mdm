/* =====================================================================
   app.usp_field_form           APP-7a Field view, FV-07 to FV-11 (decisions D-82, D-84, D-108)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_field_submission.sql (F4)

   What the form shows for ONE existing equipment, after "Select Existing Equipment" (B10).
   Result set 1, the equipment (one row): identity, its FLOC, primary equipment and FLOC classes, heater or not, its
     verification %, and whether the caller may send a visit (can_submit, blocked_reason; the server checks it again).
   Result set 2, the fields of the form (the catalogue's CHECKED key verification rows and ATTRIBUTE rows that apply to
   existing equipment):
     field_code, form_label, form_section (CHECKED = the nine checks; ATTRIBUTE = the eight inputs), entity_type (FLOC
     for FLOC class), data_type, max_length, unit, allows_does_not_exist, list_kind (which list of
     app.usp_field_form_lists the correction uses: USER_STATUS, EQUIP_CLASS, FLOC_CLASS, GOLD_MANUFACTURER,
     GOLD_MODEL_NUMBER, GOLD_CLASS_TYPE, or NONE = typed), current_value (the golden value shown and checked),
     current_label (a code's description, for user status), is_offered (0 = this target cannot be requested on this
     object now, so the correction or value is shown greyed out), open_request_ref (a decision-open request on the same
     target: a matching correction links to it, a different one is refused), display_order.
   Class targets (D-108): equipment class and FLOC class are checked against the PRIMARY class; a correction replaces
   it (R:<class>), or adds one when the object has none (K:<class>).
   Refusal: 50505 the equipment is not in gold.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_form
    @atlas_equipment_id int,
    @caller             nvarchar(256),
    @result_set         tinyint = 0      -- 0 both (the screen); 1 or 2 only that one (tests read it with INSERT ... EXEC)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @floc int, @peq nvarchar(20), @pfl nvarchar(20);
    SELECT @floc = e.atlas_floc_id, @peq = e.primary_equip_class
    FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_equipment_id;
    IF @@ROWCOUNT = 0
        THROW 50505, N'That equipment is not in gold.', 1;
    SELECT @pfl = f.primary_floc_class FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @floc;

    DECLARE @reg bit = 0, @can bit = 0;
    SELECT @reg = u.is_registered, @can = u.can_submit_requests FROM app.fn_requester_rights(LOWER(LTRIM(RTRIM(@caller)))) AS u;
    DECLARE @pop nvarchar(400) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');

    /* 1 the equipment */
    IF ISNULL(@result_set, 0) IN (0, 1)
    SELECT e.atlas_equipment_id, e.equipment_number,
           CAST(e.equipment_tag_number AS nvarchar(25))  AS equipment_tag_number,
           CAST(e.equipment_description AS nvarchar(40)) AS equipment_description,
           CAST(e.functional_location AS nvarchar(40))   AS functional_location,
           e.atlas_floc_id,
           CAST(@peq AS nvarchar(20))                    AS primary_equip_class,
           CAST(@pfl AS nvarchar(20))                    AS primary_floc_class,
           CAST(CASE WHEN pm.atlas_entity_id IS NULL THEN 0 ELSE 1 END AS bit) AS in_heater_population,
           vs.verification_pct,
           CAST(CASE WHEN @reg = 1 AND @can = 1 THEN 1 ELSE 0 END AS bit) AS can_submit,
           CAST(CASE WHEN ISNULL(@reg, 0) = 0 THEN N'You are not registered yet: ask for access first.'
                     WHEN ISNULL(@can, 0) = 0 THEN N'Your roles do not allow you to send change requests.' END AS nvarchar(200)) AS blocked_reason
    FROM app.vw_gold_equipment AS e
    LEFT JOIN app.vw_gold_population_member AS pm
           ON pm.entity_type = N'EQUIPMENT' AND pm.atlas_entity_id = e.atlas_equipment_id AND pm.population_code = @pop
    LEFT JOIN app.vw_verification_score AS vs ON vs.atlas_equipment_id = e.atlas_equipment_id
    WHERE e.atlas_equipment_id = @atlas_equipment_id;

    /* 2 the fields */
    DECLARE @t TABLE
    (
        entity_type nvarchar(10) NOT NULL, target_code nvarchar(200) NOT NULL, current_value nvarchar(400) NULL,
        domain_name nvarchar(40) NULL, domain_parent_code nvarchar(40) NULL
    );
    INSERT INTO @t (entity_type, target_code, current_value, domain_name, domain_parent_code)
    SELECT N'EQUIPMENT', t.target_code, t.current_value, t.domain_name, t.domain_parent_code
    FROM app.fn_request_targets(N'EQUIPMENT', @atlas_equipment_id) AS t
    WHERE t.target_kind IN (N'F', N'R', N'K');
    IF @floc IS NOT NULL
        INSERT INTO @t (entity_type, target_code, current_value, domain_name, domain_parent_code)
        SELECT N'FLOC', t.target_code, t.current_value, t.domain_name, t.domain_parent_code
        FROM app.fn_request_targets(N'FLOC', @floc) AS t
        WHERE t.target_kind IN (N'R', N'K');

    IF ISNULL(@result_set, 0) IN (0, 2)
    SELECT CAST(c.field_code AS nvarchar(64))                        AS field_code,
           CAST(ISNULL(c.form_label, c.label) AS nvarchar(100))      AS form_label,
           CAST(c.form_section AS nvarchar(12))                      AS form_section,
           CAST(c.entity_type AS nvarchar(10))                       AS entity_type,
           CAST(c.data_type AS nvarchar(10))                         AS data_type,
           c.max_length,
           CAST(c.unit AS nvarchar(20))                              AS unit,
           c.allows_does_not_exist,
           CAST(CASE c.field_code WHEN N'EQUIPMENT_USER_STATUS' THEN N'USER_STATUS' WHEN N'EQUIP_CLASS' THEN N'EQUIP_CLASS'
                                  WHEN N'FLOC_CLASS' THEN N'FLOC_CLASS' WHEN N'MANUFACTURER' THEN N'GOLD_MANUFACTURER'
                                  WHEN N'MODEL_NUMBER' THEN N'GOLD_MODEL_NUMBER' WHEN N'CLASS_TYPE' THEN N'GOLD_CLASS_TYPE'
                                  ELSE N'NONE' END AS nvarchar(20)) AS list_kind,
           CAST(cur.v AS nvarchar(400))                              AS current_value,
           CAST(dv.description AS nvarchar(100))                     AS current_label,
           CAST(CASE WHEN tg.target_code IS NOT NULL THEN 1 ELSE 0 END AS bit) AS is_offered,
           CAST(op.request_ref AS nvarchar(12))                      AS open_request_ref,
           c.display_order
    FROM app.field_catalog AS c
    CROSS APPLY (SELECT CASE c.field_code WHEN N'EQUIP_CLASS' THEN @peq WHEN N'FLOC_CLASS' THEN @pfl END AS cls) AS k
    OUTER APPLY (SELECT TOP (1) t.target_code, t.current_value, t.domain_name, t.domain_parent_code
                 FROM @t AS t
                 WHERE (c.field_code NOT IN (N'EQUIP_CLASS', N'FLOC_CLASS') AND t.entity_type = N'EQUIPMENT' AND t.target_code = N'F:' + c.field_code)
                    OR (c.field_code = N'EQUIP_CLASS' AND t.entity_type = N'EQUIPMENT'
                        AND ((k.cls IS NOT NULL AND t.target_code = N'R:' + k.cls) OR (k.cls IS NULL AND t.target_code LIKE N'K:%')))
                    OR (c.field_code = N'FLOC_CLASS' AND t.entity_type = N'FLOC'
                        AND ((k.cls IS NOT NULL AND t.target_code = N'R:' + k.cls) OR (k.cls IS NULL AND t.target_code LIKE N'K:%')))) AS tg
    CROSS APPLY (SELECT CASE WHEN c.field_code IN (N'EQUIP_CLASS', N'FLOC_CLASS') THEN k.cls ELSE tg.current_value END AS v) AS cur
    OUTER APPLY (SELECT TOP (1) d.description FROM app.vw_ref_domain_value AS d
                 WHERE c.field_code = N'EQUIPMENT_USER_STATUS' AND d.domain = tg.domain_name
                   AND d.parent_code = ISNULL(tg.domain_parent_code, N'') AND d.code = cur.v) AS dv
    OUTER APPLY (SELECT TOP (1) r.request_ref
                 FROM app.change_request AS r
                 WHERE r.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED')
                   AND (   (c.field_code NOT IN (N'EQUIP_CLASS', N'FLOC_CLASS') AND r.entity_type = N'EQUIPMENT'
                            AND r.atlas_entity_id = @atlas_equipment_id AND r.field_code = c.field_code)
                        OR (c.field_code = N'EQUIP_CLASS' AND r.entity_type = N'EQUIPMENT' AND r.atlas_entity_id = @atlas_equipment_id
                            AND r.target_table = N'equipment_class')
                        OR (c.field_code = N'FLOC_CLASS' AND r.entity_type = N'FLOC' AND r.atlas_entity_id = @floc
                            AND r.target_table = N'floc_class'))
                 ORDER BY r.request_id) AS op
    -- the nine checks are the CHECKED rows that are key verification fields: older catalogue rows (description, object
    -- type, fired / unfired) also carry the column default CHECKED but are not on the form (found in the APP-7a run, F4)
    WHERE c.is_active = 1 AND c.applies_to <> N'NEW'
      AND ((c.form_section = N'CHECKED' AND c.is_key_verification_field = 1) OR c.form_section = N'ATTRIBUTE')
    ORDER BY CASE c.form_section WHEN N'CHECKED' THEN 0 ELSE 1 END, c.display_order;
END;
