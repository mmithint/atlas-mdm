/* =====================================================================
   app.usp_rules_run_now        MIG-7 (FINAL_PLAN_2.0/03 sections 4.5 and 6.2; DA-17; M1's rule part); function runRulesNow
                                Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_requester_rights, app.fn_rules_source and the run procedure it names (dev.usp_rules_run until G3),
   app.usp_request_from_rule_results (MIG-4).

   "Run rules now" (admin): what the nightly pipeline does in its steps 5 and 6, on demand.
     1  admin only (50276); the real engine is never called inside an open transaction (50277)
     2  the engine's DETECT run of every rule in force (or of @rule_id), trigger APP: one run id for the call
     3  app.usp_request_from_rule_results for that run, as the admin: CREATE_REQUEST results become requests, with
        de-duplication, rejection memory and one digest per group (MIG-4); skipped while app.app_setting
        RULE_RUN_REQUESTS = OFF (V4-5, D-150 D): the run is stored and counted, requests_created stays 0
   MIG-9: the engine is called with HIS parameters and OUTPUT (handoff v0.3 5.3: only @o_run_id; no @emit_result);
   rules_run, rules_failed and results are counted from app.vw_rules_rule_run for that run (DETECT rows).
   Result: ONE row (run_id, rules_run, rules_failed, results, requests_created, requests_suppressed) when
   @emit_result = 1; always the OUTPUT parameters. run_id NULL = no rule in force (nothing ran).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rules_run_now
    @actor_email           nvarchar(256),
    @rule_id               nvarchar(64) = NULL,
    @emit_result           bit          = 1,
    @o_run_id              bigint       = NULL OUTPUT,
    @o_requests_created    int          = NULL OUTPUT,
    @o_requests_suppressed int          = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50276, N'Only an admin may run the rules now.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.run_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @mode nvarchar(10) = N'DETECT', @trigger nvarchar(10) = N'APP', @only nvarchar(64) = NULLIF(LTRIM(RTRIM(@rule_id)), N''), @zero bit = 0;
    DECLARE @run bigint, @ran int, @failed int, @rows int, @created int = 0, @suppressed int = 0;
    EXEC @proc @mode = @mode, @rule_id = @only, @trigger_source = @trigger, @actor = @by, @o_run_id = @run OUTPUT;
    IF @run IS NOT NULL
        SELECT @ran = COUNT(*), @failed = SUM(CASE WHEN r.status = N'FAILED' THEN 1 ELSE 0 END), @rows = SUM(ISNULL(r.row_count, 0))
        FROM app.vw_rules_rule_run AS r
        WHERE r.run_id = @run AND r.mode = N'DETECT';

    -- V4-5 (D-150 D): requests are made from the run only when RULE_RUN_REQUESTS = ON. OFF since the switch to his engine:
    -- his CREATE_REQUEST rules would make about 2,113 requests before he and Oxy confirm them (handoff v0.4 section 9).
    -- A missing setting counts as OFF (D-151). app.usp_request_from_rule_results checks the same setting itself, for every caller.
    DECLARE @make bit = CASE WHEN EXISTS (SELECT 1 FROM app.app_setting AS s
                                          WHERE s.setting_key = N'RULE_RUN_REQUESTS' AND s.setting_value IN (N'ON', N'SAMPLE')) THEN 1 ELSE 0 END;
    IF @run IS NOT NULL AND @make = 1
        EXEC app.usp_request_from_rule_results @run_id = @run, @actor = @by, @emit_result = @zero,
             @o_requests_created = @created OUTPUT, @o_requests_suppressed = @suppressed OUTPUT;

    SELECT @o_run_id = @run, @o_requests_created = @created, @o_requests_suppressed = @suppressed;
    IF @emit_result = 1
        SELECT @run AS run_id, ISNULL(@ran, 0) AS rules_run, ISNULL(@failed, 0) AS rules_failed, ISNULL(@rows, 0) AS results,
               ISNULL(@created, 0) AS requests_created, ISNULL(@suppressed, 0) AS requests_suppressed;
END
