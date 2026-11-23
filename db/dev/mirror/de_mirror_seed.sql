/* =====================================================================
   de_mirror_seed.sql     MIG-1: synthetic rows for the dev mirror (FINAL_PLAN_2.0/04 MIG-1 item 2)
   Needs : de_mirror_ddl.sql (the 21 empty dev tables).
   Loads only into an EMPTY mirror (to reload: run de_mirror_ddl again, then this), in one
   transaction. Deterministic: the same ids and values every time. Everything is fake:
   SYN- names, SYN MFR manufacturers, equipment numbers 990000000001.., negative ATLAS ids.
   The 11 profit-centre names are the client's routing configuration (the same names as the
   route seeds), so synthetic heaters route like real ones. No client row data.

   DATA PLAN (n = 1 .. 3000; atlas_equipment_id = -n)
     n    1 ..  900  heater_treater   class HEATER_TREATER  (every 10th also VESSEL: multi-class, 90)
     n  901 .. 1500  line_heater      class HEATER
     n 1501 .. 1800  fired_separator  class HEATER
     n 1801 .. 2000  stack_pack       class HEATER
     n 2001 .. 2150  boiler           class BOILER
     n 2151 .. 2330  reboiler         class HEATER
     n 2331 .. 2430  electric         class ELEC_HEATER
     n 2431 .. 2540  other_fired      class HEATER; n 2531..2540 sit at a Level6 position, so they
                                      are NOT in the POV_HEATER population (2,530 members)
     n 2541 .. 2740  pumps (PUMP), 2741 .. 2890 tanks (TANK), 2891 .. 3000 vessels (VESSEL): other ORCM
   FLOCs (atlas_floc_id): -1 root SYN; -(10+p) profit centre p (11); -(100+10p+a) area a of p (22);
     -(1000+f) facility f (250, Level4); -(10000+n) equipment slot of n (Level5);
     -(20000+n) Level6 position for n 2531..2540.
   Planted defects (listed in dev.mirror_defect; the first four of each kind mirror the old stub's 20):
     UNFIRED_TREATER   n <= 900 and n % 45 = 0      (20)  VE_FIRED_OR_UNFIRED = UNFIRED
     MISSING_TAG       n <= 2540 and n % 127 = 0    (20)  equipment_tag_number NULL
     DUPLICATE_SERIAL  n = 400k+3 and 400k+203, k=1..5 (10) share SYN-SN-DUP-k
     MISSING_HEAT_DUTY n = 50, 100, 150, 200        (4)   HEAT_DUTY (ATLAS-only) rows exist for n 1..200 except these
     CLASS_MISMATCH    n = 1601, 1602 (fired separator classed BOILER), 2001, 2002 (boiler with class
                       type LINE HEATER) (4)
   Ambiguous characteristic: VE_DESIGN_PRESSURE is defined by HEATER_TREATER and by VESSEL, so it is
     ambiguous on the 90 multi-class treaters (03 section 4.2, error 50117).
   ATLAS-only characteristic: HEAT_DUTY has NO row in dev.ref_class_characteristic_def (no SAP
     definition); its 196 value rows carry sap_sync_status AtlasOnly (V-10 [INFERRED]).
   Rules: three published rules, one DETECT run (run_id -1), 50 results (ids -1..-50):
     SYN_HTRT_FIRED   CREATE_REQUEST, proposed FIRED          (20)
     SYN_MISSING_TAG  CREATE_REQUEST, proposed NULL (NEEDS_VALUE) (20)
     SYN_DUP_SERIAL   REPORT_ONLY                             (10)
   Export: one sample batch (batch_id -1) with three lines.
   Domain names and template headers are [INFERRED] until the data engineer answers DA-20.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL de_mirror_seed wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
IF OBJECT_ID(N'dev.gold_equipment', N'U') IS NULL OR OBJECT_ID(N'dev.mirror_defect', N'U') IS NULL
BEGIN
    PRINT 'FAIL de_mirror_seed the mirror tables are missing: run de_mirror_ddl first. Nothing was run.';
    RETURN;
END
IF EXISTS (SELECT 1 FROM dev.gold_equipment) OR EXISTS (SELECT 1 FROM dev.gold_floc) OR EXISTS (SELECT 1 FROM dev.ref_domain_value)
BEGIN
    PRINT 'INFO de_mirror_seed the mirror already has rows: nothing loaded (to reload, run de_mirror_ddl, then this file)';
    RETURN;
END

DECLARE @t0 datetime2(3) = CAST(N'2026-11-20T02:00:00.000' AS datetime2(3));   -- the synthetic "last build"
DECLARE @batch int = -1;                                                         -- synthetic SAP batch id
DECLARE @pc TABLE (p int NOT NULL PRIMARY KEY, name nvarchar(40) NOT NULL, code nvarchar(10) NOT NULL, plant nvarchar(4) NOT NULL, pgrp nvarchar(3) NOT NULL);
DECLARE @k TABLE (k int NOT NULL PRIMARY KEY);
DECLARE @eq TABLE
(
    n int NOT NULL PRIMARY KEY, subgroup nvarchar(30) NULL, class nvarchar(20) NOT NULL, class_type nvarchar(30) NOT NULL,
    object_type nvarchar(10) NOT NULL, fired bit NOT NULL, in_population bit NOT NULL, f int NOT NULL
);

INSERT INTO @pc (p, name, code, plant, pgrp) VALUES
    (1,  N'ROCKIES-DJ BASIN',      N'SYNPC01', N'S001', N'P01'),
    (2,  N'ROCKIES-PRB',           N'SYNPC02', N'S001', N'P02'),
    (3,  N'ROCKIES-OTHER',         N'SYNPC03', N'S001', N'P03'),
    (4,  N'OP RES DB TX',          N'SYNPC04', N'S002', N'P04'),
    (5,  N'OP RES DB NM',          N'SYNPC05', N'S002', N'P05'),
    (6,  N'OP RES MB',             N'SYNPC06', N'S002', N'P06'),
    (7,  N'OP RES MB CROWNROCK',   N'SYNPC07', N'S002', N'P07'),
    (8,  N'OP EOR',                N'SYNPC08', N'S003', N'P08'),
    (9,  N'OP EOR GAS PLANT',      N'SYNPC09', N'S003', N'P09'),
    (10, N'OP EOR CO2 OPS',        N'SYNPC10', N'S003', N'P10'),
    (11, N'OP EOR MS SOURCE FLD',  N'SYNPC11', N'S003', N'P11');

INSERT INTO @k (k)
SELECT TOP (3000) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) FROM sys.all_objects AS a CROSS JOIN sys.all_objects AS b;

INSERT INTO @eq (n, subgroup, class, class_type, object_type, fired, in_population, f)
SELECT k.k,
       CASE WHEN k.k <= 900 THEN N'heater_treater' WHEN k.k <= 1500 THEN N'line_heater' WHEN k.k <= 1800 THEN N'fired_separator'
            WHEN k.k <= 2000 THEN N'stack_pack' WHEN k.k <= 2150 THEN N'boiler' WHEN k.k <= 2330 THEN N'reboiler'
            WHEN k.k <= 2430 THEN N'electric' WHEN k.k <= 2540 THEN N'other_fired' ELSE NULL END,
       CASE WHEN k.k IN (1601, 1602) THEN N'BOILER'
            WHEN k.k <= 900 THEN N'HEATER_TREATER' WHEN k.k <= 2000 THEN N'HEATER' WHEN k.k <= 2150 THEN N'BOILER'
            WHEN k.k <= 2330 THEN N'HEATER' WHEN k.k <= 2430 THEN N'ELEC_HEATER' WHEN k.k <= 2540 THEN N'HEATER'
            WHEN k.k <= 2740 THEN N'PUMP' WHEN k.k <= 2890 THEN N'TANK' ELSE N'VESSEL' END,
       CASE WHEN k.k IN (2001, 2002) THEN N'LINE HEATER'
            WHEN k.k <= 900 THEN N'HEATER TREATER' WHEN k.k <= 1500 THEN N'LINE HEATER' WHEN k.k <= 1800 THEN N'FIRED SEPARATOR'
            WHEN k.k <= 2000 THEN N'STACK PACK' WHEN k.k <= 2150 THEN N'BOILER' WHEN k.k <= 2330 THEN N'REBOILER'
            WHEN k.k <= 2430 THEN N'ELECTRIC HEATER' WHEN k.k <= 2540 THEN N'HEATER'
            WHEN k.k <= 2740 THEN N'PUMP' WHEN k.k <= 2890 THEN N'TANK' ELSE N'VESSEL' END,
       CASE WHEN k.k <= 900 THEN N'HTRT' WHEN k.k <= 2000 THEN N'HTR' WHEN k.k <= 2150 THEN N'BLR' WHEN k.k <= 2330 THEN N'HTR'
            WHEN k.k <= 2430 THEN N'EHTR' WHEN k.k <= 2540 THEN N'HTR' WHEN k.k <= 2740 THEN N'PUMP' WHEN k.k <= 2890 THEN N'TANK'
            ELSE N'VSL' END,
       CASE WHEN k.k <= 900 AND k.k % 45 = 0 THEN 0 ELSE 1 END,
       CASE WHEN k.k <= 2530 THEN 1 ELSE 0 END,
       ((k.k - 1) % 250) + 1
FROM @k AS k;

BEGIN TRY
    BEGIN TRANSACTION;

    /* ---- ref.domain_value ------------------------------------------------ */
    INSERT INTO dev.ref_domain_value (domain, parent_code, code, description, sort_order, is_active, allowed_in_template, source) VALUES
        (N'EQUIPMENT_USER_STATUS', N'', N'AVFS', N'SYN Available for service',   1, 1, 1, N'SYN'),
        (N'EQUIPMENT_USER_STATUS', N'', N'NOPE', N'SYN Not operational',         2, 1, 1, N'SYN'),
        (N'EQUIPMENT_USER_STATUS', N'', N'OPER', N'SYN Operational',             3, 1, 1, N'SYN'),
        (N'EQUIPMENT_USER_STATUS', N'', N'DECM', N'SYN Decommissioned',          4, 1, 1, N'SYN'),
        (N'EQUIPMENT_USER_STATUS', N'', N'INAC', N'SYN Inactive (not settable)', 5, 1, 0, N'SYN'),
        (N'FLOC_USER_STATUS',      N'', N'ACTV', N'SYN Active',                  1, 1, 1, N'SYN'),
        (N'FLOC_USER_STATUS',      N'', N'INAC', N'SYN Inactive',                2, 1, 1, N'SYN'),
        (N'EQUIPMENT_CATEGORY',    N'', N'M',    N'SYN Machines',                1, 1, 1, N'SYN'),
        (N'EQUIPMENT_CATEGORY',    N'', N'P',    N'SYN Production resources',    2, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'HTR',  N'SYN Heater',                 1, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'HTRT', N'SYN Heater treater',         2, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'BLR',  N'SYN Boiler',                 3, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'EHTR', N'SYN Electric heater',        4, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'PUMP', N'SYN Pump',                   5, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'TANK', N'SYN Tank',                   6, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'M', N'VSL',  N'SYN Vessel',                 7, 1, 1, N'SYN'),
        (N'OBJECT_TYPE',           N'P', N'TOOL', N'SYN Tool (other category)',  1, 1, 0, N'SYN'),
        (N'CRITICALITY',           N'', N'A',    N'SYN High',                    1, 1, 1, N'SYN'),
        (N'CRITICALITY',           N'', N'B',    N'SYN Medium',                  2, 1, 1, N'SYN'),
        (N'CRITICALITY',           N'', N'C',    N'SYN Low',                     3, 1, 1, N'SYN'),
        (N'DATUM',                 N'', N'NAD83', N'SYN NAD83',                  1, 1, 1, N'SYN'),
        (N'PLANNING_PLANT',        N'', N'S001', N'SYN plant 1',                 1, 1, 1, N'SYN'),
        (N'PLANNING_PLANT',        N'', N'S002', N'SYN plant 2',                 2, 1, 1, N'SYN'),
        (N'PLANNING_PLANT',        N'', N'S003', N'SYN plant 3',                 3, 1, 1, N'SYN');
    INSERT INTO dev.ref_domain_value (domain, parent_code, code, description, sort_order, is_active, allowed_in_template, source)
    SELECT N'PLANNER_GROUP', p.plant, p.pgrp, N'SYN planner group ' + p.pgrp, p.p, 1, 1, N'SYN' FROM @pc AS p
    UNION ALL
    SELECT N'PROFIT_CENTER', N'', p.code, p.name, p.p, 1, 1, N'SYN' FROM @pc AS p;

    /* ---- ref.class_characteristic_def / _value (class type 002 equipment, 003 FLOC) */
    INSERT INTO dev.ref_class_characteristic_def
        (class_type, class, characteristic, class_description, characteristic_description, char_data_type, char_data_length,
         char_decimal_places, char_uom, valid_to, is_currently_valid, has_value_list) VALUES
        (N'002', N'HEATER',         N'VE_FIRED_OR_UNFIRED', N'SYN Heater',         N'Fired or unfired',     N'CHAR', 10, 0, NULL,    NULL, 1, 1),
        (N'002', N'HEATER',         N'VE_FUEL_TYPE',        N'SYN Heater',         N'Fuel type',            N'CHAR', 10, 0, NULL,    NULL, 1, 1),
        (N'002', N'HEATER_TREATER', N'VE_FIRED_OR_UNFIRED', N'SYN Heater treater', N'Fired or unfired',     N'CHAR', 10, 0, NULL,    NULL, 1, 1),
        (N'002', N'HEATER_TREATER', N'VE_DESIGN_PRESSURE',  N'SYN Heater treater', N'Design pressure',      N'NUM',  10, 2, N'PSIG', NULL, 1, 0),
        (N'002', N'BOILER',         N'VE_FIRED_OR_UNFIRED', N'SYN Boiler',         N'Fired or unfired',     N'CHAR', 10, 0, NULL,    NULL, 1, 1),
        (N'002', N'ELEC_HEATER',    N'EL_RATED_POWER',      N'SYN Electric heater', N'Rated power',         N'NUM',  10, 1, N'KW',   NULL, 1, 0),
        (N'002', N'VESSEL',         N'VE_DESIGN_PRESSURE',  N'SYN Vessel',         N'Design pressure',      N'NUM',  10, 2, N'PSIG', NULL, 1, 0),
        (N'002', N'VESSEL',         N'VE_VOLUME',           N'SYN Vessel',         N'Volume',               N'NUM',  10, 1, N'BBL',  NULL, 1, 0),
        (N'002', N'PUMP',           N'PU_RATED_FLOW',       N'SYN Pump',           N'Rated flow',           N'NUM',  10, 1, N'GPM',  NULL, 1, 0),
        (N'002', N'TANK',           N'TK_CAPACITY',         N'SYN Tank',           N'Capacity',             N'NUM',  10, 0, N'BBL',  NULL, 1, 0),
        (N'003', N'FL_FACILITY',    N'FL_SITE_TYPE',        N'SYN Facility',       N'Site type',            N'CHAR', 10, 0, NULL,    NULL, 1, 1);
    INSERT INTO dev.ref_class_characteristic_value (class_type, class, characteristic, characteristic_value, characteristic_value_description) VALUES
        (N'002', N'HEATER',         N'VE_FIRED_OR_UNFIRED', N'FIRED',   N'Fired'),
        (N'002', N'HEATER',         N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'Unfired'),
        (N'002', N'HEATER_TREATER', N'VE_FIRED_OR_UNFIRED', N'FIRED',   N'Fired'),
        (N'002', N'HEATER_TREATER', N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'Unfired'),
        (N'002', N'BOILER',         N'VE_FIRED_OR_UNFIRED', N'FIRED',   N'Fired'),
        (N'002', N'BOILER',         N'VE_FIRED_OR_UNFIRED', N'UNFIRED', N'Unfired'),
        (N'002', N'HEATER',         N'VE_FUEL_TYPE',        N'GAS',     N'Gas'),
        (N'002', N'HEATER',         N'VE_FUEL_TYPE',        N'OIL',     N'Oil'),
        (N'003', N'FL_FACILITY',    N'FL_SITE_TYPE',        N'PAD',     N'Pad'),
        (N'003', N'FL_FACILITY',    N'FL_SITE_TYPE',        N'BATTERY', N'Battery');

    /* ---- cfg.evolve_field_map (EQUIPMENT_HEADER, FLOC_HEADER) [INFERRED headers] */
    INSERT INTO dev.cfg_evolve_field_map
        (template_name, sheet_name, column_order, template_version, column_header, entity_type, source_table, source_column, is_key, export_rule, is_active) VALUES
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 1,  N'SYN-1', N'SYN Equipment',            N'EQUIPMENT', N'equipment', N'equipment_number',           1, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 2,  N'SYN-1', N'SYN Description',          N'EQUIPMENT', N'equipment', N'equipment_description',      0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 3,  N'SYN-1', N'SYN Manufacturer',         N'EQUIPMENT', N'equipment', N'manufacturer',               0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 4,  N'SYN-1', N'SYN Model number',         N'EQUIPMENT', N'equipment', N'model_number',               0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 5,  N'SYN-1', N'SYN Serial number',        N'EQUIPMENT', N'equipment', N'manufacturer_serial_number', 0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 6,  N'SYN-1', N'SYN Tech ID',              N'EQUIPMENT', N'equipment', N'equipment_tag_number',       0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 7,  N'SYN-1', N'SYN Object type',          N'EQUIPMENT', N'equipment', N'object_type',                0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 8,  N'SYN-1', N'SYN Class type',           N'EQUIPMENT', N'equipment', N'class_type',                 0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 9,  N'SYN-1', N'SYN User status',          N'EQUIPMENT', N'equipment', N'user_status_primary',        0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 10, N'SYN-1', N'SYN Startup date',         N'EQUIPMENT', N'equipment', N'startup_date',               0, N'date_mdy', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 11, N'SYN-1', N'SYN Functional location',  N'EQUIPMENT', N'equipment', N'functional_location',        0, N'direct', 1),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_HEADER', 12, N'SYN-1', N'SYN Part number (unused)', N'EQUIPMENT', N'equipment', N'manufacturer_part_number',   0, N'direct', 0),
        (N'SYN_EVOLVE_EQUIPMENT', N'EQUIPMENT_CHAR',   1,  N'SYN-1', N'SYN Characteristic value', N'EQUIPMENT', N'equipment_characteristic', NULL,           0, N'direct', 1),
        (N'SYN_EVOLVE_FLOC',      N'FLOC_HEADER',      1,  N'SYN-1', N'SYN Functional location',  N'FLOC',      N'floc',      N'functional_location',        1, N'direct', 1),
        (N'SYN_EVOLVE_FLOC',      N'FLOC_HEADER',      2,  N'SYN-1', N'SYN Description',          N'FLOC',      N'floc',      N'functional_location_description', 0, N'direct', 1),
        (N'SYN_EVOLVE_FLOC',      N'FLOC_HEADER',      3,  N'SYN-1', N'SYN User status',          N'FLOC',      N'floc',      N'user_status_primary',        0, N'direct', 1),
        (N'SYN_EVOLVE_FLOC',      N'FLOC_HEADER',      4,  N'SYN-1', N'SYN Latitude',             N'FLOC',      N'floc',      N'latitude',                   0, N'direct', 1),
        (N'SYN_EVOLVE_FLOC',      N'FLOC_HEADER',      5,  N'SYN-1', N'SYN Longitude',            N'FLOC',      N'floc',      N'longitude',                  0, N'direct', 1);

    /* ---- gold.floc: root, profit centres, areas, facilities, slots, Level6 positions */
    INSERT INTO dev.gold_floc
        (atlas_floc_id, functional_location, functional_location_id, parent_atlas_floc_id, functional_location_description,
         parent_functional_location, functional_location_category, category_code, tech_object_type, class_type, hierarchy_depth,
         level1_id, level2_id, level3_id, level4_id, level5_id, level6_id, level7_id, location, latitude, longitude,
         latitude_num, longitude_num, datum, gis_validated, gis_validated_flag, route, criticality, criticality_code, cost_center,
         planning_plant, maintenance_plant, planner_group, planner_group_description, floc_user_status, user_status_primary,
         floc_system_status, is_deleted, is_inactive, divested_date, decommissioned_date, profit_center, profit_center_name,
         changed_date, record_origin, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    /* root */
    SELECT -1, N'SYN', N'SYNID-0', NULL, N'SYN organisation', NULL, N'SYN Organisation', N'O', N'ORG', NULL, 1,
           N'SYN', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
           NULL, NULL, NULL, NULL, N'ACTV', N'ACTV', N'REL', 0, 0, NULL, NULL, NULL, NULL, CAST(N'2026-01-01' AS date),
           N'SAP', N'InSync', @batch, @t0
    UNION ALL
    /* profit centres (Level2) */
    SELECT -(10 + p.p), N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2), N'SYNID-P' + CAST(p.p AS nvarchar(2)), -1,
           N'SYN business unit ' + p.code, N'SYN', N'SYN Business unit', N'B', N'BU', NULL, 2,
           N'SYN', N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2), NULL, NULL, NULL, NULL, NULL,
           NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
           p.plant, p.plant, p.pgrp, N'SYN planner group ' + p.pgrp, N'ACTV', N'ACTV', N'REL', 0, 0, NULL, NULL,
           p.code, p.name, CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM @pc AS p
    UNION ALL
    /* areas (Level3): two per profit centre */
    SELECT -(100 + 10 * p.p + a.a), N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2) + N'-A' + CAST(a.a AS nvarchar(1)),
           N'SYNID-A' + CAST(10 * p.p + a.a AS nvarchar(4)), -(10 + p.p),
           N'SYN field area ' + CAST(a.a AS nvarchar(1)) + N' of ' + p.code, N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2),
           N'SYN Area', N'A', N'AREA', NULL, 3,
           N'SYN', N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2),
           N'SYN-' + RIGHT(N'0' + CAST(p.p AS nvarchar(2)), 2) + N'-A' + CAST(a.a AS nvarchar(1)), NULL, NULL, NULL, NULL,
           NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL,
           p.plant, p.plant, p.pgrp, N'SYN planner group ' + p.pgrp, N'ACTV', N'ACTV', N'REL', 0, 0, NULL, NULL,
           p.code, p.name, CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM @pc AS p CROSS JOIN (VALUES (1), (2)) AS a(a);

    /* facilities (Level4): f = 1..250, profit centre ((f-1) % 11) + 1, area ((f-1) / 11) % 2 + 1 */
    INSERT INTO dev.gold_floc
        (atlas_floc_id, functional_location, functional_location_id, parent_atlas_floc_id, functional_location_description,
         parent_functional_location, functional_location_category, category_code, tech_object_type, class_type, hierarchy_depth,
         level1_id, level2_id, level3_id, level4_id, location, latitude, longitude, latitude_num, longitude_num, datum,
         gis_validated, gis_validated_flag, criticality, criticality_code, cost_center, planning_plant, maintenance_plant,
         planner_group, planner_group_description, floc_user_status, user_status_primary, floc_system_status, is_deleted,
         is_inactive, profit_center, profit_center_name, changed_date, record_origin, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -(1000 + x.f), x.area_fl + N'-F' + RIGHT(N'000' + CAST(x.f AS nvarchar(4)), 4), N'SYNID-F' + CAST(x.f AS nvarchar(4)),
           -(100 + 10 * x.p + x.a), N'SYN FACILITY ' + RIGHT(N'000' + CAST(x.f AS nvarchar(4)), 4), x.area_fl,
           N'SYN Facility', N'F', N'FACILITY', N'FACILITY', 4,
           N'SYN', x.pc_fl, x.area_fl, x.area_fl + N'-F' + RIGHT(N'000' + CAST(x.f AS nvarchar(4)), 4),
           N'SYN-LOC', CONVERT(nvarchar(30), CAST(31.0 + x.f / 1000.0 AS decimal(9,6))), CONVERT(nvarchar(30), CAST(-102.0 - x.f / 1000.0 AS decimal(9,6))),
           CAST(31.0 + x.f / 1000.0 AS decimal(9,6)), CAST(-102.0 - x.f / 1000.0 AS decimal(9,6)), N'NAD83',
           N'Y', 1, N'SYN Medium', N'B', 99000000 + x.p, pc.plant, pc.plant, pc.pgrp, N'SYN planner group ' + pc.pgrp,
           N'ACTV', N'ACTV', N'REL', 0, 0, pc.code, pc.name, CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM (SELECT k.k AS f, ((k.k - 1) % 11) + 1 AS p, (((k.k - 1) / 11) % 2) + 1 AS a,
                 N'SYN-' + RIGHT(N'0' + CAST(((k.k - 1) % 11) + 1 AS nvarchar(2)), 2) AS pc_fl,
                 N'SYN-' + RIGHT(N'0' + CAST(((k.k - 1) % 11) + 1 AS nvarchar(2)), 2) + N'-A' + CAST((((k.k - 1) / 11) % 2) + 1 AS nvarchar(1)) AS area_fl
          FROM @k AS k WHERE k.k <= 250) AS x
    JOIN @pc AS pc ON pc.p = x.p;

    /* equipment slots (Level5): one per equipment n, under facility f */
    INSERT INTO dev.gold_floc
        (atlas_floc_id, functional_location, functional_location_id, parent_atlas_floc_id, functional_location_description,
         parent_functional_location, functional_location_category, category_code, tech_object_type, class_type, hierarchy_depth,
         level1_id, level2_id, level3_id, level4_id, level5_id, criticality, criticality_code, cost_center, planning_plant,
         maintenance_plant, planner_group, planner_group_description, floc_user_status, user_status_primary, floc_system_status,
         is_deleted, is_inactive, profit_center, profit_center_name, changed_date, record_origin, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -(10000 + e.n), fac.functional_location + N'-S' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4), NULL, fac.atlas_floc_id,
           N'SYN SLOT ' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4), fac.functional_location,
           N'SYN Equipment position', N'S', N'SLOT', NULL, 5,
           fac.level1_id, fac.level2_id, fac.level3_id, fac.level4_id, fac.functional_location + N'-S' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4),
           fac.criticality, fac.criticality_code, fac.cost_center, fac.planning_plant, fac.maintenance_plant, fac.planner_group,
           fac.planner_group_description, N'ACTV', N'ACTV', N'REL', 0, 0, fac.profit_center, fac.profit_center_name,
           CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM @eq AS e
    JOIN dev.gold_floc AS fac ON fac.atlas_floc_id = -(1000 + e.f);

    /* Level6 positions for n 2531..2540 (excluded from the population: "Level6 empty", handoff 7.4) */
    INSERT INTO dev.gold_floc
        (atlas_floc_id, functional_location, functional_location_id, parent_atlas_floc_id, functional_location_description,
         parent_functional_location, functional_location_category, category_code, tech_object_type, class_type, hierarchy_depth,
         level1_id, level2_id, level3_id, level4_id, level5_id, level6_id, criticality, criticality_code, cost_center, planning_plant,
         maintenance_plant, planner_group, planner_group_description, floc_user_status, user_status_primary, floc_system_status,
         is_deleted, is_inactive, profit_center, profit_center_name, changed_date, record_origin, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -(20000 + e.n), slot.functional_location + N'-P1', NULL, slot.atlas_floc_id,
           N'SYN POSITION ' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4), slot.functional_location,
           N'SYN Sub-position', N'S', N'POS', NULL, 6,
           slot.level1_id, slot.level2_id, slot.level3_id, slot.level4_id, slot.level5_id, slot.functional_location + N'-P1',
           slot.criticality, slot.criticality_code, slot.cost_center, slot.planning_plant, slot.maintenance_plant, slot.planner_group,
           slot.planner_group_description, N'ACTV', N'ACTV', N'REL', 0, 0, slot.profit_center, slot.profit_center_name,
           CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM @eq AS e
    JOIN dev.gold_floc AS slot ON slot.atlas_floc_id = -(10000 + e.n)
    WHERE e.n BETWEEN 2531 AND 2540;

    /* FLOC classes and characteristics: facilities only */
    INSERT INTO dev.gold_floc_class (atlas_floc_id, class_seq, floc_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT fl.atlas_floc_id, 1, N'FL_FACILITY', N'X', N'0001', N'InSync', @batch, @t0 FROM dev.gold_floc AS fl WHERE fl.hierarchy_depth = 4;
    INSERT INTO dev.gold_floc_characteristic
        (atlas_floc_id, floc_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT fl.atlas_floc_id, N'FL_FACILITY', N'FL_SITE_TYPE', 1, v.val, v.val, N'InSync', @batch, @t0
    FROM dev.gold_floc AS fl
    CROSS APPLY (SELECT CASE WHEN fl.atlas_floc_id % 3 = 0 THEN N'BATTERY' ELSE N'PAD' END AS val) AS v
    WHERE fl.hierarchy_depth = 4;

    /* ---- gold.equipment ---------------------------------------------------- */
    INSERT INTO dev.gold_equipment
        (atlas_equipment_id, equipment_number, atlas_floc_id, equipment_description, equipment_category, category_code, object_type,
         class_type, functional_location, startup_date, acquisition_date, divested_date, decommissioned_date, manufacturer,
         model_number, manufacturer_serial_number, manufacturer_part_number, construct_year, construct_month, criticality,
         criticality_code, cost_center, planning_plant, maintenance_plant, planner_group, planner_group_description,
         failure_catalog, equipment_tag_number, equipment_user_status, user_status_primary, equipment_system_status, is_deleted,
         is_inactive, profit_center, profit_center_name, changed_date, record_origin, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -e.n, 990000000000 + e.n, loc.atlas_floc_id,
           N'SYN ' + e.class_type + N' ' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4), N'SYN Machines', N'M', e.object_type,
           e.class_type, loc.functional_location, DATEADD(day, e.n, CAST(N'2010-01-01' AS date)), NULL, NULL, NULL,
           CASE e.n % 3 WHEN 0 THEN N'SYN MFR A' WHEN 1 THEN N'SYN MFR B' ELSE N'SYN MFR C' END,
           N'SYN-MODEL-' + CAST((e.n % 5) + 1 AS nvarchar(2)),
           CASE WHEN e.n % 400 = 3 AND e.n BETWEEN 403 AND 2003 THEN N'SYN-SN-DUP-' + CAST(e.n / 400 AS nvarchar(2))
                WHEN e.n % 400 = 203 AND e.n BETWEEN 603 AND 2203 THEN N'SYN-SN-DUP-' + CAST((e.n - 200) / 400 AS nvarchar(2))
                ELSE N'SYN-SN-' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4) END,
           NULL, CAST(2000 + (e.n % 20) AS smallint), CAST((e.n % 12) + 1 AS tinyint), N'SYN Medium', N'B',
           loc.cost_center, loc.planning_plant, loc.maintenance_plant, loc.planner_group, loc.planner_group_description, NULL,
           CASE WHEN e.n <= 2540 AND e.n % 127 = 0 THEN NULL ELSE N'SYN-TAG-' + RIGHT(N'000' + CAST(e.n AS nvarchar(4)), 4) END,
           CASE WHEN e.n % 17 = 0 THEN N'AVFS' ELSE N'OPER' END, CASE WHEN e.n % 17 = 0 THEN N'AVFS' ELSE N'OPER' END, N'INST',
           0, 0, loc.profit_center, loc.profit_center_name, CAST(N'2026-01-01' AS date), N'SAP', N'InSync', @batch, @t0
    FROM @eq AS e
    JOIN dev.gold_floc AS loc ON loc.atlas_floc_id = CASE WHEN e.n BETWEEN 2531 AND 2540 THEN -(20000 + e.n) ELSE -(10000 + e.n) END;

    /* classes: primary class seq 1 (std X); multi-class treaters (n % 10 = 0, n <= 900) also VESSEL seq 2 */
    INSERT INTO dev.gold_equipment_class (atlas_equipment_id, class_seq, equip_class, std_class_ind, class_item_no, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -e.n, 1, e.class, N'X', N'0001', N'InSync', @batch, @t0 FROM @eq AS e
    UNION ALL
    SELECT -e.n, 2, N'VESSEL', NULL, N'0002', N'InSync', @batch, @t0 FROM @eq AS e WHERE e.n <= 900 AND e.n % 10 = 0;

    /* characteristics */
    INSERT INTO dev.gold_equipment_characteristic
        (atlas_equipment_id, equip_class, characteristic, value_seq, characteristic_value, value_normalized, sap_sync_status, _sap_batch_id, _rebuilt_at_utc)
    SELECT -e.n, e.class, N'VE_FIRED_OR_UNFIRED', 1, v.val, v.val, N'InSync', @batch, @t0
    FROM @eq AS e CROSS APPLY (SELECT CASE WHEN e.fired = 1 THEN N'FIRED' ELSE N'UNFIRED' END AS val) AS v
    WHERE e.class IN (N'HEATER', N'HEATER_TREATER', N'BOILER')
    UNION ALL
    SELECT -e.n, N'HEATER', N'VE_FUEL_TYPE', 1, N'GAS', N'GAS', N'InSync', @batch, @t0 FROM @eq AS e WHERE e.class = N'HEATER'
    UNION ALL
    SELECT -e.n, N'HEATER_TREATER', N'VE_DESIGN_PRESSURE', 1, v.val, v.val, N'InSync', @batch, @t0
    FROM @eq AS e CROSS APPLY (SELECT CAST(CAST(50 + (e.n % 10) * 25 AS decimal(10,2)) AS nvarchar(70)) AS val) AS v
    WHERE e.n <= 900 AND e.n % 10 = 0
    UNION ALL
    SELECT -e.n, N'ELEC_HEATER', N'EL_RATED_POWER', 1, v.val, v.val, N'InSync', @batch, @t0
    FROM @eq AS e CROSS APPLY (SELECT CAST(CAST(10 + (e.n % 8) * 5 AS decimal(10,1)) AS nvarchar(70)) AS val) AS v
    WHERE e.class = N'ELEC_HEATER'
    UNION ALL
    SELECT -e.n, N'PUMP', N'PU_RATED_FLOW', 1, v.val, v.val, N'InSync', @batch, @t0
    FROM @eq AS e CROSS APPLY (SELECT CAST(CAST(100 + (e.n % 9) * 10 AS decimal(10,1)) AS nvarchar(70)) AS val) AS v
    WHERE e.class = N'PUMP'
    UNION ALL
    /* HEAT_DUTY: ATLAS-only (no SAP definition), stored under the primary class; missing on n = 50, 100, 150, 200 */
    SELECT -e.n, e.class, N'HEAT_DUTY', 1, v.val, v.val, N'AtlasOnly', NULL, @t0
    FROM @eq AS e CROSS APPLY (SELECT CAST(CAST(1 + (e.n % 40) * 0.25 AS decimal(10,2)) AS nvarchar(70)) AS val) AS v
    WHERE e.n <= 200 AND e.n % 50 <> 0;

    /* ---- gold.population_member (POV_HEATER) ------------------------------- */
    INSERT INTO dev.gold_population_member (population_code, entity_type, atlas_entity_id, subgroup, definition_version, _rebuilt_at_utc)
    SELECT N'POV_HEATER', N'EQUIPMENT', -e.n, e.subgroup, 1, @t0 FROM @eq AS e WHERE e.in_population = 1;

    /* ---- planted defects ---------------------------------------------------- */
    INSERT INTO dev.mirror_defect (atlas_equipment_id, defect_code, note)
    SELECT -e.n, N'UNFIRED_TREATER', N'heater treater with VE_FIRED_OR_UNFIRED = UNFIRED' FROM @eq AS e WHERE e.n <= 900 AND e.n % 45 = 0
    UNION ALL
    SELECT -e.n, N'MISSING_TAG', N'no Tech ID (equipment_tag_number)' FROM @eq AS e WHERE e.n <= 2540 AND e.n % 127 = 0
    UNION ALL
    SELECT -e.n, N'DUPLICATE_SERIAL', N'serial shared with one other heater' FROM @eq AS e
    WHERE (e.n % 400 = 3 AND e.n BETWEEN 403 AND 2003) OR (e.n % 400 = 203 AND e.n BETWEEN 603 AND 2203)
    UNION ALL
    SELECT -e.n, N'MISSING_HEAT_DUTY', N'no HEAT_DUTY value' FROM @eq AS e WHERE e.n IN (50, 100, 150, 200)
    UNION ALL
    SELECT -1601, N'CLASS_MISMATCH', N'fired separator classed BOILER' UNION ALL
    SELECT -1602, N'CLASS_MISMATCH', N'fired separator classed BOILER' UNION ALL
    SELECT -2001, N'CLASS_MISMATCH', N'boiler with class type LINE HEATER' UNION ALL
    SELECT -2002, N'CLASS_MISMATCH', N'boiler with class type LINE HEATER';

    /* ---- rules: three published rules, one DETECT run, 50 results ---------- */
    INSERT INTO dev.rules_business_rule
        (rule_id, rule_version, rule_name, description, entity_type, severity, request_mode, query_text, query_hash, status,
         tested_hash, test_row_count, tested_by, tested_at_utc, effective_from_utc, effective_to_utc, owner_group, resolution_group,
         change_reason, created_by, created_at_utc, updated_by, updated_at_utc, published_by, published_at_utc)
    SELECT r.rule_id, 1, r.rule_name, r.descr, N'EQUIPMENT', r.severity, r.request_mode, r.query_text,
           CONVERT(char(64), HASHBYTES('SHA2_256', r.query_text), 2), N'PUBLISHED',
           CONVERT(char(64), HASHBYTES('SHA2_256', r.query_text), 2), r.cnt, N'system:mirror-seed', @t0, @t0, NULL,
           N'SAPBusinessSupport', N'SAPBusinessSupport', N'SYN seed rule', N'system:mirror-seed', @t0, N'system:mirror-seed', @t0,
           N'system:mirror-seed', @t0
    FROM (VALUES
        (N'SYN_HTRT_FIRED', N'SYN Heater treaters must be fired', N'A heater treater marked UNFIRED should be FIRED (synthetic rule).',
         N'ERROR', N'CREATE_REQUEST', 20,
         CAST(N'SELECT N''EQUIPMENT'' AS entity_type, c.atlas_equipment_id AS atlas_entity_id, N''equipment_characteristic'' AS target_table, NULL AS column_name, c.characteristic AS characteristic_name, c.characteristic_value AS current_value, N''FIRED'' AS proposed_value, N''Heater treater marked UNFIRED'' AS violation_description FROM {EQUIPMENT_CHAR} AS c WHERE c.equip_class = N''HEATER_TREATER'' AND c.characteristic = N''VE_FIRED_OR_UNFIRED'' AND c.value_normalized = N''UNFIRED''' AS nvarchar(max))),
        (N'SYN_MISSING_TAG', N'SYN Tech ID is required', N'Every equipment needs a Tech ID; the value must come from the field (synthetic rule).',
         N'WARN', N'CREATE_REQUEST', 20,
         CAST(N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''equipment_tag_number'' AS column_name, NULL AS characteristic_name, e.equipment_tag_number AS current_value, NULL AS proposed_value, N''No Tech ID'' AS violation_description FROM {EQUIPMENT} AS e WHERE e.equipment_tag_number IS NULL' AS nvarchar(max))),
        (N'SYN_DUP_SERIAL', N'SYN Duplicate serial number', N'Two heaters share one serial number (synthetic rule, report only).',
         N'WARN', N'REPORT_ONLY', 10,
         CAST(N'SELECT N''EQUIPMENT'' AS entity_type, e.atlas_equipment_id AS atlas_entity_id, N''equipment'' AS target_table, N''manufacturer_serial_number'' AS column_name, NULL AS characteristic_name, e.manufacturer_serial_number AS current_value, NULL AS proposed_value, N''Serial number used by another heater'' AS violation_description FROM {EQUIPMENT} AS e WHERE e.manufacturer_serial_number IN (SELECT manufacturer_serial_number FROM {EQUIPMENT} GROUP BY manufacturer_serial_number HAVING COUNT(*) > 1)' AS nvarchar(max)))
    ) AS r(rule_id, rule_name, descr, severity, request_mode, cnt, query_text);

    INSERT INTO dev.rules_business_rule_class (rule_id, rule_version, entity_type, class_code) VALUES
        (N'SYN_HTRT_FIRED', 1, N'EQUIPMENT', N'HEATER_TREATER'),
        (N'SYN_MISSING_TAG', 1, N'EQUIPMENT', N'*'),
        (N'SYN_DUP_SERIAL', 1, N'EQUIPMENT', N'*');

    INSERT INTO dev.rules_rule_run (run_id, rule_id, rule_version, mode, trigger_source, build_run_id, started_by, started_at_utc, completed_at_utc, status, row_count, duration_ms, error_message) VALUES
        (-1, N'SYN_HTRT_FIRED',  1, N'DETECT', N'NIGHTLY', NULL, N'system:mirror-seed', DATEADD(minute, 10, @t0), DATEADD(minute, 11, @t0), N'SUCCEEDED', 20, 850, NULL),
        (-1, N'SYN_MISSING_TAG', 1, N'DETECT', N'NIGHTLY', NULL, N'system:mirror-seed', DATEADD(minute, 10, @t0), DATEADD(minute, 11, @t0), N'SUCCEEDED', 20, 640, NULL),
        (-1, N'SYN_DUP_SERIAL',  1, N'DETECT', N'NIGHTLY', NULL, N'system:mirror-seed', DATEADD(minute, 10, @t0), DATEADD(minute, 11, @t0), N'SUCCEEDED', 10, 910, NULL);

    INSERT INTO dev.rules_rule_result
        (result_id, run_id, rule_id, rule_version, entity_type, atlas_entity_id, target_table, column_name, characteristic_name,
         current_value, proposed_value, violation_description, severity, request_mode, profit_center_name, class_code, class_type,
         functional_location, result_hash, detected_at_utc, note, evidence_json, class_name, change_action)
    SELECT -ROW_NUMBER() OVER (ORDER BY x.rule_order, x.atlas_entity_id DESC), -1, x.rule_id, 1, N'EQUIPMENT', x.atlas_entity_id,
           x.target_table, x.column_name, x.characteristic_name, x.current_value, x.proposed_value, x.descr, x.severity,
           x.request_mode, eq.profit_center_name, x.class_code, eq.class_type, eq.functional_location,
           CONVERT(char(64), HASHBYTES('SHA2_256', CONCAT(x.rule_id, N'|EQUIPMENT|', x.atlas_entity_id, N'|', x.target_table, N'|',
                   x.column_name, N'|', x.characteristic_name, N'|', x.current_value, N'|', x.proposed_value)), 2),
           DATEADD(minute, 11, @t0), x.note, NULL, x.class_name, N'SET'
    FROM (
        SELECT 1 AS rule_order, N'SYN_HTRT_FIRED' AS rule_id, ch.atlas_equipment_id AS atlas_entity_id, N'equipment_characteristic' AS target_table,
               CAST(NULL AS nvarchar(128)) AS column_name, ch.characteristic AS characteristic_name, ch.characteristic_value AS current_value,
               N'FIRED' AS proposed_value, N'Heater treater marked UNFIRED' AS descr, N'ERROR' AS severity, N'CREATE_REQUEST' AS request_mode,
               ch.equip_class AS class_code, ch.equip_class AS class_name, N'SYN rule result' AS note
        FROM dev.gold_equipment_characteristic AS ch
        WHERE ch.equip_class = N'HEATER_TREATER' AND ch.characteristic = N'VE_FIRED_OR_UNFIRED' AND ch.value_normalized = N'UNFIRED'
        UNION ALL
        SELECT 2, N'SYN_MISSING_TAG', e.atlas_equipment_id, N'equipment', N'equipment_tag_number', NULL, NULL, NULL,
               N'No Tech ID', N'WARN', N'CREATE_REQUEST', NULL, NULL, N'SYN rule result: value must come from the field'
        FROM dev.gold_equipment AS e WHERE e.equipment_tag_number IS NULL
        UNION ALL
        SELECT 3, N'SYN_DUP_SERIAL', e.atlas_equipment_id, N'equipment', N'manufacturer_serial_number', NULL, e.manufacturer_serial_number,
               NULL, N'Serial number used by another heater', N'WARN', N'REPORT_ONLY', NULL, NULL, NULL
        FROM dev.gold_equipment AS e
        WHERE e.manufacturer_serial_number IN (SELECT d.manufacturer_serial_number FROM dev.gold_equipment AS d GROUP BY d.manufacturer_serial_number HAVING COUNT(*) > 1)
    ) AS x
    JOIN dev.gold_equipment AS eq ON eq.atlas_equipment_id = x.atlas_entity_id;

    /* ---- evolve: one sample batch with three lines (labelled "sample" on S-11 until G4) */
    INSERT INTO dev.evolve_export_batch
        (batch_id, template_name, template_version, generated_at_utc, generated_by, file_path, status, line_count, winshuttle_run_at_utc, records_uploaded, error_count) VALUES
        (-1, N'SYN_EVOLVE_EQUIPMENT', N'SYN-1', DATEADD(hour, 1, @t0), N'system:mirror-seed', N'Files/evolve/SYN-sample-batch.xlsx', N'PROCESSED', 3, DATEADD(hour, 3, @t0), 2, 1);
    INSERT INTO dev.evolve_export_line
        (batch_id, line_id, sheet_name, excel_row, entity_type, atlas_entity_id, sap_key, column_name, class_name, characteristic,
         exported_value, change_request_id, winshuttle_result, validate_log, line_status) VALUES
        (-1, 1, N'EQUIPMENT_HEADER', 2, N'EQUIPMENT', -1, N'990000000001', N'manufacturer', NULL, NULL, N'SYN MFR D', -1, N'SYN posted', NULL, N'POSTED'),
        (-1, 2, N'EQUIPMENT_CHAR',   2, N'EQUIPMENT', -45, N'990000000045', NULL, N'HEATER_TREATER', N'VE_FIRED_OR_UNFIRED', N'FIRED', -2, N'SYN posted', NULL, N'POSTED'),
        (-1, 3, N'EQUIPMENT_HEADER', 3, N'EQUIPMENT', -2, N'990000000002', N'equipment_tag_number', NULL, NULL, N'SYN-TAG-NEW', -3, N'SYN error', N'SYN: value rejected by the validate step', N'REJECTED');

    COMMIT TRANSACTION;

    DECLARE @c_eq int, @c_floc int, @c_pop int, @c_char int, @c_res int, @c_def int;
    SELECT @c_eq = COUNT(*) FROM dev.gold_equipment;
    SELECT @c_floc = COUNT(*) FROM dev.gold_floc;
    SELECT @c_pop = COUNT(*) FROM dev.gold_population_member WHERE population_code = N'POV_HEATER';
    SELECT @c_char = COUNT(*) FROM dev.gold_equipment_characteristic;
    SELECT @c_res = COUNT(*) FROM dev.rules_rule_result;
    SELECT @c_def = COUNT(*) FROM dev.mirror_defect;
    PRINT 'OK  de_mirror_seed loaded: ' + CAST(@c_eq AS varchar(12)) + ' equipment, ' + CAST(@c_floc AS varchar(12)) + ' FLOCs, '
        + CAST(@c_pop AS varchar(12)) + ' POV heaters, ' + CAST(@c_char AS varchar(12)) + ' characteristic values, '
        + CAST(@c_res AS varchar(12)) + ' rule results, ' + CAST(@c_def AS varchar(12)) + ' planted defects';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT 'FAIL de_mirror_seed error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ' at line ' + CAST(ERROR_LINE() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Nothing was loaded.';
END CATCH;
