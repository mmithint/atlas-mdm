#!/usr/bin/env python3
"""Generate the dev mirror of the data engineer's tables (MIG-1, FINAL_PLAN_2.0/04).

One transcription of the handoff section 8 (`FINAL PLAN/ATLAS_Gold_Design_and_App_Handoff_v0.1.md`), held in
SPEC below, writes four things so that they can never disagree:

  db/dev/mirror/de_mirror_ddl.sql   one dev.<schema>_<table> per mirrored source (09 section 9.1), plus dev.mirror_defect
  db/views/l1/vw_<schema>_<table>.sql   the 20 first-level views (plain column copies, 03 section 3.1)
  db/tests/t_dev_mirror.sql         the mirror against this transcription (before G1) or against the real tables (G1)
  db/tests/t_view_layer.sql         every first-level view against its source table

  python tools/gen_mirror.py          write the files
  python tools/gen_mirror.py --check  exit 1 when a file is out of date

How the handoff was read (it is provisional, section 8.0 "Lengths are provisional"; MIG-5 corrects against the real DDL):
  - "all sap.equipment business columns" / "all sap.floc business columns" = every column of the sap table in its order,
    without the sap key (already listed) and without the _row_hash/_source_loaded_at_utc/_batch_id columns.
  - Columns the handoff marks NULL are nullable. In a table that marks some columns NULL, the unmarked ones are NOT NULL.
    In a table with no NULL marks: keys, flags, modes, statuses, versions and times are NOT NULL; descriptive and
    SAP business columns are NULL (SAP leaves them empty). [INFERRED: transcription rule, Claude, 23 Nov]
  - IDENTITY only on gold.sync_event and gold.build_run (the stand-in writes them); the mirror seed gives every other
    id explicitly. A CHECK (< 0) on every ATLAS id column: synthetic ids are negative (03 section 7 rule 3).
  - rules.rule_result carries the four columns of decision D-48 (note, evidence_json, class_name, change_action),
    asked of the data engineer and not yet in the handoff.
Standard library only.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

N, NN = True, False  # nullable / not nullable


def c(name: str, typ: str, null: bool = N) -> tuple[str, str, bool]:
    return (name, typ, null)


# ---- sap business columns reused by gold (handoff 8.1) -------------------------------------------------------------
SAP_EQUIPMENT_BUSINESS = [
    c("equipment_description", "nvarchar(40)"), c("equipment_category", "nvarchar(40)"), c("category_code", "nvarchar(1)"),
    c("object_type", "nvarchar(10)"), c("class_type", "nvarchar(30)"), c("functional_location", "nvarchar(40)"),
    c("startup_date", "date"), c("acquisition_date", "date"), c("divested_date", "date"), c("decommissioned_date", "date"),
    c("manufacturer", "nvarchar(30)"), c("model_number", "nvarchar(20)"), c("manufacturer_serial_number", "nvarchar(30)"),
    c("manufacturer_part_number", "nvarchar(30)"), c("construct_year", "smallint"), c("construct_month", "tinyint"),
    c("criticality", "nvarchar(30)"), c("criticality_code", "nvarchar(1)"), c("cost_center", "bigint"),
    c("planning_plant", "nvarchar(4)"), c("maintenance_plant", "nvarchar(4)"), c("planner_group", "nvarchar(3)"),
    c("planner_group_description", "nvarchar(40)"), c("failure_catalog", "nvarchar(9)"), c("equipment_tag_number", "nvarchar(25)"),
    c("equipment_user_status", "nvarchar(40)"), c("user_status_primary", "nvarchar(4)"), c("equipment_system_status", "nvarchar(40)"),
    c("is_deleted", "bit"), c("is_inactive", "bit"), c("profit_center", "nvarchar(10)"), c("profit_center_name", "nvarchar(40)"),
    c("changed_date", "date"),
]
SAP_FLOC_BUSINESS = [  # without functional_location (key) and functional_location_id (listed by gold.floc itself)
    c("functional_location_description", "nvarchar(40)"), c("parent_functional_location", "nvarchar(40)"),
    c("functional_location_category", "nvarchar(40)"), c("category_code", "nvarchar(1)"), c("tech_object_type", "nvarchar(10)"),
    c("class_type", "nvarchar(30)"), c("hierarchy_depth", "tinyint"),
    *[c(f"level{i}_id", "nvarchar(40)") for i in range(1, 8)],
    c("location", "nvarchar(10)"), c("latitude", "nvarchar(30)"), c("longitude", "nvarchar(30)"),
    c("latitude_num", "decimal(9,6)"), c("longitude_num", "decimal(9,6)"), c("datum", "nvarchar(30)"),
    c("gis_validated", "nvarchar(10)"), c("gis_validated_flag", "bit"), c("route", "nvarchar(40)"),
    c("criticality", "nvarchar(30)"), c("criticality_code", "nvarchar(1)"), c("cost_center", "bigint"),
    c("planning_plant", "nvarchar(4)"), c("maintenance_plant", "nvarchar(4)"), c("planner_group", "nvarchar(3)"),
    c("planner_group_description", "nvarchar(40)"),
    c("floc_user_status", "nvarchar(40)"), c("user_status_primary", "nvarchar(4)"), c("floc_system_status", "nvarchar(40)"),
    c("is_deleted", "bit"), c("is_inactive", "bit"), c("divested_date", "date"), c("decommissioned_date", "date"),
    c("profit_center", "nvarchar(10)"), c("profit_center_name", "nvarchar(40)"), c("changed_date", "date"),
]
GOLD_ROW_TAIL = [c("sap_sync_status", "nvarchar(12)", NN), c("_sap_batch_id", "int"), c("_rebuilt_at_utc", "datetime2(3)", NN)]

# table -> (columns, primary key, identity column or None, handoff reference)
SPEC: dict[str, tuple[list, list[str], str | None, str]] = {
    "gold.equipment": ([
        c("atlas_equipment_id", "int", NN), c("equipment_number", "bigint"), c("atlas_floc_id", "int"),
        *SAP_EQUIPMENT_BUSINESS,
        c("record_origin", "nvarchar(10)", NN), *GOLD_ROW_TAIL,
    ], ["atlas_equipment_id"], None, "8.3"),
    "gold.equipment_class": ([
        c("atlas_equipment_id", "int", NN), c("class_seq", "tinyint", NN), c("equip_class", "nvarchar(20)"),
        c("std_class_ind", "nvarchar(1)"), c("class_item_no", "nvarchar(10)"), *GOLD_ROW_TAIL,
    ], ["atlas_equipment_id", "class_seq"], None, "8.3"),
    "gold.equipment_characteristic": ([
        c("atlas_equipment_id", "int", NN), c("equip_class", "nvarchar(20)", NN), c("characteristic", "nvarchar(30)", NN),
        c("value_seq", "tinyint", NN), c("characteristic_value", "nvarchar(70)"), c("value_normalized", "nvarchar(70)"),
        *GOLD_ROW_TAIL,
    ], ["atlas_equipment_id", "equip_class", "characteristic", "value_seq"], None, "8.3"),
    "gold.floc": ([
        c("atlas_floc_id", "int", NN), c("functional_location", "nvarchar(40)", NN), c("functional_location_id", "nvarchar(20)"),
        c("parent_atlas_floc_id", "int"), *SAP_FLOC_BUSINESS,
        c("record_origin", "nvarchar(10)", NN), *GOLD_ROW_TAIL,
    ], ["atlas_floc_id"], None, "8.3"),
    "gold.floc_class": ([
        c("atlas_floc_id", "int", NN), c("class_seq", "tinyint", NN), c("floc_class", "nvarchar(20)"),
        c("std_class_ind", "nvarchar(1)"), c("class_item_no", "nvarchar(10)"), *GOLD_ROW_TAIL,
    ], ["atlas_floc_id", "class_seq"], None, "8.3"),
    "gold.floc_characteristic": ([
        c("atlas_floc_id", "int", NN), c("floc_class", "nvarchar(20)", NN), c("characteristic", "nvarchar(30)", NN),
        c("value_seq", "tinyint", NN), c("characteristic_value", "nvarchar(70)"), c("value_normalized", "nvarchar(70)"),
        *GOLD_ROW_TAIL,
    ], ["atlas_floc_id", "floc_class", "characteristic", "value_seq"], None, "8.3"),
    "gold.population_member": ([
        c("population_code", "nvarchar(30)", NN), c("entity_type", "nvarchar(10)", NN), c("atlas_entity_id", "int", NN),
        c("subgroup", "nvarchar(30)"), c("definition_version", "int", NN), c("_rebuilt_at_utc", "datetime2(3)", NN),
    ], ["population_code", "entity_type", "atlas_entity_id"], None, "8.3"),
    "gold.applied_change": ([
        c("change_request_id", "bigint", NN), c("entity_type", "nvarchar(10)", NN), c("atlas_entity_id", "int", NN),
        c("target_table", "nvarchar(64)", NN), c("column_name", "nvarchar(128)"), c("class_name", "nvarchar(20)"),
        c("characteristic_name", "nvarchar(30)"), c("change_action", "nvarchar(10)", NN),
        c("requested_old_value", "nvarchar(400)"), c("approved_value", "nvarchar(400)"),
        c("sap_value_at_apply", "nvarchar(400)"), c("sap_value_current", "nvarchar(400)"),
        c("sync_status", "nvarchar(12)", NN), c("approved_at_utc", "datetime2(3)", NN), c("applied_at_utc", "datetime2(3)"),
        c("submitted_at_utc", "datetime2(3)"), c("closed_at_utc", "datetime2(3)"), c("export_batch_id", "int"),
        c("superseded_by_request_id", "bigint"), c("message", "nvarchar(400)"),
    ], ["change_request_id"], None, "8.3"),
    "gold.sync_event": ([
        c("event_id", "bigint", NN), c("event_type", "nvarchar(24)", NN), c("change_request_id", "bigint"),
        c("entity_type", "nvarchar(10)", NN), c("atlas_entity_id", "int", NN), c("target_table", "nvarchar(64)", NN),
        c("column_name", "nvarchar(128)"), c("class_name", "nvarchar(20)"), c("characteristic_name", "nvarchar(30)"),
        c("old_value", "nvarchar(400)"), c("new_value", "nvarchar(400)"), c("sap_batch_id", "int"),
        c("export_batch_id", "int"), c("build_run_id", "int", NN), c("occurred_at_utc", "datetime2(3)", NN),
        c("message", "nvarchar(400)"),
    ], ["event_id"], "event_id", "8.3"),
    "gold.build_run": ([
        c("build_run_id", "int", NN), c("mode", "nvarchar(10)", NN), c("sap_batch_id", "int"), c("change_request_id", "bigint"),
        c("started_by", "nvarchar(256)", NN), c("started_at_utc", "datetime2(3)", NN), c("completed_at_utc", "datetime2(3)"),
        c("status", "nvarchar(12)", NN), c("entities_inserted", "int", NN), c("entities_updated", "int", NN),
        c("changes_applied", "int", NN), c("changes_stale", "int", NN), c("changes_posted", "int", NN),
        c("changes_mismatch", "int", NN), c("population_rows", "int", NN), c("error_message", "nvarchar(2000)"),
    ], ["build_run_id"], "build_run_id", "8.3"),
    "ref.class_characteristic_def": ([
        c("class_type", "nvarchar(3)", NN), c("class", "nvarchar(20)", NN), c("characteristic", "nvarchar(30)", NN),
        c("class_description", "nvarchar(40)"), c("characteristic_description", "nvarchar(40)"),
        c("char_data_type", "nvarchar(4)", NN), c("char_data_length", "smallint"), c("char_decimal_places", "tinyint"),
        c("char_uom", "nvarchar(6)"), c("valid_to", "date"), c("is_currently_valid", "bit", NN), c("has_value_list", "bit", NN),
    ], ["class_type", "class", "characteristic"], None, "8.2"),
    "ref.class_characteristic_value": ([
        c("class_type", "nvarchar(3)", NN), c("class", "nvarchar(20)", NN), c("characteristic", "nvarchar(30)", NN),
        c("characteristic_value", "nvarchar(70)", NN), c("characteristic_value_description", "nvarchar(70)"),
    ], ["class_type", "class", "characteristic", "characteristic_value"], None, "8.2"),
    "ref.domain_value": ([
        c("domain", "nvarchar(40)", NN), c("parent_code", "nvarchar(40)", NN), c("code", "nvarchar(40)", NN),
        c("description", "nvarchar(100)"), c("sort_order", "smallint"), c("is_active", "bit", NN),
        c("allowed_in_template", "bit", NN), c("source", "nvarchar(40)"),
    ], ["domain", "parent_code", "code"], None, "8.2"),
    "cfg.evolve_field_map": ([
        c("template_name", "nvarchar(60)", NN), c("sheet_name", "nvarchar(40)", NN), c("column_order", "smallint", NN),
        c("template_version", "nvarchar(20)", NN), c("column_header", "nvarchar(100)", NN), c("entity_type", "nvarchar(10)", NN),
        c("source_table", "nvarchar(64)", NN), c("source_column", "nvarchar(128)"), c("is_key", "bit", NN),
        c("export_rule", "nvarchar(10)", NN), c("is_active", "bit", NN),
    ], ["template_name", "sheet_name", "column_order"], None, "8.6"),
    "rules.business_rule": ([
        c("rule_id", "nvarchar(64)", NN), c("rule_version", "int", NN), c("rule_name", "nvarchar(200)", NN),
        c("description", "nvarchar(2000)", NN), c("entity_type", "nvarchar(10)", NN), c("severity", "nvarchar(5)", NN),
        c("request_mode", "nvarchar(14)", NN), c("query_text", "nvarchar(max)", NN), c("query_hash", "char(64)", NN),
        c("status", "nvarchar(10)", NN), c("tested_hash", "char(64)"), c("test_row_count", "int"),
        c("tested_by", "nvarchar(256)"), c("tested_at_utc", "datetime2(3)"), c("effective_from_utc", "datetime2(3)"),
        c("effective_to_utc", "datetime2(3)"), c("owner_group", "nvarchar(64)", NN), c("resolution_group", "nvarchar(64)"),
        c("change_reason", "nvarchar(400)", NN), c("created_by", "nvarchar(256)", NN), c("created_at_utc", "datetime2(3)", NN),
        c("updated_by", "nvarchar(256)", NN), c("updated_at_utc", "datetime2(3)", NN), c("published_by", "nvarchar(256)"),
        c("published_at_utc", "datetime2(3)"),
    ], ["rule_id", "rule_version"], None, "8.4"),
    "rules.business_rule_class": ([
        c("rule_id", "nvarchar(64)", NN), c("rule_version", "int", NN), c("entity_type", "nvarchar(10)", NN),
        c("class_code", "nvarchar(20)", NN),
    ], ["rule_id", "rule_version", "entity_type", "class_code"], None, "8.4"),
    "rules.rule_run": ([
        c("run_id", "bigint", NN), c("rule_id", "nvarchar(64)", NN), c("rule_version", "int", NN),
        c("mode", "nvarchar(10)", NN), c("trigger_source", "nvarchar(10)", NN), c("build_run_id", "int"),
        c("started_by", "nvarchar(256)", NN), c("started_at_utc", "datetime2(3)", NN), c("completed_at_utc", "datetime2(3)"),
        c("status", "nvarchar(10)", NN), c("row_count", "int"), c("duration_ms", "int"), c("error_message", "nvarchar(2000)"),
    ], ["run_id", "rule_id", "rule_version"], None, "8.4"),
    "rules.rule_result": ([
        c("result_id", "bigint", NN), c("run_id", "bigint", NN), c("rule_id", "nvarchar(64)", NN), c("rule_version", "int", NN),
        # the 8 contract columns (handoff 7.1)
        c("entity_type", "nvarchar(10)", NN), c("atlas_entity_id", "int", NN), c("target_table", "nvarchar(64)", NN),
        c("column_name", "nvarchar(128)"), c("characteristic_name", "nvarchar(30)"), c("current_value", "nvarchar(400)"),
        c("proposed_value", "nvarchar(400)"), c("violation_description", "nvarchar(400)", NN),
        # added by the engine
        c("severity", "nvarchar(5)", NN), c("request_mode", "nvarchar(14)", NN), c("profit_center_name", "nvarchar(40)"),
        c("class_code", "nvarchar(20)"), c("class_type", "nvarchar(30)"), c("functional_location", "nvarchar(40)"),
        c("result_hash", "char(64)", NN), c("detected_at_utc", "datetime2(3)", NN),
        # decision D-48 (asked of the data engineer, 22 Nov; not yet in the handoff)
        c("note", "nvarchar(200)"), c("evidence_json", "nvarchar(4000)"), c("class_name", "nvarchar(20)"),
        c("change_action", "nvarchar(16)"),
    ], ["result_id"], None, "8.4, 7.1, D-48"),
    "evolve.export_batch": ([
        c("batch_id", "int", NN), c("template_name", "nvarchar(60)", NN), c("template_version", "nvarchar(20)", NN),
        c("generated_at_utc", "datetime2(3)", NN), c("generated_by", "nvarchar(256)", NN), c("file_path", "nvarchar(400)", NN),
        c("status", "nvarchar(12)", NN), c("line_count", "int", NN), c("winshuttle_run_at_utc", "datetime2(3)"),
        c("records_uploaded", "int"), c("error_count", "int"),
    ], ["batch_id"], None, "8.5"),
    "evolve.export_line": ([
        c("batch_id", "int", NN), c("line_id", "int", NN), c("sheet_name", "nvarchar(40)", NN), c("excel_row", "int", NN),
        c("entity_type", "nvarchar(10)", NN), c("atlas_entity_id", "int", NN), c("sap_key", "nvarchar(40)", NN),
        c("column_name", "nvarchar(128)"), c("class_name", "nvarchar(20)"), c("characteristic", "nvarchar(30)"),
        c("exported_value", "nvarchar(400)", NN), c("change_request_id", "bigint", NN), c("winshuttle_result", "nvarchar(400)"),
        c("validate_log", "nvarchar(1000)"), c("line_status", "nvarchar(12)", NN),
    ], ["batch_id", "line_id"], None, "8.5"),
}

# MIG-7 (decision D-55): the tables behind the rule tokens {SAP_EQUIPMENT}, {SAP_FLOC}, {CLASS_COMBINATION_MAP},
# {VALUE_ALIAS}, {DATA_CORRECTION}. Only the rules stand-in reads them, so they get NO first-level view (03 section 3.4,
# 09 sections 9.1 and 11). Same transcription rules as above; the handoff's IDENTITY on map_id, alias_id and correction_id
# is left out (the seed gives every id explicitly, as for the other mirror tables).
SAP_ROW_TAIL = [c("_row_hash", "char(64)", NN), c("_source_loaded_at_utc", "datetime2(3)", NN), c("_batch_id", "int", NN)]
STANDIN_SPEC: dict[str, tuple[list, list[str], str | None, str]] = {
    "sap.equipment": ([
        c("equipment_number", "bigint", NN), *SAP_EQUIPMENT_BUSINESS, *SAP_ROW_TAIL,
    ], ["equipment_number"], None, "8.1"),
    "sap.floc": ([
        c("functional_location", "nvarchar(40)", NN), c("functional_location_id", "nvarchar(20)"), *SAP_FLOC_BUSINESS,
        *SAP_ROW_TAIL,
    ], ["functional_location"], None, "8.1"),
    "rules.class_combination_map": ([
        c("map_id", "int", NN), c("entity_type", "nvarchar(10)", NN), c("current_floc_class", "nvarchar(20)"),
        c("current_equip_class", "nvarchar(20)"), c("current_class_type", "nvarchar(30)"), c("current_fired", "nvarchar(20)"),
        c("target_floc_class", "nvarchar(20)"), c("target_equip_class", "nvarchar(20)"), c("target_class_type", "nvarchar(30)"),
        c("target_fired", "nvarchar(20)"), c("is_active", "bit", NN), c("source_ref", "nvarchar(100)", NN),
        c("changed_by", "nvarchar(256)", NN), c("changed_at_utc", "datetime2(3)", NN),
    ], ["map_id"], None, "8.4"),
    "rules.value_alias": ([
        c("alias_id", "int", NN), c("target_table", "nvarchar(64)", NN), c("column_name", "nvarchar(128)"),
        c("characteristic_name", "nvarchar(30)"), c("alias_value", "nvarchar(400)", NN), c("canonical_value", "nvarchar(400)", NN),
        c("is_active", "bit", NN), c("approved_by", "nvarchar(256)"), c("approved_at_utc", "datetime2(3)"),
        c("source_ref", "nvarchar(100)", NN),
    ], ["alias_id"], None, "8.4"),
    "rules.data_correction": ([
        c("correction_id", "int", NN), c("entity_type", "nvarchar(10)", NN), c("entity_key", "nvarchar(40)", NN),
        c("target_table", "nvarchar(64)", NN), c("column_name", "nvarchar(128)"), c("characteristic_name", "nvarchar(30)"),
        c("original_value", "nvarchar(400)", NN), c("corrected_value", "nvarchar(400)", NN), c("status", "nvarchar(8)", NN),
        c("reason", "nvarchar(400)", NN), c("requested_by", "nvarchar(256)", NN), c("source_ref", "nvarchar(100)", NN),
    ], ["correction_id"], None, "8.4"),
}
ALL_SPEC = {**SPEC, **STANDIN_SPEC}

# Not a data-engineer table: the test fixtures of DA-15 (accepted, no table named; the shape is ours [INFERRED]).
FIXTURE_TABLE = [
    "    CREATE TABLE dev.rules_rule_fixture",
    "    (",
    "        rule_id nvarchar(64) NOT NULL,",
    "        rule_version int NOT NULL,",
    "        atlas_entity_id int NOT NULL,",
    "        expect nvarchar(4) NOT NULL,",
    "        note nvarchar(200) NULL,",
    "        CONSTRAINT ck_rules_rule_fixture_expect CHECK (expect IN (N'BAD', N'GOOD')),",
    "        CONSTRAINT pk_rules_rule_fixture PRIMARY KEY (rule_id, rule_version, atlas_entity_id)",
    "    );",
]


def mirror_name(source: str) -> str:
    return source.replace(".", "_")


def view_col(name: str) -> str:
    return f"t.{name} AS {name[1:]}" if name.startswith("_") else f"t.{name}"


def is_atlas_id(name: str) -> bool:
    return name.startswith("atlas_") or name.startswith("parent_atlas_")


HEADER_GUARD = """SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL {name} wrong editor: connected to "' + DB_NAME() + '". Open the item named ATLAS_SQL_DB whose type is SQL database. Nothing was run.';
    RETURN;
