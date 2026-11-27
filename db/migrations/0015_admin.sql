/* =====================================================================
   0015_admin.sql            APP-9a (PLAN_3.0/04 "Goal 3 phases"), migration 15
   PLAN_3.0/09 section 12.4 (moved into section 3 by this phase); PLAN_3.0/11 sections 1 and 5;
   decisions D-73, D-74, D-78, D-105.

   1  app.principal_identity   an invited person has no user id yet:
        external_id, bound_by, bound_at_utc become NULL-able; the unique constraint on external_id becomes a filtered
        unique index (WHERE external_id IS NOT NULL); new columns invited_by, invited_at_utc; user_email becomes unique
        (ux_principal_identity_email replaces ix_principal_identity_email). If two rows share an e-mail, step 1c prints
        FAIL with the count and changes nothing there (D-105): fix the rows, then run this file again.
   2  app.access_request       "Request access" from a person who signed in but is not linked yet (D-78 option (ii))
   3  app.role_search_column   the Equipment search columns per role (SRCH-10, ADM-10)
   4  app.admin_audit_log      every Admin change, append-only (ADM-12): INSTEAD OF UPDATE, DELETE trigger
   Re-runnable: yes (each step checks the current definition first). Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0015 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.principal_identity', N'U') IS NULL OR OBJECT_ID(N'app.role', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0015 run 0003 first. Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @n int;

/* ---- 1a principal_identity: external_id NULL-able, unique only when filled -------------------------------- */
BEGIN TRY
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(N'app.principal_identity') AND name = N'external_id' AND is_nullable = 0)
    BEGIN
        BEGIN TRANSACTION;
        IF OBJECT_ID(N'app.ux_principal_identity_external', N'UQ') IS NOT NULL
            EXEC (N'ALTER TABLE app.principal_identity DROP CONSTRAINT ux_principal_identity_external;');
        IF OBJECT_ID(N'app.ck_principal_identity_id_lower', N'C') IS NOT NULL
            EXEC (N'ALTER TABLE app.principal_identity DROP CONSTRAINT ck_principal_identity_id_lower;');
        EXEC (N'ALTER TABLE app.principal_identity ALTER COLUMN external_id nvarchar(64) NULL;');
        COMMIT TRANSACTION;
    END
    IF OBJECT_ID(N'app.ck_principal_identity_id_lower', N'C') IS NULL
        EXEC (N'ALTER TABLE app.principal_identity ADD CONSTRAINT ck_principal_identity_id_lower CHECK (external_id IS NULL OR external_id COLLATE Latin1_General_BIN2 = LOWER(external_id) COLLATE Latin1_General_BIN2);');
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ux_principal_identity_external' AND object_id = OBJECT_ID(N'app.principal_identity'))
        EXEC (N'CREATE UNIQUE INDEX ux_principal_identity_external ON app.principal_identity (external_id) WHERE external_id IS NOT NULL;');
    PRINT 'OK  0015 principal_identity.external_id is NULL-able and unique when filled';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0015 principal_identity.external_id, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 1b principal_identity: bound_by / bound_at_utc NULL-able; invited_by, invited_at_utc ------------------ */
BEGIN TRY
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(N'app.principal_identity') AND name = N'bound_by' AND is_nullable = 0)
        EXEC (N'ALTER TABLE app.principal_identity ALTER COLUMN bound_by nvarchar(256) NULL;');
    IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID(N'app.principal_identity') AND name = N'bound_at_utc' AND is_nullable = 0)
    BEGIN
        BEGIN TRANSACTION;
        IF OBJECT_ID(N'app.df_principal_identity_bound_at', N'D') IS NOT NULL
            EXEC (N'ALTER TABLE app.principal_identity DROP CONSTRAINT df_principal_identity_bound_at;');
        EXEC (N'ALTER TABLE app.principal_identity ALTER COLUMN bound_at_utc datetime2(3) NULL;');
        COMMIT TRANSACTION;
    END
    IF COL_LENGTH(N'app.principal_identity', N'invited_by') IS NULL
        EXEC (N'ALTER TABLE app.principal_identity ADD invited_by nvarchar(256) NULL, invited_at_utc datetime2(3) NULL;');
    PRINT 'OK  0015 principal_identity bound_* NULL-able; invited_by, invited_at_utc present';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0015 principal_identity bound / invited columns, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 1c principal_identity: user_email unique (D-105) ----------------------------------------------------- */
