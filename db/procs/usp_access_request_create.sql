/* =====================================================================
   app.usp_access_request_create  APP-9a; ADM-01 registration step 2 (PLAN_3.0/11 section 5, D-78 option (ii));
                                  function requestAccess (the "You're not registered yet" page)
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   The ONLY procedure a person who is not registered may reach. The function passes the verified user id from the
   sign-in token (@external_id) and the e-mail and name the browser session reports (untrusted hints, spike S1).
   It records one PENDING request per user id and links it to the invited person whose e-mail matches (if any). It
   never links the user id to a person: only an admin does that (app.usp_access_request_decide).
   Refusals: 50410 the user id is not a GUID; 50402 the reported e-mail is not valid; 50405 the name is too long;
   50411 this user id is already linked to a person (active: you are registered; inactive: ask an admin).
   A second call while a request is PENDING changes nothing and returns that request (one open request per person).
   Result: ONE row (access_request_id, status, requested_at_utc, is_new).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_access_request_create
    @external_id    nvarchar(64),
    @reported_email nvarchar(256),
    @reported_name  nvarchar(200) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @x nvarchar(64) = LOWER(LTRIM(RTRIM(@external_id)));
    DECLARE @e nvarchar(256) = LOWER(LTRIM(RTRIM(@reported_email)));
    DECLARE @name nvarchar(200) = NULLIF(LTRIM(RTRIM(@reported_name)), N'');
    IF @x IS NULL OR TRY_CAST(@x AS uniqueidentifier) IS NULL OR LEN(@x) <> 36
        THROW 50410, N'Your sign-in did not carry a valid user id.', 1;
    IF @e IS NULL OR LEN(@e) < 6 OR @e NOT LIKE N'%_@_%._%' OR @e LIKE N'% %' OR @e LIKE N'%@%@%'
        THROW 50402, N'Enter a valid e-mail address.', 1;
    IF LEN(@name) > 100
        THROW 50405, N'The name can be at most 100 characters.', 1;
    IF EXISTS (SELECT 1 FROM app.principal_identity AS i WHERE i.external_id = @x AND i.is_active = 1)
        THROW 50411, N'Your sign-in is already registered. Reload the app.', 1;
    IF EXISTS (SELECT 1 FROM app.principal_identity AS i WHERE i.external_id = @x)
        THROW 50411, N'Your access was switched off. Ask an admin to reactivate it.', 1;

    DECLARE @id int, @new bit = 0;
    SELECT @id = q.access_request_id FROM app.access_request AS q WHERE q.external_id = @x AND q.status = N'PENDING';
    IF @id IS NULL
    BEGIN
        BEGIN TRY
            INSERT INTO app.access_request (external_id, reported_email, reported_name, status, matched_identity_id)
            SELECT @x, @e, CAST(@name AS nvarchar(100)), N'PENDING',
                   (SELECT TOP (1) i.identity_id FROM app.principal_identity AS i WHERE i.user_email = @e AND i.external_id IS NULL ORDER BY i.identity_id);
            SET @id = CAST(SCOPE_IDENTITY() AS int);
            SET @new = 1;
        END TRY
        BEGIN CATCH
            /* two clicks at the same moment: the filtered unique index keeps one PENDING request */
            IF ERROR_NUMBER() NOT IN (2601, 2627) THROW;
            SELECT @id = q.access_request_id FROM app.access_request AS q WHERE q.external_id = @x AND q.status = N'PENDING';
        END CATCH;
    END

    SELECT CAST(q.access_request_id AS int) AS access_request_id, CAST(q.status AS nvarchar(10)) AS status, q.requested_at_utc, @new AS is_new
    FROM app.access_request AS q WHERE q.access_request_id = @id;
END
