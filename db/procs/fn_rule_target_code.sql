/* =====================================================================
   app.fn_rule_target_code      APP-5; FINAL_PLAN_2.0/03 section 4.2 (target codes), handoff 7.1 (rule output)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads nothing.
   Used by: app.usp_request_from_rule_results (MIG-4, which carried this rule inline until APP-5) and
   app.vw_equipment_rule_status (the S-5 "Fix" button). One home for "which request target does a rule result name".

   Input: the explicit target of one rule result (entity_type, target_table, column_name, characteristic_name,
   class_name, change_action), its proposed value and (MIG-9) its current value. Output: ONE row
     target_code    the code app.usp_request_create accepts (03 section 4.2), or NULL when the result names nothing a
                    request can change:
                      REPLACE_CLASS (MIG-9, D-75; handoff 7.1: current_value = the class replaced,
                      proposed_value / class_name = the new class)                 R:<current class> (value: the new class;
                                                                                    no current value: NULL)
                      ADD_CLASS, or target equipment_class / floc_class      K:<class>          (value: the class)
                      target equipment / floc with a column                  H:<table>.<column>
                      target equipment_ / floc_characteristic                C:<class>:<char>, or C:*:<char> without a class
     request_value  the value the request proposes: the class for K:, else the proposed value (may be NULL: a
                    "needs value" request)
   Whether the code is allowed on that object at that moment is not decided here: app.fn_request_targets and
   app.usp_request_create decide (a functional_location column gives H:equipment.functional_location here and is
   refused there, F-03).
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_rule_target_code
(
    @entity_type         nvarchar(10),
    @target_table        nvarchar(64),
    @column_name         nvarchar(128),
    @characteristic_name nvarchar(30),
    @class_name          nvarchar(20),
    @change_action       nvarchar(16),
    @proposed_value      nvarchar(400),
    @current_value       nvarchar(400)
)
RETURNS TABLE
AS
RETURN
SELECT
    CAST(CASE
        WHEN @change_action = N'REPLACE_CLASS' AND @current_value IS NOT NULL
             AND ((@entity_type = N'EQUIPMENT' AND @target_table IN (N'equipment', N'equipment_class')) OR (@entity_type = N'FLOC' AND @target_table IN (N'floc', N'floc_class')))
            THEN N'R:' + @current_value
        WHEN @change_action = N'REPLACE_CLASS' THEN NULL
        WHEN (@change_action = N'ADD_CLASS' OR @target_table IN (N'equipment_class', N'floc_class')) AND ISNULL(@class_name, @proposed_value) IS NOT NULL
             AND ((@entity_type = N'EQUIPMENT' AND @target_table IN (N'equipment', N'equipment_class')) OR (@entity_type = N'FLOC' AND @target_table IN (N'floc', N'floc_class')))
            THEN N'K:' + ISNULL(@class_name, @proposed_value)
        WHEN ISNULL(@change_action, N'SET') = N'SET' AND @column_name IS NOT NULL
             AND ((@entity_type = N'EQUIPMENT' AND @target_table = N'equipment') OR (@entity_type = N'FLOC' AND @target_table = N'floc'))
            THEN N'H:' + @target_table + N'.' + @column_name
        -- V4-5 (D-154): his ATLAS attribute named without a class (e.g. HEATER_FIRED_MISSING on FIRED_UNFIRED) is the
        -- catalogued ATTRIBUTE field, not a SAP characteristic: his build resolves it (handoff v0.4 5.4, 6.1)
        WHEN ISNULL(@change_action, N'SET') = N'SET' AND @characteristic_name IS NOT NULL AND @class_name IS NULL
             AND @entity_type = N'EQUIPMENT' AND @target_table = N'equipment_characteristic'
             AND EXISTS (SELECT 1 FROM app.field_catalog AS fc
                         WHERE fc.entity_type = N'EQUIPMENT' AND fc.class_rule = N'ATTRIBUTE' AND fc.is_active = 1 AND fc.is_editable = 1
                           AND fc.characteristic_name = @characteristic_name)
            THEN (SELECT TOP (1) N'F:' + fc.field_code FROM app.field_catalog AS fc
                  WHERE fc.entity_type = N'EQUIPMENT' AND fc.class_rule = N'ATTRIBUTE' AND fc.is_active = 1 AND fc.is_editable = 1
                    AND fc.characteristic_name = @characteristic_name
                  ORDER BY fc.field_code)
        WHEN ISNULL(@change_action, N'SET') = N'SET' AND @characteristic_name IS NOT NULL
             AND ((@entity_type = N'EQUIPMENT' AND @target_table = N'equipment_characteristic') OR (@entity_type = N'FLOC' AND @target_table = N'floc_characteristic'))
            THEN N'C:' + ISNULL(@class_name, N'*') + N':' + @characteristic_name
        ELSE NULL END AS nvarchar(200)) AS target_code,
    CAST(CASE
        WHEN @change_action = N'REPLACE_CLASS' THEN ISNULL(@proposed_value, @class_name)
        WHEN (@change_action = N'ADD_CLASS' OR @target_table IN (N'equipment_class', N'floc_class')) AND ISNULL(@class_name, @proposed_value) IS NOT NULL
             AND ((@entity_type = N'EQUIPMENT' AND @target_table IN (N'equipment', N'equipment_class')) OR (@entity_type = N'FLOC' AND @target_table IN (N'floc', N'floc_class')))
            THEN ISNULL(@class_name, @proposed_value)
        ELSE @proposed_value END AS nvarchar(400)) AS request_value;