BEGIN TRY
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ux_principal_identity_email' AND object_id = OBJECT_ID(N'app.principal_identity'))
    BEGIN
        SET @n = (SELECT COUNT(*) FROM (SELECT i.user_email FROM app.principal_identity AS i GROUP BY i.user_email HAVING COUNT(*) > 1) AS d);
        IF @n > 0
        BEGIN
            SET @failed += 1;
            PRINT 'FAIL 0015 user_email is not unique yet: ' + CAST(@n AS varchar(12)) + ' e-mail(s) have more than one row. Keep one row each (RB-11), then run 0015 again. The index was not created.';
        END
        ELSE
        BEGIN
            BEGIN TRANSACTION;
            EXEC (N'CREATE UNIQUE INDEX ux_principal_identity_email ON app.principal_identity (user_email);');
            IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_principal_identity_email' AND object_id = OBJECT_ID(N'app.principal_identity'))
                EXEC (N'DROP INDEX ix_principal_identity_email ON app.principal_identity;');
            COMMIT TRANSACTION;
            PRINT 'OK  0015 principal_identity.user_email is unique';
        END
    END
    ELSE
        PRINT 'OK  0015 principal_identity.user_email is unique';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    SET @failed += 1;
    PRINT 'FAIL 0015 principal_identity.user_email unique, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2 app.access_request ---------------------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.access_request', N'U') IS NULL
        CREATE TABLE app.access_request
        (
            access_request_id   int IDENTITY(1,1) NOT NULL,
            external_id         nvarchar(64)  NOT NULL,
            reported_email      nvarchar(256) NOT NULL,
            reported_name       nvarchar(100) NULL,
            requested_at_utc    datetime2(3)  NOT NULL CONSTRAINT df_access_request_requested_at DEFAULT (SYSUTCDATETIME()),
            status              nvarchar(10)  NOT NULL CONSTRAINT df_access_request_status DEFAULT (N'PENDING'),
            matched_identity_id int           NULL,
            decided_by          nvarchar(256) NULL,
            decided_at_utc      datetime2(3)  NULL,
            decision_note       nvarchar(400) NULL,
            CONSTRAINT pk_access_request PRIMARY KEY (access_request_id),
            CONSTRAINT fk_access_request_identity FOREIGN KEY (matched_identity_id) REFERENCES app.principal_identity (identity_id),
            CONSTRAINT ck_access_request_status CHECK (status IN (N'PENDING', N'CONFIRMED', N'REJECTED')),
            CONSTRAINT ck_access_request_id_lower CHECK (external_id COLLATE Latin1_General_BIN2 = LOWER(external_id) COLLATE Latin1_General_BIN2),
            CONSTRAINT ck_access_request_email_lower CHECK (reported_email COLLATE Latin1_General_BIN2 = LOWER(reported_email) COLLATE Latin1_General_BIN2)
        );
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ux_access_request_pending' AND object_id = OBJECT_ID(N'app.access_request'))
        EXEC (N'CREATE UNIQUE INDEX ux_access_request_pending ON app.access_request (external_id) WHERE status = N''PENDING'';');
    PRINT 'OK  0015 app.access_request ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0015 app.access_request, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 3 app.role_search_column ------------------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.role_search_column', N'U') IS NULL
        CREATE TABLE app.role_search_column
        (
            role_name      nvarchar(64)  NOT NULL,
            column_key     nvarchar(64)  NOT NULL,
            position       smallint      NOT NULL,
            updated_by     nvarchar(256) NOT NULL,
            updated_at_utc datetime2(3)  NOT NULL CONSTRAINT df_role_search_column_updated_at DEFAULT (SYSUTCDATETIME()),
            CONSTRAINT pk_role_search_column PRIMARY KEY (role_name, column_key),
            CONSTRAINT fk_role_search_column_role FOREIGN KEY (role_name) REFERENCES app.role (role_name),
            CONSTRAINT ck_role_search_column_position CHECK (position BETWEEN 1 AND 99)
        );
    PRINT 'OK  0015 app.role_search_column ready';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0015 app.role_search_column, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 4 app.admin_audit_log (append-only) ------------------------------------------------------------------- */
BEGIN TRY
    IF OBJECT_ID(N'app.admin_audit_log', N'U') IS NULL
        CREATE TABLE app.admin_audit_log
        (
            audit_id        bigint IDENTITY(1,1) NOT NULL,
            changed_at_utc  datetime2(3)   NOT NULL CONSTRAINT df_admin_audit_log_changed_at DEFAULT (SYSUTCDATETIME()),
            changed_by      nvarchar(256)  NOT NULL,
            area            nvarchar(20)   NOT NULL,
            object_key      nvarchar(200)  NOT NULL,
            action          nvarchar(12)   NOT NULL,
            old_value_json  nvarchar(4000) NULL,
            new_value_json  nvarchar(4000) NULL,
            CONSTRAINT pk_admin_audit_log PRIMARY KEY (audit_id),
            CONSTRAINT ck_admin_audit_log_area CHECK (area IN (N'PERSON', N'ACCESS_REQUEST', N'MEMBERSHIP', N'ROLE_ASSIGNMENT', N'ROLE', N'ROUTE', N'SEARCH_COLUMNS', N'PURGE')),
            CONSTRAINT ck_admin_audit_log_action CHECK (action IN (N'CREATE', N'UPDATE', N'DEACTIVATE', N'REACTIVATE', N'DELETE', N'CONFIRM', N'REJECT', N'PURGE'))
        );
    IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_admin_audit_log_area' AND object_id = OBJECT_ID(N'app.admin_audit_log'))
        EXEC (N'CREATE INDEX ix_admin_audit_log_area ON app.admin_audit_log (area, changed_at_utc);');
    IF OBJECT_ID(N'app.tr_admin_audit_log_append_only', N'TR') IS NULL
        EXEC (N'CREATE TRIGGER app.tr_admin_audit_log_append_only ON app.admin_audit_log
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    THROW 50901, N''app.admin_audit_log is append-only: an Admin change is logged once and never changed or removed (ADM-12, D-78).'', 1;
END;');
    PRINT 'OK  0015 app.admin_audit_log ready (append-only trigger in place)';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0015 app.admin_audit_log, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0
    PRINT '0015_admin RESULT: OK';
ELSE
    PRINT '0015_admin RESULT: ' + CAST(@failed AS varchar(12)) + ' step(s) FAILED';
