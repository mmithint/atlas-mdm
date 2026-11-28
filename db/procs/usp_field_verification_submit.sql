/* =====================================================================
   app.usp_field_verification_submit   APP-7a Field view, FV-04 to FV-14 (PLAN_3.0/03 section 4.7; decisions D-82, D-84,
                                       D-107, D-108, D-110; 09 sections 5.0, 5.1)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_field_submission.sql

   One field visit to an EXISTING equipment ("Send", B16). New equipment ("not found in search below") is the new heater
   request (APP-7b), not this procedure.

   Input
     @submitted_by        the caller's e-mail (resolved by the function from the token)
     @submission_id       made by the browser once per visit: sending the same visit again (a retry after a lost
                          answer) does not create anything twice, it returns the visit already stored
     @atlas_equipment_id  the equipment picked under the location
     @on_site             YES (found & exists on site) or NO (found but does not exist on site: the visit is recorded,
                          no marks, no values, no request; D-82)
     @search_mode, @business_unit, @sub_asset, @facility, @well, @final_parent_atlas_floc_id, @latitude, @longitude,
     @device_entry_utc, @form_version   the visit's location and device facts
     @marks_json          [{"field_code", "mark", "value_shown", "new_value"}] for the nine checked fields; mark
                          VERIFIED_CORRECT, CORRECTION_REQUIRED (needs new_value) or DID_NOT_VERIFY; a field left out is
                          stored as DID_NOT_VERIFY (POC-APP-19: nothing counts as verified unless marked)
     @values_json         [{"field_code", "new_value"}] for the eight attributes; a blank value is ignored (D-82)

   What it does, in ONE transaction (all or nothing):
     1  app.field_submission (kind VERIFY, existing_equipment FOUND)
     2  one app.field_verification row per checked field: the mark, the value shown, the corrected value
     3  each CORRECTION_REQUIRED -> app.usp_request_create, source FIELD, with this visit's id (so the class corrections
        pass the admin-only rule, D-108). Target: F:<field>; equipment class R:<primary class> (K:<class> when it has
        none); FLOC class the same on the equipment's FLOC (entity FLOC)
     4  each attribute value -> a VALUE_ENTERED row; when it differs from gold's value (as text, or as a number for a
        number field) also a request on F:<attribute>
     5  the request's outcome is kept on the row: CREATED, or DUPLICATE_SUPPRESSED / BLOCKED_INCOMPATIBLE with the OTHER
        request's id (one open request per change: the same correction links to it; a different one is refused, 50625)
   A refusal of app.usp_request_create (value not acceptable, same as now, target not offered) rolls the whole visit back
   and is raised again as 50620 with the field's label in front, so the person can fix that field and send again.
   Then the visit is returned by app.usp_field_submission_read (its result sets) unless @emit_result = 0 (tests: no rows
   are printed). Its own transaction, or a savepoint inside a caller's. Never call it from INSERT ... EXEC
   (app.usp_request_create uses INSERT ... EXEC itself).

   Refusals: 50601 not registered / may not submit, 50602 the visit id is another person's, 50603 equipment not in gold,
   50604 location not in gold, 50605 the equipment is not at or below the location, 50606 answers missing or not
   allowed (not-found branch, on-site answer, mode), 50610 a field not on the form, 50611 a field twice, 50612 unknown mark,
   50613 a correction without a value, 50614 marks or values for equipment not on site, 50615 JSON not valid,
   50620 a field's request was refused (its message follows), 50625 a different change to the same target is already open.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_field_verification_submit
    @submitted_by               nvarchar(256),
    @submission_id              uniqueidentifier,
    @atlas_equipment_id         int,
    @on_site                    nvarchar(12),
    @search_mode                nvarchar(20),
    @business_unit              nvarchar(100) = NULL,
    @sub_asset                  nvarchar(100) = NULL,
    @facility                   nvarchar(100) = NULL,
    @well                       nvarchar(100) = NULL,
    @final_parent_atlas_floc_id int,
    @latitude                   decimal(9,6)  = NULL,
    @longitude                  decimal(9,6)  = NULL,
    @device_entry_utc           datetime2(3)  = NULL,
    @form_version               nvarchar(20)  = N'FV-1',
    @marks_json                 nvarchar(max) = NULL,
    @values_json                nvarchar(max) = NULL,
    @emit_result                bit           = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@submitted_by)));
    DECLARE @msg nvarchar(2048);

    /* ---- who ---------------------------------------------------------------------------------------------------- */
    DECLARE @reg bit = 0, @can bit = 0;
    SELECT @reg = u.is_registered, @can = u.can_submit_requests FROM app.fn_requester_rights(@by) AS u;
    IF ISNULL(@reg, 0) = 0 OR ISNULL(@can, 0) = 0
        THROW 50601, N'You are not registered, or your roles do not allow you to send change requests.', 1;
    IF @submission_id IS NULL
        THROW 50606, N'The visit has no id (the screen makes one).', 1;

    /* ---- a visit already stored: return it (a retry), never a second copy ------------------------------------------ */
    IF EXISTS (SELECT 1 FROM app.field_submission AS s WHERE s.submission_id = @submission_id)
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM app.field_submission AS s WHERE s.submission_id = @submission_id AND LOWER(s.submitted_by) = @by)
            THROW 50602, N'That visit id belongs to another person.', 1;
        IF @emit_result = 1 EXEC app.usp_field_submission_read @submission_id = @submission_id;
        RETURN;
    END

    /* ---- what ---------------------------------------------------------------------------------------------------- */
    SET @on_site = UPPER(LTRIM(RTRIM(@on_site)));
    SET @search_mode = UPPER(LTRIM(RTRIM(@search_mode)));
    IF @on_site IS NULL OR @on_site NOT IN (N'YES', N'NO')
        THROW 50606, N'Answer "Select an Option": the equipment exists on site (YES) or does not (NO). Equipment not found in the search is a new heater request.', 1;
    IF @search_mode IS NULL OR @search_mode NOT IN (N'MANUAL_FACILITY', N'MANUAL_WELL', N'GEO_FACILITY', N'GEO_WELL')
        THROW 50606, N'Choose how the location was found (manual or nearest, facility or well pad).', 1;

    DECLARE @eqnum bigint, @eq_floc int, @peq nvarchar(20), @pfl nvarchar(20), @final_fl nvarchar(40);
    SELECT @eqnum = e.equipment_number, @eq_floc = e.atlas_floc_id, @peq = e.primary_equip_class
    FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_equipment_id;
    IF @@ROWCOUNT = 0
        THROW 50603, N'That equipment is not in gold.', 1;
    SELECT @final_fl = f.functional_location FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @final_parent_atlas_floc_id;
    IF @final_fl IS NULL
        THROW 50604, N'The Final Parent Location is not in gold.', 1;
    SELECT @pfl = f.primary_floc_class FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @eq_floc;

    -- the equipment must sit at the location or below it (the location only finds equipment, F-03)
    DECLARE @up TABLE (atlas_floc_id int NOT NULL PRIMARY KEY);
    WITH chain AS
    (
        SELECT f.atlas_floc_id, f.parent_atlas_floc_id, 0 AS lvl FROM app.vw_gold_floc AS f WHERE f.atlas_floc_id = @eq_floc
        UNION ALL
        SELECT p.atlas_floc_id, p.parent_atlas_floc_id, c.lvl + 1
        FROM chain AS c JOIN app.vw_gold_floc AS p ON p.atlas_floc_id = c.parent_atlas_floc_id
        WHERE c.lvl < 10
    )
    INSERT INTO @up (atlas_floc_id) SELECT DISTINCT chain.atlas_floc_id FROM chain OPTION (MAXRECURSION 12);
    IF NOT EXISTS (SELECT 1 FROM @up AS u WHERE u.atlas_floc_id = @final_parent_atlas_floc_id)
        THROW 50605, N'That equipment is not installed at the chosen location or below it.', 1;

    /* ---- the marks and the values ---------------------------------------------------------------------------------- */
    IF (@marks_json IS NOT NULL AND ISJSON(@marks_json) = 0) OR (@values_json IS NOT NULL AND ISJSON(@values_json) = 0)
        THROW 50615, N'The marks or the values are not valid JSON.', 1;

    DECLARE @m TABLE
    (
        seq int IDENTITY(1,1) PRIMARY KEY, field_code nvarchar(64) NOT NULL, mark nvarchar(24) NULL,
        value_shown nvarchar(400) NULL, new_value nvarchar(400) NULL, form_section nvarchar(12) NULL, entity_type nvarchar(10) NULL,
        label nvarchar(100) NULL, data_type nvarchar(10) NULL, verification_id bigint NULL
    );
    INSERT INTO @m (field_code, mark, value_shown, new_value)
    SELECT UPPER(LTRIM(RTRIM(j.field_code))), UPPER(LTRIM(RTRIM(j.mark))), NULLIF(LTRIM(RTRIM(j.value_shown)), N''), NULLIF(LTRIM(RTRIM(j.new_value)), N'')
    FROM OPENJSON(ISNULL(@marks_json, N'[]')) WITH (field_code nvarchar(64) '$.field_code', mark nvarchar(24) '$.mark',
                                                    value_shown nvarchar(400) '$.value_shown', new_value nvarchar(400) '$.new_value') AS j;
    INSERT INTO @m (field_code, mark, value_shown, new_value)
    SELECT UPPER(LTRIM(RTRIM(j.field_code))), N'VALUE_ENTERED', NULL, NULLIF(LTRIM(RTRIM(j.new_value)), N'')
    FROM OPENJSON(ISNULL(@values_json, N'[]')) WITH (field_code nvarchar(64) '$.field_code', new_value nvarchar(400) '$.new_value') AS j
    WHERE NULLIF(LTRIM(RTRIM(j.new_value)), N'') IS NOT NULL;

    UPDATE m SET m.form_section = c.form_section, m.entity_type = c.entity_type, m.label = ISNULL(c.form_label, c.label), m.data_type = c.data_type
    FROM @m AS m JOIN app.field_catalog AS c ON c.field_code = m.field_code
    WHERE c.is_active = 1 AND c.applies_to <> N'NEW'
      AND ((m.mark = N'VALUE_ENTERED' AND c.form_section = N'ATTRIBUTE')
        OR (m.mark <> N'VALUE_ENTERED' AND c.form_section = N'CHECKED' AND c.is_key_verification_field = 1));

    SELECT TOP (1) @msg = N'"' + LEFT(m.field_code, 64) + N'" is not a field of the form here.' FROM @m AS m WHERE m.form_section IS NULL;
    IF @msg IS NOT NULL THROW 50610, @msg, 1;
    SELECT TOP (1) @msg = N'"' + LEFT(m.field_code, 64) + N'" is sent twice.' FROM @m AS m GROUP BY m.field_code HAVING COUNT(*) > 1;
    IF @msg IS NOT NULL THROW 50611, @msg, 1;
    SELECT TOP (1) @msg = N'Unknown mark for ' + m.label + N': use Verified Correct, Correction Required or Did Not Verify.'
    FROM @m AS m WHERE m.mark NOT IN (N'VERIFIED_CORRECT', N'CORRECTION_REQUIRED', N'DID_NOT_VERIFY', N'VALUE_ENTERED') OR m.mark IS NULL;
    IF @msg IS NOT NULL THROW 50612, @msg, 1;
    SELECT TOP (1) @msg = N'"' + m.label + N'" is marked Correction Required: enter the correct value.'
    FROM @m AS m WHERE m.mark = N'CORRECTION_REQUIRED' AND m.new_value IS NULL;
    IF @msg IS NOT NULL THROW 50613, @msg, 1;
    IF @on_site = N'NO' AND EXISTS (SELECT 1 FROM @m AS m WHERE m.mark IN (N'VERIFIED_CORRECT', N'CORRECTION_REQUIRED', N'VALUE_ENTERED'))
        THROW 50614, N'The equipment does not exist on site: the visit is recorded without checks or values.', 1;

    -- the checked fields not sent count as Did Not Verify (existing equipment, B13), only when on site
    IF @on_site = N'YES'
        INSERT INTO @m (field_code, mark, value_shown, new_value, form_section, entity_type, label, data_type)
        SELECT c.field_code, N'DID_NOT_VERIFY', NULL, NULL, c.form_section, c.entity_type, ISNULL(c.form_label, c.label), c.data_type
        FROM app.field_catalog AS c
        WHERE c.is_active = 1 AND c.form_section = N'CHECKED' AND c.is_key_verification_field = 1 AND c.applies_to <> N'NEW'
          AND NOT EXISTS (SELECT 1 FROM @m AS m WHERE m.field_code = c.field_code);
    ELSE
        DELETE FROM @m;

    /* ---- write, all or nothing ------------------------------------------------------------------------------------- */
    DECLARE @seq int, @n int, @field nvarchar(64), @mark nvarchar(24), @shown nvarchar(400), @newv nvarchar(400),
            @etype nvarchar(10), @label nvarchar(100), @dtype nvarchar(10), @eid int, @code nvarchar(200), @cls nvarchar(20),
            @current nvarchar(400), @needs_request bit, @vid bigint,
            @rid bigint, @rref nvarchar(12), @rout nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @errno int, @errmsg nvarchar(2048);
    DECLARE @source nvarchar(20) = N'FIELD';
    DECLARE @reason nvarchar(400) = N'Field verification: corrected on site';
    DECLARE @reason_value nvarchar(400) = N'Field verification: value entered on site';
    DECLARE @evidence nvarchar(4000) = (SELECT CAST(@submission_id AS nvarchar(36)) AS submission_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    DECLARE @no bit = 0;
    -- its own transaction, or a savepoint inside a caller's (a test), so a refusal undoes only this visit
    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;

    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION fv_submit;

        INSERT INTO app.field_submission
            (submission_id, submission_kind, atlas_equipment_id, request_id, on_site_verified, existing_equipment, business_unit,
             sub_asset, facility, well, final_parent_location, facility_or_well, latitude, longitude, form_version,
             device_entry_utc, submitted_by, submitted_at_utc, search_mode, final_parent_atlas_floc_id)
        VALUES
            (@submission_id, N'VERIFY', @atlas_equipment_id, NULL, @on_site, N'FOUND', NULLIF(LTRIM(RTRIM(@business_unit)), N''),
             NULLIF(LTRIM(RTRIM(@sub_asset)), N''), NULLIF(LTRIM(RTRIM(@facility)), N''), NULLIF(LTRIM(RTRIM(@well)), N''), @final_fl,
             CASE WHEN @search_mode LIKE N'%WELL' THEN N'WELL' ELSE N'FACILITY' END, @latitude, @longitude, ISNULL(@form_version, N'FV-1'),
             @device_entry_utc, @by, SYSUTCDATETIME(), @search_mode, @final_parent_atlas_floc_id);

        SELECT @seq = 1, @n = (SELECT COUNT(*) FROM @m);
        WHILE @seq <= @n
        BEGIN
            SELECT @field = m.field_code, @mark = m.mark, @shown = m.value_shown, @newv = m.new_value, @etype = m.entity_type,
                   @label = m.label, @dtype = m.data_type
            FROM (SELECT x.*, ROW_NUMBER() OVER (ORDER BY x.seq) AS rn FROM @m AS x) AS m WHERE m.rn = @seq;

            SELECT @code = NULL, @rid = NULL, @rref = NULL, @rout = NULL, @needs_request = 0;
            SET @eid = CASE WHEN @etype = N'FLOC' THEN @eq_floc ELSE @atlas_equipment_id END;

            IF @mark = N'CORRECTION_REQUIRED'
            BEGIN
                SET @needs_request = 1;
                SET @cls = CASE @field WHEN N'EQUIP_CLASS' THEN @peq WHEN N'FLOC_CLASS' THEN @pfl END;
                SET @code = CASE WHEN @field IN (N'EQUIP_CLASS', N'FLOC_CLASS')
                                 THEN CASE WHEN @cls IS NOT NULL THEN N'R:' + @cls ELSE N'K:' + @newv END
                                 ELSE N'F:' + @field END;
            END
            ELSE IF @mark = N'VALUE_ENTERED'
            BEGIN
                SET @code = N'F:' + @field;
                SET @current = (SELECT t.current_value FROM app.fn_request_targets(N'EQUIPMENT', @atlas_equipment_id) AS t WHERE t.target_code = @code);
                SET @needs_request =
                    CASE WHEN @current IS NOT NULL AND @current COLLATE Latin1_General_BIN2 = @newv COLLATE Latin1_General_BIN2 THEN 0
                         WHEN @dtype IN (N'DECIMAL', N'INTEGER') AND TRY_CONVERT(decimal(38, 10), @current) = TRY_CONVERT(decimal(38, 10), @newv) THEN 0
                         ELSE 1 END;
                SET @shown = @current;
            END

            INSERT INTO app.field_verification
                (submission_id, atlas_equipment_id, field_code, mark, value_shown, observed_value, reason_code, comment, request_id,
                 verified_by, verified_at_utc)
            VALUES
                (@submission_id, @atlas_equipment_id, @field, @mark, @shown, @newv, NULL, NULL, NULL, @by, SYSUTCDATETIME());
            SET @vid = SCOPE_IDENTITY();

            IF @needs_request = 1
            BEGIN
                BEGIN TRY
                    IF @mark = N'VALUE_ENTERED'
                        EXEC app.usp_request_create
                            @source_type = @source, @entity_type = @etype, @atlas_entity_id = @eid, @target_code = @code,
                            @reason = @reason_value, @requested_by = @by, @old_value = @shown, @new_value = @newv,
                            @evidence_json = @evidence, @emit_result = @no, @field_submission_id = @submission_id,
                            @o_request_id = @rid OUTPUT, @o_request_ref = @rref OUTPUT, @o_outcome = @rout OUTPUT,
                            @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
                    ELSE
                        EXEC app.usp_request_create
                            @source_type = @source, @entity_type = @etype, @atlas_entity_id = @eid, @target_code = @code,
                            @reason = @reason, @requested_by = @by, @old_value = @shown, @new_value = @newv,
                            @evidence_json = @evidence, @emit_result = @no, @field_submission_id = @submission_id,
                            @o_request_id = @rid OUTPUT, @o_request_ref = @rref OUTPUT, @o_outcome = @rout OUTPUT,
                            @o_responsible_group = @rg OUTPUT, @o_accountable_group = @ag OUTPUT;
                END TRY
                BEGIN CATCH
                    SELECT @errno = ERROR_NUMBER(), @errmsg = ERROR_MESSAGE();
                    SET @msg = LEFT(N'"' + ISNULL(@label, @field) + N'": ' + @errmsg, 2000);
                    THROW 50620, @msg, 1;
                END CATCH;

                IF @rout = N'BLOCKED_INCOMPATIBLE'
                BEGIN
                    SET @msg = N'"' + ISNULL(@label, @field) + N'": request ' + ISNULL(@rref, N'?')
                             + N' already asks for a different value. Wait for its decision, or mark this field Did Not Verify.';
                    THROW 50625, @msg, 1;
                END

                UPDATE app.field_verification SET request_id = @rid, request_outcome = @rout WHERE verification_id = @vid;
            END

            SET @seq += 1;
        END

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION fv_submit;
        THROW;
    END CATCH;

    IF @emit_result = 1 EXEC app.usp_field_submission_read @submission_id = @submission_id;
END;
