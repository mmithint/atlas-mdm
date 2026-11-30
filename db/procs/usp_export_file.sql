/* =====================================================================
   app.usp_export_file          APP-9b; EXP-02 (PLAN_3.0/11 section 10; D-138); function getEvolveFile
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_export_reads.sql

   Where the file of ONE export batch is, for the function getEvolveFile, which reads it from OneLake with the app's
   identity and hands it to the admin's browser (the browser never gets a storage URL or a token, as photos, D-112).
   The data engineer's file_path (handoff 11.5: "Download link (ATLAS_LH Files/evolve)") is accepted as a lakehouse
   path ("Files/evolve/...") or a full OneLake URL holding "/Files/evolve/"; its exact form is DA-65. Whatever the form,
   the returned lakehouse_path must start with Files/evolve/, end in .xlsx and hold no "..": the function never reads
   outside that folder.
   Who: an admin - else 50890. Refusals: 50891 unknown batch; 50893 the batch has no file (NO_FILE or no path);
   50894 the path is not a .xlsx under Files/evolve/.
   One row: batch_id, lakehouse_path, file_name
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_export_file
    @actor_email nvarchar(256),
    @batch_id    int
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @raw nvarchar(400), @status nvarchar(12), @path nvarchar(400), @at int;
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50890, N'Only an admin can open EVOLVE export.', 1;
    SELECT @raw = NULLIF(LTRIM(RTRIM(b.file_path)), N''), @status = b.status
    FROM app.vw_evolve_export_batch AS b WHERE b.batch_id = @batch_id;
    IF @@ROWCOUNT = 0
        THROW 50891, N'That export batch does not exist.', 1;
    IF @raw IS NULL OR @status = N'NO_FILE'
        THROW 50893, N'This batch has no file: every line was held back, or the file is not written yet.', 1;

    SET @raw = REPLACE(@raw, N'\', N'/');
    SET @at = CHARINDEX(N'/Files/evolve/', N'/' + @raw);
    SET @path = CASE WHEN @at > 0 THEN SUBSTRING(N'/' + @raw, @at + 1, 400) END;
    IF @path IS NULL OR @path NOT LIKE N'Files/evolve/_%.xlsx' OR CHARINDEX(N'..', @path) > 0 OR CHARINDEX(N'?', @path) > 0
        THROW 50894, N'The batch''s file path is not an .xlsx file under Files/evolve/; ask the data engineer (DA-65).', 1;

    SELECT @batch_id AS batch_id,
           CAST(@path AS nvarchar(400)) AS lakehouse_path,
           CAST(RIGHT(@path, CHARINDEX(N'/', REVERSE(@path)) - 1) AS nvarchar(200)) AS file_name;
END