END
"""


def table_ddl(source: str, cols: list, pk: list[str], ident: str | None, ref: str, indent: str = "    ") -> list[str]:
    name = mirror_name(source)
    out = [f"{indent}/* {source} (handoff {ref}) */", f"{indent}CREATE TABLE dev.{name}", f"{indent}("]
    lines = []
    for col, typ, null in cols:
        extra = " IDENTITY(1,1)" if col == ident else ""
        lines.append(f"{indent}    {col} {typ}{extra} {'NULL' if null else 'NOT NULL'}")
    for col in [col for col, _, _ in cols if is_atlas_id(col)]:
        lines.append(f"{indent}    CONSTRAINT ck_{name}_{col}_neg CHECK ({col} < 0)")
    lines.append(f"{indent}    CONSTRAINT pk_{name} PRIMARY KEY ({', '.join(pk)})")
    out.append(",\n".join(lines))
    out.append(f"{indent});")
    return out


def gen_ddl_standin() -> str:
    """MIG-7: on a mirror that already holds data, create only the rules stand-in's tables that are missing."""
    out = [
        "/* =====================================================================",
        "   de_mirror_ddl_standin.sql   MIG-7: the rules stand-in's mirror tables, on an existing mirror",
        "   GENERATED by tools/gen_mirror.py (STANDIN_SPEC, the handoff 8.1 and 8.4 transcription). Do not edit.",
        "",
        "   Creates each of dev.sap_equipment, dev.sap_floc, dev.rules_class_combination_map,",
        "   dev.rules_value_alias, dev.rules_data_correction (D-55) and dev.rules_rule_fixture (DA-15) ONLY",
        "   IF IT IS MISSING. Never drops anything, so the mirror's rows and the app's requests on them stay.",
        "   (de_mirror_ddl.sql creates the same tables when the whole mirror is rebuilt.) Seed them with",
        "   de_mirror_seed_standin.sql.",
        "   ===================================================================== */",
        HEADER_GUARD.format(name="de_mirror_ddl_standin").rstrip("\n"),
        "IF SCHEMA_ID(N'dev') IS NULL OR OBJECT_ID(N'dev.gold_equipment', N'U') IS NULL",
        "BEGIN",
        "    PRINT 'FAIL de_mirror_ddl_standin the dev mirror is missing: run mig1_1_mirror first. Nothing was run.';",
        "    RETURN;",
        "END",
        "",
        "DECLARE @n int = 0, @kept int = 0;",
        "BEGIN TRY",
    ]
    for source, (cols, pk, ident, ref) in STANDIN_SPEC.items():
        name = mirror_name(source)
        out.append(f"    IF OBJECT_ID(N'dev.{name}', N'U') IS NULL")
        out.append("    BEGIN")
        out += table_ddl(source, cols, pk, ident, ref, indent="        ")
        out.append("        SET @n += 1;")
        out.append("    END")
        out.append("    ELSE SET @kept += 1;")
        out.append("")
    out.append("    IF OBJECT_ID(N'dev.rules_rule_fixture', N'U') IS NULL")
    out.append("    BEGIN")
    out.append("        /* not a data-engineer table: the test fixtures of DA-15 [INFERRED shape] */")
    out += ["    " + line for line in FIXTURE_TABLE]
    out.append("        SET @n += 1;")
    out.append("    END")
    out.append("    ELSE SET @kept += 1;")
    out += [
        "",
        "    PRINT 'OK  de_mirror_ddl_standin ' + CAST(@n AS varchar(12)) + ' table(s) created, ' + CAST(@kept AS varchar(12)) + ' already there (run de_mirror_seed_standin next)';",
        "END TRY",
        "BEGIN CATCH",
        "    PRINT 'FAIL de_mirror_ddl_standin error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();",
        "END CATCH;",
    ]
    return "\n".join(out) + "\n"


