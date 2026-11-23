/* app.fn_gold_source(): which copy of gold the app uses, and which build procedure to call (FINAL_PLAN_2.0/03 sections 3.2, 4.4).
   MIG-1. One row:
     gold_source        DEV or GOLD. GOLD only when app.app_setting GOLD_SOURCE = GOLD (written by the switch file,
                        never by hand) and the session is not a test session. Before seed 0111 the setting is absent: DEV.
     build_procedure    the REQUEST-mode build that app.usp_request_apply_approved calls (MIG-2):
                        dev.usp_build_golden (the stand-in) or the data engineer's build.
     is_fixture_session 1 when the test flag is set (sp_set_session_context N'atlas_fixture', 1): a test always gets the
                        stand-in, so a test never calls the real build (F-15). */
CREATE OR ALTER FUNCTION app.fn_gold_source()
RETURNS TABLE
AS
RETURN
SELECT CAST(x.src AS nvarchar(4)) AS gold_source,
       CAST(CASE x.src WHEN N'GOLD' THEN N'gold.usp_build_golden' ELSE N'dev.usp_build_golden' END AS nvarchar(128)) AS build_procedure,
       CAST(x.fixture AS bit) AS is_fixture_session
FROM (SELECT CASE WHEN f.fixture = 1 THEN N'DEV'
                  WHEN EXISTS (SELECT 1 FROM app.app_setting AS s WHERE s.setting_key = N'GOLD_SOURCE' AND s.setting_value = N'GOLD') THEN N'GOLD'
                  ELSE N'DEV' END AS src,
             f.fixture
      FROM (SELECT CASE WHEN CAST(SESSION_CONTEXT(N'atlas_fixture') AS int) = 1 THEN 1 ELSE 0 END AS fixture) AS f) AS x;
