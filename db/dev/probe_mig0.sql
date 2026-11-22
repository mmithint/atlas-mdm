/* =====================================================================
   probe_mig0.sql          MIG-0: prove the engine features the gold-v2 design uses
   Plan     : FINAL_PLAN_2.0/04_Migration_and_Build_Plan.md MIG-0; fallbacks in
              FINAL_PLAN_2.0/03_Architecture_and_Contracts.md section 9.
   Database : ATLAS_SQL_DB (the item of type SQL database).
   Run once : paste db/dist/mig0_probe.sql, run, copy the whole Messages tab.
   Re-runnable: yes. Creates only dev.probe_mig0_* objects and drops them at the
   end (also when a probe fails). Writes nothing else. No client data.

   One line per probe: PASS / FAIL, plus INFO lines (timings).
     P1  INSTEAD OF UPDATE, DELETE trigger (created through EXEC) refuses both;
         and it can be disabled and enabled again (the cutover purge needs that)
     P2  SESSION_CONTEXT(N'atlas_fixture') inside a UNION ALL view: each branch
         returns only its rows with the flag set and unset; timings of both
     P3  EXEC @proc_name with the name in a variable and an OUTPUT parameter
     P4  persisted computed column with ISNULL outermost is reported NOT NULL
     P5  filtered unique index with eight <> comparisons joined by AND
     P6  SAVE TRAN + ROLLBACK TRAN <savepoint> inside an outer transaction
     P7  WITH (UPDLOCK, HOLDLOCK) on a one-row table
     P8  CREATE OR ALTER VIEW inside BEGIN TRAN ... ROLLBACK is undone
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL mig0 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'dev')
BEGIN
    PRINT 'FAIL mig0 schema dev does not exist (0001_schemas.sql creates it). Nothing was run.';
    RETURN;
END

DECLARE @fail int = 0, @pass int = 0;
DECLARE @err int, @n int, @n2 int, @t0 datetime2(7), @ms int, @txt nvarchar(400);

/* ---- leftovers of an earlier run --------------------------------------- */
EXEC sp_set_session_context @key = N'atlas_fixture', @value = NULL;
EXEC (N'DROP VIEW IF EXISTS dev.probe_mig0_union_v');
EXEC (N'DROP VIEW IF EXISTS dev.probe_mig0_switch_v');
EXEC (N'DROP PROCEDURE IF EXISTS dev.probe_mig0_out_p');
EXEC (N'DROP PROCEDURE IF EXISTS dev.probe_mig0_save_p');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_append');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_real');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_fixture');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_computed');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_filtered');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_save');
EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_lock');

