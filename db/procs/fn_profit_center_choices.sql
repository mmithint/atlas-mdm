/* =====================================================================
   app.fn_profit_center_choices APP-9a; ADM-04 (PLAN_3.0/11 section 5, D-52)
   Single statement per file; CREATE OR ALTER, safe to run again.

   The profit centres a role assignment's scope may name: those already named in a scope list, and every profit
   centre name the golden equipment carries (the data engineer's gold.equipment through app.vw_gold_equipment). This is
   how the 11th profit centre (OP EOR MS SOURCE FLD) becomes choosable once gold has it. One row per name. Reads only.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_profit_center_choices()
RETURNS TABLE
AS
RETURN
(
    SELECT CAST(x.profit_center_name AS nvarchar(40)) AS profit_center_name
    FROM (SELECT s.profit_center_name FROM app.principal_role_assignment_scope AS s
          UNION
          SELECT e.profit_center_name FROM app.vw_gold_equipment AS e
          WHERE e.profit_center_name IS NOT NULL AND LTRIM(RTRIM(e.profit_center_name)) <> N'') AS x
);
