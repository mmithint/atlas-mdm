/* app.fn_gold_source(): the gold build the app calls, and the copy of gold it reads (PLAN_3.0/03 section 3.2; D-90, D-92).
   MIG-1; rewritten at the read cutover (PLAN_3.0 step 2.2, 26 Nov). One row:
     gold_source        always GOLD: the first-level views read the data engineer's tables directly (D-92). Kept as a column
                        because the event bookmark (app.gold_event_watermark) and the Gold status card key on it.
     build_procedure    the REQUEST-mode build that app.usp_request_apply_approved calls: gold.usp_build_golden when the
                        setting BUILD_SOURCE = DE and that procedure exists; otherwise NULL = waiting for gold (D-60): the
                        request stays APPROVED, nothing is called. There is no build stand-in any more, not even in tests.
     build_source       BUILD_SOURCE as stored (NONE until Devansh says REQUEST is ready; missing before seed 0115 = NONE)
     is_fixture_session 1 when a test set the flag (sp_set_session_context N'atlas_fixture', 1). Only the rules stand-in
                        still uses it (app.fn_rules_source). */
CREATE OR ALTER FUNCTION app.fn_gold_source()
RETURNS TABLE
AS
RETURN
SELECT CAST(N'GOLD' AS nvarchar(4)) AS gold_source,
       CAST(CASE WHEN x.bs = N'DE' AND OBJECT_ID(N'gold.usp_build_golden', N'P') IS NOT NULL THEN N'gold.usp_build_golden' END AS nvarchar(128)) AS build_procedure,
       CAST(x.bs AS nvarchar(10)) AS build_source,
       CAST(CASE WHEN CAST(SESSION_CONTEXT(N'atlas_fixture') AS int) = 1 THEN 1 ELSE 0 END AS bit) AS is_fixture_session
FROM (SELECT ISNULL((SELECT s.setting_value FROM app.app_setting AS s WHERE s.setting_key = N'BUILD_SOURCE'), N'NONE') AS bs) AS x;