def gen_ddl() -> str:
    out = [
        "/* =====================================================================",
        "   de_mirror_ddl.sql      MIG-1: the dev mirror of the data engineer's tables",
        "   GENERATED by tools/gen_mirror.py (the handoff section 8 transcription). Do not edit:",
        "   change SPEC in the tool and run it again.",
        "",
        "   One dev.<schema>_<table> per source in FINAL_PLAN_2.0/09 section 9.1, same columns, types,",
        "   nullability and primary key as the handoff (provisional, section 8.0; MIG-5 corrects them),",
        "   no foreign keys, a CHECK (< 0) on every ATLAS id. Plus dev.mirror_defect (the planted defects).",
        "   MIG-7 (D-55): also the five tables only the rules stand-in reads (sap_equipment, sap_floc and",
        "   three rules input tables; no first-level view) and dev.rules_rule_fixture (DA-15).",
        "   Re-runnable: DROPS AND RE-CREATES the 27 mirror tables only (their rows are synthetic; run",
        "   de_mirror_seed.sql and de_mirror_seed_standin.sql after it). Touches nothing in app or in any",
        "   data-engineer schema. On a mirror in use, run de_mirror_ddl_standin.sql instead (keeps the rows).",
        "   ===================================================================== */",
        HEADER_GUARD.format(name="de_mirror_ddl").rstrip("\n"),
        "IF SCHEMA_ID(N'dev') IS NULL",
        "BEGIN",
        "    PRINT 'FAIL de_mirror_ddl schema dev is missing: run migration 0001 first. Nothing was run.';",
        "    RETURN;",
        "END",
        "",
        "DECLARE @n int = 0;",
        "BEGIN TRY",
    ]
    for source in list(ALL_SPEC) + ["dev.mirror_defect", "dev.rules_rule_fixture"]:
        name = source.split(".", 1)[1] if source.startswith("dev.") else mirror_name(source)
        out.append(f"    IF OBJECT_ID(N'dev.{name}', N'U') IS NOT NULL DROP TABLE dev.{name};")
    out.append("")
    for source, (cols, pk, ident, ref) in ALL_SPEC.items():
        out += table_ddl(source, cols, pk, ident, ref)
        out.append("    SET @n += 1;")
        out.append("")
    out.append("    /* not a data-engineer table: the test fixtures of DA-15 [INFERRED shape] */")
    out += FIXTURE_TABLE
    out.append("    SET @n += 1;")
    out.append("")
    out += [
        "    /* not a data-engineer table: the defects the seed plants on purpose, so tests and demos can find them */",
        "    CREATE TABLE dev.mirror_defect",
        "    (",
        "        atlas_equipment_id int NOT NULL,",
        "        defect_code nvarchar(30) NOT NULL,",
        "        note nvarchar(200) NULL,",
        "        CONSTRAINT ck_mirror_defect_atlas_equipment_id_neg CHECK (atlas_equipment_id < 0),",
        "        CONSTRAINT pk_mirror_defect PRIMARY KEY (atlas_equipment_id, defect_code)",
        "    );",
        "    SET @n += 1;",
        "",
        "    PRINT 'OK  de_mirror_ddl ' + CAST(@n AS varchar(12)) + ' mirror tables created (empty; run de_mirror_seed next)';",
        "END TRY",
        "BEGIN CATCH",
        "    PRINT 'FAIL de_mirror_ddl after ' + CAST(@n AS varchar(12)) + ' tables, error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();",
        "END CATCH;",
    ]
    return "\n".join(out) + "\n"


