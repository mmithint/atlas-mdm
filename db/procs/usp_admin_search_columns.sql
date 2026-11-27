/* =====================================================================
   app.usp_admin_search_columns APP-9a; ADM-10, SRCH-10 (PLAN_3.0/11 sections 1 and 5, D-73); function getRoleSearchColumns
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_search_columns.sql

   Who: an admin - else 50400.
   Result set 1, the mapping: role_name, column_key, position, updated_by, updated_at_utc (ordered by role, position)
   Result set 2, the column names a mapping may use: the output columns of app.vw_equipment_search (column_key,
     ordinal). The screen offers only the Equipment search columns a person can show (PLAN_3.0/11 section 1).
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_search_columns
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;

    SELECT CAST(s.role_name AS nvarchar(64)) AS role_name, CAST(s.column_key AS nvarchar(64)) AS column_key, s.position,
           CAST(s.updated_by AS nvarchar(256)) AS updated_by, s.updated_at_utc
    FROM app.role_search_column AS s
    ORDER BY s.role_name, s.position, s.column_key;

    SELECT CAST(c.name AS nvarchar(64)) AS column_key, CAST(c.column_id AS int) AS ordinal
    FROM sys.columns AS c
    WHERE c.object_id = OBJECT_ID(N'app.vw_equipment_search')
    ORDER BY c.column_id;
END
