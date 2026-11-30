/* =====================================================================
   app.usp_request_queue        APP-4; MIG-3 rewrite for the version-2 statuses (FINAL_PLAN_2.0/04 MIG-3 item 1; 09 4.5)
                                read path C (D-17); screen S-2; function getRequestQueue
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_request_queue, app.fn_request_actions, app.fn_return_rights, app.fn_requester_rights.
   Test: db/tests/t_request_reads.sql

   One tab of the work list, with the counts of all seven tabs, in one call. Tabs (D-26, D-34: everything routed to the
   person, heaters or not):
     RESPONSIBLE   PENDING_RESPONSIBLE routed to a group the person is an active member of (an admin: all)
     ACCOUNTABLE   the same for PENDING_ACCOUNTABLE
     RETURNED      held by the person: RETURNED or NEEDS_VALUE, held by them (USER) or by a group they are in (GROUP), or
                   orphaned and they may pick it up (app.fn_return_rights)
     IN_SAP_FLOW   approved, not yet verified in SAP: APPROVED, APPLIED, SUBMITTED, SAP_MISMATCH, SAP_REJECTED (open to all)
     CLOSED        SAP_VERIFIED, ATLAS_ONLY, STALE, SUPERSEDED, CANCELLED (open to all)
     REJECTED      REJECTED (open to all)
     MY_REQUESTS   raised by the person, any status
   Filters (NULL / blank = none): @profit_center, @target (a target key, see facets), @rule_id, @sap_status (gold's sync
   status: PendingSAP, Submitted, Mismatch, ...), @population (HEATER = only objects in the heater population),
   @min_age_hours (open requests at least that old; ignored on IN_SAP_FLOW, CLOSED and REJECTED), @note_only; the page:
   @offset, @page_size (1 to 100). Order: RESPONSIBLE, ACCOUNTABLE, RETURNED oldest first; the others newest change
   first; request id last, so pages never repeat or skip a row.

   Four result sets, always in this order:
     1  counts   one row: responsible_count, accountable_count, returned_count, in_sap_flow_count, closed_count,
                 rejected_count, mine_count (not narrowed by the filters)
     2  page     one row: total_matches
     3  rows     the columns of app.vw_request_queue plus can_approve (may tick it for bulk approval)
     4  facets   facet_kind (PROFIT_CENTER, TARGET, RULE, SAP_STATUS), facet_value, facet_label, n
   @only_set (testing aid, NULL = all).
   Refusals (THROW): 50311 unknown tab, 50312 page size, 50313 negative offset, 50314 negative age, 50315 not a person,
   50316 unknown population filter.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_request_queue
    @actor_email   nvarchar(256),
    @tab           nvarchar(20),
    @profit_center nvarchar(40)  = NULL,
    @target        nvarchar(200) = NULL,
    @rule_id       nvarchar(64)  = NULL,
    @sap_status    nvarchar(12)  = NULL,
    @population    nvarchar(10)  = NULL,
    @min_age_hours int           = NULL,
    @note_only     bit           = 0,
    @offset        int           = 0,
    @page_size     int           = 50,
    @only_set      tinyint       = NULL
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @t nvarchar(20) = UPPER(LTRIM(RTRIM(@tab)));
    DECLARE @pc nvarchar(40) = NULLIF(LTRIM(RTRIM(@profit_center)), N'');
    DECLARE @tk nvarchar(200) = NULLIF(LTRIM(RTRIM(@target)), N'');
    DECLARE @rl nvarchar(64) = NULLIF(LTRIM(RTRIM(@rule_id)), N'');
    DECLARE @ss nvarchar(12) = NULLIF(LTRIM(RTRIM(@sap_status)), N'');
    DECLARE @pop nvarchar(10) = NULLIF(UPPER(LTRIM(RTRIM(@population))), N'');

    IF @actor IS NULL OR CHARINDEX(N'@', @actor) < 2 OR LEFT(@actor, 7) = N'system:'
        THROW 50315, N'The queue is shown to a person (an e-mail address).', 1;
    IF @t IS NULL OR @t NOT IN (N'RESPONSIBLE', N'ACCOUNTABLE', N'RETURNED', N'IN_SAP_FLOW', N'CLOSED', N'REJECTED', N'MY_REQUESTS')
        THROW 50311, N'The tab must be RESPONSIBLE, ACCOUNTABLE, RETURNED, IN_SAP_FLOW, CLOSED, REJECTED or MY_REQUESTS.', 1;
    IF @page_size IS NULL OR @page_size < 1 OR @page_size > 100
        THROW 50312, N'The page size must be from 1 to 100.', 1;
    IF @offset IS NULL OR @offset < 0
        THROW 50313, N'The offset must be 0 or more.', 1;
    IF @min_age_hours IS NOT NULL AND @min_age_hours < 0
        THROW 50314, N'The age must be 0 hours or more.', 1;
    IF @pop IS NOT NULL AND @pop NOT IN (N'HEATER', N'ALL')
        THROW 50316, N'The population filter must be HEATER or ALL.', 1;

    DECLARE @g TABLE (group_key nvarchar(64) NOT NULL PRIMARY KEY);
    INSERT INTO @g (group_key)
    SELECT m.group_key
    FROM app.group_membership AS m
    JOIN app.security_group AS sg ON sg.group_key = m.group_key AND sg.is_active = 1
    WHERE m.is_active = 1 AND m.user_email = @actor;

    DECLARE @is_admin bit = ISNULL((SELECT TOP (1) x.can_manage_admin FROM app.fn_requester_rights(@actor) AS x), 0);

    DECLARE @all TABLE
    (
        request_id bigint NOT NULL PRIMARY KEY,
        in_resp bit NOT NULL, in_acc bit NOT NULL, in_ret bit NOT NULL, in_flow bit NOT NULL, in_closed bit NOT NULL,
        in_rej bit NOT NULL, in_mine bit NOT NULL, is_open bit NOT NULL,
        profit_center_name nvarchar(40) NULL, target_key nvarchar(200) NULL, target_label nvarchar(100) NULL,
        source_rule_id nvarchar(64) NULL, sap_status nvarchar(12) NULL, in_heater_population bit NOT NULL,
        note nvarchar(200) NULL, requested_at_utc datetime2(3) NOT NULL, updated_at_utc datetime2(3) NOT NULL
    );
    INSERT INTO @all
    SELECT q.request_id, f.in_resp, f.in_acc, f.in_ret, f.in_flow, f.in_closed, f.in_rej, f.in_mine,
           CAST(CASE WHEN q.status_group = N'DECISION_OPEN' THEN 1 ELSE 0 END AS bit),
           q.profit_center_name, q.target_key, q.target_label, q.source_rule_id, q.sap_status, q.in_heater_population,
           q.note, q.requested_at_utc, q.updated_at_utc
    FROM app.vw_request_queue AS q
    CROSS APPLY
    (
        SELECT
            -- APP-12 (D-126): a new field request waits only in the admins' queues (a group named ADMINS gives no right)
            CAST(CASE WHEN q.request_status = N'PENDING_RESPONSIBLE'
                       AND (@is_admin = 1 OR (q.source_type <> N'NEW_CHARACTERISTIC' AND EXISTS (SELECT 1 FROM @g AS g WHERE g.group_key = q.responsible_group))) THEN 1 ELSE 0 END AS bit) AS in_resp,
            CAST(CASE WHEN q.request_status = N'PENDING_ACCOUNTABLE'
                       AND (@is_admin = 1 OR (q.source_type <> N'NEW_CHARACTERISTIC' AND EXISTS (SELECT 1 FROM @g AS g WHERE g.group_key = q.accountable_group))) THEN 1 ELSE 0 END AS bit) AS in_acc,
            CAST(CASE WHEN q.request_status NOT IN (N'RETURNED', N'NEEDS_VALUE') THEN 0
                      WHEN (q.return_recipient_type = N'USER' AND LOWER(q.return_recipient) = @actor)
                        OR (q.return_recipient_type = N'GROUP' AND EXISTS (SELECT 1 FROM @g AS g WHERE g.group_key = q.return_recipient)) THEN 1
                      WHEN EXISTS (SELECT 1 FROM app.fn_return_rights(q.request_id, @actor) AS rr WHERE rr.can_resubmit = 1) THEN 1
                      ELSE 0 END AS bit) AS in_ret,
            CAST(CASE WHEN q.status_group IN (N'IN_FLIGHT', N'ATTENTION') THEN 1 ELSE 0 END AS bit) AS in_flow,
            CAST(CASE WHEN q.status_group = N'CLOSED' AND q.request_status <> N'REJECTED' THEN 1 ELSE 0 END AS bit) AS in_closed,
            CAST(CASE WHEN q.request_status = N'REJECTED' THEN 1 ELSE 0 END AS bit) AS in_rej,
            CAST(CASE WHEN LOWER(q.requested_by) = @actor THEN 1 ELSE 0 END AS bit) AS in_mine
    ) AS f
    WHERE f.in_resp = 1 OR f.in_acc = 1 OR f.in_ret = 1 OR f.in_flow = 1 OR f.in_closed = 1 OR f.in_rej = 1 OR f.in_mine = 1;

    IF @only_set IS NULL OR @only_set = 1
    SELECT
        CAST(ISNULL(SUM(CAST(a.in_resp   AS int)), 0) AS int) AS responsible_count,
        CAST(ISNULL(SUM(CAST(a.in_acc    AS int)), 0) AS int) AS accountable_count,
        CAST(ISNULL(SUM(CAST(a.in_ret    AS int)), 0) AS int) AS returned_count,
        CAST(ISNULL(SUM(CAST(a.in_flow   AS int)), 0) AS int) AS in_sap_flow_count,
        CAST(ISNULL(SUM(CAST(a.in_closed AS int)), 0) AS int) AS closed_count,
        CAST(ISNULL(SUM(CAST(a.in_rej    AS int)), 0) AS int) AS rejected_count,
        CAST(ISNULL(SUM(CAST(a.in_mine   AS int)), 0) AS int) AS mine_count
    FROM @all AS a;

    DECLARE @tabrows TABLE
    (
        request_id bigint NOT NULL PRIMARY KEY, profit_center_name nvarchar(40) NULL, target_key nvarchar(200) NULL,
        target_label nvarchar(100) NULL, source_rule_id nvarchar(64) NULL, sap_status nvarchar(12) NULL, in_heater_population bit NOT NULL,
        note nvarchar(200) NULL, is_open bit NOT NULL, requested_at_utc datetime2(3) NOT NULL, updated_at_utc datetime2(3) NOT NULL
    );
    INSERT INTO @tabrows
    SELECT a.request_id, a.profit_center_name, a.target_key, a.target_label, a.source_rule_id, a.sap_status, a.in_heater_population,
           a.note, a.is_open, a.requested_at_utc, a.updated_at_utc
    FROM @all AS a
    WHERE (CASE @t WHEN N'RESPONSIBLE' THEN a.in_resp WHEN N'ACCOUNTABLE' THEN a.in_acc WHEN N'RETURNED' THEN a.in_ret
                   WHEN N'IN_SAP_FLOW' THEN a.in_flow WHEN N'CLOSED' THEN a.in_closed WHEN N'REJECTED' THEN a.in_rej
                   ELSE a.in_mine END) = 1;

    DECLARE @oldest_first bit = CASE WHEN @t IN (N'RESPONSIBLE', N'ACCOUNTABLE', N'RETURNED') THEN 1 ELSE 0 END;
    DECLARE @ignore_age bit = CASE WHEN @t IN (N'IN_SAP_FLOW', N'CLOSED', N'REJECTED') THEN 1 ELSE 0 END;

    DECLARE @hit TABLE (request_id bigint NOT NULL PRIMARY KEY, k1 bigint NOT NULL, k2 bigint NOT NULL);
    INSERT INTO @hit (request_id, k1, k2)
    SELECT x.request_id,
           CASE WHEN @oldest_first = 1 THEN x.stamp ELSE -x.stamp END,
           CASE WHEN @oldest_first = 1 THEN x.request_id ELSE -x.request_id END
    FROM
    (
        SELECT t.request_id,
               DATEDIFF_BIG(second, CAST('2000-01-01' AS datetime2(3)), CASE WHEN @oldest_first = 1 THEN t.requested_at_utc ELSE t.updated_at_utc END) AS stamp
        FROM @tabrows AS t
        WHERE (@pc IS NULL OR t.profit_center_name = @pc)
          AND (@tk IS NULL OR t.target_key = @tk)
          AND (@rl IS NULL OR t.source_rule_id = @rl)
          AND (@ss IS NULL OR t.sap_status = @ss)
          AND (@pop IS NULL OR @pop = N'ALL' OR t.in_heater_population = 1)
          AND (@note_only IS NULL OR @note_only = 0 OR t.note IS NOT NULL)
          AND (@min_age_hours IS NULL OR @min_age_hours = 0 OR @ignore_age = 1
               OR (t.is_open = 1 AND DATEDIFF(hour, t.requested_at_utc, SYSUTCDATETIME()) >= @min_age_hours))
    ) AS x;

    IF @only_set IS NULL OR @only_set = 2
    SELECT CAST(COUNT(*) AS int) AS total_matches FROM @hit;

    IF @only_set IS NULL OR @only_set = 3
    SELECT q.*, CAST(ISNULL(ac.can_approve, 0) AS bit) AS can_approve
    FROM @hit AS h
    JOIN app.vw_request_queue AS q ON q.request_id = h.request_id
    OUTER APPLY app.fn_request_actions(q.request_id, @actor) AS ac
    ORDER BY h.k1, h.k2
    OFFSET @offset ROWS FETCH NEXT @page_size ROWS ONLY;

    IF @only_set IS NULL OR @only_set = 4
    SELECT f.facet_kind, f.facet_value, f.facet_label, f.n
    FROM
    (
        SELECT CAST(N'PROFIT_CENTER' AS nvarchar(14)) AS facet_kind, CAST(t.profit_center_name AS nvarchar(200)) AS facet_value,
               CAST(t.profit_center_name AS nvarchar(100)) AS facet_label, CAST(COUNT(*) AS int) AS n
        FROM @tabrows AS t WHERE t.profit_center_name IS NOT NULL GROUP BY t.profit_center_name
        UNION ALL
        SELECT N'TARGET', CAST(t.target_key AS nvarchar(200)), CAST(MIN(t.target_label) AS nvarchar(100)), CAST(COUNT(*) AS int)
        FROM @tabrows AS t WHERE t.target_key IS NOT NULL AND t.target_key <> N'' GROUP BY t.target_key
        UNION ALL
        SELECT N'RULE', CAST(t.source_rule_id AS nvarchar(200)), CAST(t.source_rule_id AS nvarchar(100)), CAST(COUNT(*) AS int)
        FROM @tabrows AS t WHERE t.source_rule_id IS NOT NULL GROUP BY t.source_rule_id
        UNION ALL
        SELECT N'SAP_STATUS', CAST(t.sap_status AS nvarchar(200)), CAST(t.sap_status AS nvarchar(100)), CAST(COUNT(*) AS int)
        FROM @tabrows AS t WHERE t.sap_status IS NOT NULL GROUP BY t.sap_status
    ) AS f
    ORDER BY f.facet_kind, f.facet_label;
END
