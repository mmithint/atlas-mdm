/* app.fn_rules_source(): which rules engine the app's rule wrappers call (FINAL_PLAN_2.0/03 sections 3.4 and 4.5). MIG-7.
   One row:
     rules_source        DEV (the rules stand-in dev.usp_rules_*, until gate G3) or RULES (the data engineer's rules.*
                         procedures). RULES only when app.app_setting RULES_SOURCE = RULES (written by
                         mig7_switch_rules_to_real.sql, never by hand) and the session is not a test session.
                         Before seed 0114 the setting is absent: DEV.
     save_procedure ... validate_procedure
                         the procedure each wrapper EXECs. Since MIG-9 the stand-in takes exactly the data engineer's
                         parameters and OUTPUTs (handoff v0.3 5.3; PLAN_3.0/03 section 4.5 "One signature for both
                         engines") and runs over his seed; the preview is the test procedure with @preview = 1.
     result_source_key   the label of rule results in app.rule_result_request.source_key: DEV = results in the stand-in's
                         dev tables, GOLD = results in the data engineer's rules tables (D-90; read cutover, PLAN_3.0 step 2.2;
                         before it the label came from app.fn_gold_source)
     is_fixture_session  1 when the test flag is set: a test always gets the stand-in (F-15). */
CREATE OR ALTER FUNCTION app.fn_rules_source()
RETURNS TABLE
AS
RETURN
SELECT CAST(x.src AS nvarchar(5)) AS rules_source,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_save_rule_draft' ELSE N'dev.usp_rules_save_draft' END AS nvarchar(128)) AS save_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_test_rule' ELSE N'dev.usp_rules_test' END AS nvarchar(128)) AS test_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_publish_rule' ELSE N'dev.usp_rules_publish' END AS nvarchar(128)) AS publish_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_retire_rule' ELSE N'dev.usp_rules_retire' END AS nvarchar(128)) AS retire_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_run_rules' ELSE N'dev.usp_rules_run' END AS nvarchar(128)) AS run_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'rules.usp_validate_change' ELSE N'dev.usp_rules_validate_change' END AS nvarchar(128)) AS validate_procedure,
       CAST(CASE x.src WHEN N'RULES' THEN N'GOLD' ELSE N'DEV' END AS nvarchar(10)) AS result_source_key,
       CAST(x.fixture AS bit) AS is_fixture_session
FROM (SELECT CASE WHEN f.fixture = 1 THEN N'DEV'
                  WHEN EXISTS (SELECT 1 FROM app.app_setting AS s WHERE s.setting_key = N'RULES_SOURCE' AND s.setting_value = N'RULES') THEN N'RULES'
                  ELSE N'DEV' END AS src,
             f.fixture
      FROM (SELECT CASE WHEN CAST(SESSION_CONTEXT(N'atlas_fixture') AS int) = 1 THEN 1 ELSE 0 END AS fixture) AS f) AS x;
