/* =====================================================================
   app12_counts.sql          K10: before entering HEATING_METHOD (PLAN_3.0 APP-12; NFR-06; decisions D-121, D-124, D-127)
   AGGREGATES ONLY (hard rule 3): counts and the client's own class codes from its 20 Nov sheet [REF-53:L0004]; never a row
   of heater data. Reads only; changes nothing. Copy the Messages tab back.

   K10a which of HEATING_METHOD's 14 classes (D-121, the JSON list of [REF-53:L0004]) are equipment classes (class type 002)
        in SAP's class list (currently valid, in ref.class_characteristic_def through app.vw_ref_class_characteristic_def).
        Only the classes found can be typed in the run-list step (D-124); the rest wait for the data engineer's ref.class.
   K10b whether the name HEATING_METHOD already exists: as a SAP characteristic, as an ATLAS attribute (active or not), or
        as a close match (a SAP characteristic whose name contains HEATING_METHOD, e.g. a class prefix). An exact match
        would block the request (D-127).
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL app12_counts wrong editor: connected to "' + DB_NAME() + '". Nothing was run.';
    RETURN;
END

DECLARE @want TABLE (class_code nvarchar(20) NOT NULL PRIMARY KEY);
INSERT INTO @want (class_code) VALUES
    (N'BOILER'), (N'HEATER'), (N'HEATER_ELEC'), (N'HEATEX'), (N'HEATEX_COOL_TWR'), (N'HEATEX_FIN_FAN'), (N'HEATEX_PLATE_FRAME'),
    (N'HEATEX_PRESS'), (N'HEATEX_RADIATOR'), (N'HEATEX_SHLTB'), (N'REBOILER'), (N'VESSEL'), (N'VESSEL_CYCLONE'), (N'VESSEL_LNCHR_RCVR');

DECLARE @found int, @list nvarchar(4000), @missing nvarchar(4000), @n int, @line nvarchar(4000);

/* ---- K10a the classes ---------------------------------------------------------------------------------------------- */
SELECT @found = COUNT(*),
       @list = STRING_AGG(CAST(w.class_code AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY w.class_code)
FROM @want AS w
WHERE EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
              WHERE d.class = w.class_code AND d.class_type = N'002' AND d.is_currently_valid = 1);
SELECT @missing = STRING_AGG(CAST(w.class_code AS nvarchar(max)), N', ') WITHIN GROUP (ORDER BY w.class_code)
FROM @want AS w
WHERE NOT EXISTS (SELECT 1 FROM app.vw_ref_class_characteristic_def AS d
                  WHERE d.class = w.class_code AND d.class_type = N'002' AND d.is_currently_valid = 1);
SET @line = N'K10a ' + CAST(@found AS nvarchar(10)) + N' of 14 classes are in the equipment class list. Found: ' + ISNULL(@list, N'none');
PRINT @line;
SET @line = N'K10a not in the list: ' + ISNULL(@missing, N'none');
PRINT @line;

/* ---- K10b the name ------------------------------------------------------------------------------------------------- */
SELECT @n = COUNT(DISTINCT d.class) FROM app.vw_ref_class_characteristic_def AS d WHERE UPPER(d.characteristic) = N'HEATING_METHOD';
SET @line = N'K10b SAP characteristic HEATING_METHOD: on ' + CAST(@n AS nvarchar(10)) + N' class(es) (0 = does not exist; more than 0 blocks the request)';
PRINT @line;
SELECT @n = COUNT(*) FROM app.vw_cfg_atlas_characteristic_def AS a WHERE UPPER(a.characteristic) = N'HEATING_METHOD' AND a.is_active = 1;
SET @line = N'K10b active ATLAS attribute HEATING_METHOD: ' + CAST(@n AS nvarchar(10)) + N' (more than 0 blocks the request)';
PRINT @line;
SELECT @n = COUNT(DISTINCT UPPER(d.characteristic)) FROM app.vw_ref_class_characteristic_def AS d
WHERE UPPER(d.characteristic) LIKE N'%HEATING[_]METHOD%' AND UPPER(d.characteristic) <> N'HEATING_METHOD';
SET @line = N'K10b close matches in SAP (a longer name containing HEATING_METHOD): ' + CAST(@n AS nvarchar(10)) + N' (listed, not blocking)';
PRINT @line;
PRINT 'app12_counts RESULT: done';
