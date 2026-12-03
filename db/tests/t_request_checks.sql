/* =====================================================================
   t_request_checks.sql   The approval checks (app.fn_request_checks) and the attribute value they compare with
                          (D-157, D-158; PLAN_3.0/11 section 3.4; handoff v0.4 sections 5.4, 6.1)

   K1 every request waiting at a stage returns seven checks, in order 1 to 7, with the agreed codes
   K2 check 7 BUILD_WILL_ACCEPT agrees with an independent reading of his NOT_ELIGIBLE reasons the app can see:
      synthetic id (<= 0), object not in gold, gold row NotInSAP, a SET on a characteristic that holds value_seq > 1
   K3 a request not waiting at a stage gets NOT_CHECKED on all seven
   K4 app.vw_equipment_attribute reads where his build reads (D-158): no FALLBACK source any more, and no #ATLAS value
      for an attribute that one of the equipment's classes maps in cfg.atlas_characteristic_map
   K6 check 4 (D-163): on three heaters, no numeric target whose unit the app's catalogue owns is without a unit;
      INFO how many SAP-defined numeric targets have none (unitless, PASS)
   K5 INFO (Q7 of the 2 Dec requirement check): NUM characteristics without a unit; whether gold.floc latitude_num /
      longitude_num are active, non-key columns of his EVOLVE field map (such an H: target would always FAIL check 4)
   Reads only; writes nothing. Data found at run time; prints PASS / FAIL / SKIP and counts only (D-93), never a row.
   Final line: `t_request_checks RESULT: ...`
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL t_request_checks wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END

DECLARE @checks int = 0, @fails int = 0, @skips int = 0, @n int, @m int, @k int, @txt nvarchar(2000);
DECLARE @pend TABLE (request_id bigint PRIMARY KEY);
DECLARE @done TABLE (request_id bigint PRIMARY KEY);
DECLARE @codes TABLE (check_order int PRIMARY KEY, check_code nvarchar(40) NOT NULL);
INSERT INTO @codes VALUES (1, N'ASSOCIATION_MATCH'), (2, N'OLD_VALUE_CURRENT'), (3, N'VALUE_ALLOWED'), (4, N'UNITS_EXPLICIT'),
                          (5, N'NO_CONFLICTING_OPEN_REQUEST'), (6, N'USER_ELIGIBLE_FOR_STAGE'), (7, N'BUILD_WILL_ACCEPT');

INSERT INTO @pend SELECT TOP (100) r.request_id FROM app.change_request AS r
WHERE r.request_status IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE') ORDER BY r.request_id DESC;
INSERT INTO @done SELECT TOP (100) r.request_id FROM app.change_request AS r
WHERE r.request_status NOT IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE') ORDER BY r.request_id DESC;

/* ---- K1 seven checks in order ------------------------------------------------------------------------------- */
SET @checks += 1;
IF NOT EXISTS (SELECT 1 FROM @pend)
BEGIN
    SET @skips += 1; PRINT 'SKIP K1 no request waits at a stage';
END
ELSE
BEGIN
    SELECT @n = COUNT(*) FROM @pend AS p
    WHERE (SELECT COUNT(*) FROM app.fn_request_checks(p.request_id, NULL) AS c
           JOIN @codes AS d ON d.check_order = c.check_order AND d.check_code = c.check_code) <> 7
       OR (SELECT COUNT(*) FROM app.fn_request_checks(p.request_id, NULL)) <> 7;
    SELECT @m = COUNT(*) FROM @pend;
    IF @n = 0 PRINT 'OK   K1 ' + CAST(@m AS varchar(12)) + ' waiting requests: seven checks each, in order, agreed codes';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL K1 ' + CAST(@n AS varchar(12)) + ' of ' + CAST(@m AS varchar(12)) + ' waiting requests do not return the seven checks in order'; END
END

/* ---- K2 check 7 against an independent reading --------------------------------------------------------------- */
SET @checks += 1;
IF NOT EXISTS (SELECT 1 FROM @pend)
BEGIN
    SET @skips += 1; PRINT 'SKIP K2 no request waits at a stage';