/* ---- P1 append-only trigger -------------------------------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_append (id int NOT NULL CONSTRAINT pk_probe_mig0_append PRIMARY KEY, v nvarchar(10) NOT NULL)');
    EXEC (N'CREATE TRIGGER dev.tr_probe_mig0_append ON dev.probe_mig0_append INSTEAD OF UPDATE, DELETE AS BEGIN SET NOCOUNT ON; THROW 50901, N''probe: append-only'', 1; END');
    EXEC (N'INSERT INTO dev.probe_mig0_append (id, v) VALUES (-1, N''a'')');

    DECLARE @upd int = 0, @del int = 0;
    BEGIN TRY
        EXEC (N'UPDATE dev.probe_mig0_append SET v = N''b'' WHERE id = -1');
    END TRY
    BEGIN CATCH
        SET @upd = ERROR_NUMBER();
    END CATCH;
    BEGIN TRY
        EXEC (N'DELETE FROM dev.probe_mig0_append WHERE id = -1');
    END TRY
    BEGIN CATCH
        SET @del = ERROR_NUMBER();
    END CATCH;
    IF @@TRANCOUNT > 0 ROLLBACK;

    SELECT @n = COUNT(*) FROM dev.probe_mig0_append WHERE id = -1 AND v = N'a';

    -- the cutover purge deletes synthetic rows: disable, delete, enable
    EXEC (N'DISABLE TRIGGER dev.tr_probe_mig0_append ON dev.probe_mig0_append');
    EXEC (N'DELETE FROM dev.probe_mig0_append WHERE id = -1');
    EXEC (N'ENABLE TRIGGER dev.tr_probe_mig0_append ON dev.probe_mig0_append');
    SELECT @n2 = COUNT(*) FROM dev.probe_mig0_append;
    DECLARE @enabled int;
    SELECT @enabled = CASE WHEN is_disabled = 0 THEN 1 ELSE 0 END FROM sys.triggers WHERE name = N'tr_probe_mig0_append';

    IF @upd = 50901 AND @del = 50901 AND @n = 1 AND @n2 = 0 AND @enabled = 1
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P1 INSTEAD OF UPDATE, DELETE trigger refuses both (50901); disable / delete / enable works';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        SET @txt = N'update error ' + CAST(@upd AS nvarchar(12)) + N', delete error ' + CAST(@del AS nvarchar(12))
                 + N', row kept ' + CAST(@n AS nvarchar(12)) + N', rows after purge ' + CAST(@n2 AS nvarchar(12))
                 + N', enabled again ' + CAST(ISNULL(@enabled, -1) AS nvarchar(12));
        PRINT 'FAIL P1 trigger: ' + @txt + ' (expected 50901, 50901, 1, 0, 1)';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    SET @fail += 1;
    PRINT 'FAIL P1 trigger, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- P2 SESSION_CONTEXT inside a UNION ALL view ------------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_real (id int NOT NULL CONSTRAINT pk_probe_mig0_real PRIMARY KEY, v nvarchar(10) NOT NULL)');
    EXEC (N'CREATE TABLE dev.probe_mig0_fixture (id int NOT NULL CONSTRAINT pk_probe_mig0_fixture PRIMARY KEY, v nvarchar(10) NOT NULL)');
    -- 200,000 "real" rows (numbers only), 3 fixture rows
    EXEC (N'INSERT INTO dev.probe_mig0_real (id, v)
            SELECT TOP (200000) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)), N''r''
            FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b');
    EXEC (N'INSERT INTO dev.probe_mig0_fixture (id, v) VALUES (-1, N''f''), (-2, N''f''), (-3, N''f'')');
    EXEC (N'CREATE VIEW dev.probe_mig0_union_v AS
            SELECT t.id, t.v FROM dev.probe_mig0_real AS t WHERE CAST(SESSION_CONTEXT(N''atlas_fixture'') AS int) IS NULL
            UNION ALL
            SELECT t.id, t.v FROM dev.probe_mig0_fixture AS t WHERE CAST(SESSION_CONTEXT(N''atlas_fixture'') AS int) = 1');

    DECLARE @real_unset int, @fix_unset int, @real_set int, @fix_set int, @ms_unset int, @ms_set int;

    EXEC sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @t0 = SYSUTCDATETIME();
    SELECT @real_unset = SUM(CASE WHEN v = N'r' THEN 1 ELSE 0 END), @fix_unset = SUM(CASE WHEN v = N'f' THEN 1 ELSE 0 END)
    FROM dev.probe_mig0_union_v;
    SET @ms_unset = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());

    EXEC sp_set_session_context @key = N'atlas_fixture', @value = 1;
    SET @t0 = SYSUTCDATETIME();
    SELECT @real_set = SUM(CASE WHEN v = N'r' THEN 1 ELSE 0 END), @fix_set = SUM(CASE WHEN v = N'f' THEN 1 ELSE 0 END)
    FROM dev.probe_mig0_union_v;
    SET @ms_set = DATEDIFF(millisecond, @t0, SYSUTCDATETIME());
    EXEC sp_set_session_context @key = N'atlas_fixture', @value = NULL;

    SET @txt = N'flag unset: ' + CAST(ISNULL(@real_unset, 0) AS nvarchar(12)) + N' real / ' + CAST(ISNULL(@fix_unset, 0) AS nvarchar(12)) + N' fixture in '
             + CAST(@ms_unset AS nvarchar(12)) + N' ms; flag set: ' + CAST(ISNULL(@real_set, 0) AS nvarchar(12)) + N' real / '
             + CAST(ISNULL(@fix_set, 0) AS nvarchar(12)) + N' fixture in ' + CAST(@ms_set AS nvarchar(12)) + N' ms';
    PRINT 'INFO P2 ' + @txt;

    IF ISNULL(@real_unset, 0) = 200000 AND ISNULL(@fix_unset, 0) = 0 AND ISNULL(@real_set, 0) = 0 AND ISNULL(@fix_set, 0) = 3
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P2 SESSION_CONTEXT view: each branch returns only its rows';
        IF @ms_set > 50 AND @ms_set * 4 > @ms_unset
            PRINT 'INFO P2 the flag-set read took nearly as long as the full read: the real branch may be scanned, not skipped at plan time. Send this line to Claude (search speed on real gold, MR-4)';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P2 SESSION_CONTEXT view: counts are wrong (expected 200000 / 0 unset, 0 / 3 set). Fallback: app.fixture_session keyed on @@SPID (03 section 3.2)';
    END
END TRY
BEGIN CATCH
    EXEC sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    SET @fail += 1;
    PRINT 'FAIL P2 SESSION_CONTEXT view, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- P3 EXEC @proc_name with an OUTPUT parameter ------------------------ */
