/* =====================================================================
   app.usp_admin_audit_write    APP-9a; ADM-12 (PLAN_3.0/11 section 5), PLAN_3.0/09 section 3 (app.admin_audit_log)
   Single statement per file; CREATE OR ALTER, safe to run again.

   Writes ONE row of the Admin change log. Called only by the Admin write procedures, inside their own transaction,
   after their change: if the change is rolled back, so is its log row. Never called by a function.
   The before / after snapshots are JSON made by the caller (FOR JSON PATH), cut to 4,000 characters.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_audit_write
    @changed_by     nvarchar(256),
    @area           nvarchar(20),
    @object_key     nvarchar(200),
    @action         nvarchar(12),
    @old_value_json nvarchar(max) = NULL,
    @new_value_json nvarchar(max) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO app.admin_audit_log (changed_by, area, object_key, action, old_value_json, new_value_json)
    VALUES (LOWER(LTRIM(RTRIM(@changed_by))), @area, LEFT(@object_key, 200), @action,
            LEFT(@old_value_json, 4000), LEFT(@new_value_json, 4000));
END
