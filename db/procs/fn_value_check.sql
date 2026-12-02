/* =====================================================================
   app.fn_value_check           MIG-2 rewrite (version 2: targets); FINAL_PLAN_2.0/03 section 4.6 (the entry checks, D-38)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs app.fn_target_current_value (-> app.fn_request_targets), app.vw_ref_domain_value,
   app.vw_ref_class_characteristic_value, app.vw_ref_class_characteristic_def, app.vw_gold_*_class.
   Used by app.usp_request_create, app.usp_request_resubmit and approval check 3 (app.fn_request_checks), so the
   rule lives in ONE place.

   Is a proposed value acceptable for this target of this object? Input: the object, the stored target (as on
   app.change_request) and the value. Output: exactly one row with `problem`: NULL when acceptable, otherwise a
   plain-English reason (at most 400 characters). Tried in this order:
     - the target is not offered for this object (app.fn_request_targets has no matching row)
     - the target names a characteristic two of the object's classes define and no class (handoff section 6)
     - no value (blank after trimming)
     - ADD_CLASS: the value is not a class of the object's class type, or the class is already assigned, or (a class
       named in the target) the value is another class
     - REPLACE_CLASS (MIG-9, D-75): @class_name is the class BEING REPLACED (the R:<class> target must still be
       offered, i.e. still assigned); the value (the new class) must be a class of the object's class type that is not
       assigned
     - longer than the target's length (not for DATE: SAP's date length 8 is yyyymmdd; MIG-9)
     - DECIMAL: digits with at most one decimal point and an optional leading minus; no more decimals than the
       definition allows (4 when it does not say); INTEGER: digits with an optional leading minus; DATE: yyyy-mm-dd
     - DOMAIN: not an active code of the domain (under the object's parent code) that may be used in a template
       (ref.domain_value is_active = 1 and allowed_in_template = 1; exact match, letter case included)
     - CLASS_CHARACTERISTIC: not in the value list of the characteristic under its class (exact match)
   Does NOT check that the value differs from the current one, or who asks: the procedures do that.
   Removed in version 2: the "new FLOC must exist" branch (no equipment moves, F-03) and app.field_allowed_value
   (D-39).
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_value_check
(
    @entity_type         nvarchar(10),
    @atlas_entity_id     int,
    @field_code          nvarchar(64),
    @target_table        nvarchar(64),
    @column_name         nvarchar(128),
    @class_name          nvarchar(20),
    @characteristic_name nvarchar(30),
    @change_action       nvarchar(16),
    @new_value           nvarchar(400)
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        CAST(
            CASE
                WHEN t.target_code IS NULL
                    THEN N'this target is not offered for this ' + CASE WHEN @entity_type = N'FLOC' THEN N'functional location' ELSE N'equipment' END
                         + N' (not in its list of changeable targets)'
                WHEN t.is_ambiguous = 1
                    THEN N'two or more classes of this object define ' + ISNULL(t.characteristic_name, N'the characteristic') + N': the class must be named'
                WHEN v.val IS NULL OR v.val = N''
                    THEN N'a new value is required'
                WHEN t.change_action = N'ADD_CLASS' AND t.class_name IS NOT NULL
                     AND v.val COLLATE Latin1_General_BIN2 <> t.class_name COLLATE Latin1_General_BIN2
                    THEN N'the value must be the class to add (' + t.class_name + N')'
                WHEN t.change_action = N'ADD_CLASS'
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class AS d
                                     WHERE d.class_type = t.class_type_code AND ISNULL(d.is_currently_valid, 1) = 1
                                       AND d.class COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not a class of class type ' + ISNULL(t.class_type_code, N'?')
                WHEN t.change_action = N'ADD_CLASS'
                     AND (   EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c
                                     WHERE @entity_type = N'EQUIPMENT' AND c.atlas_equipment_id = @atlas_entity_id AND c.equip_class = v.val)
                          OR EXISTS (SELECT 1 FROM app.vw_gold_floc_class AS c
                                     WHERE @entity_type = N'FLOC' AND c.atlas_floc_id = @atlas_entity_id AND c.floc_class = v.val))
                    THEN N'class ' + LEFT(v.val, 40) + N' is already assigned'
                WHEN t.change_action = N'REPLACE_CLASS'
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class AS d
                                     WHERE d.class_type = t.class_type_code AND ISNULL(d.is_currently_valid, 1) = 1
                                       AND d.class COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not a class of class type ' + ISNULL(t.class_type_code, N'?')
                WHEN t.change_action = N'REPLACE_CLASS'
                     AND (   EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS c
                                     WHERE @entity_type = N'EQUIPMENT' AND c.atlas_equipment_id = @atlas_entity_id AND c.equip_class = v.val)
                          OR EXISTS (SELECT 1 FROM app.vw_gold_floc_class AS c
                                     WHERE @entity_type = N'FLOC' AND c.atlas_floc_id = @atlas_entity_id AND c.floc_class = v.val))
                    THEN N'class ' + LEFT(v.val, 40) + N' is already assigned, so it cannot replace ' + ISNULL(t.class_name, N'the class')
                -- a DATE is checked by its format below: SAP defines date characteristics with length 8 (yyyymmdd), which
                -- would refuse every yyyy-mm-dd value (found in MIG-9)
                WHEN t.max_length IS NOT NULL AND ISNULL(t.data_type, N'') <> N'DATE' AND LEN(v.val) > t.max_length
                    THEN N'the value is longer than ' + CAST(t.max_length AS nvarchar(10)) + N' characters, the length of the field'
                WHEN t.data_type = N'DECIMAL'
                     AND (   STUFF(v.val, 1, CASE WHEN LEFT(v.val, 1) = N'-' THEN 1 ELSE 0 END, N'') LIKE N'%[^0-9.]%'
                          OR v.val NOT LIKE N'%[0-9]%'
                          OR v.val LIKE N'%.%.%')
                    THEN N'the value must be a number: digits, one decimal point, an optional minus sign'
                WHEN t.data_type = N'DECIMAL' AND CHARINDEX(N'.', v.val) > 0
                     AND LEN(v.val) - CHARINDEX(N'.', v.val) > ISNULL(t.decimals, 4)
                    THEN N'the value has more than ' + CAST(ISNULL(t.decimals, 4) AS nvarchar(10)) + N' decimals'
                WHEN t.data_type = N'INTEGER'
                     AND (STUFF(v.val, 1, CASE WHEN LEFT(v.val, 1) = N'-' THEN 1 ELSE 0 END, N'') LIKE N'%[^0-9]%' OR v.val NOT LIKE N'%[0-9]%')
                    THEN N'the value must be a whole number'
                WHEN t.data_type = N'DATE'
                     AND (v.val NOT LIKE N'[12][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]' OR TRY_CONVERT(date, v.val, 23) IS NULL)
                    THEN N'the value must be a date written yyyy-mm-dd'
                WHEN t.list_source = N'DOMAIN'
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d
                                     WHERE d.domain = t.domain_name AND d.parent_code = ISNULL(t.domain_parent_code, N'')
                                       AND d.is_active = 1 AND d.allowed_in_template = 1
                                       AND d.code COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not an allowed code of ' + ISNULL(t.domain_name, N'the list')
                WHEN t.list_source = N'CLASS_CHARACTERISTIC'
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_value AS cv
                                     WHERE cv.class_type = t.class_type_code AND cv.class = t.resolved_class
                                       AND cv.characteristic = t.characteristic_name
                                       AND cv.characteristic_value COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not in the value list of ' + ISNULL(t.characteristic_name, N'the characteristic')
                -- V4-5 (D-154): his ATLAS attribute FIRED_UNFIRED has no value list in a table yet (handoff v0.4 5.2: value_domain
                -- NULL, "the value lists are app constants for now"); its three constants are checked here until APP-10
                WHEN t.characteristic_name = N'FIRED_UNFIRED' AND t.class_name IS NULL
                     AND v.val COLLATE Latin1_General_BIN2 NOT IN (N'FIRED', N'UNFIRED', N'UNKNOWN')
                    THEN N'"' + LEFT(v.val, 40) + N'" is not allowed for fired / unfired: use FIRED, UNFIRED or UNKNOWN'
                ELSE NULL
            END AS nvarchar(400)) AS problem
    FROM (SELECT LTRIM(RTRIM(@new_value)) AS val) AS v
    OUTER APPLY app.fn_target_current_value(@entity_type, @atlas_entity_id, @field_code, @target_table, @column_name,
                                            @class_name, @characteristic_name, @change_action) AS t
);
