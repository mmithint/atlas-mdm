/* =====================================================================
   app.usp_admin_audit          APP-9a; ADM-12 (PLAN_3.0/11 section 5, D-78); function getAdminAudit
   Single statement per file; CREATE OR ALTER, safe to run again.
   Tests: db/tests/t_admin_people.sql

   The Admin change log, newest first, one page at a time. Filters (all optional): @area (one of the log's areas),
   @changed_by (the admin's e-mail, contains), @from_utc / @to_utc (changed_at_utc from, before).
   Who: an admin - else 50400. Refusals: 50480 page or page size out of range (page >= 1; size 1 to 200).
   Result set 1: audit_id, changed_at_utc, changed_by, area, object_key, action, old_value_json, new_value_json
   Result set 2: total_count (rows matching the filters)
   @result_set: NULL = both sets (the function); 1 or 2 = only that set (tests).
   Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_admin_audit
    @actor_email nvarchar(256),
    @area        nvarchar(20) = NULL,
    @changed_by  nvarchar(256) = NULL,
    @from_utc    datetime2(3) = NULL,
    @to_utc      datetime2(3) = NULL,
    @page        int = 1,
    @page_size   int = 50,
    @result_set  tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @a nvarchar(20) = NULLIF(UPPER(LTRIM(RTRIM(@area))), N'');
    DECLARE @who nvarchar(256) = NULLIF(LOWER(LTRIM(RTRIM(@changed_by))), N'');
    IF ISNULL((SELECT u.can_manage_admin FROM app.fn_requester_rights(@by) AS u), 0) = 0
        THROW 50400, N'Only an admin can open Admin.', 1;
    IF @page IS NULL OR @page < 1 OR @page_size IS NULL OR @page_size < 1 OR @page_size > 200
        THROW 50480, N'The page must be 1 or more and the page size 1 to 200.', 1;
    /* literal match: % _ [ typed by a person are not wildcards */
    DECLARE @like nvarchar(400) = CASE WHEN @who IS NULL THEN NULL
        ELSE N'%' + REPLACE(REPLACE(REPLACE(REPLACE(@who, N'\', N'\\'), N'%', N'\%'), N'_', N'\_'), N'[', N'\[') + N'%' END;

    IF @result_set IS NULL OR @result_set = 1
    SELECT
        l.audit_id, l.changed_at_utc,
        CAST(l.changed_by AS nvarchar(256)) AS changed_by, CAST(l.area AS nvarchar(20)) AS area,
        CAST(l.object_key AS nvarchar(200)) AS object_key, CAST(l.action AS nvarchar(12)) AS action,
        CAST(l.old_value_json AS nvarchar(4000)) AS old_value_json, CAST(l.new_value_json AS nvarchar(4000)) AS new_value_json
    FROM app.admin_audit_log AS l
    WHERE (@a IS NULL OR l.area = @a)
      AND (@like IS NULL OR l.changed_by LIKE @like ESCAPE N'\')
      AND (@from_utc IS NULL OR l.changed_at_utc >= @from_utc)
      AND (@to_utc IS NULL OR l.changed_at_utc < @to_utc)
    ORDER BY l.changed_at_utc DESC, l.audit_id DESC
    OFFSET (@page - 1) * @page_size ROWS FETCH NEXT @page_size ROWS ONLY;

    IF @result_set IS NULL OR @result_set = 2
    SELECT CAST(COUNT(*) AS int) AS total_count
    FROM app.admin_audit_log AS l
    WHERE (@a IS NULL OR l.area = @a)
      AND (@like IS NULL OR l.changed_by LIKE @like ESCAPE N'\')
      AND (@from_utc IS NULL OR l.changed_at_utc >= @from_utc)
      AND (@to_utc IS NULL OR l.changed_at_utc < @to_utc);
END
