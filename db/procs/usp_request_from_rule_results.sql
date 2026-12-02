/* =====================================================================
   app.usp_request_from_rule_results   MIG-4; FINAL_PLAN_2.0/03 sections 5 and 6.2 (handoff 5.4, G-08); table 09 section 6.1
                                       Tests: db/tests/t_rule_results_to_requests.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rules_source (result label, D-90), app.fn_requester_rights, app.fn_rule_target_code (APP-5), app.vw_rules_rule_run,
   app.vw_rules_rule_result, app.rule_result_request, app.usp_request_create, app.usp_notification_enqueue.

   Turns the results of one rule run into requests. Called by the data engineer's nightly pipeline (step 6, after
   rules.usp_run_rules DETECT, @actor = system:pipeline) and later by app.usp_rules_run_now (MIG-7, an admin).

     1  who: @actor is system:... or a person with can_manage_admin (50245); the run must exist (50246, 50247)
     1b only when app.app_setting RULE_RUN_REQUESTS = ON or SAMPLE (missing = OFF; D-150 D, D-151, D-152): otherwise it
        returns 0 for every count and records nothing, whoever calls it. SAMPLE: only the first RULE_RUN_REQUEST_SAMPLE_SIZE
        objects (default 3) of each rule, lowest ATLAS id first; the rest are not recorded, so ON picks them up later
     2  reads app.vw_rules_rule_result for the run, request_mode = CREATE_REQUEST only (REPORT_ONLY results are
        exceptions only: never read, never recorded), in result_id order
     3  skips a result already in app.rule_result_request for this source (GOLD or DEV): a rerun creates nothing new
     4  per result, the target code the app understands (03 section 4.2; app.fn_rule_target_code since APP-5):
          ADD_CLASS, or target equipment_class / floc_class      K:<class>          (value: the class)
          target equipment / floc with a column                  H:<table>.<column>
          target equipment_ / floc_characteristic                C:<class>:<char>, or C:*:<char> without a class
        anything else -> INVALID_TARGET (no call)
     5  one request through app.usp_request_create (source BUSINESS_RULE, requester system:rule-run, the rule, run,
        result id and hash, the current value the rule saw as old value, the proposed value as new value; a NULL
        proposed value makes a NEEDS_VALUE request held by the rule's resolution group)
        outcome recorded in app.rule_result_request:
          CREATED, NEEDS_VALUE_CREATED, BLOCKED_INCOMPATIBLE   as usp_request_create answers
          DUPLICATE_SUPPRESSED   an open or in-flight request already proposes it (request_id = that request)
          REJECTION_MEMORY       usp_request_create suppressed it because the latest request with the same result
                                 hash or key ended REJECTED or CANCELLED (request_id = that request)
          INVALID_TARGET         no target code, or a refusal about the target or value (50110 to 50121), with the message
          ERROR                  any other refusal or failure, with the message
        One result is one transaction (or one savepoint inside the caller's): a failing result never stops the others.
     6  notifications: with setting RULE_REQUEST_NOTIFY = DIGEST (seed 0111), usp_request_create sends nothing and this
        procedure sends ONE RULE_REQUESTS_DIGEST per group holding new requests (the responsible group; for NEEDS_VALUE,
        the resolution group). Otherwise usp_request_create notifies per request

   Result: ONE row (run_id, results_read, created, needs_value, suppressed, invalid, errors, already_processed) when
   @emit_result = 1, and always the OUTPUT parameters (handoff 5.4 names): requests_created = created + needs_value,
   requests_suppressed = duplicates + rejection memory + blocked.
   Refusals (THROW): 50245 actor, 50246 no run id, 50247 unknown run.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_from_rule_results
    @run_id                bigint,
    @actor                 nvarchar(256) = N'system:pipeline',
    @emit_result           bit           = 1,
    @o_requests_created    int           = NULL OUTPUT,
    @o_requests_suppressed int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;   -- one failing result is undone on its own

    /* ---- 1 who and which run ------------------------------------------------------------------ */
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor)));
    IF @by IS NULL OR @by = N''
        THROW 50245, N'@actor is required (system:pipeline, or an admin''s e-mail).', 1;
    IF LEFT(@by, 7) <> N'system:'
       AND ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50245, N'Only the pipeline (system:...) or an admin may turn rule results into requests.', 1;
    IF @run_id IS NULL
        THROW 50246, N'@run_id is required.', 1;
    IF NOT EXISTS (SELECT 1 FROM app.vw_rules_rule_run AS r WHERE r.run_id = @run_id)
        THROW 50247, N'That rule run does not exist.', 1;

    /* ---- 1b the switch (V4-5, D-150 D, D-151): requests are made only when RULE_RUN_REQUESTS = ON ---------------------- */
    -- Guards EVERY caller: "Run rules now", the data engineer's nightly pipeline (step 6) and a call by hand (e.g. his run 57,
    -- handoff v0.4 section 9). A missing setting counts as OFF. Nothing is recorded, so the same results can be turned into
    -- requests later, once the setting is ON.
    DECLARE @req_mode nvarchar(10) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'RULE_RUN_REQUESTS'), N'OFF');
    DECLARE @sample int = ISNULL(TRY_CAST((SELECT s.setting_value FROM app.app_setting AS s
                                           WHERE s.setting_key = N'RULE_RUN_REQUEST_SAMPLE_SIZE') AS int), 3);
    IF @req_mode NOT IN (N'ON', N'SAMPLE')
    BEGIN
        SELECT @o_requests_created = 0, @o_requests_suppressed = 0;
        IF @emit_result = 1
            SELECT @run_id AS run_id, 0 AS results_read, 0 AS created, 0 AS needs_value, 0 AS suppressed, 0 AS invalid,
                   0 AS errors, 0 AS already_processed;
        RETURN;
    END

    DECLARE @src nvarchar(10) = (SELECT g.result_source_key FROM app.fn_rules_source() AS g);   -- label of the results (D-90)
    DECLARE @digest bit = CASE WHEN EXISTS (SELECT 1 FROM app.app_setting AS s WHERE s.setting_key = N'RULE_REQUEST_NOTIFY' AND s.setting_value = N'DIGEST')
                               THEN 1 ELSE 0 END;
    DECLARE @notify bit = CASE WHEN @digest = 1 THEN 0 ELSE 1 END;
    DECLARE @requester nvarchar(256) = N'system:rule-run', @rule_source nvarchar(20) = N'BUSINESS_RULE', @zero bit = 0;

    /* ---- 2 the results of the run --------------------------------------------------------------- */
    DECLARE @res TABLE
    (
        seq int IDENTITY(1,1) NOT NULL PRIMARY KEY, result_id bigint NOT NULL, rule_id nvarchar(64) NOT NULL, rule_version int NOT NULL,
        entity_type nvarchar(10) NOT NULL, atlas_entity_id int NOT NULL, target_table nvarchar(64) NOT NULL, column_name nvarchar(128) NULL,
        characteristic_name nvarchar(30) NULL, class_name nvarchar(20) NULL, change_action nvarchar(16) NULL,
        current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL, violation_description nvarchar(400) NOT NULL,
        note nvarchar(200) NULL, result_hash char(64) NOT NULL, detected_at_utc datetime2(3) NOT NULL, evidence_json nvarchar(4000) NULL,
        done bit NOT NULL
    );
    INSERT INTO @res (result_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
                      class_name, change_action, current_value, proposed_value, violation_description, note, result_hash, detected_at_utc,
                      evidence_json, done)
    SELECT r.result_id, r.rule_id, r.rule_version, r.entity_type, r.atlas_entity_id, r.target_table, r.column_name, r.characteristic_name,
           r.class_name, r.change_action, r.current_value, r.proposed_value, r.violation_description, r.note, r.result_hash, r.detected_at_utc,
           r.evidence_json,
           CASE WHEN EXISTS (SELECT 1 FROM app.rule_result_request AS p WHERE p.source_key = @src AND p.result_id = r.result_id) THEN 1 ELSE 0 END
    FROM app.vw_rules_rule_result AS r
    WHERE r.run_id = @run_id AND r.request_mode = N'CREATE_REQUEST'
    ORDER BY r.result_id;

    DECLARE @read int = (SELECT COUNT(*) FROM @res);
    DECLARE @already int = (SELECT COUNT(*) FROM @res WHERE done = 1);

    -- SAMPLE (D-152): only the results of the first @sample objects of each rule (lowest ATLAS id) become requests. The others
    -- are left untouched and NOT recorded, so a later call with RULE_RUN_REQUESTS = ON still turns them into requests.
    IF @req_mode = N'SAMPLE'
        UPDATE r SET r.done = 1
        FROM @res AS r
        JOIN (SELECT d.rule_id, d.atlas_entity_id,
                     DENSE_RANK() OVER (PARTITION BY d.rule_id ORDER BY d.atlas_entity_id) AS rk
              FROM (SELECT DISTINCT y.rule_id, y.atlas_entity_id FROM @res AS y) AS d) AS k
          ON k.rule_id = r.rule_id AND k.atlas_entity_id = r.atlas_entity_id
        WHERE r.done = 0 AND k.rk > @sample;
    DECLARE @created int = 0, @needs int = 0, @dup int = 0, @memory int = 0, @blocked int = 0, @invalid int = 0, @errors int = 0;
    DECLARE @made TABLE (request_id bigint NOT NULL PRIMARY KEY);

    DECLARE @i int = 1, @n int = (SELECT MAX(seq) FROM @res);
    DECLARE @rid bigint, @rule nvarchar(64), @ver int, @etype nvarchar(10), @aid int, @ttable nvarchar(64), @col nvarchar(128),
            @chr nvarchar(30), @cls nvarchar(20), @act nvarchar(16), @cur nvarchar(400), @prop nvarchar(400), @why nvarchar(400),
            @note nvarchar(200), @hash char(64), @det datetime2(3), @evi nvarchar(4000), @done bit;
    DECLARE @code nvarchar(200), @outcome nvarchar(24), @req bigint, @msg nvarchar(400), @own bit, @errno int;
    DECLARE @o_id bigint, @o_ref nvarchar(12), @o_out nvarchar(24), @o_rg nvarchar(64), @o_ag nvarchar(64);

    WHILE @i <= ISNULL(@n, 0)
    BEGIN
        SELECT @rid = r.result_id, @rule = r.rule_id, @ver = r.rule_version, @etype = r.entity_type, @aid = r.atlas_entity_id,
               @ttable = r.target_table, @col = r.column_name, @chr = r.characteristic_name, @cls = r.class_name, @act = r.change_action,
               @cur = r.current_value, @prop = r.proposed_value, @why = r.violation_description, @note = r.note, @hash = r.result_hash,
               @det = r.detected_at_utc, @evi = CASE WHEN ISJSON(r.evidence_json) = 1 THEN r.evidence_json END, @done = r.done
        FROM @res AS r WHERE r.seq = @i;
        SET @i += 1;
        IF @done = 1 CONTINUE;

        /* ---- 4 the target code ----------------------------------------------------------------- */
        SELECT @outcome = NULL, @req = NULL, @msg = NULL, @o_id = NULL, @o_ref = NULL, @o_out = NULL, @o_rg = NULL, @o_ag = NULL;
        -- APP-5: the mapping lives in app.fn_rule_target_code (also read by the S-5 rule badges)
        SELECT @code = t.target_code, @prop = t.request_value
        FROM app.fn_rule_target_code(@etype, @ttable, @col, @chr, @cls, @act, @prop, @cur) AS t;   -- @cur: the class replaced (MIG-9)

        IF @code IS NULL
            SELECT @outcome = N'INVALID_TARGET',
                   @msg = LEFT(N'The result names no target a request can change (' + @etype + N', ' + @ttable + ISNULL(N'.' + @col, N'')
                               + ISNULL(N', ' + @chr, N'') + ISNULL(N', ' + @act, N'') + N').', 400);

        /* ---- 5 one request, one transaction ------------------------------------------------------ */
        SET @own = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
        IF @outcome IS NULL
        BEGIN
            IF @own = 1 BEGIN TRANSACTION; ELSE SAVE TRANSACTION rule_result;
            BEGIN TRY
                EXEC app.usp_request_create
                     @source_type = @rule_source, @entity_type = @etype, @atlas_entity_id = @aid, @target_code = @code,
                     @reason = @why, @requested_by = @requester, @old_value = @cur, @new_value = @prop, @note = @note,
                     @source_rule_id = @rule, @source_rule_version = @ver, @source_run_id = @run_id, @source_result_id = @rid,
                     @source_result_hash = @hash, @detected_at_utc = @det, @evidence_json = @evi, @notify = @notify, @emit_result = @zero,
                     @o_request_id = @o_id OUTPUT, @o_request_ref = @o_ref OUTPUT, @o_outcome = @o_out OUTPUT,
                     @o_responsible_group = @o_rg OUTPUT, @o_accountable_group = @o_ag OUTPUT;
                SELECT @req = @o_id, @outcome = @o_out;
                IF @outcome = N'DUPLICATE_SUPPRESSED'
                   AND EXISTS (SELECT 1 FROM app.change_request AS c WHERE c.request_id = @req AND c.request_status IN (N'REJECTED', N'CANCELLED'))
                    SET @outcome = N'REJECTION_MEMORY';

                INSERT INTO app.rule_result_request (source_key, result_id, run_id, rule_id, rule_version, result_hash, outcome, request_id, message)
                VALUES (@src, @rid, @run_id, @rule, @ver, @hash, @outcome, @req, NULL);

                IF @own = 1 COMMIT TRANSACTION;
                IF @outcome IN (N'CREATED', N'NEEDS_VALUE_CREATED') INSERT INTO @made (request_id) VALUES (@req);
            END TRY
            BEGIN CATCH
                SELECT @errno = ERROR_NUMBER(), @msg = LEFT(N'Error ' + CAST(ERROR_NUMBER() AS nvarchar(12)) + N': ' + ERROR_MESSAGE(), 400);
                IF @own = 1
                BEGIN
                    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
                END
                ELSE IF XACT_STATE() = -1
                    THROW;   -- the caller's transaction is doomed: nothing more can be recorded in it
                ELSE IF XACT_STATE() = 1
                    ROLLBACK TRANSACTION rule_result;
                SELECT @req = NULL, @outcome = CASE WHEN @errno BETWEEN 50110 AND 50121 THEN N'INVALID_TARGET' ELSE N'ERROR' END;
            END CATCH;
        END

        /* a result that made no request is still recorded, so a rerun does not try it again */
        IF @outcome IN (N'INVALID_TARGET', N'ERROR')
            INSERT INTO app.rule_result_request (source_key, result_id, run_id, rule_id, rule_version, result_hash, outcome, request_id, message)
            VALUES (@src, @rid, @run_id, @rule, @ver, @hash, @outcome, NULL, @msg);

        IF @outcome = N'CREATED' SET @created += 1;
        ELSE IF @outcome = N'NEEDS_VALUE_CREATED' SET @needs += 1;
        ELSE IF @outcome = N'DUPLICATE_SUPPRESSED' SET @dup += 1;
        ELSE IF @outcome = N'REJECTION_MEMORY' SET @memory += 1;
        ELSE IF @outcome = N'BLOCKED_INCOMPATIBLE' SET @blocked += 1;
        ELSE IF @outcome = N'INVALID_TARGET' SET @invalid += 1;
        ELSE SET @errors += 1;
    END

    /* ---- 6 one digest per group holding new requests ---------------------------------------------- */
    IF @digest = 1 AND EXISTS (SELECT 1 FROM @made)
    BEGIN
        DECLARE @groups TABLE (group_key nvarchar(256) NOT NULL PRIMARY KEY, total int NOT NULL, need int NOT NULL);
        INSERT INTO @groups (group_key, total, need)
        SELECT x.group_key, COUNT(*), SUM(CASE WHEN x.request_status = N'NEEDS_VALUE' THEN 1 ELSE 0 END)
        FROM (SELECT CASE WHEN c.request_status = N'NEEDS_VALUE' THEN c.return_recipient ELSE c.responsible_group END AS group_key, c.request_status
              FROM app.change_request AS c JOIN @made AS m ON m.request_id = c.request_id) AS x
        WHERE x.group_key IS NOT NULL
        GROUP BY x.group_key;

        DECLARE @g nvarchar(256), @gt int, @gn int, @ek nvarchar(60), @t nvarchar(200), @b nvarchar(1000), @gkey nvarchar(64);
        WHILE EXISTS (SELECT 1 FROM @groups)
        BEGIN
            SELECT TOP (1) @g = g.group_key, @gt = g.total, @gn = g.need FROM @groups AS g ORDER BY g.group_key;
            SET @gkey = LEFT(@g, 64);
            SET @ek = LEFT(N'RUN:' + @src + N':' + CAST(@run_id AS nvarchar(20)) + N':' + @g, 60);
            SET @t = LEFT(CAST(@gt AS nvarchar(12)) + N' new request(s) from the rule run', 200);
            SET @b = LEFT(N'Rule run ' + CAST(@run_id AS nvarchar(20)) + N' raised ' + CAST(@gt AS nvarchar(12)) + N' request(s) for ' + @g
                          + CASE WHEN @gn > 0 THEN N'; ' + CAST(@gn AS nvarchar(12)) + N' of them need a value from you' ELSE N'' END
                          + N'. Open Approvals to work through them.', 1000);
            EXEC app.usp_notification_enqueue @topic = N'RULE_REQUESTS_DIGEST', @request_id = NULL, @event_key = @ek,
                                              @title = @t, @body = @b, @recipient_group = @gkey;
            DELETE FROM @groups WHERE group_key = @g;
        END
    END

    SELECT @o_requests_created = @created + @needs, @o_requests_suppressed = @dup + @memory + @blocked;
    IF @emit_result = 1
        SELECT @run_id AS run_id, @read AS results_read, @created AS created, @needs AS needs_value, @dup + @memory + @blocked AS suppressed,
               @invalid AS invalid, @errors AS errors, @already AS already_processed;
END
