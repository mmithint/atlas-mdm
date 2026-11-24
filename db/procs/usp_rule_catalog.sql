/* =====================================================================
   app.usp_rule_catalog         APP-5 (FINAL_PLAN_2.0/04 section 4 APP-5; POC-APP-15: everyone may read the rules);
                                screen S-9; function listRules. Test: db/tests/t_rule_reads.sql
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.fn_requester_rights, app.fn_gold_source, app.vw_rule_catalog.

   Two result sets, always:
     1  one row about the caller and the source: rules_source (DEV = the dev mirror's stand-in rules, GOLD = the data
        engineer's rules tables; the copy app.fn_gold_source reads), can_edit_rules, can_publish_rules, can_run_rules
        (admin) - what the editor (MIG-7) will let this person do; reading needs none of them
     2  app.vw_rule_catalog: published rules first, then drafts, then retired; by rule id
   @only_set (testing aid, NULL = all): only that numbered set, so a test can read it with INSERT ... EXEC.
   No refusal: every signed-in person may read the catalogue (the function refuses people it cannot identify).
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_catalog
    @actor_email nvarchar(256),
    @only_set    tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));

    IF @only_set IS NULL OR @only_set = 1
    SELECT g.gold_source                              AS rules_source,
           CAST(ISNULL(u.can_edit_rules, 0) AS bit)    AS can_edit_rules,
           CAST(ISNULL(u.can_publish_rules, 0) AS bit) AS can_publish_rules,
           CAST(ISNULL(u.can_manage_admin, 0) AS bit)  AS can_run_rules
    FROM app.fn_gold_source() AS g
    OUTER APPLY app.fn_requester_rights(@by) AS u;

    IF @only_set IS NULL OR @only_set = 2
    SELECT c.rule_id, c.catalog_status, c.shown_version, c.current_version, c.latest_version, c.has_draft, c.rule_name,
           c.description, c.entity_type, c.severity, c.request_mode, c.owner_group, c.resolution_group, c.classes,
           c.tested_at_utc, c.tested_by, c.published_at_utc, c.published_by, c.last_run_id, c.last_run_status,
           c.last_run_at_utc, c.last_run_error, c.valid_run_id, c.valid_run_at_utc, c.result_count, c.object_count,
           c.requests_created, c.requests_suppressed
    FROM app.vw_rule_catalog AS c
    ORDER BY CASE c.catalog_status WHEN N'PUBLISHED' THEN 1 WHEN N'DRAFT' THEN 2 ELSE 3 END, c.rule_id;
END
