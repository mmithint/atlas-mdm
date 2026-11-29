/* =====================================================================
   app.usp_file_register        APP-7a Field view, FV-12 (photos; decisions D-09, D-82, D-110; 09 section 5.2)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_file_register.sql

   Indexes ONE photo of a field visit, after the function has written the file to the lakehouse Files area through
   OneLake (spike S4). The visit is sent first; each photo follows on its own (D-110), so a failed photo never loses the
   visit. The photo belongs to the visit, and through it to the equipment and to every request the visit created
   (app.usp_file_list).
   APP-7b (D-120): a new heater visit (submission_kind NEW_EQUIPMENT, from Field view or the desktop form) has no
   equipment yet: its photos are linked to the visit's request (request_id) and its parent FLOC (link_basis FLOC), with
   the P&ID tag or Tech ID the request proposes. When gold creates the heater, the request carries the new ATLAS id.
   Checks: the caller may submit; the visit exists and is the caller's; the slot is one of the form's four; JPEG or PNG;
   size 1 byte to PHOTO_MAX_BYTES; the path is the one the function makes, Files/App/images/<visit id>/...; at most 20 photos
   per visit; the same path only once.
   Output: one row (file_id, photo_slot, file_name, size_bytes) and @o_file_id.
   Refusals: 50701 may not submit, 50702 unknown visit or another person's, 50703 slot, 50704 file type, 50705 size,
   50706 path, 50707 too many photos, 50708 already registered.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_file_register
    @uploaded_by     nvarchar(256),
    @submission_id   uniqueidentifier,
    @photo_slot      nvarchar(20),
    @file_path       nvarchar(400),
    @file_name       nvarchar(200),
    @content_type    nvarchar(100),
    @size_bytes      bigint,
    @captured_at_utc datetime2(3) = NULL,
    @o_file_id       bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@uploaded_by)));
    DECLARE @reg bit = 0, @can bit = 0;
    SELECT @reg = u.is_registered, @can = u.can_submit_requests FROM app.fn_requester_rights(@by) AS u;
    IF ISNULL(@reg, 0) = 0 OR ISNULL(@can, 0) = 0
        THROW 50701, N'You are not registered, or your roles do not allow you to send change requests.', 1;

    DECLARE @eq int, @owner nvarchar(256), @kind nvarchar(20), @sub_req bigint, @sub_floc int;
    SELECT @eq = s.atlas_equipment_id, @owner = LOWER(s.submitted_by), @kind = s.submission_kind, @sub_req = s.request_id,
           @sub_floc = s.final_parent_atlas_floc_id
    FROM app.field_submission AS s WHERE s.submission_id = @submission_id;
    IF @owner IS NULL OR @owner <> @by
        THROW 50702, N'Unknown field visit, or the visit is another person''s.', 1;

    SET @photo_slot = UPPER(LTRIM(RTRIM(@photo_slot)));
    IF @photo_slot IS NULL OR @photo_slot NOT IN (N'VESSEL_NAMEPLATE', N'BURNER_NAMEPLATES', N'FACILITY_SIGNAGE', N'WIDE_VIEW')
        THROW 50703, N'Unknown photo slot: Vessel Nameplate, Burner Nameplate(s), Facility Signage or Wide Images of Equipment.', 1;
    SET @content_type = LOWER(LTRIM(RTRIM(@content_type)));
    IF @content_type IS NULL OR @content_type NOT IN (N'image/jpeg', N'image/png')
        THROW 50704, N'A photo must be a JPEG or PNG image.', 1;
    DECLARE @max bigint = ISNULL(TRY_CAST((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'PHOTO_MAX_BYTES') AS bigint), 10485760);
    IF @size_bytes IS NULL OR @size_bytes < 1 OR @size_bytes > @max
        THROW 50705, N'The photo is empty or larger than the limit (setting PHOTO_MAX_BYTES).', 1;
    IF @file_path IS NULL OR @file_path NOT LIKE N'Files/App/images/' + CAST(@submission_id AS nvarchar(36)) + N'/%'
       OR @file_path LIKE N'%..%' OR LEN(@file_path) > 400
        THROW 50706, N'The file path is not the visit''s photo folder.', 1;
    IF (SELECT COUNT(*) FROM app.file_index AS f WHERE f.submission_id = @submission_id AND f.is_active = 1) >= 20
        THROW 50707, N'A visit holds at most 20 photos.', 1;
    IF EXISTS (SELECT 1 FROM app.file_index AS f WHERE f.file_path = @file_path)
        THROW 50708, N'That photo is already registered.', 1;

    DECLARE @floc int, @fl nvarchar(40), @tag nvarchar(25), @pid nvarchar(60) = NULL, @entity nvarchar(10) = N'EQUIPMENT',
            @basis nvarchar(20) = N'EQUIPMENT', @req bigint = NULL;
    SELECT @floc = e.atlas_floc_id, @fl = e.functional_location, @tag = e.equipment_tag_number
    FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @eq;
    IF @kind = N'NEW_EQUIPMENT'
    BEGIN
        SELECT @floc = f.atlas_floc_id, @fl = f.functional_location FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @sub_floc;
        SELECT @tag = LEFT(v.value, 25) FROM app.new_record_value AS v WHERE v.request_id = @sub_req AND v.field_code = N'EQUIPMENT_TAG_NUMBER';
        SELECT @pid = LEFT(v.value, 60) FROM app.new_record_value AS v WHERE v.request_id = @sub_req AND v.field_code = N'PID_TAG';
        SELECT @entity = N'EQUIPMENT', @basis = N'FLOC', @req = @sub_req;
    END

    INSERT INTO app.file_index
        (file_type, photo_slot, storage_area, file_path, file_name, content_type, size_bytes, entity_type, atlas_equipment_id,
         atlas_floc_id, functional_location, equipment_tag_number, pid_tag, request_id, submission_id, document_number, sheet,
         revision, link_basis, captured_at_utc, uploaded_by, uploaded_at_utc, is_active)
    VALUES
        (N'PHOTO', @photo_slot, N'LAKEHOUSE_FILES', @file_path, LEFT(ISNULL(NULLIF(LTRIM(RTRIM(@file_name)), N''), N'photo'), 200),
         @content_type, @size_bytes, @entity, @eq, @floc, @fl, @tag, @pid, @req, @submission_id, NULL, NULL,
         NULL, @basis, @captured_at_utc, @by, SYSUTCDATETIME(), 1);
    SET @o_file_id = SCOPE_IDENTITY();

    SELECT @o_file_id AS file_id, @photo_slot AS photo_slot, LEFT(ISNULL(NULLIF(LTRIM(RTRIM(@file_name)), N''), N'photo'), 200) AS file_name,
           @size_bytes AS size_bytes;
END;
