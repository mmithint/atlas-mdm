/* =====================================================================
   app.usp_file_get             APP-7a, FV-16 (decision D-110)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_file_register.sql

   Where ONE active photo is stored, for the function getPhoto, which reads it from OneLake with the app's token and
   hands the picture to the browser (the browser never gets a storage URL or a token). Viewing is open to every
   signed-in person (POC-APP-04). One row: file_id, file_path, file_name, content_type, size_bytes.
   Refusal: 50710 unknown or withdrawn photo.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_file_get
    @file_id bigint
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT EXISTS (SELECT 1 FROM app.file_index AS f WHERE f.file_id = @file_id AND f.is_active = 1 AND f.storage_area = N'LAKEHOUSE_FILES')
        THROW 50710, N'That photo does not exist or was withdrawn.', 1;
    SELECT f.file_id, f.file_path, f.file_name, f.content_type, f.size_bytes
    FROM app.file_index AS f
    WHERE f.file_id = @file_id;
END;
