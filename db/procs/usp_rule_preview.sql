/* =====================================================================
   app.usp_rule_preview         MIG-7 / APP-6 (FINAL_PLAN_2.0/03 section 4.5; POC-APP-16; R-01; AC-7, AC-11);
                                function previewRule. Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rule_rights, app.fn_rules_source and the test procedure it names (@preview = 1, DA-13),
   app.vw_rules_business_rule, app.fn_rule_target_code, app.usp_request_create, app.change_request.

   What a rule version WOULD do, creating nothing:
     1  who: may_preview (an editor of the rule, a publisher, an admin, or a member of its resolution group: the data
        owner sees it before publication, AC-11) - else 50279; 50273 no such rule; 50261 no such version
     2  the engine's preview: the rows the rule finds now (stores nothing)
     3  for a CREATE_REQUEST rule, the first 200 rows are tried for real through app.usp_request_create (source
        BUSINESS_RULE, requester system:rule-run, no notification) inside a transaction (a savepoint inside the
        caller's) that is then ROLLED BACK, so the outcome is exactly what a run would give: created, needs a value,
        duplicate of an open request, rejected before (rejection memory), blocked by another request, cannot be
        requested (refusal 50110 to 50121), error. Rows of the same preview count against each other, as in a run.
        Side effect: the rolled-back requests use up request numbers (CR-nnnnnn has gaps afterwards).
        A REPORT_ONLY rule: every row is REPORT_ONLY (no request). Rows past 200: NOT_CHECKED.
     The real engine is never called inside an open transaction (50277).
   MIG-9: the engine is called with HIS parameters and OUTPUTs (handoff v0.3 5.3: @o_run_id, @o_status, @o_row_count,
   @o_check_status, @o_check_message, @o_results_json; the preview keeps one rule_run row for the audit, handoff 7.2).
   app.fn_rule_target_code takes the row's current value as its 8th argument (REPLACE_CLASS -> R:<current class>, D-75).
   Result (@emit_result = 1):
     1  rule_id, rule_version, request_mode, row_count, checked, would_create, would_need_value, duplicates,
        rejected_before, blocked, cannot_request, errors, error_message (the preview's own failure, if any)
     2  up to 1,000 rows: the contract columns, note, class_name, class_code, profit_center_name, result_hash, target_code,
        would_be (CREATED, NEEDS_VALUE_CREATED, DUPLICATE_SUPPRESSED, REJECTION_MEMORY, BLOCKED_INCOMPATIBLE,
        INVALID_TARGET, ERROR, REPORT_ONLY, NOT_CHECKED), request_ref (the open request it duplicates), message
   Always @o_row_count, @o_would_create and @o_outcomes_json (atlas_entity_id, would_be per row, at most 1,000: for tests,
   which cannot read the sets with INSERT ... EXEC because app.usp_request_create uses INSERT ... EXEC itself).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_preview
    @actor_email   nvarchar(256),
    @rule_id       nvarchar(64),
    @rule_version  int,
    @emit_result   bit = 1,
    @o_row_count   int = NULL OUTPUT,
    @o_would_create int = NULL OUTPUT,
    @o_outcomes_json nvarchar(max) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id)));
    DECLARE @exists bit, @may bit;
    SELECT @exists = r.rule_exists, @may = r.may_preview FROM app.fn_rule_rights(@by, @id) AS r;
    IF @exists = 0
        THROW 50273, N'There is no rule with that id.', 1;
    IF ISNULL(@may, 0) = 0
        THROW 50279, N'Only the rule''s editors, a publisher, an admin or its resolution group may preview it.', 1;
    DECLARE @mode nvarchar(14);
    SELECT @mode = b.request_mode FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id AND b.rule_version = @rule_version;
    IF @mode IS NULL
        THROW 50261, N'The rule has no such version.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.test_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @run bigint, @status nvarchar(10), @rows int, @cstatus nvarchar(10), @err nvarchar(2000), @json nvarchar(max), @zero bit = 0, @one bit = 1;
    EXEC @proc @rule_id = @id, @rule_version = @rule_version, @actor = @by, @preview = @one, @emit_result = @zero,
               @o_run_id = @run OUTPUT, @o_status = @status OUTPUT, @o_row_count = @rows OUTPUT,
               @o_check_status = @cstatus OUTPUT, @o_check_message = @err OUTPUT, @o_results_json = @json OUTPUT;

    DECLARE @pv TABLE
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, entity_type nvarchar(10) NULL, atlas_entity_id int NULL, target_table nvarchar(64) NULL,
        column_name nvarchar(128) NULL, characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NULL, note nvarchar(200) NULL, class_name nvarchar(20) NULL, change_action nvarchar(16) NULL,
        class_code nvarchar(20) NULL, profit_center_name nvarchar(40) NULL, result_hash char(64) NULL,
        target_code nvarchar(200) NULL, request_value nvarchar(400) NULL, would_be nvarchar(24) NULL, request_ref nvarchar(12) NULL, message nvarchar(400) NULL
    );
    INSERT INTO @pv (entity_type, atlas_entity_id, target_table, column_name, characteristic_name, current_value, proposed_value,
                     violation_description, note, class_name, change_action, class_code, profit_center_name, result_hash)
    SELECT j.entity_type, j.atlas_entity_id, j.target_table, j.column_name, j.characteristic_name, j.current_value, j.proposed_value,
           j.violation_description, j.note, j.class_name, j.change_action, j.class_code, j.profit_center_name, j.result_hash
    FROM OPENJSON(ISNULL(@json, N'[]'))
         WITH (entity_type nvarchar(10), atlas_entity_id int, target_table nvarchar(64), column_name nvarchar(128),
               characteristic_name nvarchar(30), current_value nvarchar(400), proposed_value nvarchar(400),
               violation_description nvarchar(400), note nvarchar(200), class_name nvarchar(20), change_action nvarchar(16),
               class_code nvarchar(20), profit_center_name nvarchar(40), result_hash char(64)) AS j;

    UPDATE p SET target_code = t.target_code, request_value = t.request_value
    FROM @pv AS p
    CROSS APPLY app.fn_rule_target_code(p.entity_type, p.target_table, p.column_name, p.characteristic_name, p.class_name, p.change_action,
                                        p.proposed_value, p.current_value) AS t;

    IF @mode <> N'CREATE_REQUEST'
        UPDATE @pv SET would_be = N'REPORT_ONLY';
    ELSE IF EXISTS (SELECT 1 FROM @pv)
    BEGIN
        UPDATE @pv SET would_be = N'NOT_CHECKED' WHERE seq > 200;
        UPDATE @pv SET would_be = N'INVALID_TARGET', message = N'The result names no target a request can change.' WHERE seq <= 200 AND target_code IS NULL;

        DECLARE @own bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
        DECLARE @i int = 1, @n int = (SELECT MAX(seq) FROM @pv WHERE seq <= 200);
        DECLARE @etype nvarchar(10), @aid int, @code nvarchar(200), @old nvarchar(400), @new nvarchar(400), @why nvarchar(400),
                @note nvarchar(200), @hash char(64), @outcome nvarchar(24), @msg nvarchar(400), @errno int, @doomed bit = 0;
        DECLARE @o_id bigint, @o_ref nvarchar(12), @o_out nvarchar(24), @o_rg nvarchar(64), @o_ag nvarchar(64);
        DECLARE @requester nvarchar(256) = N'system:rule-run', @rule_source nvarchar(20) = N'BUSINESS_RULE', @now datetime2(3) = SYSUTCDATETIME();
        DECLARE @memo TABLE (seq int NOT NULL PRIMARY KEY, would_be nvarchar(24) NOT NULL, request_ref nvarchar(12) NULL, message nvarchar(400) NULL);

        IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION rule_preview;
        WHILE @i <= ISNULL(@n, 0) AND @doomed = 0
        BEGIN
            SELECT @etype = p.entity_type, @aid = p.atlas_entity_id, @code = p.target_code, @old = p.current_value, @new = p.request_value,
                   @why = p.violation_description, @note = p.note, @hash = p.result_hash
            FROM @pv AS p WHERE p.seq = @i AND p.target_code IS NOT NULL;
            IF @@ROWCOUNT = 0 BEGIN SET @i += 1; CONTINUE; END

            SELECT @outcome = NULL, @msg = NULL, @o_id = NULL, @o_ref = NULL, @o_out = NULL;
            SAVE TRANSACTION preview_row;
            BEGIN TRY
                EXEC app.usp_request_create
                     @source_type = @rule_source, @entity_type = @etype, @atlas_entity_id = @aid, @target_code = @code,
                     @reason = @why, @requested_by = @requester, @old_value = @old, @new_value = @new, @note = @note,
                     @source_rule_id = @id, @source_rule_version = @rule_version, @source_result_hash = @hash, @detected_at_utc = @now,
                     @notify = @zero, @emit_result = @zero,
                     @o_request_id = @o_id OUTPUT, @o_request_ref = @o_ref OUTPUT, @o_outcome = @o_out OUTPUT,
                     @o_responsible_group = @o_rg OUTPUT, @o_accountable_group = @o_ag OUTPUT;
                SET @outcome = @o_out;
                IF @outcome = N'DUPLICATE_SUPPRESSED'
                   AND EXISTS (SELECT 1 FROM app.change_request AS c WHERE c.request_id = @o_id AND c.request_status IN (N'REJECTED', N'CANCELLED'))
                    SET @outcome = N'REJECTION_MEMORY';
                IF @outcome IN (N'CREATED', N'NEEDS_VALUE_CREATED') SET @o_ref = NULL;   -- the rolled-back request has no number to show
            END TRY
            BEGIN CATCH
                SELECT @errno = ERROR_NUMBER(), @msg = LEFT(ERROR_MESSAGE(), 400);
                IF XACT_STATE() = -1 SET @doomed = 1;
                ELSE IF XACT_STATE() = 1 ROLLBACK TRANSACTION preview_row;
                SELECT @outcome = CASE WHEN @errno BETWEEN 50110 AND 50121 THEN N'INVALID_TARGET' ELSE N'ERROR' END, @o_ref = NULL;
            END CATCH;
            INSERT INTO @memo (seq, would_be, request_ref, message) VALUES (@i, @outcome, @o_ref, @msg);
            SET @i += 1;
        END

        IF @own = 1
        BEGIN
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        END
        ELSE IF @doomed = 1
            THROW 50279, N'The preview hit an error that ended the caller''s transaction.', 1;
        ELSE
            ROLLBACK TRANSACTION rule_preview;

        UPDATE p SET would_be = m.would_be, request_ref = m.request_ref, message = ISNULL(m.message, p.message)
        FROM @pv AS p JOIN @memo AS m ON m.seq = p.seq;
        UPDATE @pv SET would_be = N'NOT_CHECKED' WHERE would_be IS NULL;
    END

    DECLARE @create int = (SELECT COUNT(*) FROM @pv WHERE would_be = N'CREATED');
    SELECT @o_row_count = ISNULL(@rows, 0), @o_would_create = @create,
           @o_outcomes_json = ISNULL((SELECT p.atlas_entity_id, p.would_be FROM @pv AS p ORDER BY p.seq FOR JSON PATH), N'[]');
    IF @emit_result = 1
    BEGIN
        SELECT @id AS rule_id, @rule_version AS rule_version, @mode AS request_mode, ISNULL(@rows, 0) AS row_count,
               (SELECT COUNT(*) FROM @pv WHERE would_be NOT IN (N'NOT_CHECKED', N'REPORT_ONLY')) AS checked,
               @create AS would_create,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'NEEDS_VALUE_CREATED') AS would_need_value,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'DUPLICATE_SUPPRESSED') AS duplicates,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'REJECTION_MEMORY') AS rejected_before,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'BLOCKED_INCOMPATIBLE') AS blocked,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'INVALID_TARGET') AS cannot_request,
               (SELECT COUNT(*) FROM @pv WHERE would_be = N'ERROR') AS errors,
               CASE WHEN @status = N'FAILED' THEN @err END AS error_message;
        SELECT p.entity_type, p.atlas_entity_id, p.target_table, p.column_name, p.characteristic_name, p.current_value, p.proposed_value,
               p.violation_description, p.note, p.class_name, p.class_code, p.profit_center_name, p.result_hash, p.target_code, p.would_be,
               p.request_ref, p.message
        FROM @pv AS p ORDER BY p.seq;
    END
END