END
ELSE
BEGIN
    DECLARE @k2 TABLE (request_id bigint PRIMARY KEY, expected nvarchar(12), got nvarchar(12), reason nvarchar(20));
    INSERT INTO @k2
    SELECT p.request_id,
           CASE WHEN r.atlas_entity_id IS NULL OR r.source_type IN (N'NEW_CHARACTERISTIC', N'NEW_RECORD') THEN N'NOT_CHECKED'
                WHEN r.atlas_entity_id <= 0 OR o.known IS NULL OR o.sync = N'NotInSAP' OR mv.yes = 1 THEN N'FAIL'
                ELSE N'PASS' END,
           c.check_status,
           CASE WHEN r.atlas_entity_id IS NULL OR r.source_type IN (N'NEW_CHARACTERISTIC', N'NEW_RECORD') THEN N'no object'
                WHEN r.atlas_entity_id <= 0 THEN N'synthetic'
                WHEN o.known IS NULL THEN N'not in gold'
                WHEN o.sync = N'NotInSAP' THEN N'NotInSAP'
                WHEN mv.yes = 1 THEN N'multi-value'
                ELSE N'none' END
    FROM @pend AS p
    JOIN app.change_request AS r ON r.request_id = p.request_id
    OUTER APPLY (SELECT 1 AS known, e.sap_sync_status AS sync FROM app.vw_gold_equipment AS e
                 WHERE r.entity_type = N'EQUIPMENT' AND e.atlas_equipment_id = r.atlas_entity_id
                 UNION ALL
                 SELECT 1, l.sap_sync_status FROM app.vw_gold_floc AS l
                 WHERE r.entity_type = N'FLOC' AND l.atlas_floc_id = r.atlas_entity_id) AS o
    CROSS APPLY (SELECT CASE WHEN r.change_action = N'SET'
                              AND (EXISTS (SELECT 1 FROM app.vw_gold_equipment_characteristic AS x
                                           WHERE r.entity_type = N'EQUIPMENT' AND x.atlas_equipment_id = r.atlas_entity_id
                                             AND x.characteristic = r.characteristic_name AND x.value_seq > 1)
                                   OR EXISTS (SELECT 1 FROM app.vw_gold_floc_characteristic AS x
                                              WHERE r.entity_type = N'FLOC' AND x.atlas_floc_id = r.atlas_entity_id
                                                AND x.characteristic = r.characteristic_name AND x.value_seq > 1))
                             THEN 1 END AS yes) AS mv
    OUTER APPLY (SELECT x7.check_status FROM app.fn_request_checks(p.request_id, NULL) AS x7 WHERE x7.check_order = 7) AS c;
    SELECT @n = COUNT(*) FROM @k2 WHERE ISNULL(got, N'') <> expected;
    SELECT @m = COUNT(*) FROM @k2 WHERE expected = N'FAIL';
    SET @txt = (SELECT STRING_AGG(CAST(reason + N' ' + CAST(cnt AS nvarchar(12)) AS nvarchar(max)), N', ')
                FROM (SELECT reason, COUNT(*) AS cnt FROM @k2 GROUP BY reason) AS g);
    IF @n = 0 PRINT 'OK   K2 check 7 agrees with his NOT_ELIGIBLE reasons on every waiting request; FAIL on ' + CAST(@m AS varchar(12)) + ' (reasons: ' + ISNULL(@txt, N'-') + ')';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL K2 check 7 differs from the independent reading on ' + CAST(@n AS varchar(12)) + ' waiting requests'; END
END

/* ---- K3 not waiting: all NOT_CHECKED ---------------------------------------------------------------------------- */
SET @checks += 1;
IF NOT EXISTS (SELECT 1 FROM @done)
BEGIN
    SET @skips += 1; PRINT 'SKIP K3 no request outside the two stages';
END
ELSE
BEGIN
    SELECT @n = COUNT(*) FROM @done AS d CROSS APPLY app.fn_request_checks(d.request_id, N'someone@example.test') AS c
    WHERE c.check_status <> N'NOT_CHECKED';
    SELECT @m = COUNT(*) FROM @done AS d CROSS APPLY app.fn_request_checks(d.request_id, NULL) AS c;
    SELECT @k = COUNT(*) FROM @done;
    IF @n = 0 AND @m = 7 * @k PRINT 'OK   K3 ' + CAST(@k AS varchar(12)) + ' requests outside the stages: seven checks each, all NOT_CHECKED';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL K3 ' + CAST(@n AS varchar(12)) + ' checks were run on requests outside the stages, or the row count is not 7 per request'; END
END

/* ---- K4 attribute view reads where his build reads ------------------------------------------------------------- */
SET @checks += 1;
SELECT @n = COUNT(*) FROM app.vw_equipment_attribute AS a WHERE a.value_source NOT IN (N'MAP', N'ATLAS_ONLY');
SELECT @m = COUNT(*) FROM app.vw_equipment_attribute AS a
WHERE a.value_source = N'ATLAS_ONLY'
  AND EXISTS (SELECT 1 FROM app.vw_gold_equipment_class AS k
              JOIN app.vw_cfg_atlas_characteristic_map AS m ON m.class_type = N'002' AND m.class = k.equip_class AND m.characteristic = a.attribute_code
              WHERE k.atlas_equipment_id = a.atlas_equipment_id);
