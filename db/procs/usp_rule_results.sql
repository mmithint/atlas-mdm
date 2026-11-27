/* =====================================================================
   app.usp_rule_results         APP-5 (FINAL_PLAN_2.0/04 section 4 APP-5); screen S-9 (what a rule found);
                                function getRuleResults. Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_rules_business_rule, app.vw_rules_rule_run, app.vw_rules_rule_result, app.vw_gold_equipment,
   app.vw_gold_floc, app.vw_gold_population_member, app.app_setting, app.fn_rules_source (result label, D-90), app.rule_result_request,
   app.change_request.

   The results of one run of one rule, a page at a time. @run_id NULL = the rule's latest SUCCESSFUL DETECT run (any
   version). @population ALL (default) or POV_HEATER (only objects in the heater population, setting
   HEATER_POPULATION_CODE). @actor_email: who asks; reading needs no right.
   Two result sets, always:
     1  one row: run_id (NULL = the rule has never run successfully: no rows follow), rule_id, rule_version, run_status,
        started_at_utc, completed_at_utc, total_rows (all pages, after the population filter), has_more
     2  the page: result_id, entity_type, atlas_entity_id, object_number (SAP equipment number or FLOC id as text),
        tech_id (equipment Tech ID), object_description, functional_location, profit_center_name, in_heater_population,
        target_table, column_name, class_name, characteristic_name, current_value, proposed_value,
        violation_description, note, request_mode, outcome (app.rule_result_request of this copy of gold; NULL = not
        processed, or a REPORT_ONLY rule), request_id, request_ref, request_status
        ordered by functional location, ATLAS id, result id
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read it with INSERT ... EXEC.
   Refusals (THROW): 50260 no such rule; 50262 the run is not a run of this rule; 50263 @offset below 0 or @page_size
   outside 1 to 200; 50264 @population not ALL or POV_HEATER.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_results
    @actor_email nvarchar(256),
    @rule_id     nvarchar(64),
    @run_id      bigint       = NULL,
    @population  nvarchar(12) = N'ALL',
    @offset      int          = 0,
    @page_size   int          = 50,
    @only_set    tinyint      = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @id nvarchar(64) = LTRIM(RTRIM(@rule_id));
    DECLARE @pop nvarchar(12) = UPPER(LTRIM(RTRIM(ISNULL(@population, N'ALL'))));
    IF @id IS NULL OR @id = N'' OR NOT EXISTS (SELECT 1 FROM app.vw_rules_business_rule AS b WHERE b.rule_id = @id)
        THROW 50260, N'There is no rule with that id.', 1;
    IF @offset IS NULL OR @offset < 0 OR @page_size IS NULL OR @page_size < 1 OR @page_size > 200
        THROW 50263, N'The page must start at 0 or later and hold 1 to 200 rows.', 1;
    IF @pop NOT IN (N'ALL', N'POV_HEATER')
        THROW 50264, N'The population must be ALL or POV_HEATER.', 1;

    DECLARE @run bigint = @run_id;
    IF @run IS NULL
        SET @run = (SELECT TOP (1) r.run_id FROM app.vw_rules_rule_run AS r
                    WHERE r.rule_id = @id AND r.mode = N'DETECT' AND r.status = N'SUCCEEDED'
                    ORDER BY r.started_at_utc DESC, r.run_id DESC);
    ELSE IF NOT EXISTS (SELECT 1 FROM app.vw_rules_rule_run AS r WHERE r.run_id = @run AND r.rule_id = @id)
        THROW 50262, N'That run is not a run of this rule.', 1;

    DECLARE @src nvarchar(10) = (SELECT g.result_source_key FROM app.fn_rules_source() AS g);   -- label of the results (D-90)
    DECLARE @pop_code nvarchar(30) = ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'HEATER_POPULATION_CODE'), N'POV_HEATER');

    DECLARE @rows TABLE
    (
        seq int NOT NULL PRIMARY KEY, result_id bigint NOT NULL, entity_type nvarchar(10) NOT NULL, atlas_entity_id int NOT NULL,
        object_number nvarchar(40) NULL, tech_id nvarchar(40) NULL, object_description nvarchar(400) NULL,
        functional_location nvarchar(40) NULL, profit_center_name nvarchar(40) NULL, in_heater_population bit NOT NULL,
        target_table nvarchar(64) NOT NULL, column_name nvarchar(128) NULL, class_name nvarchar(20) NULL,
        characteristic_name nvarchar(30) NULL, current_value nvarchar(400) NULL, proposed_value nvarchar(400) NULL,
        violation_description nvarchar(400) NOT NULL, note nvarchar(200) NULL, request_mode nvarchar(14) NOT NULL,
        outcome nvarchar(24) NULL, request_id bigint NULL
    );

    IF @run IS NOT NULL
        INSERT INTO @rows (seq, result_id, entity_type, atlas_entity_id, object_number, tech_id, object_description, functional_location,
                           profit_center_name, in_heater_population, target_table, column_name, class_name, characteristic_name,
                           current_value, proposed_value, violation_description, note, request_mode, outcome, request_id)
        SELECT ROW_NUMBER() OVER (ORDER BY ISNULL(x.functional_location, ISNULL(e.functional_location, f.functional_location)),
                                           x.atlas_entity_id, x.result_id),
               x.result_id, x.entity_type, x.atlas_entity_id,
               CAST(CASE WHEN x.entity_type = N'EQUIPMENT' THEN CONVERT(nvarchar(40), e.equipment_number) ELSE f.functional_location_id END AS nvarchar(40)),
               CAST(e.equipment_tag_number AS nvarchar(40)),
               CAST(CASE WHEN x.entity_type = N'EQUIPMENT' THEN e.equipment_description ELSE f.functional_location_description END AS nvarchar(400)),
               CAST(ISNULL(x.functional_location, ISNULL(e.functional_location, f.functional_location)) AS nvarchar(40)),
               x.profit_center_name,
               CAST(CASE WHEN pm.atlas_entity_id IS NULL THEN 0 ELSE 1 END AS bit),
               x.target_table, x.column_name, x.class_name, x.characteristic_name, x.current_value, x.proposed_value,
               x.violation_description, x.note, x.request_mode, p.outcome, p.request_id
        FROM app.vw_rules_rule_result AS x
        LEFT JOIN app.vw_gold_equipment AS e ON x.entity_type = N'EQUIPMENT' AND e.atlas_equipment_id = x.atlas_entity_id
        LEFT JOIN app.vw_gold_floc AS f ON x.entity_type = N'FLOC' AND f.atlas_floc_id = x.atlas_entity_id
        LEFT JOIN app.vw_gold_population_member AS pm
               ON pm.population_code = @pop_code AND pm.entity_type = x.entity_type AND pm.atlas_entity_id = x.atlas_entity_id
        LEFT JOIN app.rule_result_request AS p ON p.source_key = @src AND p.result_id = x.result_id
        WHERE x.run_id = @run AND x.rule_id = @id
          AND (@pop = N'ALL' OR pm.atlas_entity_id IS NOT NULL);

    DECLARE @total int = (SELECT COUNT(*) FROM @rows);

    /* 1 */
    IF @only_set IS NULL OR @only_set = 1
    SELECT @run AS run_id, @id AS rule_id, r.rule_version, r.status AS run_status, r.started_at_utc, r.completed_at_utc,
           @total AS total_rows, CAST(CASE WHEN @offset + @page_size < @total THEN 1 ELSE 0 END AS bit) AS has_more
    FROM (SELECT 1 AS one) AS d
    OUTER APPLY (SELECT TOP (1) rr.rule_version, rr.status, rr.started_at_utc, rr.completed_at_utc
                 FROM app.vw_rules_rule_run AS rr WHERE rr.run_id = @run AND rr.rule_id = @id
                 ORDER BY rr.rule_version DESC) AS r;

    /* 2 */
    IF @only_set IS NULL OR @only_set = 2
    SELECT w.result_id, w.entity_type, w.atlas_entity_id, w.object_number, w.tech_id, w.object_description, w.functional_location,
           w.profit_center_name, w.in_heater_population, w.target_table, w.column_name, w.class_name, w.characteristic_name,
           w.current_value, w.proposed_value, w.violation_description, w.note, w.request_mode, w.outcome, w.request_id,
           c.request_ref, c.request_status
    FROM @rows AS w
    LEFT JOIN app.change_request AS c ON c.request_id = w.request_id
    WHERE w.seq > @offset AND w.seq <= @offset + @page_size
    ORDER BY w.seq;
END
