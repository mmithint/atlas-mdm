/* =====================================================================
   purge_test_approvals.sql     Goal 4 clean-up (decisions D-143, D-148; PLAN_3.0/your_steps/Cleanup_V4.md)
   One-off maintenance script, run by hand in the Fabric query editor of ATLAS_SQL_DB under YOUR login
   (it switches two triggers off and on, which the app's identity may not do). Never bundled, never called by the app.

   Removes the app's TEST requests that reached final approval, so Devansh can declare REQUEST ready (handoff v0.4
   section 7). A candidate = a request with a row in app.approved_change that is NOT in gold.applied_change.

   Two passes:
     1. @dry_run = 1 (default): lists the candidates (reference, status, source, id sign, date) and counts per table.
        Changes nothing.
     2. @dry_run = 0 with @refs = the references you chose from the dry run, comma-separated (e.g. N'CR-000003,CR-000007').
        Every reference must be a candidate, or nothing is changed.

   What the real run does, in ONE transaction (any error rolls everything back, the triggers included):
     - deletes the requests' notifications, rule-result links, ingested gold events, new-heater values,
       new-field request rows, approved-change values and approved changes, request events, and the requests;
     - EMPTIES (does not delete) the request link on field submissions, field verifications and photo index rows,
       so field visits and photos stay (D-148 (a)). Their request_outcome is kept as history;
     - switches app.tr_approved_change_append_only / _value_append_only off just before the two approved-change
       deletes and on again just after;
     - writes one row to app.admin_audit_log (area PURGE) with the references and the counts.
   Prints only app identifiers (request references) and counts: no heater data.
   Re-runnable: yes (a second run finds the references gone and changes nothing).
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

/* ---- Your two settings --------------------------------------------------------------------------------------- */
DECLARE @dry_run bit           = 1;      -- 1 = list and count only; 0 = delete the @refs below
DECLARE @refs    nvarchar(4000) = N'';   -- for the real run: the references from the dry run, comma-separated
/* -------------------------------------------------------------------------------------------------------------- */

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL purge_test_approvals wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END

DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(SUSER_SNAME())));
DECLARE @line  nvarchar(400);
DECLARE @n     int;

/* ---- Candidates: approved by the app, not applied in gold ---------------------------------------------------- */
DECLARE @cand TABLE (request_id bigint PRIMARY KEY, request_ref nvarchar(12) NOT NULL UNIQUE);
INSERT INTO @cand (request_id, request_ref)
SELECT r.request_id, r.request_ref
FROM app.change_request AS r
WHERE EXISTS (SELECT 1 FROM app.approved_change AS a WHERE a.change_request_id = r.request_id)
  AND NOT EXISTS (SELECT 1 FROM app.vw_gold_applied_change AS g WHERE g.change_request_id = r.request_id);

/* ---- The set this pass works on: all candidates (dry run) or the chosen references (real run) ---------------- */
DECLARE @sel TABLE (request_id bigint PRIMARY KEY, request_ref nvarchar(12) NOT NULL);

IF @dry_run = 1
    INSERT INTO @sel SELECT request_id, request_ref FROM @cand;
ELSE
BEGIN
    DECLARE @want TABLE (request_ref nvarchar(12) PRIMARY KEY);
    INSERT INTO @want (request_ref)
    SELECT DISTINCT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@refs, N',') WHERE LTRIM(RTRIM(value)) <> N'';

    SELECT @n = COUNT(*) FROM @want;
    IF @n = 0
    BEGIN
        PRINT 'FAIL purge_test_approvals real run without references: fill @refs from the dry run. Nothing was changed.';
        RETURN;
    END

    SELECT @n = COUNT(*) FROM @want AS w WHERE NOT EXISTS (SELECT 1 FROM @cand AS c WHERE c.request_ref = w.request_ref);
    IF @n > 0
    BEGIN
        SELECT @line = STRING_AGG(w.request_ref, N',') FROM @want AS w
        WHERE NOT EXISTS (SELECT 1 FROM @cand AS c WHERE c.request_ref = w.request_ref);
        PRINT 'FAIL purge_test_approvals not candidates (unknown, not approved, already applied in gold, or already removed): '
              + @line + '. Nothing was changed.';
        RETURN;
    END

    INSERT INTO @sel SELECT c.request_id, c.request_ref FROM @cand AS c JOIN @want AS w ON w.request_ref = c.request_ref;
END