BEGIN TRY
    EXEC (N'CREATE PROCEDURE dev.probe_mig0_out_p @p int, @o_result int OUTPUT AS BEGIN SET NOCOUNT ON; SET @o_result = @p * 2; END');
    DECLARE @proc nvarchar(300) = N'dev.probe_mig0_out_p', @in int = 21, @out int = NULL;
    EXEC @proc @p = @in, @o_result = @out OUTPUT;
    IF @out = 42
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P3 EXEC @proc_name with an OUTPUT parameter';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P3 EXEC @proc_name returned ' + ISNULL(CAST(@out AS varchar(12)), 'NULL') + ' (expected 42). Fallback: two fixed calls in IF branches';
    END
END TRY
BEGIN CATCH
    SET @fail += 1;
    PRINT 'FAIL P3 EXEC @proc_name, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Fallback: two fixed calls in IF branches';
END CATCH;

/* ---- P4 persisted computed column, ISNULL outermost --------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_computed
            (
                id int NOT NULL CONSTRAINT pk_probe_mig0_computed PRIMARY KEY,
                a  nvarchar(64) NULL,
                b  nvarchar(30) NULL,
                k  AS ISNULL(CONVERT(nvarchar(200), a + N''|'' + b), N'''') PERSISTED
            )');
    DECLARE @col_null int, @rs_null int;
    SELECT @col_null = CAST(c.is_nullable AS int)
    FROM sys.columns AS c
    WHERE c.object_id = OBJECT_ID(N'dev.probe_mig0_computed') AND c.name = N'k';
    SELECT @rs_null = CAST(is_nullable AS int)
    FROM sys.dm_exec_describe_first_result_set(N'SELECT k FROM dev.probe_mig0_computed', NULL, 0)
    WHERE name = N'k';
    IF @col_null = 0 AND @rs_null = 0
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P4 persisted computed column with ISNULL outermost is NOT NULL (catalog and result set)';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P4 computed column nullable: catalog ' + ISNULL(CAST(@col_null AS varchar(5)), 'NULL') + ', result set ' + ISNULL(CAST(@rs_null AS varchar(5)), 'NULL') + ' (expected 0, 0). Fallback: a plain NOT NULL column filled by the procedures';
    END
END TRY
BEGIN CATCH
    SET @fail += 1;
    PRINT 'FAIL P4 computed column, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- P5 filtered unique index, eight <> joined by AND ------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_filtered
            (
                id     int          NOT NULL CONSTRAINT pk_probe_mig0_filtered PRIMARY KEY,
                dkey   char(64)     NOT NULL,
                status nvarchar(24) NOT NULL
            )');
    EXEC (N'CREATE UNIQUE INDEX ux_probe_mig0_filtered ON dev.probe_mig0_filtered (dkey)
            WHERE status <> N''REJECTED'' AND status <> N''CANCELLED'' AND status <> N''STALE'' AND status <> N''SUPERSEDED''
              AND status <> N''SAP_VERIFIED'' AND status <> N''ATLAS_ONLY'' AND status <> N''SAP_MISMATCH'' AND status <> N''SAP_REJECTED''');
    EXEC (N'INSERT INTO dev.probe_mig0_filtered (id, dkey, status) VALUES (-1, REPLICATE(''A'', 64), N''APPROVED'')');
    EXEC (N'INSERT INTO dev.probe_mig0_filtered (id, dkey, status) VALUES (-2, REPLICATE(''A'', 64), N''REJECTED'')');
    EXEC (N'INSERT INTO dev.probe_mig0_filtered (id, dkey, status) VALUES (-3, REPLICATE(''A'', 64), N''SAP_REJECTED'')');
    SET @err = 0;
    BEGIN TRY
        EXEC (N'INSERT INTO dev.probe_mig0_filtered (id, dkey, status) VALUES (-4, REPLICATE(''A'', 64), N''PENDING_RESPONSIBLE'')');
    END TRY
    BEGIN CATCH
        SET @err = ERROR_NUMBER();
    END CATCH;
    IF @@TRANCOUNT > 0 ROLLBACK;
    IF @err IN (2601, 2627)
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P5 filtered unique index with eight AND-ed <> comparisons: closed rows ignored, a second open row refused';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P5 filtered unique index did not refuse the duplicate open row (error ' + CAST(@err AS varchar(12)) + '). Fallback: the duplicate check in the create procedure under UPDLOCK';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    SET @fail += 1;
    PRINT 'FAIL P5 filtered unique index, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- P6 SAVE TRAN inside an outer transaction --------------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_save (id int NOT NULL CONSTRAINT pk_probe_mig0_save PRIMARY KEY)');
    EXEC (N'CREATE PROCEDURE dev.probe_mig0_save_p AS
            BEGIN
                SET NOCOUNT ON;
                DECLARE @outer bit = CASE WHEN @@TRANCOUNT > 0 THEN 1 ELSE 0 END;
                IF @outer = 1
                    SAVE TRANSACTION probe_mig0_sp;
                ELSE
                BEGIN
                    BEGIN TRANSACTION;
                END
                INSERT INTO dev.probe_mig0_save (id) VALUES (-2);
                IF @outer = 1
                    ROLLBACK TRANSACTION probe_mig0_sp;
                ELSE
                    ROLLBACK TRANSACTION;
            END');
    DECLARE @tc_after int, @row1 int, @row2 int;
    BEGIN TRANSACTION;
        INSERT INTO dev.probe_mig0_save (id) VALUES (-1);
        EXEC dev.probe_mig0_save_p;
        SET @tc_after = @@TRANCOUNT;
        SELECT @row1 = COUNT(*) FROM dev.probe_mig0_save WHERE id = -1;
        SELECT @row2 = COUNT(*) FROM dev.probe_mig0_save WHERE id = -2;
    ROLLBACK TRANSACTION;
    IF @tc_after = 1 AND @row1 = 1 AND @row2 = 0
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P6 SAVE TRAN / ROLLBACK TRAN savepoint keeps the caller''s work and transaction';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P6 savepoint: trancount ' + ISNULL(CAST(@tc_after AS varchar(5)), 'NULL') + ', caller row ' + ISNULL(CAST(@row1 AS varchar(5)), 'NULL') + ', inner row ' + ISNULL(CAST(@row2 AS varchar(5)), 'NULL') + ' (expected 1, 1, 0). Fallback: never call across the boundary inside a transaction (03 section 7 rule 5)';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    SET @fail += 1;
    PRINT 'FAIL P6 savepoint, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- P7 UPDLOCK, HOLDLOCK on a one-row table ---------------------------- */