def gen_view(source: str, cols: list) -> str:
    name = mirror_name(source)
    col_lines = ",\n       ".join(view_col(col) for col, _, _ in cols)
    return (f"/* app.vw_{name}: first-level view over {source} (FINAL_PLAN_2.0/03 section 3.1, 09 section 9.1).\n"
            f"   GENERATED by tools/gen_mirror.py. A plain column copy: no join, no filter, no logic.\n"
            f"   Reads the dev mirror until gate G2; db/dist/mig6_switch_to_gold.sql re-points it. */\n"
            f"CREATE OR ALTER VIEW app.vw_{name} AS\n"
            f"SELECT {col_lines}\n"
            f"FROM dev.{name} AS t;\n")


def type_parts(typ: str) -> tuple[str, int, int, int]:
    """(type name, max_length in characters or -1, precision, scale) as the test compares them."""
    base = typ.split("(")[0]
    arg = typ[len(base) + 1:-1] if "(" in typ else ""
    if base in ("nvarchar", "char", "varchar", "nchar"):
        return base, (-1 if arg == "max" else int(arg)), 0, 0
    if base == "decimal":
        p, s = arg.split(",")
        return base, 0, int(p), int(s)
    return base, 0, 0, 0


def gen_dev_mirror_test() -> str:
    rows = []
    for source, (cols, pk, ident, _) in ALL_SPEC.items():
        name = mirror_name(source)
        for i, (col, typ, null) in enumerate(cols, start=1):
            base, length, prec, scale = type_parts(typ)
            in_pk = 1 if col in pk else 0
            rows.append(f"    (N'{source}', N'{name}', {i}, N'{col}', N'{base}', {length}, {prec}, {scale}, {1 if null else 0}, {in_pk}, {1 if col == ident else 0})")
    values = ",\n".join(rows)
    return f"""/* =====================================================================
   t_dev_mirror.sql       MIG-1 / MIG-5 test: the dev mirror against the data engineer's tables
                          (MIG-7: also the five tables only the rules stand-in reads, D-55)
   GENERATED by tools/gen_mirror.py from the handoff section 8 transcription. Do not edit.

   Mode (the one line to change below):
     @against_real = 0 (MIG-1): every dev.<schema>_<table> has exactly the transcribed columns
                     (name, order, type, length, precision, nullability, key, identity), and every
                     ATLAS id in it is negative.
     @against_real = 1 (MIG-5, gate G1): every dev.<schema>_<table> against the real <schema>.<table>
                     (same names, order, types, lengths, nullability). A difference is printed as
                     FAIL with both sides: correct SPEC in tools/gen_mirror.py and 09 section 9.1.
   Reads only. Final line: `t_dev_mirror RESULT: ...`
   ===================================================================== */
{HEADER_GUARD.format(name="t_dev_mirror").rstrip()}

DECLARE @against_real bit = 0;   -- 0 = against the transcription (MIG-1); 1 = against the real tables (MIG-5)

DECLARE @checks int = 0, @fails int = 0, @msg nvarchar(2000), @n int;

CREATE TABLE #spec
(
    source_table nvarchar(128) NOT NULL, mirror_table nvarchar(128) NOT NULL, ord int NOT NULL,
    column_name sysname NOT NULL, type_name sysname NOT NULL, max_chars int NOT NULL, prec int NOT NULL, scale int NOT NULL,
    is_nullable bit NOT NULL, in_pk bit NOT NULL, is_identity bit NOT NULL
);
INSERT INTO #spec (source_table, mirror_table, ord, column_name, type_name, max_chars, prec, scale, is_nullable, in_pk, is_identity) VALUES
{values};

/* the columns as they are: one row per column of the side being compared */
CREATE TABLE #actual
(
    side nvarchar(8) NOT NULL, source_table nvarchar(128) NOT NULL, ord int NOT NULL, column_name sysname NOT NULL,
    type_name sysname NOT NULL, max_chars int NOT NULL, prec int NOT NULL, scale int NOT NULL,
    is_nullable bit NOT NULL, in_pk bit NOT NULL, is_identity bit NOT NULL
);

DECLARE @tables TABLE (source_table nvarchar(128) NOT NULL PRIMARY KEY, mirror_table nvarchar(128) NOT NULL);
INSERT INTO @tables (source_table, mirror_table) SELECT DISTINCT source_table, mirror_table FROM #spec;

DECLARE @src nvarchar(128), @mir nvarchar(128), @side nvarchar(8), @obj nvarchar(260), @oid int, @pass int;
DECLARE tcur CURSOR LOCAL FAST_FORWARD FOR SELECT source_table, mirror_table FROM @tables ORDER BY source_table;
OPEN tcur;
FETCH NEXT FROM tcur INTO @src, @mir;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @pass = 1;
    WHILE @pass <= 2
    BEGIN
        SET @side = CASE @pass WHEN 1 THEN N'MIRROR' ELSE N'REAL' END;
        SET @obj = CASE @pass WHEN 1 THEN N'dev.' + @mir ELSE @src END;
        IF @pass = 1 OR @against_real = 1
        BEGIN
            SET @oid = OBJECT_ID(@obj, N'U');
            SET @checks += 1;
            IF @oid IS NULL
            BEGIN
                SET @fails += 1;
                PRINT 'FAIL M0 table ' + @obj + ' does not exist';
            END
            ELSE
                INSERT INTO #actual (side, source_table, ord, column_name, type_name, max_chars, prec, scale, is_nullable, in_pk, is_identity)
                SELECT @side, @src, ROW_NUMBER() OVER (ORDER BY col.column_id), col.name, ty.name,
                       CASE WHEN col.max_length = -1 THEN -1
                            WHEN ty.name IN (N'nvarchar', N'nchar') THEN col.max_length / 2
                            WHEN ty.name IN (N'varchar', N'char') THEN col.max_length ELSE 0 END,
                       CASE WHEN ty.name IN (N'decimal', N'numeric') THEN col.precision ELSE 0 END,
                       CASE WHEN ty.name IN (N'decimal', N'numeric') THEN col.scale ELSE 0 END,
                       col.is_nullable,
                       CASE WHEN EXISTS (SELECT 1 FROM sys.indexes AS ix
                                         JOIN sys.index_columns AS ic ON ic.object_id = ix.object_id AND ic.index_id = ix.index_id
                                         WHERE ix.object_id = col.object_id AND ix.is_primary_key = 1 AND ic.column_id = col.column_id)
                            THEN 1 ELSE 0 END,
                       col.is_identity
                FROM sys.columns AS col
                JOIN sys.types AS ty ON ty.user_type_id = col.user_type_id
                WHERE col.object_id = @oid;
        END
        SET @pass += 1;
    END
    FETCH NEXT FROM tcur INTO @src, @mir;
END
CLOSE tcur;
DEALLOCATE tcur;

/* M1: the mirror against the transcription (always) */
DECLARE @diff TABLE (source_table nvarchar(128), ord int, what nvarchar(1000));
INSERT INTO @diff (source_table, ord, what)
SELECT ISNULL(s.source_table, a.source_table), ISNULL(s.ord, a.ord),
       N'expected ' + ISNULL(s.column_name + N' ' + s.type_name + N'(' + CAST(s.max_chars AS nvarchar(12)) + N',' + CAST(s.prec AS nvarchar(4)) + N',' + CAST(s.scale AS nvarchar(4)) + N') null=' + CAST(s.is_nullable AS nvarchar(1)) + N' pk=' + CAST(s.in_pk AS nvarchar(1)) + N' identity=' + CAST(s.is_identity AS nvarchar(1)), N'(nothing)')
       + N'; mirror has ' + ISNULL(a.column_name + N' ' + a.type_name + N'(' + CAST(a.max_chars AS nvarchar(12)) + N',' + CAST(a.prec AS nvarchar(4)) + N',' + CAST(a.scale AS nvarchar(4)) + N') null=' + CAST(a.is_nullable AS nvarchar(1)) + N' pk=' + CAST(a.in_pk AS nvarchar(1)) + N' identity=' + CAST(a.is_identity AS nvarchar(1)), N'(nothing)')
FROM #spec AS s
FULL JOIN (SELECT * FROM #actual WHERE side = N'MIRROR') AS a ON a.source_table = s.source_table AND a.ord = s.ord
WHERE (s.source_table IS NULL AND a.source_table IN (SELECT source_table FROM @tables))
   OR a.source_table IS NULL
   OR a.column_name <> s.column_name OR a.type_name <> s.type_name OR a.max_chars <> s.max_chars OR a.prec <> s.prec
   OR a.scale <> s.scale OR a.is_nullable <> s.is_nullable OR a.in_pk <> s.in_pk OR a.is_identity <> s.is_identity;

SET @checks += 1;
SELECT @n = COUNT(*) FROM @diff;
IF @n = 0
    PRINT 'OK   M1 the {len(ALL_SPEC)} mirror tables match the handoff section 8 transcription (columns, order, types, nulls, keys, identity)';
ELSE
BEGIN
    SET @fails += 1;
    PRINT 'FAIL M1 ' + CAST(@n AS varchar(12)) + ' column difference(s) between the mirror and the transcription (run de_mirror_ddl again):';
    DECLARE dcur CURSOR LOCAL FAST_FORWARD FOR SELECT TOP (40) source_table + N' #' + CAST(ord AS nvarchar(12)) + N': ' + what FROM @diff ORDER BY source_table, ord;
    OPEN dcur; FETCH NEXT FROM dcur INTO @msg;
    WHILE @@FETCH_STATUS = 0 BEGIN PRINT '     ' + @msg; FETCH NEXT FROM dcur INTO @msg; END
    CLOSE dcur; DEALLOCATE dcur;
END

/* M2: every ATLAS id in the mirror is negative (the CHECKs exist and are trusted) */
SET @checks += 1;
SELECT @n = COUNT(*)
FROM sys.check_constraints AS ck
JOIN sys.tables AS tb ON tb.object_id = ck.parent_object_id
WHERE SCHEMA_NAME(tb.schema_id) = N'dev' AND ck.name LIKE N'ck[_]%[_]neg' AND ck.is_disabled = 0 AND ck.is_not_trusted = 0
  AND tb.name IN (SELECT mirror_table FROM @tables);
DECLARE @expected_checks int;
SELECT @expected_checks = COUNT(*) FROM #spec WHERE column_name LIKE N'atlas[_]%' OR column_name LIKE N'parent[_]atlas[_]%';
IF @n = @expected_checks
    PRINT 'OK   M2 ' + CAST(@n AS varchar(12)) + ' negative-id CHECKs on the mirror, all enabled and trusted';
ELSE
BEGIN
    SET @fails += 1;
    PRINT 'FAIL M2 expected ' + CAST(@expected_checks AS varchar(12)) + ' negative-id CHECKs on the mirror, found ' + CAST(@n AS varchar(12));
END

/* M3 (G1 only): the mirror against the real tables */
IF @against_real = 0
    PRINT 'INFO M3 skipped: @against_real = 0 (set it to 1 at gate G1, MIG-5)';
ELSE
BEGIN
    DELETE FROM @diff;
    INSERT INTO @diff (source_table, ord, what)
    SELECT ISNULL(r.source_table, m.source_table), ISNULL(r.ord, m.ord),
           N'real ' + ISNULL(r.column_name + N' ' + r.type_name + N'(' + CAST(r.max_chars AS nvarchar(12)) + N',' + CAST(r.prec AS nvarchar(4)) + N',' + CAST(r.scale AS nvarchar(4)) + N') null=' + CAST(r.is_nullable AS nvarchar(1)) + N' pk=' + CAST(r.in_pk AS nvarchar(1)), N'(nothing)')
           + N'; mirror ' + ISNULL(m.column_name + N' ' + m.type_name + N'(' + CAST(m.max_chars AS nvarchar(12)) + N',' + CAST(m.prec AS nvarchar(4)) + N',' + CAST(m.scale AS nvarchar(4)) + N') null=' + CAST(m.is_nullable AS nvarchar(1)) + N' pk=' + CAST(m.in_pk AS nvarchar(1)), N'(nothing)')
    FROM (SELECT * FROM #actual WHERE side = N'REAL') AS r
    FULL JOIN (SELECT * FROM #actual WHERE side = N'MIRROR' AND source_table IN (SELECT source_table FROM #actual WHERE side = N'REAL')) AS m
      ON m.source_table = r.source_table AND m.ord = r.ord
    WHERE r.source_table IS NULL OR m.source_table IS NULL
       OR r.column_name <> m.column_name OR r.type_name <> m.type_name OR r.max_chars <> m.max_chars OR r.prec <> m.prec
       OR r.scale <> m.scale OR r.is_nullable <> m.is_nullable OR r.in_pk <> m.in_pk;
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM @diff;
    IF @n = 0
        PRINT 'OK   M3 every mirror table matches the real table (names, order, types, nulls, keys)';
    ELSE
    BEGIN
        SET @fails += 1;
        PRINT 'FAIL M3 ' + CAST(@n AS varchar(12)) + ' difference(s) between the real tables and the mirror (fix SPEC in tools/gen_mirror.py, 09 section 9.1):';
        DECLARE rcur CURSOR LOCAL FAST_FORWARD FOR SELECT TOP (60) source_table + N' #' + CAST(ord AS nvarchar(12)) + N': ' + what FROM @diff ORDER BY source_table, ord;
        OPEN rcur; FETCH NEXT FROM rcur INTO @msg;
        WHILE @@FETCH_STATUS = 0 BEGIN PRINT '     ' + @msg; FETCH NEXT FROM rcur INTO @msg; END
        CLOSE rcur; DEALLOCATE rcur;
    END
END

IF @fails = 0
    PRINT 't_dev_mirror RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_dev_mirror RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
"""


