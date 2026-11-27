/* =====================================================================
   app.usp_access_request_mine  APP-9a; the "You're not registered yet" page (ADM-01); function getMyAccessRequest
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   For a person who is not registered: their latest access request, so the page can say "Request sent on ..." or
   "Your last request was rejected". @external_id is the verified user id from the sign-in token. No row = never asked.
   Result: zero or ONE row (access_request_id, status, requested_at_utc, decided_at_utc, decision_note). Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_access_request_mine
    @external_id nvarchar(64)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @x nvarchar(64) = LOWER(LTRIM(RTRIM(@external_id)));
    SELECT TOP (1)
        CAST(q.access_request_id AS int) AS access_request_id,
        CAST(q.status AS nvarchar(10))   AS status,
        q.requested_at_utc,
        q.decided_at_utc,
        CAST(q.decision_note AS nvarchar(400)) AS decision_note
    FROM app.access_request AS q
    WHERE q.external_id = @x
    ORDER BY q.requested_at_utc DESC, q.access_request_id DESC;
END
