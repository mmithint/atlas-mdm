/* =====================================================================
   app.usp_request_retry_apply  MIG-4; FINAL_PLAN_2.0/04 MIG-4 item 2 (retryApply, admin); 03 section 4.4
                                Tests: db/tests/t_gold_admin.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_requester_rights, app.usp_request_apply_approved.

   An admin's "Retry apply" on S-3: applies ONE request that is still APPROVED (its apply failed, or a bulk approval
   answered DEFERRED) through app.usp_request_apply_approved, which holds every rule of the apply. This procedure adds
   only the admin check, so the function stays one call [INFERRED, Claude: the plan named the apply procedure itself;
   it has no admin check because approvers call it after their own decision].

   Result: as app.usp_request_apply_approved (one row: request_id, outcome, sync_status, new_status, build_run_id,
   message) when @emit_result = 1; always the OUTPUT parameters. Refusals: 50250 not an admin, then those of the apply
   (50180 to 50185; 50182 when the request is no longer APPROVED).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_retry_apply
    @request_id    bigint,
    @actor_email   nvarchar(256),
    @emit_result   bit           = 1,
    @o_outcome     nvarchar(16)  = NULL OUTPUT,
    @o_sync_status nvarchar(12)  = NULL OUTPUT,
    @o_new_status  nvarchar(24)  = NULL OUTPUT,
    @o_build_run_id int          = NULL OUTPUT,
    @o_message     nvarchar(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50250, N'Only an admin may retry the apply of an approved change.', 1;

    EXEC app.usp_request_apply_approved @request_id = @request_id, @actor = @by, @emit_result = @emit_result,
         @o_outcome = @o_outcome OUTPUT, @o_sync_status = @o_sync_status OUTPUT, @o_new_status = @o_new_status OUTPUT,
         @o_build_run_id = @o_build_run_id OUTPUT, @o_message = @o_message OUTPUT;
END
