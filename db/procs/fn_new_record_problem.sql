/* =====================================================================
   app.fn_new_record_problem    APP-7b New heater request: the entry checks of one value (PLAN_3.0/11 section 9.4; D-38,
                                D-85, D-119)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   Is @value acceptable for the new heater field @field_code (app.fn_new_record_fields)? @parent_value is the value of the
   field that holds the list's parent code (the category, for an object type). Exactly one row with `problem`: NULL when
   acceptable, otherwise a plain-English reason. Used by app.usp_new_record_submit and app.usp_new_record_complete, so
   the rule lives in ONE place. (app.fn_value_check cannot be used: it checks a target of an existing object.)
     - not a field of the new heater form
     - longer than the field (not for DATE)
     - DECIMAL / INTEGER / DATE format (as app.fn_value_check: yyyy-mm-dd for a date)
     - CLASS: a currently valid class of class type 002 (equipment); classes without characteristics are not known to
       ref.class_characteristic_def and cannot be picked (gap G33, DA-53)
     - DOMAIN: an active code of the list under the parent code; the user status on a create only a code allowed_on_create
       (AVFS, NOPE, OPER in the seed; handoff section 13.2). Other lists: any active code [INFERRED: their allowed_on_create
       flags are not described for header lists]. A list with no active code at all is not checked (not loaded yet).
   A blank value is not checked here: the procedures treat blank as "not given".
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_new_record_problem
(
    @field_code   nvarchar(64),
    @value        nvarchar(400),
    @parent_value nvarchar(400)
)
RETURNS TABLE
AS
RETURN
(
    SELECT
        CAST(
            CASE
                WHEN f.field_code IS NULL
                    THEN N'"' + LEFT(ISNULL(@field_code, N''), 64) + N'" is not a field of the new heater form'
                WHEN f.max_length IS NOT NULL AND f.data_type <> N'DATE' AND LEN(v.val) > f.max_length
                    THEN f.label + N' is longer than ' + CAST(f.max_length AS nvarchar(10)) + N' characters'
                WHEN f.data_type = N'DECIMAL'
                     AND (   STUFF(v.val, 1, CASE WHEN LEFT(v.val, 1) = N'-' THEN 1 ELSE 0 END, N'') LIKE N'%[^0-9.]%'
                          OR v.val NOT LIKE N'%[0-9]%'
                          OR v.val LIKE N'%.%.%')
                    THEN f.label + N' must be a number: digits, one decimal point, an optional minus sign'
                WHEN f.data_type = N'DECIMAL' AND CHARINDEX(N'.', v.val) > 0
                     AND LEN(v.val) - CHARINDEX(N'.', v.val) > ISNULL(f.decimals, 4)
                    THEN f.label + N' has more than ' + CAST(ISNULL(f.decimals, 4) AS nvarchar(10)) + N' decimals'
                WHEN f.data_type = N'INTEGER'
                     AND (STUFF(v.val, 1, CASE WHEN LEFT(v.val, 1) = N'-' THEN 1 ELSE 0 END, N'') LIKE N'%[^0-9]%' OR v.val NOT LIKE N'%[0-9]%')
                    THEN f.label + N' must be a whole number'
                WHEN f.data_type = N'DATE'
                     AND (v.val NOT LIKE N'[12][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]' OR TRY_CONVERT(date, v.val, 23) IS NULL)
                    THEN f.label + N' must be a date written yyyy-mm-dd'
                WHEN f.list_kind = N'CLASS'
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                                     WHERE d.class_type = N'002' AND ISNULL(d.is_currently_valid, 1) = 1
                                       AND d.class COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not a currently valid equipment class'
                WHEN f.list_kind = N'DOMAIN'
                     AND EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d0 WHERE d0.domain = f.domain_name AND d0.is_active = 1)
                     AND NOT EXISTS (SELECT 1 FROM app.vw_ref_domain_value AS d
                                     WHERE d.domain = f.domain_name
                                       AND ISNULL(d.parent_code, N'') = CASE WHEN f.parent_field_code IS NULL THEN N'' ELSE ISNULL(LTRIM(RTRIM(@parent_value)), N'') END
                                       AND d.is_active = 1
                                       AND (f.on_create_only = 0 OR d.allowed_on_create = 1)
                                       AND d.code COLLATE Latin1_General_BIN2 = v.val COLLATE Latin1_General_BIN2)
                    THEN N'"' + LEFT(v.val, 40) + N'" is not an allowed code of ' + f.label
                         + CASE WHEN f.on_create_only = 1 THEN N' for new equipment' ELSE N'' END
                ELSE NULL
            END AS nvarchar(400)) AS problem
    FROM (SELECT LTRIM(RTRIM(@value)) AS val) AS v
    OUTER APPLY (SELECT TOP (1) x.* FROM app.fn_new_record_fields() AS x WHERE x.field_code = @field_code) AS f
);
