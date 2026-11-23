/* dev.usp_test_fixture @fixture: adds a test's own synthetic rows to the dev mirror, inside the caller's transaction
   (FINAL_PLAN_2.0/03 section 3.2, 04 section 6 "tests while gold changes every night"). MIG-1.
   Refuses outside a transaction (50720: the rows must roll back with the test) and without the fixture flag (50721).
   Fixture ids are in -900001 .. -900099 (equipment, FLOC) and fixture classes start with FXT_, so they never collide
   with de_mirror_seed rows; the caller's ROLLBACK removes them.

   STANDIN (used by t_build_standin):
     FLOC -900001       SYN-FXT-FL-1, InSync, profit centre OP RES MB
     classes (002)      FXT_HEATER: FXT_FIRED (CHAR, list FIRED / UNFIRED), FXT_PRESSURE (NUM)
                        FXT_VESSEL: FXT_PRESSURE (NUM), FXT_VOLUME (NUM)      -> FXT_PRESSURE is ambiguous with both
                        FXT_EXTRA:  FXT_NOTE (CHAR)                           -> a class to add
                        FXT_DUTY is defined by no class                       -> ATLAS-only
     equipment -900001  class FXT_HEATER; FXT_FIRED = UNFIRED, FXT_PRESSURE = 10.00; manufacturer SYN FXT MFR; InSync
     equipment -900002  classes FXT_HEATER (std) + FXT_VESSEL; FXT_PRESSURE = 20.00 under FXT_HEATER; InSync
     equipment -900003  NotInSAP (the SAP row disappeared)
     population         -900001, -900002 in POV_HEATER

   REQUESTS (MIG-2: t_request_targets, t_apply_approved, t_request_lifecycle, t_request_views, t_request_approval_rules):
     everything of STANDIN, plus
     class FXT_HEATER   also defines VE_FIRED_OR_UNFIRED (CHAR, list FIRED / UNFIRED), the catalogue's FIRED_UNFIRED target
     FLOC -900011       SYN-FXT-FL-11, profit centre OP RES DB NM, class FXT_SITE (003): FXT_SITE_TYPE = PAD (list PAD,
                        BATTERY); class FXT_YARD (003, FXT_YARD_NOTE) is a FLOC class to add
     FLOC -900012       SYN-FXT-FL-12, profit centre OP EOR (routes to another responsible group than OP RES DB NM)
     equipment -900011 .. -900025   15 heaters at -900011: class FXT_HEATER, manufacturer SYN FXT MFR, model SYN-FXT-M,
                        user status OPER, category M, object type HTR, VE_FIRED_OR_UNFIRED = UNFIRED, FXT_PRESSURE = 10.00;
                        all in POV_HEATER
     equipment -900031  one heater at -900012 (OP EOR), the same values */
CREATE OR ALTER PROCEDURE dev.usp_test_fixture
    @fixture nvarchar(40)
