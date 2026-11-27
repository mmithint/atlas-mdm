/* =====================================================================
   app.usp_search_default_columns  APP-9a; SRCH-10 (PLAN_3.0/11 section 1, D-73); function getMySearchColumns
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_search_columns.sql

   The Equipment search columns a person sees when they open the page: every column mapped to any active role they
   hold (USER, GROUP through an active membership of an active group, and GeneralViewer for every registered person,
   as app.fn_requester_rights reads it), each at its SMALLEST position across those roles. The screen breaks ties by
   its standard column order. No row = no mapping: the screen shows the standard default columns.
   Any registered person may call it (no admin check): it returns only column names.
   Result: zero or more rows (column_key, position), ordered by position. Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_search_default_columns
    @actor_email nvarchar(256)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @e nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @reg bit = ISNULL((SELECT u.is_registered FROM app.fn_requester_rights(@e) AS u), 0);

    SELECT CAST(s.column_key AS nvarchar(64)) AS column_key, CAST(MIN(s.position) AS smallint) AS position
    FROM app.role_search_column AS s
    JOIN app.role AS ro ON ro.role_name = s.role_name AND ro.is_active = 1
    WHERE @reg = 1
      AND (   ro.role_name = N'GeneralViewer'
           OR EXISTS (SELECT 1
                      FROM app.principal_role_assignment AS a
                      WHERE a.is_active = 1 AND a.role_name = ro.role_name
                        AND (   (a.principal_type = N'USER' AND a.principal_key = @e)
                             OR (a.principal_type = N'GROUP'
                                 AND EXISTS (SELECT 1 FROM app.group_membership AS m
                                             JOIN app.security_group AS g ON g.group_key = m.group_key AND g.is_active = 1
                                             WHERE m.is_active = 1 AND m.user_email = @e AND m.group_key = a.principal_key)))))
    GROUP BY s.column_key
    ORDER BY MIN(s.position), s.column_key;
END