BEGIN TRY
    EXEC (N'CREATE TABLE dev.probe_mig0_lock (source_key nvarchar(10) NOT NULL CONSTRAINT pk_probe_mig0_lock PRIMARY KEY, last_id bigint NOT NULL)');
    EXEC (N'INSERT INTO dev.probe_mig0_lock (source_key, last_id) VALUES (N''DEV'', 0)');
    DECLARE @last bigint, @locks int = NULL;
    BEGIN TRANSACTION;
        SELECT @last = last_id FROM dev.probe_mig0_lock WITH (UPDLOCK, HOLDLOCK) WHERE source_key = N'DEV';
        BEGIN TRY
            SELECT @locks = COUNT(*) FROM sys.dm_tran_locks
            WHERE request_session_id = @@SPID AND request_mode IN (N'U', N'RangeS-U', N'X');
        END TRY
        BEGIN CATCH
            SET @locks = NULL;
        END CATCH;
        UPDATE dev.probe_mig0_lock SET last_id = @last + 5 WHERE source_key = N'DEV';
    COMMIT TRANSACTION;
    SELECT @n = COUNT(*) FROM dev.probe_mig0_lock WHERE last_id = 5;
    IF @n = 1
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P7 WITH (UPDLOCK, HOLDLOCK) accepted on a one-row table';
        PRINT 'INFO P7 update locks held by this session during the read: ' + ISNULL(CAST(@locks AS varchar(12)), 'not readable here');
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P7 UPDLOCK, HOLDLOCK: the row was not updated';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    SET @fail += 1;
    PRINT 'FAIL P7 UPDLOCK, HOLDLOCK, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Fallback: sp_getapplock on the watermark';