AS
BEGIN
    SET NOCOUNT ON;
    IF @@TRANCOUNT = 0
        THROW 50720, N'dev.usp_test_fixture must be called inside the test''s transaction, so that its rows roll back with it.', 1;
    IF ISNULL(CAST(SESSION_CONTEXT(N'atlas_fixture') AS int), 0) <> 1
        THROW 50721, N'Set the fixture flag first: EXEC sys.sp_set_session_context @key = N''atlas_fixture'', @value = 1.', 1;

    DECLARE @t0 datetime2(3) = CAST(N'2026-11-20T02:00:00.000' AS datetime2(3));

    IF @fixture IN (N'STANDIN', N'REQUESTS')
    BEGIN
        IF EXISTS (SELECT 1 FROM dev.gold_equipment WHERE atlas_equipment_id BETWEEN -900099 AND -900001)
           OR EXISTS (SELECT 1 FROM dev.gold_floc WHERE atlas_floc_id BETWEEN -900099 AND -900001)
           OR EXISTS (SELECT 1 FROM dev.ref_class_characteristic_def WHERE class LIKE N'FXT[_]%')
            THROW 50723, N'Fixture rows (ids -900001 .. -900099, classes FXT_*) already exist: an earlier test did not roll back. Reconnect the editor or run de_mirror_ddl and de_mirror_seed again.', 1;

        INSERT INTO dev.gold_floc
            (atlas_floc_id, functional_location, functional_location_description, hierarchy_depth, floc_user_status,
             user_status_primary, is_deleted, is_inactive, profit_center, profit_center_name, record_origin, sap_sync_status,
             _sap_batch_id, _rebuilt_at_utc)
        VALUES (-900001, N'SYN-FXT-FL-1', N'SYN FXT SLOT 1', 5, N'ACTV', N'ACTV', 0, 0, N'SYNPC06', N'OP RES MB', N'SAP', N'InSync', -1, @t0);

        INSERT INTO dev.ref_class_characteristic_def
            (class_type, class, characteristic, class_description, characteristic_description, char_data_type, char_data_length,
             char_decimal_places, char_uom, valid_to, is_currently_valid, has_value_list) VALUES
            (N'002', N'FXT_HEATER', N'FXT_FIRED',    N'SYN FXT heater', N'FXT fired',    N'CHAR', 10, 0, NULL,    NULL, 1, 1),
            (N'002', N'FXT_HEATER', N'FXT_PRESSURE', N'SYN FXT heater', N'FXT pressure', N'NUM',  10, 2, N'PSIG', NULL, 1, 0),
            (N'002', N'FXT_VESSEL', N'FXT_PRESSURE', N'SYN FXT vessel', N'FXT pressure', N'NUM',  10, 2, N'PSIG', NULL, 1, 0),
            (N'002', N'FXT_VESSEL', N'FXT_VOLUME',   N'SYN FXT vessel', N'FXT volume',   N'NUM',  10, 1, N'BBL',  NULL, 1, 0),
            (N'002', N'FXT_EXTRA',  N'FXT_NOTE',     N'SYN FXT extra',  N'FXT note',     N'CHAR', 30, 0, NULL,    NULL, 1, 0);
        INSERT INTO dev.ref_class_characteristic_value (class_type, class, characteristic, characteristic_value, characteristic_value_description) VALUES
            (N'002', N'FXT_HEATER', N'FXT_FIRED', N'FIRED',   N'Fired'),
            (N'002', N'FXT_HEATER', N'FXT_FIRED', N'UNFIRED', N'Unfired');

        INSERT INTO dev.gold_equipment
            (atlas_equipment_id, equipment_number, atlas_floc_id, equipment_description, object_type, class_type, functional_location,
             manufacturer, model_number, manufacturer_serial_number, startup_date, equipment_tag_number, equipment_user_status,
             user_status_primary, is_deleted, is_inactive, profit_center, profit_center_name, record_origin, sap_sync_status,
             _sap_batch_id, _rebuilt_at_utc) VALUES
            (-900001, 990000900001, -900001, N'SYN FXT HEATER 1', N'HTR', N'HEATER', N'SYN-FXT-FL-1', N'SYN FXT MFR', N'SYN-FXT-M1',
             N'SYN-FXT-SN-1', CAST(N'2015-06-01' AS date), N'SYN-FXT-TAG-1', N'OPER', N'OPER', 0, 0, N'SYNPC06', N'OP RES MB', N'SAP', N'InSync', -1, @t0),
            (-900002, 990000900002, -900001, N'SYN FXT HEATER 2', N'HTR', N'HEATER', N'SYN-FXT-FL-1', N'SYN FXT MFR', N'SYN-FXT-M2',
             N'SYN-FXT-SN-2', CAST(N'2016-06-01' AS date), N'SYN-FXT-TAG-2', N'OPER', N'OPER', 0, 0, N'SYNPC06', N'OP RES MB', N'SAP', N'InSync', -1, @t0),
            (-900003, 990000900003, -900001, N'SYN FXT HEATER 3 (gone from SAP)', N'HTR', N'HEATER', N'SYN-FXT-FL-1', N'SYN FXT MFR', N'SYN-FXT-M3',
             N'SYN-FXT-SN-3', CAST(N'2017-06-01' AS date), N'SYN-FXT-TAG-3', N'OPER', N'OPER', 0, 0, N'SYNPC06', N'OP RES MB', N'SAP', N'NotInSAP', -1, @t0);

        INSERT INTO dev.gold_equipment_class (atlas_equipment_id, class_seq, equip_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc) VALUES
            (-900001, 1, N'FXT_HEATER', N'X', N'0001', N'InSync', -1, @t0),
            (-900002, 1, N'FXT_HEATER', N'X', N'0001', N'InSync', -1, @t0),
            (-900002, 2, N'FXT_VESSEL', NULL, N'0002', N'InSync', -1, @t0),
            (-900003, 1, N'FXT_HEATER', N'X', N'0001', N'InSync', -1, @t0);

        INSERT INTO dev.gold_equipment_characteristic
            (atlas_equipment_id, equip_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc) VALUES
            (-900001, N'FXT_HEATER', N'FXT_FIRED',    1, N'UNFIRED', N'UNFIRED', N'InSync', -1, @t0),
            (-900001, N'FXT_HEATER', N'FXT_PRESSURE', 1, N'10.00',   N'10.00',   N'InSync', -1, @t0),
            (-900002, N'FXT_HEATER', N'FXT_PRESSURE', 1, N'20.00',   N'20.00',   N'InSync', -1, @t0);

        INSERT INTO dev.gold_population_member (population_code, entity_type, atlas_entity_id, subgroup, definition_version, _rebuilt_at_utc) VALUES
            (N'POV_HEATER', N'EQUIPMENT', -900001, N'line_heater', 1, @t0),
            (N'POV_HEATER', N'EQUIPMENT', -900002, N'heater_treater', 1, @t0);

        IF @fixture = N'REQUESTS'
        BEGIN
            INSERT INTO dev.ref_class_characteristic_def
                (class_type, class, characteristic, class_description, characteristic_description, char_data_type, char_data_length,
                 char_decimal_places, char_uom, valid_to, is_currently_valid, has_value_list) VALUES
                (N'002', N'FXT_HEATER', N'VE_FIRED_OR_UNFIRED', N'SYN FXT heater', N'Fired or unfired', N'CHAR', 10, 0, NULL, NULL, 1, 1),
                (N'003', N'FXT_SITE',   N'FXT_SITE_TYPE',       N'SYN FXT site',   N'FXT site type',    N'CHAR', 10, 0, NULL, NULL, 1, 1),
                (N'003', N'FXT_YARD',   N'FXT_YARD_NOTE',       N'SYN FXT yard',   N'FXT yard note',    N'CHAR', 30, 0, NULL, NULL, 1, 0);
            INSERT INTO dev.ref_class_characteristic_value (class_type, class, characteristic, characteristic_value, characteristic_value_description) VALUES
                (N'002', N'FXT_HEATER', N'VE_FIRED_OR_UNFIRED', N'FIRED',   N'Fired'),
                (N'002', N'FXT_HEATER', N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'Unfired'),
                (N'003', N'FXT_SITE',   N'FXT_SITE_TYPE',       N'PAD',     N'Pad'),
                (N'003', N'FXT_SITE',   N'FXT_SITE_TYPE',       N'BATTERY', N'Battery');

            INSERT INTO dev.gold_floc
                (atlas_floc_id, functional_location, functional_location_description, hierarchy_depth, floc_user_status,
                 user_status_primary, is_deleted, is_inactive, profit_center, profit_center_name, record_origin, sap_sync_status,
                 _sap_batch_id, _rebuilt_at_utc) VALUES
                (-900011, N'SYN-FXT-FL-11', N'SYN FXT SLOT 11', 5, N'ACTV', N'ACTV', 0, 0, N'SYNPC05', N'OP RES DB NM', N'SAP', N'InSync', -1, @t0),
                (-900012, N'SYN-FXT-FL-12', N'SYN FXT SLOT 12', 5, N'ACTV', N'ACTV', 0, 0, N'SYNPC08', N'OP EOR',       N'SAP', N'InSync', -1, @t0);
            INSERT INTO dev.gold_floc_class (atlas_floc_id, class_seq, floc_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc) VALUES
                (-900011, 1, N'FXT_SITE', N'X', N'0001', N'InSync', -1, @t0);
            INSERT INTO dev.gold_floc_characteristic
                (atlas_floc_id, floc_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc) VALUES
                (-900011, N'FXT_SITE', N'FXT_SITE_TYPE', 1, N'PAD', N'PAD', N'InSync', -1, @t0);

            DECLARE @eq TABLE (id int NOT NULL PRIMARY KEY, floc int NOT NULL, floc_text nvarchar(40) NOT NULL, pc nvarchar(10) NOT NULL, pc_name nvarchar(40) NOT NULL);
            INSERT INTO @eq (id, floc, floc_text, pc, pc_name)
            SELECT -900010 - v.n, -900011, N'SYN-FXT-FL-11', N'SYNPC05', N'OP RES DB NM'
            FROM (VALUES (1), (2), (3), (4), (5), (6), (7), (8), (9), (10), (11), (12), (13), (14), (15)) AS v (n);
            INSERT INTO @eq (id, floc, floc_text, pc, pc_name) VALUES (-900031, -900012, N'SYN-FXT-FL-12', N'SYNPC08', N'OP EOR');

            INSERT INTO dev.gold_equipment
                (atlas_equipment_id, equipment_number, atlas_floc_id, equipment_description, category_code, object_type, class_type,
                 functional_location, manufacturer, model_number, manufacturer_serial_number, startup_date, equipment_tag_number,
                 equipment_user_status, user_status_primary, is_deleted, is_inactive, profit_center, profit_center_name, record_origin,
                 sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
            SELECT e.id, 990000000000 - e.id, e.floc, N'SYN FXT HEATER ' + CAST(-e.id AS nvarchar(12)), N'M', N'HTR', N'HEATER',
                   e.floc_text, N'SYN FXT MFR', N'SYN-FXT-M', N'SYN-FXT-SN' + CAST(-e.id AS nvarchar(12)), CAST(N'2018-06-01' AS date),
                   N'SYN-FXT-TAG' + CAST(-e.id AS nvarchar(12)), N'OPER', N'OPER', 0, 0, e.pc, e.pc_name, N'SAP', N'InSync', -1, @t0
            FROM @eq AS e;
            INSERT INTO dev.gold_equipment_class (atlas_equipment_id, class_seq, equip_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
            SELECT e.id, 1, N'FXT_HEATER', N'X', N'0001', N'InSync', -1, @t0 FROM @eq AS e;
            INSERT INTO dev.gold_equipment_characteristic
                (atlas_equipment_id, equip_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
            SELECT e.id, N'FXT_HEATER', c.ch, 1, c.v, c.v, N'InSync', -1, @t0
            FROM @eq AS e CROSS JOIN (VALUES (N'VE_FIRED_OR_UNFIRED', N'UNFIRED'), (N'FXT_PRESSURE', N'10.00')) AS c (ch, v);
            INSERT INTO dev.gold_population_member (population_code, entity_type, atlas_entity_id, subgroup, definition_version, _rebuilt_at_utc)
            SELECT N'POV_HEATER', N'EQUIPMENT', e.id, N'line_heater', 1, @t0 FROM @eq AS e WHERE e.id <> -900031;
        END;
        RETURN;
    END;   -- the semicolon is required: THROW must follow a terminated statement (Msg 102 in Fabric, 22 Nov)

    THROW 50722, N'Unknown fixture name (known: STANDIN, REQUESTS).', 1;
END;
