/* =====================================================================
   app.usp_home_summary         APP-8 Home (PLAN_3.0/11 section 6, HOME-01 to HOME-06; decisions D-67, D-130 to D-136)
                                screen S-1; function getHomeSummary. Test: db/tests/t_home_summary.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only; nothing is stored (11 section 6.4).
   Needs: app.usp_request_queue (its counts), app.change_request, app.vw_gold_population_member, app.vw_rule_current,
          app.vw_equipment_rule_status, app.vw_verification_score, app.field_verification, app.vw_dq_exception_summary,
          app.fn_requester_rights, app.app_setting.

   Two result sets, always in this order:
     1  my work    one row, the caller's own Approvals counts (HOME-02): responsible_count, accountable_count,
                   returned_count, in_sap_flow_count, closed_count, rejected_count, mine_count. Taken from
                   app.usp_request_queue itself (@only_set = 1), so Home and Approvals can never disagree (APR-06)
     2  summary    one row, the same for everyone (HOME-06, D-67):
        awaiting_export_count   change requests APPROVED (waiting for gold, D-60) or APPLIED (in gold, not yet in an
                                EVOLVE file); new field requests left out (they change no gold, D-81). D-132
        population_code, heater_count   the heater population (setting HEATER_POPULATION_CODE, default POV_HEATER). D-135
        rules_in_force          equipment rules with a version in force (app.vw_rule_current). D-133
        heaters_attention       heaters of the population with at least one INVALID rule status
        heaters_clean           heater_count - heaters_attention; NULL when rules_in_force = 0 (no figure, D-133)
        open_violations, open_errors, open_warnings   results of the latest successful run of each rule in force, on
                                heaters of the population, by severity ERROR / WARN (D-130); another severity counts
                                only in open_violations
        verified_avg_pct        average verification % over EVERY heater of the population, a heater never visited
                                counting 0 (D-134; formula D-84, D-99: app.vw_verification_score); NULL when no heater
        heaters_visited         heaters of the population with any field mark
        last_run_id, last_run_status, last_run_at_utc, last_run_result_count   the latest DETECT rule run (any status;
                                the time is its end, or its start while it has none); NULL when none
        open_requests           requests waiting for a decision: PENDING_RESPONSIBLE, PENDING_ACCOUNTABLE, RETURNED,
                                NEEDS_VALUE (status_group DECISION_OPEN); open_responsible, open_accountable,
                                open_returned (RETURNED + NEEDS_VALUE) split it by stage; every request, every profit
                                centre (D-135)
        open_over_7_days        of those, requested more than 7 x 24 hours ago
        cycle_count, cycle_avg_days, cycle_within_7_pct   change requests with a final approval (approved_at_utc), new
                                field requests left out: days from requested_at_utc to approved_at_utc (D-131; the
                                request of a rule is created by the run that detects it, so creation is detection
                                [INFERRED]); NULL figures when cycle_count = 0. When Devansh's export lands (G4) the stop
                                becomes SUBMITTED (WA-08)
   @only_set (testing aid, NULL = both): 1 or 2. Set 1 runs app.usp_request_queue through INSERT ... EXEC, which cannot
   be nested, so a test captures set 2 alone.
   Refusals (THROW): 50881 not a registered person.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_home_summary
    @actor_email nvarchar(256),
    @only_set    tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    IF @actor IS NULL OR CHARINDEX(N'@', @actor) < 2
       OR NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@actor) AS r WHERE r.is_registered = 1)
        THROW 50881, N'Home is shown to a registered person.', 1;

    /* ---- 1 my work: the queue's own counts ------------------------------------------------------------------------- */
    IF @only_set IS NULL OR @only_set = 1
    BEGIN
        DECLARE @tab nvarchar(20) = N'RESPONSIBLE', @one tinyint = 1;
        DECLARE @mine TABLE
        (
            responsible_count int NOT NULL, accountable_count int NOT NULL, returned_count int NOT NULL,
            in_sap_flow_count int NOT NULL, closed_count int NOT NULL, rejected_count int NOT NULL, mine_count int NOT NULL
        );
        INSERT INTO @mine EXEC app.usp_request_queue @actor_email = @actor, @tab = @tab, @only_set = @one;
        SELECT m.responsible_count, m.accountable_count, m.returned_count, m.in_sap_flow_count, m.closed_count,
               m.rejected_count, m.mine_count
        FROM @mine AS m;
    END

    IF @only_set IS NOT NULL AND @only_set <> 2
        RETURN;

    /* ---- 2 summary -------------------------------------------------------------------------------------------------- */
    DECLARE @pop_code nvarchar(40) =
        ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');

    DECLARE @pop TABLE (atlas_equipment_id bigint NOT NULL PRIMARY KEY);
    INSERT INTO @pop (atlas_equipment_id)
    SELECT DISTINCT pm.atlas_entity_id
    FROM app.vw_gold_population_member AS pm
    WHERE pm.entity_type = N'EQUIPMENT' AND pm.population_code = @pop_code AND pm.atlas_entity_id IS NOT NULL;

    DECLARE @heaters int = (SELECT COUNT(*) FROM @pop);
    DECLARE @rules int = (SELECT COUNT(*) FROM app.vw_rule_current AS rc WHERE rc.entity_type = N'EQUIPMENT');

    DECLARE @bad TABLE (atlas_equipment_id bigint NOT NULL, severity nvarchar(5) NULL, result_count int NOT NULL);
    INSERT INTO @bad (atlas_equipment_id, severity, result_count)
    SELECT s.atlas_equipment_id, s.severity, s.result_count
    FROM app.vw_equipment_rule_status AS s
    JOIN @pop AS p ON p.atlas_equipment_id = s.atlas_equipment_id
    WHERE s.rule_status = N'INVALID';

    DECLARE @attention int = (SELECT COUNT(DISTINCT b.atlas_equipment_id) FROM @bad AS b);

    DECLARE @run TABLE (run_id bigint NULL, run_status nvarchar(20) NULL, run_at datetime2(3) NULL, results int NULL);
    INSERT INTO @run (run_id, run_status, run_at, results)
    SELECT TOP (1) d.run_id, MAX(d.run_status), MAX(ISNULL(d.completed_at_utc, d.started_at_utc)), SUM(d.result_count)
    FROM app.vw_dq_exception_summary AS d
    WHERE d.mode = N'DETECT'
    GROUP BY d.run_id
    ORDER BY MAX(d.started_at_utc) DESC, d.run_id DESC;

    DECLARE @now datetime2(3) = SYSUTCDATETIME();

    SELECT
        CAST((SELECT COUNT(*) FROM app.change_request AS r
              WHERE r.request_status IN (N'APPROVED', N'APPLIED') AND r.source_type <> N'NEW_CHARACTERISTIC') AS int) AS awaiting_export_count,
        CAST(@pop_code AS nvarchar(40))                                                                     AS population_code,
        CAST(@heaters AS int)                                                                               AS heater_count,
        CAST(@rules AS int)                                                                                 AS rules_in_force,
        CAST(@attention AS int)                                                                             AS heaters_attention,
        CAST(CASE WHEN @rules > 0 THEN @heaters - @attention END AS int)                                    AS heaters_clean,
        CAST(ISNULL((SELECT SUM(b.result_count) FROM @bad AS b), 0) AS int)                                 AS open_violations,
        CAST(ISNULL((SELECT SUM(b.result_count) FROM @bad AS b WHERE b.severity = N'ERROR'), 0) AS int)     AS open_errors,
        CAST(ISNULL((SELECT SUM(b.result_count) FROM @bad AS b WHERE b.severity = N'WARN'), 0) AS int)      AS open_warnings,
        CAST(CASE WHEN @heaters > 0 THEN
             (SELECT SUM(ISNULL(v.verification_pct, 0)) FROM app.vw_verification_score AS v
              JOIN @pop AS p ON p.atlas_equipment_id = v.atlas_equipment_id) / @heaters END AS decimal(5,2)) AS verified_avg_pct,
        CAST((SELECT COUNT(*) FROM @pop AS p
              WHERE EXISTS (SELECT 1 FROM app.field_verification AS fv WHERE fv.atlas_equipment_id = p.atlas_equipment_id)) AS int) AS heaters_visited,
        (SELECT x.run_id FROM @run AS x)                                                                    AS last_run_id,
        CAST((SELECT x.run_status FROM @run AS x) AS nvarchar(20))                                          AS last_run_status,
        (SELECT x.run_at FROM @run AS x)                                                                    AS last_run_at_utc,
        CAST((SELECT x.results FROM @run AS x) AS int)                                                      AS last_run_result_count,
        CAST(q.open_requests AS int)                                                                        AS open_requests,
        CAST(q.open_responsible AS int)                                                                     AS open_responsible,
        CAST(q.open_accountable AS int)                                                                     AS open_accountable,
        CAST(q.open_returned AS int)                                                                        AS open_returned,
        CAST(q.open_over_7_days AS int)                                                                     AS open_over_7_days,
        CAST(c.n AS int)                                                                                    AS cycle_count,
        CAST(CASE WHEN c.n > 0 THEN c.sum_hours / 24.0 / c.n END AS decimal(9,1))                            AS cycle_avg_days,
        CAST(CASE WHEN c.n > 0 THEN c.within * 100.0 / c.n END AS decimal(5,1))                              AS cycle_within_7_pct
    FROM
    (
        SELECT ISNULL(SUM(CASE WHEN r.request_status IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED', N'NEEDS_VALUE') THEN 1 ELSE 0 END), 0) AS open_requests,
               ISNULL(SUM(CASE WHEN r.request_status = N'PENDING_RESPONSIBLE' THEN 1 ELSE 0 END), 0) AS open_responsible,
               ISNULL(SUM(CASE WHEN r.request_status = N'PENDING_ACCOUNTABLE' THEN 1 ELSE 0 END), 0) AS open_accountable,
               ISNULL(SUM(CASE WHEN r.request_status IN (N'RETURNED', N'NEEDS_VALUE') THEN 1 ELSE 0 END), 0) AS open_returned,
               ISNULL(SUM(CASE WHEN r.request_status IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED', N'NEEDS_VALUE')
                                AND r.requested_at_utc < DATEADD(HOUR, -168, @now) THEN 1 ELSE 0 END), 0) AS open_over_7_days
        FROM app.change_request AS r
    ) AS q
    CROSS JOIN
    (
        SELECT COUNT(*) AS n,
               SUM(CAST(DATEDIFF(MINUTE, r.requested_at_utc, r.approved_at_utc) AS bigint) / 60.0) AS sum_hours,
               SUM(CASE WHEN DATEDIFF(MINUTE, r.requested_at_utc, r.approved_at_utc) <= 7 * 24 * 60 THEN 1 ELSE 0 END) AS within
        FROM app.change_request AS r
        WHERE r.approved_at_utc IS NOT NULL AND r.source_type <> N'NEW_CHARACTERISTIC'
    ) AS c;
END
