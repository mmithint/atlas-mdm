/* =====================================================================
   app.usp_admin_search_columns_save  APP-9a; ADM-10, SRCH-10 (PLAN_3.0/11 sections 1 and 5, D-73);
                                      function saveRoleSearchColumns
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_search_columns.sql

   Replaces the Equipment search columns of one role. @column_keys_json is a JSON array of column names of
   app.vw_equipment_search in the order they are shown, e.g. ["equipment_tag_number","manufacturer"]; position = the
   place in the array (1 to 99). An empty array removes the mapping (the role's people then see the standard columns).
   Who: an admin - else 50400. Refusals: 50461 the role is unknown; 50460 the list is not a JSON array of names, has
   more than 99 names, repeats a name, or names a column the view does not have.
   One app.admin_audit_log row (area SEARCH_COLUMNS; CREATE, UPDATE or DELETE) in the same transaction; nothing is
   logged when the list is unchanged.
   Result (when @emit_result = 1): ONE row (role_name, column_count).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_search_columns_save
    @actor_email      nvarchar(256),
    @role_name        nvarchar(64),
    @column_keys_json nvarchar(4000),
    @emit_result      bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @r nvarchar(64) = LTRIM(RTRIM(@role_name));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can change search columns.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.role AS x WHERE x.role_name = @r)
        THROW 50461, N'There is no role with that name.', 1;
    IF @column_keys_json IS NULL OR ISJSON(@column_keys_json) = 0 OR LEFT(LTRIM(@column_keys_json), 1) <> N'['
        THROW 50460, N'The columns must be a list of column names.', 1;

    DECLARE @cols TABLE (column_key nvarchar(200) NOT NULL, position int NOT NULL, kind int NOT NULL);
    INSERT INTO @cols (column_key, position, kind)
    SELECT LTRIM(RTRIM(j.value)), CAST(j.[key] AS int) + 1, j.type FROM OPENJSON(@column_keys_json) AS j;
    IF EXISTS (SELECT 1 FROM @cols WHERE kind <> 1 OR column_key = N'' OR LEN(column_key) > 64)
       OR (SELECT COUNT(*) FROM @cols) > 99
       OR (SELECT COUNT(*) FROM @cols) <> (SELECT COUNT(DISTINCT column_key) FROM @cols)
       OR EXISTS (SELECT 1 FROM @cols AS c
                  WHERE NOT EXISTS (SELECT 1 FROM sys.columns AS sc WHERE sc.object_id = OBJECT_ID(N'app.vw_equipment_search') AND sc.name = c.column_key))
        THROW 50460, N'The list names a column twice, has more than 99 columns, or names a column Equipment search does not have.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @old nvarchar(max), @new nvarchar(max), @act nvarchar(12), @area nvarchar(20) = N'SEARCH_COLUMNS', @key nvarchar(200) = @r;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION admin_search_columns_save;

        SET @old = (SELECT s.column_key, s.position FROM app.role_search_column AS s WITH (UPDLOCK, HOLDLOCK)
                    WHERE s.role_name = @r ORDER BY s.position FOR JSON PATH);
        DELETE FROM app.role_search_column WHERE role_name = @r;
        INSERT INTO app.role_search_column (role_name, column_key, position, updated_by, updated_at_utc)
        SELECT @r, CAST(c.column_key AS nvarchar(64)), CAST(c.position AS smallint), @by, SYSUTCDATETIME() FROM @cols AS c;
        SET @new = (SELECT s.column_key, s.position FROM app.role_search_column AS s WHERE s.role_name = @r ORDER BY s.position FOR JSON PATH);

        IF ISNULL(@old, N'') <> ISNULL(@new, N'')
        BEGIN
            SET @act = CASE WHEN @old IS NULL THEN N'CREATE' WHEN @new IS NULL THEN N'DELETE' ELSE N'UPDATE' END;
            EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @act, @old_value_json = @old, @new_value_json = @new;
        END

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION admin_search_columns_save;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(@r AS nvarchar(64)) AS role_name, CAST((SELECT COUNT(*) FROM app.role_search_column AS s WHERE s.role_name = @r) AS int) AS column_count;
END