SELECT @k = COUNT(*) FROM app.vw_equipment_attribute;
IF @n = 0 AND @m = 0 PRINT 'OK   K4 attribute view: ' + CAST(@k AS varchar(12)) + ' rows, sources MAP / ATLAS_ONLY only, no #ATLAS value where a class is mapped (D-158)';
ELSE BEGIN SET @fails += 1; PRINT 'FAIL K4 attribute view: ' + CAST(@n AS varchar(12)) + ' rows with another source, ' + CAST(@m AS varchar(12)) + ' #ATLAS values where a class is mapped'; END

/* ---- K6 check 4 can fail only on the app's own fields (D-163) -------------------------------------------------- */
SET @checks += 1;
DECLARE @h TABLE (aid int PRIMARY KEY);
INSERT INTO @h SELECT TOP (3) s.atlas_equipment_id FROM app.vw_equipment_search AS s
WHERE s.in_heater_population = 1 AND s.atlas_equipment_id > 0 ORDER BY s.atlas_equipment_id;
IF NOT EXISTS (SELECT 1 FROM @h)
BEGIN
    SET @skips += 1; PRINT 'SKIP K6 no heater in the population';
END
ELSE
BEGIN
    /* catalogue-owned DECIMAL targets without a unit: each would block approval (our configuration to fix) */
    SELECT @n = COUNT(*) FROM @h AS h CROSS APPLY app.fn_request_targets(N'EQUIPMENT', h.aid) AS t
    LEFT JOIN app.field_catalog AS fc ON fc.field_code = t.field_code
    WHERE t.data_type = N'DECIMAL' AND NULLIF(t.unit, N'') IS NULL AND t.target_kind = N'F'
      AND (t.characteristic_name IS NULL OR fc.class_rule IN (N'ATLAS_ONLY', N'ATTRIBUTE'));
    /* SAP-defined DECIMAL targets without a unit: unitless, PASS since D-163 */
    SELECT @m = COUNT(*) FROM @h AS h CROSS APPLY app.fn_request_targets(N'EQUIPMENT', h.aid) AS t
    LEFT JOIN app.field_catalog AS fc ON fc.field_code = t.field_code
    WHERE t.data_type = N'DECIMAL' AND NULLIF(t.unit, N'') IS NULL
      AND NOT (t.target_kind = N'F' AND (t.characteristic_name IS NULL OR fc.class_rule IN (N'ATLAS_ONLY', N'ATTRIBUTE')));
    IF @n = 0 PRINT 'OK   K6 three heaters: no catalogue numeric field without a unit (check 4 cannot block them); SAP-unitless numeric targets: ' + CAST(@m AS varchar(12)) + ' (PASS, D-163)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL K6 three heaters: ' + CAST(@n AS varchar(12)) + ' catalogue numeric targets have no unit (fill app.field_catalog.unit); SAP-unitless: ' + CAST(@m AS varchar(12)); END
END

/* ---- K5 INFO for Q7 ------------------------------------------------------------------------------------------- */
SELECT @n = COUNT(*) FROM app.vw_ref_class_characteristic_def AS d
WHERE d.char_data_type = N'NUM' AND ISNULL(LTRIM(RTRIM(d.char_uom)), N'') = N'' AND ISNULL(d.is_currently_valid, 1) = 1;
SELECT @m = COUNT(*) FROM app.vw_ref_class_characteristic_def AS d
WHERE d.char_data_type = N'NUM' AND ISNULL(d.is_currently_valid, 1) = 1;
SELECT @k = COUNT(*) FROM app.vw_cfg_evolve_field_map AS f
WHERE f.is_active = 1 AND ISNULL(f.is_key, 0) = 0
  AND f.source_column IN (N'latitude_num', N'longitude_num')
  AND (f.source_table = N'floc' OR f.source_table LIKE N'%.floc');
PRINT 'INFO K5 NUM characteristics without a unit: ' + CAST(@n AS varchar(12)) + ' of ' + CAST(@m AS varchar(12))
    + '; latitude / longitude active in the EVOLVE field map: ' + CAST(@k AS varchar(12)) + ' (0 means check 4 cannot fail on them)';

PRINT 't_request_checks RESULT: ' + CASE WHEN @fails = 0 THEN 'PASS' ELSE 'FAIL' END
    + ' (' + CAST(@checks - @fails - @skips AS varchar(12)) + ' of ' + CAST(@checks AS varchar(12)) + ' checks, '
    + CAST(@skips AS varchar(12)) + ' skipped)';
