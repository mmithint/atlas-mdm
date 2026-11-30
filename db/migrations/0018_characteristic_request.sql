/* =====================================================================
   0018_characteristic_request.sql  APP-12 New field request (PLAN_3.0/04 "Goal 3 phases"), migration 18
   PLAN_3.0/09 sections 4.3, 4.3.1, 4.3.2 (moved up from section 12.5 by this phase); PLAN_3.0/11 section 7;
   decisions D-81, D-100, D-124 to D-128.

   1  app.characteristic_request         re-created in the client's 20 Nov format (D-100): the version-2 table (applicable_classes,
                                         allowed_values, data_type FREE_TEXT / DROPDOWN / NUMBER) is dropped and created again with
                                         field_kind, data_type CHAR / NUM / DATE, input_type, requirement with CONDITIONAL, notes.
                                         It had no procedure writing it (usp_request_create refused NEW_CHARACTERISTIC), so it is
                                         empty; if it holds rows, step 1 prints FAIL with the count and changes nothing.
   2  app.characteristic_request_class   one row per class the new field applies to
   3  app.characteristic_request_value   one row per allowed drop-down value, in order
   Re-runnable: yes (step 1 sees the new columns and does nothing). Never edit after it has run in Fabric.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL 0018 wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was changed.';
    RETURN;
END
IF OBJECT_ID(N'app.change_request', N'U') IS NULL
BEGIN
    PRINT 'FAIL 0018 run 0008 first (app.change_request). Nothing was changed.';
    RETURN;
END

DECLARE @failed int = 0, @n int, @step nvarchar(200) = N'start';

/* ---- 1 app.characteristic_request, re-created ------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.characteristic_request', N'U') IS NOT NULL
       AND COL_LENGTH(N'app.characteristic_request', N'field_kind') IS NULL
    BEGIN
        SELECT @n = COUNT(*) FROM app.characteristic_request;
        IF @n > 0
        BEGIN
            SET @failed += 1;
            PRINT 'FAIL 0018 app.characteristic_request holds ' + CAST(@n AS varchar(12)) + ' row(s); it is re-created only when empty. Nothing was changed: report it.';
        END
        ELSE
        BEGIN
            SET @step = N'drop the version-2 table';
            DROP TABLE app.characteristic_request;
            PRINT 'OK  0018 the empty version-2 app.characteristic_request dropped';
        END
    END
    IF @failed = 0 AND OBJECT_ID(N'app.characteristic_request', N'U') IS NULL
    BEGIN
        SET @step = N'create app.characteristic_request';
        CREATE TABLE app.characteristic_request
        (
            characteristic_request_id int            IDENTITY(1,1) NOT NULL,
            request_id                bigint         NOT NULL,
            object_type               nvarchar(10)   NOT NULL,
            field_kind                nvarchar(16)   NOT NULL CONSTRAINT df_characteristic_request_kind DEFAULT (N'CHARACTERISTIC'),
            proposed_name             nvarchar(30)   NOT NULL,
            description               nvarchar(400)  NOT NULL,
            data_type                 nvarchar(4)    NOT NULL,
            input_type                nvarchar(10)   NOT NULL,
            unit                      nvarchar(20)   NULL,
            requirement               nvarchar(12)   NOT NULL,
            justification             nvarchar(1000) NOT NULL,
            notes                     nvarchar(1000) NULL,
            sample_data               nvarchar(400)  NULL,
            CONSTRAINT pk_characteristic_request PRIMARY KEY (characteristic_request_id),
            CONSTRAINT ux_characteristic_request_request UNIQUE (request_id),
            CONSTRAINT fk_characteristic_request_request FOREIGN KEY (request_id) REFERENCES app.change_request (request_id),
            CONSTRAINT ck_characteristic_request_object CHECK (object_type IN (N'EQUIPMENT', N'FLOC')),
            CONSTRAINT ck_characteristic_request_kind CHECK (field_kind = N'CHARACTERISTIC'),
            CONSTRAINT ck_characteristic_request_name CHECK (proposed_name NOT LIKE N'%[^A-Z0-9_]%' COLLATE Latin1_General_BIN2 AND LEN(proposed_name) >= 1),
            CONSTRAINT ck_characteristic_request_type CHECK (data_type IN (N'CHAR', N'NUM', N'DATE')),
            CONSTRAINT ck_characteristic_request_input CHECK (input_type IN (N'FREE', N'DROPDOWN')),
            CONSTRAINT ck_characteristic_request_requirement CHECK (requirement IN (N'REQUIRED', N'OPTIONAL', N'CONDITIONAL'))
        );
        PRINT 'OK  0018 app.characteristic_request created (client format)';
    END
    ELSE IF @failed = 0
        PRINT 'OK  0018 app.characteristic_request already in the client format: nothing to do';
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0018 app.characteristic_request at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 2 app.characteristic_request_class ------------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.characteristic_request', N'U') IS NOT NULL AND OBJECT_ID(N'app.characteristic_request_class', N'U') IS NULL
        CREATE TABLE app.characteristic_request_class
        (
            characteristic_request_id int          NOT NULL,
            class_code                nvarchar(20) NOT NULL,
            CONSTRAINT pk_characteristic_request_class PRIMARY KEY (characteristic_request_id, class_code),
            CONSTRAINT fk_characteristic_request_class_request FOREIGN KEY (characteristic_request_id) REFERENCES app.characteristic_request (characteristic_request_id),
            CONSTRAINT ck_characteristic_request_class_code CHECK (LEN(class_code) BETWEEN 1 AND 18)
        );
    IF OBJECT_ID(N'app.characteristic_request_class', N'U') IS NOT NULL PRINT 'OK  0018 app.characteristic_request_class ready';
    ELSE BEGIN SET @failed += 1; PRINT 'FAIL 0018 app.characteristic_request_class not created (step 1 failed)'; END
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0018 app.characteristic_request_class, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

/* ---- 3 app.characteristic_request_value ------------------------------------------------------------------------ */
BEGIN TRY
    IF OBJECT_ID(N'app.characteristic_request', N'U') IS NOT NULL AND OBJECT_ID(N'app.characteristic_request_value', N'U') IS NULL
        CREATE TABLE app.characteristic_request_value
        (
            characteristic_request_id int          NOT NULL,
            seq                       smallint     NOT NULL,
            allowed_value             nvarchar(70) NOT NULL,
            CONSTRAINT pk_characteristic_request_value PRIMARY KEY (characteristic_request_id, seq),
            CONSTRAINT ux_characteristic_request_value UNIQUE (characteristic_request_id, allowed_value),
            CONSTRAINT fk_characteristic_request_value_request FOREIGN KEY (characteristic_request_id) REFERENCES app.characteristic_request (characteristic_request_id),
            CONSTRAINT ck_characteristic_request_value_seq CHECK (seq >= 1)
        );
    IF OBJECT_ID(N'app.characteristic_request_value', N'U') IS NOT NULL PRINT 'OK  0018 app.characteristic_request_value ready';
    ELSE BEGIN SET @failed += 1; PRINT 'FAIL 0018 app.characteristic_request_value not created (step 1 failed)'; END
END TRY
BEGIN CATCH
    SET @failed += 1;
    PRINT 'FAIL 0018 app.characteristic_request_value, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @failed = 0 PRINT '0018_characteristic_request RESULT: OK';
ELSE PRINT '0018_characteristic_request RESULT: ' + CAST(@failed AS varchar(12)) + ' PART(S) FAILED';