def gen_view_layer_test() -> str:
    names = ",\n".join(f"    (N'{mirror_name(s)}', N'{pk[0]}')" for s, (cols, pk, ident, ref) in SPEC.items())
    return f"""/* =====================================================================
   t_view_layer.sql       MIG-1 test: the first-level views (FINAL_PLAN_2.0/03 sections 3.1, 6.6)
   GENERATED by tools/gen_mirror.py. Do not edit.

   V1 each of the 20 views app.vw_<schema>_<table> exists
   V2 its columns are its source table's columns, in order, same type and length, the leading
      underscore removed (09 section 9.1)
   V3 its row count equals its source table's (a plain copy: no filter)
   V4 every ATLAS id it shows is negative while the views read the mirror (GOLD_SOURCE = DEV)
   Sets the fixture flag (03 section 3.2) so that after cutover V3 and V4 still compare the
   mirror rows; resets it at the end and on error. Reads only.
   Final line: `t_view_layer RESULT: ...`
   ===================================================================== */
{HEADER_GUARD.format(name="t_view_layer").rstrip()}

DECLARE @checks int = 0, @fails int = 0, @n int, @msg nvarchar(2000);
DECLARE @one int = 1, @flag_name nvarchar(128) = N'atlas_fixture';
DECLARE @views TABLE (name sysname NOT NULL PRIMARY KEY, first_col sysname NOT NULL);
INSERT INTO @views (name, first_col) VALUES
{names};

BEGIN TRY
    EXEC sys.sp_set_session_context @key = @flag_name, @value = @one;

    /* V1 */
    SET @checks += 1;
    SELECT @n = COUNT(*) FROM @views AS v WHERE OBJECT_ID(N'app.vw_' + v.name, N'V') IS NULL;
    IF @n = 0 PRINT 'OK   V1 all 20 first-level views exist';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V1 ' + CAST(@n AS varchar(12)) + ' first-level view(s) missing: run mig1_2_views'; END

    /* V2: columns of view and source, compared by position */
    DECLARE @cols TABLE (name sysname, ord int, side nvarchar(6), col sysname, typ sysname, len int, prec int, scale int);
    INSERT INTO @cols (name, ord, side, col, typ, len, prec, scale)
    SELECT v.name, ROW_NUMBER() OVER (PARTITION BY v.name ORDER BY c.column_id), N'VIEW', c.name, t.name, c.max_length, c.precision, c.scale
    FROM @views AS v JOIN sys.columns AS c ON c.object_id = OBJECT_ID(N'app.vw_' + v.name, N'V')
    JOIN sys.types AS t ON t.user_type_id = c.user_type_id;
    INSERT INTO @cols (name, ord, side, col, typ, len, prec, scale)
    SELECT v.name, ROW_NUMBER() OVER (PARTITION BY v.name ORDER BY c.column_id), N'SOURCE',
           CASE WHEN LEFT(c.name, 1) = N'_' THEN SUBSTRING(c.name, 2, 128) ELSE c.name END, t.name, c.max_length, c.precision, c.scale
    FROM @views AS v JOIN sys.columns AS c ON c.object_id = OBJECT_ID(N'dev.' + v.name, N'U')
    JOIN sys.types AS t ON t.user_type_id = c.user_type_id;

    SET @checks += 1;
    SELECT @n = COUNT(*)
    FROM (SELECT * FROM @cols WHERE side = N'VIEW') AS a
    FULL JOIN (SELECT * FROM @cols WHERE side = N'SOURCE') AS b ON b.name = a.name AND b.ord = a.ord
    WHERE a.name IS NULL OR b.name IS NULL OR a.col <> b.col OR a.typ <> b.typ OR a.len <> b.len OR a.prec <> b.prec OR a.scale <> b.scale;
    IF @n = 0 PRINT 'OK   V2 every first-level view has exactly its source table''s columns (order, type, length)';
    ELSE
    BEGIN
        SET @fails += 1;
        PRINT 'FAIL V2 ' + CAST(@n AS varchar(12)) + ' column difference(s) between views and their source tables; first ones:';
        DECLARE c2 CURSOR LOCAL FAST_FORWARD FOR
            SELECT TOP (20) ISNULL(a.name, b.name) + N' #' + CAST(ISNULL(a.ord, b.ord) AS nvarchar(12)) + N': view ' + ISNULL(a.col + N' ' + a.typ, N'(none)') + N', source ' + ISNULL(b.col + N' ' + b.typ, N'(none)')
            FROM (SELECT * FROM @cols WHERE side = N'VIEW') AS a
            FULL JOIN (SELECT * FROM @cols WHERE side = N'SOURCE') AS b ON b.name = a.name AND b.ord = a.ord
            WHERE a.name IS NULL OR b.name IS NULL OR a.col <> b.col OR a.typ <> b.typ OR a.len <> b.len OR a.prec <> b.prec OR a.scale <> b.scale;
        OPEN c2; FETCH NEXT FROM c2 INTO @msg;
        WHILE @@FETCH_STATUS = 0 BEGIN PRINT '     ' + @msg; FETCH NEXT FROM c2 INTO @msg; END
        CLOSE c2; DEALLOCATE c2;
    END

    /* V3 and V4: row counts, negative ids (dynamic, one view at a time) */
    DECLARE @name sysname, @sql nvarchar(max), @cv bigint, @cs bigint, @bad bigint, @idcols nvarchar(max), @count_fail int = 0, @neg_fail int = 0, @total bigint = 0;
    DECLARE vcur CURSOR LOCAL FAST_FORWARD FOR SELECT name FROM @views ORDER BY name;
    OPEN vcur; FETCH NEXT FROM vcur INTO @name;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'SELECT @cv = (SELECT COUNT_BIG(*) FROM app.vw_' + @name + N'), @cs = (SELECT COUNT_BIG(*) FROM dev.' + @name + N');';
        EXEC sys.sp_executesql @sql, N'@cv bigint OUTPUT, @cs bigint OUTPUT', @cv = @cv OUTPUT, @cs = @cs OUTPUT;
        SET @total += @cv;
        IF @cv <> @cs
        BEGIN
            SET @count_fail += 1;
            PRINT '     V3 app.vw_' + @name + ' shows ' + CAST(@cv AS varchar(20)) + ' rows, dev.' + @name + ' has ' + CAST(@cs AS varchar(20));
        END
        SET @idcols = NULL;
        SELECT @idcols = STRING_AGG(CAST(QUOTENAME(c.name) + N' >= 0' AS nvarchar(max)), N' OR ')
        FROM sys.columns AS c
        WHERE c.object_id = OBJECT_ID(N'app.vw_' + @name, N'V') AND (c.name LIKE N'atlas[_]%' OR c.name LIKE N'parent[_]atlas[_]%');
        IF @idcols IS NOT NULL
        BEGIN
            SET @sql = N'SELECT @bad = COUNT_BIG(*) FROM app.vw_' + @name + N' WHERE ' + @idcols + N';';
            EXEC sys.sp_executesql @sql, N'@bad bigint OUTPUT', @bad = @bad OUTPUT;
            IF @bad > 0
            BEGIN
                SET @neg_fail += 1;
                PRINT '     V4 app.vw_' + @name + ' shows ' + CAST(@bad AS varchar(20)) + ' row(s) with an ATLAS id >= 0';
            END
        END
        FETCH NEXT FROM vcur INTO @name;
    END
    CLOSE vcur; DEALLOCATE vcur;

    SET @checks += 1;
    IF @count_fail = 0 PRINT 'OK   V3 every view shows all rows of its source (' + CAST(@total AS varchar(20)) + ' rows in all)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V3 ' + CAST(@count_fail AS varchar(12)) + ' view(s) do not show every row of their source (listed above)'; END
    SET @checks += 1;
    IF @neg_fail = 0 PRINT 'OK   V4 every ATLAS id the views show is negative (synthetic)';
    ELSE BEGIN SET @fails += 1; PRINT 'FAIL V4 ' + CAST(@neg_fail AS varchar(12)) + ' view(s) show non-negative ATLAS ids (listed above)'; END

    EXEC sys.sp_set_session_context @key = @flag_name, @value = NULL;
END TRY
BEGIN CATCH
    EXEC sys.sp_set_session_context @key = @flag_name, @value = NULL;
    SET @fails += 1;
    PRINT 'FAIL t_view_layer stopped by error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE();
END CATCH;

IF @fails = 0
    PRINT 't_view_layer RESULT: ALL ' + CAST(@checks AS varchar(12)) + ' CHECKS PASSED';
ELSE
    PRINT 't_view_layer RESULT: ' + CAST(@fails AS varchar(12)) + ' OF ' + CAST(@checks AS varchar(12)) + ' CHECK(S) FAILED';
"""


def outputs() -> dict[str, str]:
    out = {"db/dev/mirror/de_mirror_ddl.sql": gen_ddl(),
           "db/dev/mirror/de_mirror_ddl_standin.sql": gen_ddl_standin(),
           "db/tests/t_dev_mirror.sql": gen_dev_mirror_test(),
           "db/tests/t_view_layer.sql": gen_view_layer_test()}
    for source, (cols, _, _, _) in SPEC.items():
        out[f"db/views/l1/vw_{mirror_name(source)}.sql"] = gen_view(source, cols)
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="do not write; exit 1 if a generated file is out of date")
    args = ap.parse_args()
    assert len(SPEC) == 20, "09 section 9.1 lists 20 mirrored sources"
    stale = []
    for rel, text in outputs().items():
        path = ROOT / rel
        if args.check:
            if not path.is_file() or path.read_text(encoding="utf-8") != text:
                stale.append(rel)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            with open(path, "w", encoding="utf-8", newline="\n") as fh:
                fh.write(text)
            print(f"wrote {rel}")
    if args.check:
        if stale:
            print("out of date (run: python tools/gen_mirror.py):")
            for s in stale:
                print("  - " + s)
            return 1
        print("OK: mirror files are up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