/* ---- List (references and counts only) ------------------------------------------------------------------------ */
SELECT @n = COUNT(*) FROM @cand;
PRINT 'INFO purge_test_approvals mode=' + CASE WHEN @dry_run = 1 THEN 'DRY RUN' ELSE 'REAL RUN' END
      + ', candidates=' + CAST(@n AS varchar(12));

DECLARE @ref nvarchar(12), @status nvarchar(24), @source nvarchar(20), @sign varchar(4), @day char(10), @action nvarchar(16);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT r.request_ref, r.request_status, r.source_type,
           CASE WHEN r.atlas_entity_id IS NULL THEN 'NULL' WHEN r.atlas_entity_id < 0 THEN 'NEG' ELSE 'POS' END,
           CONVERT(char(10), r.requested_at_utc, 23), COALESCE(r.change_action, r.request_action)
    FROM app.change_request AS r JOIN @sel AS s ON s.request_id = r.request_id
    ORDER BY r.request_ref;
OPEN c;
FETCH NEXT FROM c INTO @ref, @status, @source, @sign, @day, @action;
WHILE @@FETCH_STATUS = 0
BEGIN
    PRINT 'REQ  ' + @ref + ' status=' + @status + ' source=' + @source + ' action=' + ISNULL(@action, '-')
          + ' id=' + @sign + ' requested=' + @day;
    FETCH NEXT FROM c INTO @ref, @status, @source, @sign, @day, @action;
END
CLOSE c; DEALLOCATE c;

/* ---- Counts per table for the selected requests ----------------------------------------------------------------- */
DECLARE @c_notif int, @c_rrr int, @c_ingest int, @c_nrv int, @c_crv int, @c_crc int, @c_cr int,
        @c_acv int, @c_ac int, @c_evt int, @c_req int, @c_fs int, @c_fv int, @c_fi int;
SELECT @c_notif  = COUNT(*) FROM app.notification          WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_rrr    = COUNT(*) FROM app.rule_result_request   WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_ingest = COUNT(*) FROM app.gold_event_ingest     WHERE change_request_id IN (SELECT request_id FROM @sel);
SELECT @c_nrv    = COUNT(*) FROM app.new_record_value      WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_cr     = COUNT(*) FROM app.characteristic_request WHERE request_id       IN (SELECT request_id FROM @sel);
SELECT @c_crv    = COUNT(*) FROM app.characteristic_request_value AS v
    WHERE v.characteristic_request_id IN (SELECT characteristic_request_id FROM app.characteristic_request
                                          WHERE request_id IN (SELECT request_id FROM @sel));
SELECT @c_crc    = COUNT(*) FROM app.characteristic_request_class AS k
    WHERE k.characteristic_request_id IN (SELECT characteristic_request_id FROM app.characteristic_request
                                          WHERE request_id IN (SELECT request_id FROM @sel));
SELECT @c_acv    = COUNT(*) FROM app.approved_change_value WHERE change_request_id IN (SELECT request_id FROM @sel);
SELECT @c_ac     = COUNT(*) FROM app.approved_change       WHERE change_request_id IN (SELECT request_id FROM @sel);
SELECT @c_evt    = COUNT(*) FROM app.change_request_event  WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_req    = COUNT(*) FROM @sel;
SELECT @c_fs     = COUNT(*) FROM app.field_submission      WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_fv     = COUNT(*) FROM app.field_verification    WHERE request_id        IN (SELECT request_id FROM @sel);
SELECT @c_fi     = COUNT(*) FROM app.file_index            WHERE request_id        IN (SELECT request_id FROM @sel);

DECLARE @counts nvarchar(1000) =
      N'delete: notification=' + CAST(@c_notif AS nvarchar(12)) + N' rule_result_request=' + CAST(@c_rrr AS nvarchar(12))
    + N' gold_event_ingest=' + CAST(@c_ingest AS nvarchar(12)) + N' new_record_value=' + CAST(@c_nrv AS nvarchar(12))
    + N' characteristic_request=' + CAST(@c_cr AS nvarchar(12)) + N' (_value=' + CAST(@c_crv AS nvarchar(12))
    + N', _class=' + CAST(@c_crc AS nvarchar(12)) + N') approved_change_value=' + CAST(@c_acv AS nvarchar(12))
    + N' approved_change=' + CAST(@c_ac AS nvarchar(12)) + N' change_request_event=' + CAST(@c_evt AS nvarchar(12))
    + N' change_request=' + CAST(@c_req AS nvarchar(12))
    + N'; link emptied: field_submission=' + CAST(@c_fs AS nvarchar(12)) + N' field_verification=' + CAST(@c_fv AS nvarchar(12))
    + N' file_index=' + CAST(@c_fi AS nvarchar(12));
