/* =====================================================================
   app.fn_characteristic_matches   APP-12 "Does it already exist?" (PLAN_3.0/11 section 7 NFR-02; decision D-127)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_characteristic_request.sql
   Used by app.usp_characteristic_request_matches (the list shown while typing) and app.usp_characteristic_request_submit
   (the refusals), so the screen and the submit agree.

   Input : @name (the proposed name; compared without regard to case), @exclude_request_id (the request being sent again,
           D-125, so it never matches itself; NULL for a new one).
   Output: one row per match, blocking ones first in the caller's ORDER BY:
     source        SAP (app.vw_ref_class_characteristic_def), ATLAS (app.vw_cfg_atlas_characteristic_def) or REQUEST
                   (a new-field request)
     match_kind    EXACT (the same name) or CLOSE (one name contains the other, or the name is in the description)
     is_blocking   1 for an EXACT match in SAP, an EXACT match with an active ATLAS attribute, or an EXACT match with a
                   request that is pending, returned, needs a value or is approved (already with SAP governance)
     name, description, class_name (SAP: one class that has it; the characteristic is one object across SAP),
     class_count (SAP: how many classes have it), request_id, request_ref, request_status
   A name shorter than 2 characters gives no CLOSE row. The reverse "contains" (the other name inside the typed one) needs
   the other name to have at least 4 characters, so short names do not match everything. Reads only.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_characteristic_matches
(
    @name               nvarchar(30),
    @exclude_request_id bigint
)
RETURNS TABLE
AS
RETURN
(
    WITH n AS
    (
        SELECT UPPER(LTRIM(RTRIM(@name))) AS nm,
               REPLACE(REPLACE(REPLACE(UPPER(LTRIM(RTRIM(@name))), N'[', N'[[]'), N'_', N'[_]'), N'%', N'[%]') AS pat
    ),
    sap AS
    (
        SELECT UPPER(d.characteristic) AS name, MAX(d.characteristic_description) AS description, MIN(d.class) AS class_name,
               COUNT(DISTINCT d.class) AS class_count
        FROM app.vw_ref_class_characteristic_def AS d
        GROUP BY UPPER(d.characteristic)
    ),
    atl AS
    (
        SELECT UPPER(a.characteristic) AS name, a.description, a.is_active
        FROM app.vw_cfg_atlas_characteristic_def AS a
    ),
    req AS
    (
        SELECT r.request_id, r.request_ref, r.request_status, c.proposed_name AS name, c.description
        FROM app.change_request AS r
        JOIN app.characteristic_request AS c ON c.request_id = r.request_id
        WHERE r.source_type = N'NEW_CHARACTERISTIC'
          AND (@exclude_request_id IS NULL OR r.request_id <> @exclude_request_id)
    )
    SELECT CAST(N'SAP' AS nvarchar(8)) AS source,
           CAST(CASE WHEN s.name = n.nm THEN N'EXACT' ELSE N'CLOSE' END AS nvarchar(8)) AS match_kind,
           CAST(CASE WHEN s.name = n.nm THEN 1 ELSE 0 END AS bit) AS is_blocking,
           CAST(s.name AS nvarchar(30)) AS name, CAST(s.description AS nvarchar(400)) AS description,
           CAST(s.class_name AS nvarchar(20)) AS class_name, CAST(s.class_count AS int) AS class_count,
           CAST(NULL AS bigint) AS request_id, CAST(NULL AS nvarchar(12)) AS request_ref, CAST(NULL AS nvarchar(24)) AS request_status
    FROM sap AS s CROSS JOIN n
    WHERE n.nm <> N''
      AND (   s.name = n.nm
           OR (LEN(n.nm) >= 2 AND (   s.name LIKE N'%' + n.pat + N'%'
                                   OR UPPER(ISNULL(s.description, N'')) LIKE N'%' + n.pat + N'%'
                                   OR (LEN(s.name) >= 4 AND n.nm LIKE N'%' + REPLACE(REPLACE(REPLACE(s.name, N'[', N'[[]'), N'_', N'[_]'), N'%', N'[%]') + N'%'))))
    UNION ALL
    SELECT N'ATLAS',
           CASE WHEN a.name = n.nm THEN N'EXACT' ELSE N'CLOSE' END,
           CAST(CASE WHEN a.name = n.nm AND a.is_active = 1 THEN 1 ELSE 0 END AS bit),
           CAST(a.name AS nvarchar(30)), CAST(a.description AS nvarchar(400)), NULL, NULL, NULL, NULL, NULL
    FROM atl AS a CROSS JOIN n
    WHERE n.nm <> N''
      AND (   a.name = n.nm
           OR (LEN(n.nm) >= 2 AND (   a.name LIKE N'%' + n.pat + N'%'
                                   OR UPPER(ISNULL(a.description, N'')) LIKE N'%' + n.pat + N'%'
                                   OR (LEN(a.name) >= 4 AND n.nm LIKE N'%' + REPLACE(REPLACE(REPLACE(a.name, N'[', N'[[]'), N'_', N'[_]'), N'%', N'[%]') + N'%'))))
    UNION ALL
    SELECT N'REQUEST',
           CASE WHEN q.name = n.nm THEN N'EXACT' ELSE N'CLOSE' END,
           CAST(CASE WHEN q.name = n.nm
                      AND q.request_status IN (N'NEEDS_VALUE', N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE', N'RETURNED', N'APPROVED')
                     THEN 1 ELSE 0 END AS bit),
           CAST(q.name AS nvarchar(30)), CAST(q.description AS nvarchar(400)), NULL, NULL,
           q.request_id, q.request_ref, q.request_status
    FROM req AS q CROSS JOIN n
    WHERE n.nm <> N''
      AND (   q.name = n.nm
           OR (LEN(n.nm) >= 2 AND (   q.name LIKE N'%' + n.pat + N'%'
                                   OR (LEN(q.name) >= 4 AND n.nm LIKE N'%' + REPLACE(q.name, N'_', N'[_]') + N'%'))))
);