END CATCH;

/* ---- P8 CREATE OR ALTER VIEW inside a rolled-back transaction ----------- */
BEGIN TRY
    EXEC (N'CREATE VIEW dev.probe_mig0_switch_v AS SELECT CAST(1 AS int) AS x');
    DECLARE @inside int, @after int;
    BEGIN TRANSACTION;
        EXEC (N'CREATE OR ALTER VIEW dev.probe_mig0_switch_v AS SELECT CAST(2 AS int) AS x');
        SELECT @inside = x FROM dev.probe_mig0_switch_v;
    ROLLBACK TRANSACTION;
    SELECT @after = x FROM dev.probe_mig0_switch_v;
    IF @inside = 2 AND @after = 1
    BEGIN
        SET @pass += 1;
        PRINT 'PASS P8 CREATE OR ALTER VIEW inside a transaction is undone by ROLLBACK (the switch dry-run works)';
    END
    ELSE
    BEGIN
        SET @fail += 1;
        PRINT 'FAIL P8 view switch in a transaction: inside ' + ISNULL(CAST(@inside AS varchar(5)), 'NULL') + ', after rollback ' + ISNULL(CAST(@after AS varchar(5)), 'NULL') + ' (expected 2, 1). Fallback: dry-run = compile each view under a probe name, then drop it';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    SET @fail += 1;
    PRINT 'FAIL P8 view switch in a transaction, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- clean up ------------------------------------------------------------ */
BEGIN TRY
    IF @@TRANCOUNT > 0 ROLLBACK;
    EXEC sp_set_session_context @key = N'atlas_fixture', @value = NULL;
    EXEC (N'DROP VIEW IF EXISTS dev.probe_mig0_union_v');
    EXEC (N'DROP VIEW IF EXISTS dev.probe_mig0_switch_v');
    EXEC (N'DROP PROCEDURE IF EXISTS dev.probe_mig0_out_p');
    EXEC (N'DROP PROCEDURE IF EXISTS dev.probe_mig0_save_p');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_append');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_real');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_fixture');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_computed');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_filtered');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_save');
    EXEC (N'DROP TABLE IF EXISTS dev.probe_mig0_lock');
    SELECT @n = COUNT(*) FROM sys.objects AS o JOIN sys.schemas AS s ON s.schema_id = o.schema_id
    WHERE s.name = N'dev' AND o.name LIKE N'%probe[_]mig0%';
    IF @n = 0
        PRINT 'OK   probe objects dropped; the fixture flag is reset';
    ELSE
        PRINT 'FAIL cleanup: ' + CAST(@n AS varchar(12)) + ' dev.probe_mig0 object(s) remain; run this file again';
END TRY
BEGIN CATCH
    PRINT 'FAIL cleanup, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + '. Objects start with dev.probe_mig0_; run this file again.';
END CATCH;

IF @fail = 0
    PRINT 'mig0_probe RESULT: ALL ' + CAST(@pass AS varchar(5)) + ' PROBES PASS';
ELSE
    PRINT 'mig0_probe RESULT: ' + CAST(@fail AS varchar(5)) + ' OF ' + CAST(@pass + @fail AS varchar(5)) + ' PROBE(S) FAILED. Copy the whole Messages tab to Claude.';
