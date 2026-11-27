/* =====================================================================
   app.fn_target_current_value  MIG-2 helper; FINAL_PLAN_2.0/04 MIG-2 item 4
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Needs app.fn_request_targets.

   Finds the target a request already names (its stored columns, 09 section 4.1) in the allow-list of its object,
   and returns that row of app.fn_request_targets: the current golden value, the class it is read under, the data
   type, the value list. So the approval checks, a resubmission and the creation all judge a value against the same
   row (one place for the rule).

   Matching (at most one row):
     @field_code given   the catalogued row F:<field_code> (a request created through a raw code that a catalogued
                         field shadows stores that field's code, app.usp_request_create)
     @field_code NULL    the raw row (H, C, K or R) with the same table, column, characteristic and action; class: the
                         request's class_name, or the C:* row when the request names none
   REPLACE_CLASS (MIG-9): the caller passes the class BEING REPLACED as @class_name (the request's old_value; its
   class_name holds the new class), so the R:<class> row is found while that class is still assigned.
   Output: the columns of app.fn_request_targets. No row: the object is gone, or the target is no longer offered
   (class unassigned, field switched off).
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_target_current_value
(
    @entity_type         nvarchar(10),
    @atlas_entity_id     int,
    @field_code          nvarchar(64),
    @target_table        nvarchar(64),
    @column_name         nvarchar(128),
    @class_name          nvarchar(20),
    @characteristic_name nvarchar(30),
    @change_action       nvarchar(16)
)
RETURNS TABLE
AS
RETURN
(
    SELECT TOP (1) t.*
    FROM app.fn_request_targets(@entity_type, @atlas_entity_id) AS t
    WHERE t.target_table = @target_table
      AND t.change_action = @change_action
      AND ISNULL(t.column_name, N'') = ISNULL(@column_name, N'')
      AND ISNULL(t.characteristic_name, N'') = ISNULL(@characteristic_name, N'')
      AND (   (@field_code IS NOT NULL AND t.target_kind = N'F' AND t.field_code = @field_code)
           OR (@field_code IS NULL AND t.target_kind <> N'F'
               AND (   (t.target_kind = N'H')
                    OR (t.target_kind = N'K' AND t.class_name = @class_name)
                    OR (t.target_kind = N'R' AND t.class_name = @class_name)
                    OR (t.target_kind = N'C' AND ISNULL(t.class_name, N'*') = ISNULL(@class_name, N'*')))))
    ORDER BY t.display_order
);
