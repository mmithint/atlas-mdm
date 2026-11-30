/* =====================================================================
   t_home_summary.sql   APP-8 Home (PLAN_3.0/11 section 6; decisions D-130 to D-136)
   Objects: app.usp_home_summary (with app.usp_request_queue for set 1).
   Runs on the seed: ONE TRANSACTION ROLLED BACK; prints only OK / FAIL / SKIP / INFO lines with codes and counts, never a
   heater, a request or a person. The synthetic person tc.home@example.test exists only inside the transaction. Final
   line: `t_home_summary RESULT: ...`
   Note: H4 runs set 1 (My work), which shows one grid of seven counts; it cannot be captured (INSERT ... EXEC cannot be
   nested), so H4 checks that it runs and compares the queue's own counts instead.

   H1  refusals: an unregistered e-mail 50881; a text that is no e-mail 50881
   H2  set 2 (the summary) is one row; INFO with the population, rules in force, heaters needing attention, open
       violations, verified %, visited heaters, the last run, open requests, cycle count
   H3  the figures hold together: clean = heaters - attention (NULL with no rule in force, D-133); errors + warnings <=
       violations; the three stages add up to the open requests; open over 7 days <= open; visited <= heaters;
       verified % from 0 to 100 (NULL only with no heater, D-134); cycle % from 0 to 100 and days >= 0 (NULL with no
       cycle, D-131)
   H4  set 1 (My work) runs for the person; the queue's counts for them are read (INFO)
   H5  independent counts: open requests = queue rows with status_group DECISION_OPEN; awaiting export = queue rows
       APPROVED or APPLIED that are not new field requests (D-132)
   H6  the rollback left nothing behind
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT OFF;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_home_summary wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'app.usp_home_summary', N'P') IS NULL
BEGIN
    PRINT 'FAIL t_home_summary run the APP-8 object bundle first. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @txt nvarchar(4000), @err int, @n int, @n2 int, @emsg nvarchar(2048);
DECLARE @u nvarchar(256) = N'tc.home@example.test', @ghost nvarchar(256) = N'tc.ghost@example.test', @noemail nvarchar(256) = N'not-an-email';
DECLARE @two tinyint = 2, @one tinyint = 1, @tab nvarchar(20) = N'RESPONSIBLE';
DECLARE @s TABLE
(
    awaiting_export_count int, population_code nvarchar(40), heater_count int, rules_in_force int, heaters_attention int,
    heaters_clean int, open_violations int, open_errors int, open_warnings int, verified_avg_pct decimal(5,2), heaters_visited int,
    last_run_id bigint, last_run_status nvarchar(20), last_run_at_utc datetime2(3), last_run_result_count int,
    open_requests int, open_responsible int, open_accountable int, open_returned int, open_over_7_days int,
    cycle_count int, cycle_avg_days decimal(9,1), cycle_within_7_pct decimal(5,1)
);
DECLARE @q TABLE
(
    responsible_count int, accountable_count int, returned_count int, in_sap_flow_count int, closed_count int,
    rejected_count int, mine_count int
);

BEGIN TRY
    BEGIN TRANSACTION;

    INSERT INTO app.principal_identity (external_id, user_email, display_name, is_active, bound_by) VALUES
        (N'00000000-0000-4000-8000-0000000a0801', @u, N'TC home', 1, N'test:t_home_summary');

    /* ---- H1 refusals ------------------------------------------------------------------------------------------------ */
    SET @checks += 1; SET @txt = N'';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_home_summary @actor_email = @ghost, @only_set = @two; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50881 SET @txt += N' unregistered gave ' + CAST(@err AS nvarchar(12)) + N' (want 50881);';
    SET @err = 0;
    BEGIN TRY EXEC app.usp_home_summary @actor_email = @noemail, @only_set = @two; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); IF XACT_STATE() = -1 THROW; END CATCH;
    IF @err <> 50881 SET @txt += N' no e-mail gave ' + CAST(@err AS nvarchar(12)) + N' (want 50881);';
    IF @txt = N'' PRINT 'OK   H1 refusals: unregistered and no e-mail 50881';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL H1' + @txt; END

    /* ---- H2 the summary --------------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.fn_requester_rights(@u) AS r WHERE r.is_registered = 1)
    BEGIN
        SET @checks += 3; SET @skips += 4;
        PRINT 'SKIP H2-H5 the synthetic person is not registered after its identity row: report it';
    END
    ELSE
    BEGIN
        INSERT INTO @s EXEC app.usp_home_summary @actor_email = @u, @only_set = @two;
        SELECT @n = COUNT(*) FROM @s;
        IF @n = 1
            SELECT @txt = 'OK   H2 summary: population ' + ISNULL(s.population_code, '?') + ' ' + CAST(s.heater_count AS varchar(12)) + ' heaters; '
                        + CAST(s.rules_in_force AS varchar(12)) + ' rules in force; ' + CAST(s.heaters_attention AS varchar(12)) + ' need attention; '
                        + CAST(s.open_violations AS varchar(12)) + ' open violations (' + CAST(s.open_errors AS varchar(12)) + ' error, '
                        + CAST(s.open_warnings AS varchar(12)) + ' warning); verified ' + ISNULL(CAST(s.verified_avg_pct AS varchar(12)), 'none') + '%, visited '
                        + CAST(s.heaters_visited AS varchar(12)) + '; last run ' + ISNULL(s.last_run_status, 'none') + ' '
                        + ISNULL(CAST(s.last_run_result_count AS varchar(12)), '-') + ' results; open requests ' + CAST(s.open_requests AS varchar(12))
                        + ' (' + CAST(s.open_over_7_days AS varchar(12)) + ' over 7 days); awaiting export ' + CAST(s.awaiting_export_count AS varchar(12))
                        + '; cycles ' + CAST(s.cycle_count AS varchar(12))
            FROM @s AS s;
        IF @n = 1 PRINT @txt;
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL H2 set 2 gave ' + CAST(@n AS varchar(12)) + ' rows (want 1)'; END

        /* ---- H3 the figures hold together ----------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        IF EXISTS (SELECT 1 FROM @s WHERE rules_in_force > 0 AND ISNULL(heaters_clean, -1) <> heater_count - heaters_attention) SET @txt += N' clean is not heaters - attention;';
        IF EXISTS (SELECT 1 FROM @s WHERE rules_in_force = 0 AND heaters_clean IS NOT NULL) SET @txt += N' clean given with no rule in force;';
        IF EXISTS (SELECT 1 FROM @s WHERE open_errors + open_warnings > open_violations) SET @txt += N' errors + warnings exceed violations;';
        IF EXISTS (SELECT 1 FROM @s WHERE heaters_attention > heater_count) SET @txt += N' attention exceeds heaters;';
        IF EXISTS (SELECT 1 FROM @s WHERE open_responsible + open_accountable + open_returned <> open_requests) SET @txt += N' stages do not add up;';
        IF EXISTS (SELECT 1 FROM @s WHERE open_over_7_days > open_requests) SET @txt += N' over 7 days exceeds open;';
        IF EXISTS (SELECT 1 FROM @s WHERE heaters_visited > heater_count) SET @txt += N' visited exceeds heaters;';
        IF EXISTS (SELECT 1 FROM @s WHERE (heater_count > 0 AND (verified_avg_pct IS NULL OR verified_avg_pct < 0 OR verified_avg_pct > 100))
                                       OR (heater_count = 0 AND verified_avg_pct IS NOT NULL)) SET @txt += N' verified % out of range;';
        IF EXISTS (SELECT 1 FROM @s WHERE (cycle_count > 0 AND (cycle_avg_days IS NULL OR cycle_avg_days < 0 OR cycle_within_7_pct < 0 OR cycle_within_7_pct > 100))
                                       OR (cycle_count = 0 AND (cycle_avg_days IS NOT NULL OR cycle_within_7_pct IS NOT NULL))) SET @txt += N' cycle figures out of range;';
        IF @txt = N'' PRINT 'OK   H3 the figures hold together (clean, severities, stages, ageing, visited, verified %, cycle)';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL H3' + @txt; END

        /* ---- H4 set 1 runs ------------------------------------------------------------------------------------- */
        SET @checks += 1; SET @err = 0;
        BEGIN TRY EXEC app.usp_home_summary @actor_email = @u, @only_set = @one; END TRY
        BEGIN CATCH SET @err = ERROR_NUMBER(); SET @emsg = ERROR_MESSAGE(); IF XACT_STATE() = -1 THROW; END CATCH;
        INSERT INTO @q EXEC app.usp_request_queue @actor_email = @u, @tab = @tab, @only_set = @one;
        IF @err = 0 AND (SELECT COUNT(*) FROM @q) = 1
            SELECT @txt = 'OK   H4 My work runs; the queue gives the person ' + CAST(q.responsible_count AS varchar(12)) + ' / ' + CAST(q.accountable_count AS varchar(12))
                        + ' / ' + CAST(q.returned_count AS varchar(12)) + ' / ' + CAST(q.mine_count AS varchar(12)) + ' (stage 1 / stage 2 / returned / mine)'
            FROM @q AS q;
        ELSE SET @txt = N'FAIL H4 set 1 gave error ' + CAST(@err AS nvarchar(12)) + N': ' + LEFT(ISNULL(@emsg, N''), 200);
        IF LEFT(@txt, 2) = N'OK' PRINT @txt;
        ELSE BEGIN SET @fails += 1; PRINT @txt; END

        /* ---- H5 independent counts ----------------------------------------------------------------------------- */
        SET @checks += 1; SET @txt = N'';
        SELECT @n = COUNT(*) FROM app.vw_request_queue AS v WHERE v.status_group = N'DECISION_OPEN';
        IF @n <> (SELECT open_requests FROM @s) SET @txt += N' open ' + CAST((SELECT open_requests FROM @s) AS nvarchar(12)) + N' vs queue ' + CAST(@n AS nvarchar(12)) + N';';
        SELECT @n2 = COUNT(*) FROM app.vw_request_queue AS v
        WHERE v.request_status IN (N'APPROVED', N'APPLIED') AND v.source_label <> N'New field request';
        IF @n2 <> (SELECT awaiting_export_count FROM @s) SET @txt += N' awaiting ' + CAST((SELECT awaiting_export_count FROM @s) AS nvarchar(12)) + N' vs queue ' + CAST(@n2 AS nvarchar(12)) + N';';
        IF @txt = N'' PRINT 'OK   H5 open requests ' + CAST(@n AS varchar(12)) + ' and awaiting export ' + CAST(@n2 AS varchar(12)) + ' match the queue view';
        ELSE BEGIN SET @fails += 1; PRINT 'FAIL H5' + @txt; END
    END

    ROLLBACK TRANSACTION;

    /* ---- H6 nothing left ---------------------------------------------------------------------------------------- */
    SET @checks += 1;
    IF NOT EXISTS (SELECT 1 FROM app.principal_identity WHERE user_email = @u)
        PRINT 'OK   H6 the rollback left nothing behind';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL H6 test rows are left behind: report it'; END
END TRY
BEGIN CATCH
    SELECT @err = ERROR_NUMBER(), @emsg = ERROR_MESSAGE();
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @fails += 1;
    PRINT 'FAIL t_home_summary stopped: error ' + CAST(@err AS varchar(12)) + ' on line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + LEFT(@emsg, 300);
END CATCH;

PRINT 't_home_summary RESULT: ' + CAST(@checks AS varchar(12)) + ' checks, ' + CAST(@fails AS varchar(12)) + ' failed, ' + CAST(@skips AS varchar(12)) + ' skipped';
