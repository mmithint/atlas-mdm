/* =====================================================================
   refresh_app_modules.sql   Read cutover (PLAN_3.0 step 2.2): refresh the stored metadata of every view and function in
                             schema app, after the first-level views changed shape (his column names, D-89; his tables, D-92).
   A view or function that is not schema-bound keeps the column list it had when it was created. sp_refreshsqlmodule
   rebuilds it; one that names a column that no longer exists fails here, by name, instead of later on a screen.
   Two passes (a view refreshed in pass 1 can make a dependent view refreshable in pass 2); only pass 2 failures count.
   Reads and refreshes metadata only. Prints counts and the names of app objects that fail.
   ===================================================================== */
SET NOCOUNT ON;

DECLARE @name nvarchar(300), @pass int = 1, @ok int, @bad int, @list nvarchar(4000);
DECLARE @mods TABLE (name nvarchar(300) NOT NULL PRIMARY KEY);
INSERT INTO @mods (name)
SELECT N'app.' + QUOTENAME(o.name)
FROM sys.objects AS o
JOIN sys.sql_modules AS m ON m.object_id = o.object_id
WHERE o.schema_id = SCHEMA_ID(N'app') AND o.type IN (N'V', N'IF', N'FN', N'TF') AND m.is_schema_bound = 0;

WHILE @pass <= 2
BEGIN
    SELECT @ok = 0, @bad = 0, @list = N'';
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM @mods ORDER BY name;
    OPEN c;
    FETCH NEXT FROM c INTO @name;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        BEGIN TRY
            EXEC sys.sp_refreshsqlmodule @name = @name;
            SET @ok += 1;
        END TRY
        BEGIN CATCH
            SET @bad += 1;
            IF LEN(@list) < 3500 SET @list += N' ' + @name + N' (' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N');';
        END CATCH;
        FETCH NEXT FROM c INTO @name;
    END
    CLOSE c;
    DEALLOCATE c;
    SET @pass += 1;
END

IF @bad = 0 PRINT 'OK   refresh: ' + CAST(@ok AS varchar(12)) + ' app views and functions refreshed';
ELSE PRINT 'FAIL refresh: ' + CAST(@bad AS varchar(12)) + ' app view(s) or function(s) do not compile against the new first-level views:' + @list;
