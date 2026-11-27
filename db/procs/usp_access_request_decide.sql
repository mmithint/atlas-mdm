/* =====================================================================
   app.usp_access_request_decide  APP-9a; ADM-01 registration step 4 (PLAN_3.0/11 section 5, D-78 option (ii));
                                  function decideAccessRequest
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   @decision:
     CONFIRM  links the request's user id to a person: @identity_id, or by default the invited person whose e-mail
              matches the reported one. That person must have no user id yet; the user id must not belong to anyone
              else. Sets external_id, bound_by, bound_at_utc. The browser's e-mail is only a hint: the admin decides.
     REJECT   closes the request; nothing else changes.
   Who: an admin - else 50400. Refusals: 50413 no such PENDING request; 50414 no person to link (none named, none
   matches), the person is already linked or inactive, or the user id is already linked to someone; 50405 the decision
   is unknown or the note is too long.
   One app.admin_audit_log row (area ACCESS_REQUEST, action CONFIRM or REJECT) in the same transaction.
   Result (when @emit_result = 1): ONE row (access_request_id, status, matched_identity_id).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_access_request_decide
    @actor_email       nvarchar(256),
    @access_request_id int,
    @decision          nvarchar(10),
    @identity_id       int = NULL,
    @note              nvarchar(1000) = NULL,
    @emit_result       bit = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @d nvarchar(10) = UPPER(LTRIM(RTRIM(@decision)));
    DECLARE @n nvarchar(1000) = NULLIF(LTRIM(RTRIM(@note)), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can confirm or reject an access request.', 1;
    IF @d IS NULL OR @d NOT IN (N'CONFIRM', N'REJECT')
        THROW 50405, N'The decision must be CONFIRM or REJECT.', 1;
    IF LEN(@n) > 400
        THROW 50405, N'The note can be at most 400 characters.', 1;

    DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    DECLARE @x nvarchar(64), @mail nvarchar(256), @pid int, @old nvarchar(max), @new nvarchar(max), @key nvarchar(200),
            @area nvarchar(20) = N'ACCESS_REQUEST', @status nvarchar(10) = CASE WHEN @d = N'CONFIRM' THEN N'CONFIRMED' ELSE N'REJECTED' END;
    BEGIN TRY
        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION access_request_decide;

        SELECT @x = q.external_id, @mail = q.reported_email,
               @old = (SELECT q.external_id, q.reported_email, q.status, q.matched_identity_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
        FROM app.access_request AS q WITH (UPDLOCK, HOLDLOCK)
        WHERE q.access_request_id = @access_request_id AND q.status = N'PENDING';
        IF @x IS NULL
            THROW 50413, N'There is no open access request with that number.', 1;

        IF @d = N'CONFIRM'
        BEGIN
            SET @pid = ISNULL(@identity_id,
                              (SELECT TOP (1) i.identity_id FROM app.principal_identity AS i
                               WHERE i.user_email = @mail AND i.external_id IS NULL ORDER BY i.identity_id));
            IF @pid IS NULL
                THROW 50414, N'No invited person matches this request. Invite the person first, or pick one.', 1;
            IF NOT EXISTS (SELECT 1 FROM app.principal_identity AS i WITH (UPDLOCK, HOLDLOCK)
                           WHERE i.identity_id = @pid AND i.external_id IS NULL AND i.is_active = 1)
                THROW 50414, N'That person is already linked to a sign-in, or is inactive.', 1;
            IF EXISTS (SELECT 1 FROM app.principal_identity AS i WHERE i.external_id = @x)
                THROW 50414, N'This sign-in is already linked to another person.', 1;
            UPDATE app.principal_identity SET external_id = @x, bound_by = @by, bound_at_utc = SYSUTCDATETIME() WHERE identity_id = @pid;
        END

        UPDATE app.access_request
        SET status = @status, matched_identity_id = ISNULL(@pid, matched_identity_id),
            decided_by = @by, decided_at_utc = SYSUTCDATETIME(), decision_note = CAST(@n AS nvarchar(400))
        WHERE access_request_id = @access_request_id;

        SET @new = (SELECT q.external_id, q.reported_email, q.status, q.matched_identity_id,
                           (SELECT i.user_email FROM app.principal_identity AS i WHERE i.identity_id = q.matched_identity_id) AS linked_email,
                           q.decision_note
                    FROM app.access_request AS q WHERE q.access_request_id = @access_request_id FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        SET @key = CAST(@access_request_id AS nvarchar(20)) + N'|' + @mail;
        EXEC app.usp_admin_audit_write @changed_by = @by, @area = @area, @object_key = @key, @action = @d, @old_value_json = @old, @new_value_json = @new;

        IF @own = 1 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @own = 1 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @own = 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION access_request_decide;
        THROW;
    END CATCH;

    IF @emit_result = 1
        SELECT CAST(q.access_request_id AS int) AS access_request_id, CAST(q.status AS nvarchar(10)) AS status,
               CAST(q.matched_identity_id AS int) AS matched_identity_id
        FROM app.access_request AS q WHERE q.access_request_id = @access_request_id;
END