PRINT 'INFO ' + @counts;

IF @dry_run = 1
BEGIN
    PRINT 'OK   purge_test_approvals dry run: nothing was changed. Choose the references, then run with @dry_run = 0.';
    RETURN;
END

/* ---- Real run: one transaction ------------------------------------------------------------------------------- */
BEGIN TRY
    BEGIN TRANSACTION;

    DELETE FROM app.notification          WHERE request_id        IN (SELECT request_id FROM @sel);
    DELETE FROM app.rule_result_request   WHERE request_id        IN (SELECT request_id FROM @sel);
    DELETE FROM app.gold_event_ingest     WHERE change_request_id IN (SELECT request_id FROM @sel);

    UPDATE app.file_index         SET request_id = NULL WHERE request_id IN (SELECT request_id FROM @sel);
    UPDATE app.field_verification SET request_id = NULL WHERE request_id IN (SELECT request_id FROM @sel);
    UPDATE app.field_submission   SET request_id = NULL WHERE request_id IN (SELECT request_id FROM @sel);

    DELETE FROM app.new_record_value WHERE request_id IN (SELECT request_id FROM @sel);
    DELETE FROM app.characteristic_request_value
        WHERE characteristic_request_id IN (SELECT characteristic_request_id FROM app.characteristic_request
                                            WHERE request_id IN (SELECT request_id FROM @sel));
    DELETE FROM app.characteristic_request_class
        WHERE characteristic_request_id IN (SELECT characteristic_request_id FROM app.characteristic_request
                                            WHERE request_id IN (SELECT request_id FROM @sel));
    DELETE FROM app.characteristic_request WHERE request_id IN (SELECT request_id FROM @sel);

    -- The only place the append-only triggers are bypassed (D-143, D-148). Inside the transaction: a rollback restores them.
    DISABLE TRIGGER app.tr_approved_change_value_append_only ON app.approved_change_value;
    DISABLE TRIGGER app.tr_approved_change_append_only       ON app.approved_change;
    DELETE FROM app.approved_change_value WHERE change_request_id IN (SELECT request_id FROM @sel);
    DELETE FROM app.approved_change       WHERE change_request_id IN (SELECT request_id FROM @sel);
    ENABLE TRIGGER app.tr_approved_change_append_only       ON app.approved_change;
    ENABLE TRIGGER app.tr_approved_change_value_append_only ON app.approved_change_value;

    DELETE FROM app.change_request_event WHERE request_id IN (SELECT request_id FROM @sel);
    DELETE FROM app.change_request       WHERE request_id IN (SELECT request_id FROM @sel);

    SELECT @line = STRING_AGG(request_ref, N',') FROM @sel;
    INSERT INTO app.admin_audit_log (changed_by, area, object_key, action, old_value_json, new_value_json)
    VALUES (@actor, N'PURGE', LEFT(N'test approvals: ' + @line, 200), N'PURGE', NULL,
            (SELECT @line AS request_refs, @counts AS counts, N'D-143, D-148' AS decisions FOR JSON PATH, WITHOUT_ARRAY_WRAPPER));

    COMMIT TRANSACTION;
    PRINT 'OK   purge_test_approvals removed ' + CAST(@c_req AS varchar(12)) + ' requests: ' + @line;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL purge_test_approvals error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line '
          + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE() + '. Everything was rolled back.';
END CATCH;

/* ---- After: the triggers must be on, and what Devansh's query c will see ------------------------------------- */
SELECT @n = COUNT(*) FROM sys.triggers
WHERE name IN (N'tr_approved_change_append_only', N'tr_approved_change_value_append_only') AND is_disabled = 0;
PRINT CASE WHEN @n = 2 THEN 'OK   ' ELSE 'FAIL ' END + 'append-only triggers enabled: ' + CAST(@n AS varchar(12)) + ' of 2';

SELECT @n = COUNT(*) FROM app.approved_change AS a
WHERE NOT EXISTS (SELECT 1 FROM app.vw_gold_applied_change AS g WHERE g.change_request_id = a.change_request_id);
PRINT 'INFO approvals still waiting for gold (his query c): ' + CAST(@n AS varchar(12));
