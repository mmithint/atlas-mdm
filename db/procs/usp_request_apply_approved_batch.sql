/* =====================================================================
   app.usp_request_apply_approved_batch  MIG-2; FINAL_PLAN_2.0/03 section 4.4 (bulk approve, H-16, R-14)
                                         Tests: db/tests/t_apply_approved.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.usp_request_apply_approved, setting APPLY_BATCH_BUDGET_SECONDS (seed 0111; 120 when missing).

   Applies a list of final-approved requests in gold one by one, each through app.usp_request_apply_approved (its own
   build call and its own transaction), within a time budget: a Rayfin function may run 250 s, the bulk approval itself
   needs some of that, so the build calls may use APPLY_BATCH_BUDGET_SECONDS. A request whose turn comes after the budget
   is spent is not called: outcome DEFERRED, it stays APPROVED, and the nightly FULL build applies it (handoff section 6:
   FULL applies every approved change not yet applied; the ingested APPLIED event then moves the request on).
   One request failing never stops the others.

   Input : @request_ids (comma-separated, at most 100, the same number twice counts once, ascending order), @actor,
           @budget_seconds (NULL = the setting; a test passes 0 to see DEFERRED).
   Output: one row per distinct number: request_id, request_ref, outcome (APPLIED, ALREADY_APPLIED, STALE, NOT_ELIGIBLE,
           ERROR, DEFERRED, SKIPPED), sync_status, new_status, build_run_id, message.
           SKIPPED = not a number, unknown, or not APPROVED (the refusal of usp_request_apply_approved as the message).
   Refusal: 50186 an empty list, 50187 more than 100 requests.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_apply_approved_batch
    @request_ids    nvarchar(4000),
    @actor          nvarchar(256),
    @budget_seconds int = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @ids TABLE (seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, req_text nvarchar(40) NOT NULL);
    INSERT INTO @ids (req_text)
    SELECT x.req_text
    FROM (SELECT DISTINCT LTRIM(RTRIM(s.value)) AS req_text
          FROM STRING_SPLIT(ISNULL(@request_ids, N''), N',') AS s
          WHERE LTRIM(RTRIM(s.value)) <> N'') AS x
    ORDER BY TRY_CONVERT(bigint, x.req_text), x.req_text;

    DECLARE @n int = (SELECT COUNT(*) FROM @ids);
    IF @n = 0
        THROW 50186, N'Name at least one request.', 1;
    IF @n > 100
        THROW 50187, N'At most 100 requests can be applied at once.', 1;

    DECLARE @budget int = ISNULL(@budget_seconds,
                                 ISNULL(TRY_CONVERT(int, (SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'APPLY_BATCH_BUDGET_SECONDS')), 120));
    DECLARE @started datetime2(3) = SYSUTCDATETIME();

    DECLARE @res TABLE
    (
        seq int NOT NULL PRIMARY KEY, request_id bigint NULL, outcome nvarchar(16) NOT NULL, sync_status nvarchar(12) NULL,
        new_status nvarchar(24) NULL, build_run_id int NULL, message nvarchar(400) NULL
    );

    DECLARE @i int = 1, @rid bigint, @txt nvarchar(40), @zero bit = 0;
    DECLARE @out nvarchar(16), @sync nvarchar(12), @ns nvarchar(24), @run int, @m nvarchar(400);
    WHILE @i <= @n
    BEGIN
        SELECT @txt = d.req_text, @rid = TRY_CONVERT(bigint, d.req_text) FROM @ids AS d WHERE d.seq = @i;
        SELECT @out = NULL, @sync = NULL, @ns = NULL, @run = NULL, @m = NULL;

        IF @rid IS NULL
            INSERT INTO @res (seq, request_id, outcome, message) VALUES (@i, NULL, N'SKIPPED', N'not a request number: ' + @txt);
        ELSE IF DATEDIFF(millisecond, @started, SYSUTCDATETIME()) >= @budget * 1000
            INSERT INTO @res (seq, request_id, outcome, new_status, message)
            SELECT @i, @rid, N'DEFERRED', r.request_status, N'time budget spent: the nightly build applies it'
            FROM (SELECT @rid AS rid) AS x LEFT JOIN app.change_request AS r ON r.request_id = x.rid;
        ELSE
        BEGIN
            BEGIN TRY
                EXEC app.usp_request_apply_approved @request_id = @rid, @actor = @actor, @emit_result = @zero,
                     @o_outcome = @out OUTPUT, @o_sync_status = @sync OUTPUT, @o_new_status = @ns OUTPUT,
                     @o_build_run_id = @run OUTPUT, @o_message = @m OUTPUT;
                INSERT INTO @res (seq, request_id, outcome, sync_status, new_status, build_run_id, message)
                VALUES (@i, @rid, @out, @sync, @ns, @run, @m);
            END TRY
            BEGIN CATCH
                INSERT INTO @res (seq, request_id, outcome, message)
                VALUES (@i, @rid, N'SKIPPED', LEFT(ERROR_MESSAGE(), 400));
            END CATCH;
        END
        SET @i += 1;
    END

    SELECT r.request_id, c.request_ref, r.outcome, r.sync_status, ISNULL(r.new_status, c.request_status) AS new_status, r.build_run_id, r.message
    FROM @res AS r
    LEFT JOIN app.change_request AS c ON c.request_id = r.request_id
    ORDER BY r.seq;
END
