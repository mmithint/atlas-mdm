/* =====================================================================
   app.usp_characteristic_request_matches   APP-12 "Does it already exist?" while typing (PLAN_3.0/11 NFR-02; D-127)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_characteristic_request.sql

   Input : @name (the proposed name as typed), @exclude_request_id (the returned request being corrected, D-125; NULL for a
           new one).
   Output: one result set, at most 30 rows of app.fn_characteristic_matches: blocking first, then exact, then by source
           (SAP, ATLAS, REQUEST) and name. The submit repeats the blocking checks itself. Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_characteristic_request_matches
    @name               nvarchar(30),
    @exclude_request_id bigint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SELECT TOP (30) m.source, m.match_kind, m.is_blocking, m.name, m.description, m.class_name, m.class_count,
           m.request_id, m.request_ref, m.request_status
    FROM app.fn_characteristic_matches(@name, @exclude_request_id) AS m
    ORDER BY m.is_blocking DESC,
             CASE m.match_kind WHEN N'EXACT' THEN 0 ELSE 1 END,
             CASE m.source WHEN N'SAP' THEN 0 WHEN N'ATLAS' THEN 1 ELSE 2 END,
             m.name, m.request_id;
END
