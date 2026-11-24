#!/usr/bin/env python3
"""Bundle the APP-1 SQL files into a few scripts you can paste into the Fabric editor.

Why: the source of truth stays one file per object (db/migrations, db/seed, db/procs,
db/views, db/dev, db/tests). Pasting about 25 files one by one is slow, and the Fabric
SQL editor's support for `GO` is not confirmed. So each source file is wrapped in its
own EXEC(N'...') inside one bundle: every file keeps its own batch (its own DECLAREs,
its own "CREATE ... must be the first statement" rule) and the Messages tab shows one
labelled block per file.

  python tools/bundle_sql.py            write db/dist/*.sql
  python tools/bundle_sql.py --check    exit 1 when db/dist is out of date

db/dist/ is GENERATED and committed so that you can open and paste a bundle without
running anything. Never edit it: change the source file and run this tool again.
db/seed/local/ is never bundled (it holds people).

Safety nets: refuses a source file that has a `GO` line, or that contains an e-mail
address (a domain ending in .test is allowed: those are the synthetic test people).
Standard library only.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "db" / "dist"

# stage file -> (title, source files relative to the repo root, in run order)
def files(folder: str, pattern: str) -> list[str]:
    return [p.relative_to(ROOT).as_posix() for p in sorted((ROOT / folder).glob(pattern))]


STAGES: dict[str, tuple[str, list[str]]] = {
    "app1_1_migrations": ("APP-1 stage 1: tables (migrations 0001-0007)", files("db/migrations", "000*.sql")),
    # 0101-0107 only: seeds added by later phases get their own stage, so a finished
    # phase's bundle never changes.
    "app1_2_seeds": ("APP-1 stage 2: configuration seeds (0101-0107)", files("db/seed", "010[1-7]_*.sql")),
    # Explicit list, not a glob: later phases add views that need the gold stub (stage 4),
    # so they must not slip into this stage. They get their own stage below.
    "app1_3_procs_views": (
        "APP-1 stage 3: functions, procedures and views",
        [
            "db/procs/fn_group_for_role.sql",
            "db/procs/usp_identity_resolve.sql",
            "db/procs/usp_principal_profile.sql",
            "db/procs/usp_route_resolve.sql",
            "db/views/vw_group_member_count.sql",
            "db/views/vw_route_check.sql",
        ],
    ),
    "app1_4_gold_stub": (
        "APP-1 stage 4: synthetic gold stub and merge stub",
        ["db/dev/gold_stub.sql", "db/dev/merge_stub.sql"],
    ),
    "app1_5_tests": (
        "APP-1 stage 5: tests",
        [
            "db/tests/t_app_schema.sql",
            "db/tests/t_security_seed.sql",
            "db/tests/t_identity_resolve.sql",
            "db/tests/t_route_resolve.sql",
            "db/tests/t_gold_contract.sql",
        ],
    ),
    # APP-2: views for the search and detail screens, then their tests. One stage: the
    # views come first in the list, so one paste creates them and then checks them.
    "app2_1_views_tests": (
        "APP-2 stage 1: field-ownership and equipment-search views, then their tests",
        [
            "db/views/vw_field_ownership.sql",
            "db/views/vw_equipment_search.sql",
            "db/tests/t_field_ownership.sql",
            "db/tests/t_equipment_search.sql",
        ],
    ),
    # APP-2, read path C (decided 15 Nov, D-17): the two read procedures behind the search and
    # detail functions, then their test. Needs stage app2_1 (the views) and the gold stub.
    "app2_2_read_procs_tests": (
        "APP-2 stage 2: equipment search and detail read procedures, then their test",
        [
            "db/procs/usp_equipment_search.sql",
            "db/procs/usp_equipment_detail.sql",
            "db/tests/t_equipment_read.sql",
        ],
    ),
    # APP-3 stage 0 (decided 16 Nov, D-18): the equipment status list the request checks use.
    # Needs app1_2 (seed 0106). Run it before the APP-3 procedures and tests.
    # 0109 (added 16 Nov, while building APP-3, before this stage was run) joins it: the list of fields
    # only an admin may request. The stage name stays so the run lists that name it stay true.
    "app3_0_seed_status": (
        "APP-3 stage 0: seeds (equipment status allowed values AVFS, NOPE, OPER, DECM; admin-only fields)",
        ["db/seed/0108_equipment_status_values.sql", "db/seed/0109_admin_only_fields.sql"],
    ),
    # APP-3 stage 1: everything the request write path is made of, in dependency order. Helper functions
    # first (the checks function uses two of them), the notification helper, the procedures (the bulk
    # procedure calls decide), then the four request views (the detail view reads the queue view).
    # Needs app1 (tables, route procedure), the gold stub or the real gold, and app3_0.
    "app3_1_request_objects": (
        "APP-3 stage 1: request helper functions, procedures and views",
        [
            "db/procs/fn_requester_rights.sql",
            "db/procs/fn_stage_eligibility.sql",
            # added 18 Nov (client's approval rules, app4_0): the resubmit procedure needs them
            "db/procs/fn_return_candidates.sql",
            "db/procs/fn_return_rights.sql",
            "db/procs/fn_value_check.sql",
            "db/procs/fn_request_checks.sql",
            "db/procs/usp_notification_enqueue.sql",
            "db/procs/usp_request_create.sql",
            "db/procs/usp_request_checks.sql",
            "db/procs/usp_request_decide.sql",
            "db/procs/usp_request_bulk_decide.sql",
            "db/procs/usp_request_resubmit.sql",
            "db/procs/usp_request_cancel.sql",
            "db/procs/usp_request_record_merge.sql",
            "db/procs/usp_request_mark_exported.sql",
            "db/procs/usp_request_evidence.sql",
            "db/views/vw_request_queue.sql",
            "db/views/vw_request_event.sql",
            "db/views/vw_equipment_request.sql",
            "db/views/vw_request_detail.sql",
        ],
    ),
    # APP-3 stages 2 and 3: the tests, apart from the objects so that a compile error in a test never
    # hides whether the objects themselves compiled, and apart from each other because the lifecycle
    # test is long (about 100 KB pasted). Both roll back everything they write.
    "app3_2_request_views_test": (
        "APP-3 stage 2: request views test",
        ["db/tests/t_request_views.sql"],
    ),
    "app3_3_request_lifecycle_test": (
        "APP-3 stage 3: request lifecycle test (16 scenarios and 2 extras)",
        ["db/tests/t_request_lifecycle.sql"],
    ),
    # APP-4 stage 0 (18 Nov, the client's call): the approval rules changed before APP-4 was run. An admin may decide any
    # stage, one person may approve both stages, a request may be returned to the submitter, a member of either group or
    # yourself, an orphaned return can be picked up, and only the submitter or an admin withdraws. These are APP-3 objects
    # (CREATE OR ALTER), so app3_1 above lists the same files and regenerates too; this stage is what you run on a database
    # that already has APP-3. Dependency order: the helpers first, then the procedures that use them.
    "app4_0_approval_rules": (
        "APP-4 stage 0: approval rule changes of 18 Nov (admin, both stages, return to a chosen person)",
        [
            "db/procs/fn_stage_eligibility.sql",
            "db/procs/fn_return_candidates.sql",
            "db/procs/fn_return_rights.sql",
            "db/procs/fn_request_checks.sql",
            "db/procs/usp_request_decide.sql",
            "db/procs/usp_request_resubmit.sql",
            "db/procs/usp_request_cancel.sql",
        ],
    ),
    # APP-4 stage 1 (read path C, D-17): the read procedures behind the approval screens, the notification bell and the
    # request dialog. The helper function first (the queue and the detail procedure use it). Needs the whole APP-3 stage
    # (the four request views, fn_request_checks, fn_stage_eligibility, fn_requester_rights), the gold views and the seeds.
    "app4_1_read_objects": (
        "APP-4 stage 1: read function and procedures for the approval screens",
        [
            "db/procs/fn_request_actions.sql",
            "db/procs/usp_request_queue.sql",
            "db/procs/usp_request_detail.sql",
            "db/procs/usp_notification_list.sql",
            "db/procs/usp_request_form_options.sql",
            "db/procs/usp_equipment_requests.sql",
        ],
    ),
    # APP-4 stage 2: the test, apart from the objects so that a compile error in it never hides whether they compiled.
    "app4_2_request_reads_test": (
        "APP-4 stage 2: request reads test (queue, detail, notifications, dialog options, heater requests)",
        ["db/tests/t_request_reads.sql"],
    ),
    # APP-4 stage 3 (18 Nov): the test of the changed approval rules (admin, both stages, return to a chosen person,
    # orphaned returns, who may withdraw).
    "app4_3_approval_rules_test": (
        "APP-4 stage 3: approval rules test (admin, both stages, return recipients, orphaned returns, withdraw)",
        ["db/tests/t_request_approval_rules.sql"],
    ),
    # ---- gold v2 migration (FINAL_PLAN_2.0/04, phases MIG-0 to MIG-8) ------------------------------------------------
    # Every stage from here on is checked against the version-2 boundary rules (see boundary_problems below).
    # Later phases add their stages here: mig1_* (mirror, first-level views, tests), mig2_* (0008, re-key) and so on.
    "mig0_probe": (
        "MIG-0: engine probes P1 to P8 (creates and drops dev.probe_mig0_* objects only)",
        ["db/dev/probe_mig0.sql"],
    ),
    # MIG-1: the dev mirror (tables, synthetic rows) and the stand-in procedures, all in schema dev. The DDL and the
    # three first-level-view and test files are generated by tools/gen_mirror.py (one handoff transcription).
    "mig1_1_mirror": (
        "MIG-1 stage 1: dev mirror tables, synthetic rows, stand-in build and helper procedures (schema dev only)",
        [
            "db/dev/mirror/de_mirror_ddl.sql",
            "db/dev/mirror/de_mirror_seed.sql",
            "db/dev/mirror/usp_test_fixture.sql",
            "db/dev/mirror/usp_build_golden.sql",
            "db/dev/mirror/usp_simulate_gold_event.sql",
        ],
    ),
    "mig1_2_views": (
        "MIG-1 stage 2: the 20 first-level views app.vw_<schema>_<table> over the mirror, and app.fn_gold_source",
        files("db/views/l1", "vw_*.sql") + ["db/procs/fn_gold_source.sql"],
    ),
    "mig1_3_tests": (
        "MIG-1 stage 3: tests t_dev_mirror, t_view_layer, t_build_standin (read only or rolled back)",
        ["db/tests/t_dev_mirror.sql", "db/tests/t_view_layer.sql", "db/tests/t_build_standin.sql"],
    ),
    # MIG-2: the request re-key. Run in ONE sitting with MIG-3 (FINAL_PLAN_2.0/04 MIG-2 "Your steps"): after 0008 the
    # deployed app's read procedures and functions only work again once MIG-3 is in. 0011 (retire) runs in MIG-3 (mig3_4).
    "mig2_1_migrations_seeds": (
        "MIG-2 stage 1: migrations 0008 (re-key, backup in dev.bak0008_*), 0009, 0010, 0012 (DDL of the field form); seeds 0110, 0111",
        [
            "db/migrations/0008_request_rekey.sql",
            "db/migrations/0009_field_catalog_targets.sql",
            "db/migrations/0010_gold_integration.sql",
            "db/migrations/0012_field_form.sql",
            "db/seed/0110_field_catalog_v2.sql",
            "db/seed/0111_gold_settings.sql",
        ],
    ),
    # Dependency order: the fixture (tests), routing and rights helpers, the two target views, the target functions, the
    # check functions; then (2b) the procedures (bulk calls decide; the batch calls apply) and the request views (detail
    # reads queue). Two stages only to keep each paste near the size that has run before (mig1_1, 117 KB).
    "mig2_2a_functions": (
        "MIG-2 stage 2a: test fixture, routing and rights helpers, target views and functions, check functions",
        [
            "db/dev/mirror/usp_test_fixture.sql",
            "db/procs/usp_route_resolve.sql",
            "db/procs/fn_requester_rights.sql",
            "db/views/vw_primary_class.sql",
            "db/views/vw_target_value.sql",
            "db/procs/fn_request_targets.sql",
            "db/procs/fn_target_current_value.sql",
            "db/procs/fn_value_check.sql",
            "db/procs/fn_return_rights.sql",
            "db/procs/fn_request_checks.sql",
            "db/procs/fn_request_actions.sql",
        ],
    ),
    "mig2_2b_procs_views": (
        "MIG-2 stage 2b: request procedures (create, decide, bulk, resubmit, cancel, form options, apply, apply batch) and request views",
        [
            "db/procs/usp_request_create.sql",
            "db/procs/usp_request_checks.sql",
            "db/procs/usp_request_decide.sql",
            "db/procs/usp_request_bulk_decide.sql",
            "db/procs/usp_request_resubmit.sql",
            "db/procs/usp_request_cancel.sql",
            "db/procs/usp_request_form_options.sql",
            "db/procs/usp_request_apply_approved.sql",
            "db/procs/usp_request_apply_approved_batch.sql",
            "db/views/vw_request_queue.sql",
            "db/views/vw_request_event.sql",
            "db/views/vw_equipment_request.sql",
            "db/views/vw_request_detail.sql",
        ],
    ),
    "mig2_3_tests": (
        "MIG-2 stage 3: tests t_app_schema, t_field_ownership, t_build_standin (on the real approved_change), t_request_targets, t_apply_approved",
        [
            "db/tests/t_app_schema.sql",
            "db/tests/t_field_ownership.sql",
            "db/tests/t_build_standin.sql",
            "db/tests/t_request_targets.sql",
            "db/tests/t_apply_approved.sql",
        ],
    ),
    # Apart from stage 3 because the lifecycle test is long (paste size), as in APP-3.
    "mig2_4_tests": (
        "MIG-2 stage 4: tests t_request_lifecycle, t_request_views, t_request_approval_rules (fixture mode, rolled back)",
        [
            "db/tests/t_request_lifecycle.sql",
            "db/tests/t_request_views.sql",
            "db/tests/t_request_approval_rules.sql",
        ],
    ),
    # Fix found when mig2_4 ran (22 Nov): a withdrawn NEEDS_VALUE request has no value.
    "mig2_5_fix_value_check": (
        "MIG-2 fix: migration 0013 (ck_change_request_value allows CANCELLED without a value)",
        ["db/migrations/0013_request_value_check.sql"],
    ),
    # MIG-3: the read side on the version-2 contract. Run in order mig3_1 -> mig3_2 -> mig3_3 -> mig3_4, then deploy.
    "mig3_1_reads": (
        "MIG-3 stage 1: search view and procedure (CR-1 filters, heater / all-ORCM), equipment and FLOC detail, request reads",
        [
            "db/views/vw_equipment_search.sql",
            "db/procs/usp_equipment_search.sql",
            "db/procs/usp_equipment_detail.sql",
            "db/procs/usp_floc_detail.sql",
            "db/procs/usp_equipment_requests.sql",
            "db/procs/usp_request_queue.sql",
            "db/procs/usp_request_detail.sql",
        ],
    ),
    "mig3_2_tests": (
        "MIG-3 stage 2: tests t_equipment_search, t_equipment_read, t_request_reads (fixture mode, rolled back)",
        ["db/tests/t_equipment_search.sql", "db/tests/t_equipment_read.sql", "db/tests/t_request_reads.sql"],
    ),
    "mig3_3_drop_stub": (
        "MIG-3 stage 3: drop the old ATLAS-STUB objects in schema gold and the dev.stub_* tables (only objects marked ATLAS-STUB)",
        ["db/dev/drop_stub.sql"],
    ),
    # MIG-3 stage 4 (written with MIG-2 so that schema_check sees the whole migration set): retire the version-1 leftovers.
    "mig3_4_retire": (
        "MIG-3 stage 4: migration 0011 (retire app.field_allowed_value, usp_request_record_merge, usp_request_mark_exported)",
        ["db/migrations/0011_retire_legacy.sql"],
    ),
    # MIG-4: the two procedures the data engineer's pipeline calls (03 section 6.2) and the admin procedures behind
    # refreshGoldStatus / retryApply / getGoldStatus / simulateGoldEvent. Run mig4_1 -> mig4_2, then deploy.
    "mig4_1_objects": (
        "MIG-4 stage 1: usp_ingest_gold_events, usp_request_from_rule_results, usp_gold_status, usp_request_retry_apply, usp_gold_simulate_event",
        [
            "db/procs/usp_ingest_gold_events.sql",
            "db/procs/usp_request_from_rule_results.sql",
            "db/procs/usp_gold_status.sql",
            "db/procs/usp_request_retry_apply.sql",
            "db/procs/usp_gold_simulate_event.sql",
        ],
    ),
    "mig4_2_tests": (
        "MIG-4 stage 2: tests t_ingest_gold_events, t_rule_results_to_requests, t_gold_admin (fixture mode, rolled back)",
        ["db/tests/t_ingest_gold_events.sql", "db/tests/t_rule_results_to_requests.sql", "db/tests/t_gold_admin.sql"],
    ),
    # APP-5: rule catalogue and results, read only (FINAL_PLAN_2.0/04 section 4). Run app5_1 -> app5_2, then deploy.
    # usp_request_from_rule_results is re-created because its target mapping moved into fn_rule_target_code.
    "app5_1_rule_reads": (
        "APP-5 stage 1: fn_rule_target_code, usp_request_from_rule_results (uses it), rule views, invalid_rule_count, rule read procedures, equipment detail set 7",
        [
            "db/procs/fn_rule_target_code.sql",
            "db/procs/usp_request_from_rule_results.sql",
            "db/views/vw_rule_current.sql",
            "db/views/vw_dq_exception_summary.sql",
            "db/views/vw_equipment_rule_status.sql",
            "db/views/vw_rule_catalog.sql",
            "db/views/vw_equipment_search.sql",
            "db/procs/usp_rule_catalog.sql",
            "db/procs/usp_rule_get.sql",
            "db/procs/usp_rule_results.sql",
            "db/procs/usp_equipment_detail.sql",
        ],
    ),
    "app5_2_tests": (
        "APP-5 stage 2: tests t_rule_reads, and again t_rule_results_to_requests, t_equipment_search, t_equipment_read (fixture mode, rolled back)",
        [
            "db/tests/t_rule_reads.sql",
            "db/tests/t_rule_results_to_requests.sql",
            "db/tests/t_equipment_search.sql",
            "db/tests/t_equipment_read.sql",
        ],
    ),
    # MIG-7 (D-54, D-55): the rules stand-in in schema dev, the app's rule wrappers, then the tests. Run mig7_1 -> mig7_2 ->
    # mig7_3, then deploy. mig7_1 adds tables to the mirror without touching its rows (de_mirror_ddl_standin).
    "mig7_1_standin": (
        "MIG-7 stage 1: the rules stand-in's mirror tables and mock rows (create if missing), and the stand-in procedures dev.usp_rules_*",
        [
            "db/dev/mirror/de_mirror_ddl_standin.sql",
            "db/dev/mirror/de_mirror_seed_standin.sql",
            "db/dev/mirror/usp_rules_exec.sql",
            "db/dev/mirror/usp_rules_save_draft.sql",
            "db/dev/mirror/usp_rules_test.sql",
            "db/dev/mirror/usp_rules_publish.sql",
            "db/dev/mirror/usp_rules_retire.sql",
            "db/dev/mirror/usp_rules_run.sql",
            "db/dev/mirror/usp_rules_validate_change.sql",
        ],
    ),
    "mig7_2_wrappers": (
        "MIG-7 stage 2: seed 0114 (RULES_SOURCE), fn_rules_source, fn_rule_rights, the rule wrappers, run now, validate; catalogue and rule reads",
        [
            "db/seed/0114_rules_settings.sql",
            "db/procs/fn_rules_source.sql",
            "db/procs/fn_rule_rights.sql",
            "db/procs/usp_rule_save_draft.sql",
            "db/procs/usp_rule_test.sql",
            "db/procs/usp_rule_preview.sql",
            "db/procs/usp_rule_publish.sql",
            "db/procs/usp_rule_retire.sql",
            "db/procs/usp_rules_run_now.sql",
            "db/procs/usp_request_validate.sql",
            "db/procs/usp_rule_catalog.sql",
            "db/procs/usp_rule_get.sql",
        ],
    ),
    # Two test stages to keep each paste near the size that has run before (mig1_1, 117 KB).
    "mig7_3_tests": (
        "MIG-7 stage 3: tests t_dev_mirror (25 tables), t_rules_standin (fixture mode, rolled back)",
        ["db/tests/t_dev_mirror.sql", "db/tests/t_rules_standin.sql"],
    ),
    "mig7_4_tests": (
        "MIG-7 stage 4: tests t_rule_wrappers, and again t_rule_reads (catalogue and rule reads changed) (fixture mode, rolled back)",
        ["db/tests/t_rule_wrappers.sql", "db/tests/t_rule_reads.sql"],
    ),
}

# Stages written before the gold v2 migration (APP-1 to APP-4). They ran in Fabric between 14 and 19 Nov and are FROZEN
# from MIG-2 on: their db/dist files are history, never rebuilt and never checked, because MIG-2 rewrites many of the
# source files they list (and app1_1's glob would pick up 0008 onward). The version-2 boundary rules never applied to them.
LEGACY_STAGE = re.compile(r"^app[1-4]_")

# ---- version-2 boundary rules (FINAL_PLAN_2.0/03 section 7) -----------------------------------------------------------
DE_SCHEMAS = ("sap", "ref", "gold", "rules", "evolve", "cfg")
# A DE schema used as a qualifier (gold.x, [gold].[x]). Comments and string literals are removed first. So never use
# these six names as table aliases.
DE_NAME = re.compile(r"(?<![\w.\]@#])\[?(?:sap|ref|gold|rules|evolve|cfg)\]?\s*\.\s*\[?[A-Za-z_]", re.I)
# Files allowed to name a DE schema although they are not first-level views, each with its reason.
ALLOW_DE_NAMES = {
    "db/dev/drop_stub.sql": "MIG-3: drops the old ATLAS-STUB objects that sit inside schema gold",
}
L1_DIR = "db/views/l1/"
# A first-level view file: exactly one SELECT of plain columns from its own dev mirror table, aliased t.
L1_SHAPE = re.compile(
    r"^\s*CREATE\s+OR\s+ALTER\s+VIEW\s+app\.vw_(?P<view>[a-z0-9_]+)\s+AS\s+SELECT\s+(?P<cols>.+?)\s+"
    r"FROM\s+dev\.(?P<src>[a-z0-9_]+)\s+AS\s+t\s*;?\s*$",
    re.I | re.S,
)
L1_FORBIDDEN = re.compile(r"\b(JOIN|WHERE|UNION|GROUP|HAVING|ORDER|APPLY|TOP|DISTINCT|OVER)\b", re.I)
# app.approved_change and app.approved_change_value are append-only (03 section 7 rule 6).
APPROVED_WRITE = re.compile(
    r"\b(?:UPDATE|DELETE\s+(?:FROM\s+)?|DELETE\s+\w+\s+FROM|TRUNCATE\s+TABLE|MERGE\s+(?:INTO\s+)?)\s*app\.approved_change(?:_value)?\b",
    re.I,
)
# The only files that may update or delete them: the cutover purge of synthetic rows, and tests (which roll back and
# check that the trigger refuses).
APPROVED_WRITE_ALLOWED = ("db/dev/mig6_purge_synthetic.sql", "db/tests/")

GO_LINE = re.compile(r"^\s*GO\s*;?\s*$", re.I | re.M)
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+\.)+[A-Za-z]{2,}")


# Engine rules that a laptop cannot see by running SQL but CAN see in the text (FINAL PLAN/01 section 5).
# Both were found the hard way: Msg 1046 on 14 Nov (APP-1) and again on 15 Nov, Msg 102 on 15 Nov (APP-2).
# One left-to-right pass drops comments and the contents of string literals, so a word inside either
# can neither hide a problem nor raise a false one.
CODE_NOISE = re.compile(r"/\*.*?\*/|--[^\n]*|N?'(?:[^']|'')*'", re.S)
PRINT_STATEMENT = re.compile(r"\bPRINT\b[^;\n]*(?:\n[ \t]*\+[^;\n]*)*", re.I)
EXEC_STATEMENT = re.compile(r"\bEXEC(?:UTE)?[ \t]+(?!\()[A-Za-z_@][\w.@]*[^;]*;", re.I | re.S)
EXEC_ARGUMENT = re.compile(r"(@\w+)[ \t\r\n]*=[ \t\r\n]*([^,;]+)")
PLAIN_ARGUMENT = re.compile(r"(?:@\w+|-?\d+(?:\.\d+)?|NULL|DEFAULT|'')(?:\s+(?:OUTPUT|OUT))?", re.I)


def code_only(text: str) -> str:
    """The SQL with comments removed and every string literal reduced to ''."""
    return CODE_NOISE.sub(lambda m: "''" if "'" in m.group(0)[:2] else " ", text)


def engine_rule_problems(text: str) -> list[str]:
    code = code_only(text)
    problems: list[str] = []
    for m in PRINT_STATEMENT.finditer(code):
        if re.search(r"\(\s*SELECT\b", m.group(0), re.I):
            problems.append(f"PRINT with a subquery (Msg 1046): put it into a variable first: {m.group(0).strip()[:70]}")
    for m in EXEC_STATEMENT.finditer(code):
        for name, value in EXEC_ARGUMENT.findall(m.group(0)):
            if not PLAIN_ARGUMENT.fullmatch(value.strip()):
                problems.append(f"EXEC argument {name} is an expression (Msg 102): use a variable or a constant: {name} = {value.strip()[:50]}")
    return problems


def boundary_problems(rel: str, text: str) -> list[str]:
    """Version-2 rules: only first-level views name DE schemas; their shape; append-only approved_change."""
    code = code_only(text)
    problems: list[str] = []
    if rel.startswith(L1_DIR):
        problems += l1_problems(rel, code)
    elif rel not in ALLOW_DE_NAMES:
        m = DE_NAME.search(code)
        if m:
            problems.append(f"names a data-engineer schema ({m.group(0).strip()}...): only first-level views in {L1_DIR} may "
                            "(read app.vw_<schema>_<table> instead; FINAL_PLAN_2.0/03 section 7 rule 2)")
    if not rel.startswith(APPROVED_WRITE_ALLOWED):
        m = APPROVED_WRITE.search(code)
        if m:
            problems.append(f"changes an append-only table ({m.group(0).strip()}): app.approved_change and "
                            "app.approved_change_value are only ever inserted into (03 section 7 rule 6)")
    return problems


def l1_problems(rel: str, code: str) -> list[str]:
    m = L1_SHAPE.match(code)
    if not m:
        return ["is not a first-level view: expected exactly `CREATE OR ALTER VIEW app.vw_<schema>_<table> AS "
                "SELECT <columns> FROM dev.<schema>_<table> AS t` (03 section 3.1)"]
    problems = []
    view, src = m.group("view").lower(), m.group("src").lower()
    if view != src:
        problems.append(f"view app.vw_{view} must read dev.{view}, not dev.{src}")
    if src.split("_", 1)[0] not in DE_SCHEMAS or "_" not in src:
        problems.append(f"dev.{src} does not start with a data-engineer schema name ({', '.join(DE_SCHEMAS)}) and '_'")
    if Path(rel).stem != f"vw_{view}":
        problems.append(f"file name must be vw_{view}.sql")
    bad = L1_FORBIDDEN.search(code)
    if bad or len(re.findall(r"\bSELECT\b", code, re.I)) != 1:
        problems.append(f"a first-level view is a plain column copy: no {bad.group(1) if bad else 'second SELECT'}")
    return problems


def l1_views() -> list[tuple[str, str, str]]:
    """(view suffix, column list, full source text) of every first-level view file, sorted."""
    out = []
    for p in sorted((ROOT / L1_DIR).glob("vw_*.sql")):
        rel = p.relative_to(ROOT).as_posix()
        text = read_source(rel, check_boundary=True)
        m = L1_SHAPE.match(code_only(text))
        if not m:
            raise ValueError(f"{rel}: not a first-level view")
        out.append((m.group("view").lower(), m.group("cols").strip(), text))
    return out


# The four rules first-level views move with the rules engine (gate G3), not with gold (G2): FINAL_PLAN_2.0/03 section
# 4.5 "If G2 lands before G3". mig6_* switches the others and GOLD_SOURCE; mig7_switch_rules_* these and RULES_SOURCE.
RULES_VIEW = re.compile(r"^rules_")


def build_switch(direction: str, views: list[tuple[str, str, str]], rules: bool = False) -> str:
    """mig6_switch_to_gold.sql / mig6_switch_to_dev.sql (FINAL_PLAN_2.0/03 section 3.2), or with rules=True
    mig7_switch_rules_to_real.sql / mig7_switch_rules_to_dev.sql (03 section 4.5). @dry_run = 1 by default:
    every view is re-created inside a transaction that is then rolled back, so it only proves they compile."""
    to_gold = direction in ("gold", "real")
    views = [v for v in views if bool(RULES_VIEW.match(v[0])) == rules]
    setting = "RULES_SOURCE" if rules else "GOLD_SOURCE"
    target = ("RULES" if to_gold else "DEV") if rules else ("GOLD" if to_gold else "DEV")
    reads = ("the rules tables" if to_gold else "the mirror") if rules else target
    seed = "0114" if rules else "0111"
    name = f"mig7_switch_rules_to_{direction}" if rules else f"mig6_switch_to_{direction}"
    steps = "MIG-7" if rules else "MIG-6"
    if rules:
        title = (f"MIG-7 at gate G3: point the {len(views)} rules first-level views at the data engineer's tables, RULES_SOURCE = RULES"
                 if to_gold else f"MIG-7 fallback: point the {len(views)} rules first-level views back at the mirror, RULES_SOURCE = DEV")
    else:
        title = (f"MIG-6: point the {len(views)} first-level views at the data engineer's tables (gate G2)" if to_gold else
                 f"MIG-6 fallback: point the {len(views)} first-level views back at the dev mirror")
    out = [
        "/* =====================================================================",
        f"   {name}.sql   {title}",
        "   GENERATED by tools/bundle_sql.py from db/views/l1/*.sql. Do not edit.",
        "   @dry_run = 1 (as delivered): re-creates every view inside a transaction and rolls",
        "   it back: proves they compile, changes nothing. Set @dry_run = 0 only on the run",
        f"   step that says so (FINAL_PLAN_2.0/your_steps/{steps}.md).",
        "   The four rules_* views are not in the MIG-6 files: they move with the rules engine",
        "   (mig7_switch_rules_to_real.sql at gate G3; FINAL_PLAN_2.0/03 section 4.5).",
        "   ===================================================================== */",
        "SET NOCOUNT ON;",
        "IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11",
        "   OR @@VERSION LIKE N'%Data Warehouse%'",
        "   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'",
        "BEGIN",
        "    PRINT 'FAIL switch wrong editor: connected to \"' + DB_NAME() + '\". Nothing was changed.';",
        "    RETURN;",
        "END",
        "DECLARE @dry_run bit = 1;   -- 1 = compile check only; 0 = switch for real",
        "DECLARE @step nvarchar(200) = N'start';",
        "BEGIN TRY",
        "    BEGIN TRANSACTION;",
    ]
    for view, cols, text in views:
        schema, table = view.split("_", 1)
        if to_gold:
            body = (f"CREATE OR ALTER VIEW app.vw_{view} AS\n"
                    f"SELECT {cols} FROM {schema}.{table} AS t WHERE CAST(SESSION_CONTEXT(N'atlas_fixture') AS int) IS NULL\n"
                    f"UNION ALL\n"
                    f"SELECT {cols} FROM dev.{view} AS t WHERE CAST(SESSION_CONTEXT(N'atlas_fixture') AS int) = 1")
        else:
            body = text.rstrip("\n")
        out += [
            f"    SET @step = N'app.vw_{view}';",
            f"    EXEC ({sql_literal(body)});",
        ]
    out += [
        f"    SET @step = N'{setting} setting';",
        f"    IF EXISTS (SELECT 1 FROM app.app_setting WHERE setting_key = N'{setting}')",
        f"        UPDATE app.app_setting SET setting_value = N'{target}', updated_by = N'system:switch', updated_at_utc = SYSUTCDATETIME()",
        f"        WHERE setting_key = N'{setting}';",
        "    ELSE",
        f"        PRINT 'INFO {setting} setting not found (seed {seed} not run yet): views switched, setting not written';",
        "    IF @dry_run = 1",
        "    BEGIN",
        "        ROLLBACK TRANSACTION;",
        f"        PRINT 'DRY RUN OK: all {len(views)} views compile against {reads}; nothing was changed';",
        "    END",
        "    ELSE",
        "    BEGIN",
        "        COMMIT TRANSACTION;",
        f"        PRINT 'OK  switched: {len(views)} first-level views now read {reads}; {setting} = {target}';",
        "    END",
        "END TRY",
        "BEGIN CATCH",
        "    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;",
        "    PRINT 'FAIL switch at ' + @step + ', error ' + CAST(ERROR_NUMBER() AS varchar(12)) + ': ' + ERROR_MESSAGE() + ' Nothing was changed.';",
        "END CATCH;",
    ]
    return "\n".join(out) + "\n"


def read_source(rel: str, check_boundary: bool = False) -> str:
    path = ROOT / rel
    if not path.is_file():
        raise ValueError(f"{rel}: file not found")
    text = path.read_text(encoding="utf-8").replace("\r\n", "\n").replace("\r", "\n")
    if GO_LINE.search(text):
        raise ValueError(f"{rel}: contains a GO line; the bundler wraps files in EXEC, so GO must not be used")
    found = engine_rule_problems(text)
    if found:
        raise ValueError(f"{rel}: breaks a Fabric SQL engine rule (FINAL PLAN/01 section 5): " + "; ".join(found))
    if check_boundary:
        found = boundary_problems(rel, text)
        if found:
            raise ValueError(f"{rel}: breaks a gold-v2 boundary rule: " + "; ".join(found))
    for m in EMAIL.finditer(text):
        if not m.group(0).lower().endswith(".test"):
            raise ValueError(f"{rel}: contains an e-mail address ({m.group(0)[:3]}...); e-mails belong only in db/seed/local/")
    return text.rstrip("\n") + "\n"


def sql_literal(text: str) -> str:
    return "N'" + text.replace("'", "''") + "'"


def build(stage: str, title: str, sources: list[str]) -> str:
    if not sources:
        raise ValueError(f"{stage}: no source files found")
    out = [
        "/* =====================================================================",
        f"   {stage}.sql   {title}",
        "   GENERATED by tools/bundle_sql.py from the files listed below. Do not edit:",
        "   change the source file and run `python tools/bundle_sql.py` again.",
        "   Paste the whole file into New query of the ATLAS_SQL_DB item (type SQL database),",
        "   run it once, and copy the Messages tab. Each file runs in its own batch.",
        "   Files, in run order:",
    ]
    out += [f"     {s}" for s in sources]
    out += [
        "   ===================================================================== */",
        "SET NOCOUNT ON;",
        f"PRINT N'=== {stage}: {len(sources)} file(s) ===';",
        "",
    ]
    for rel in sources:
        out.append(f"PRINT N'--- {rel}';")
        out.append(f"EXEC ({sql_literal(read_source(rel, check_boundary=not LEGACY_STAGE.match(stage)))});")
        out.append("")
    out.append(f"PRINT N'=== end of {stage} ===';")
    return "\n".join(out) + "\n"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="do not write; exit 1 if db/dist is out of date")
    args = ap.parse_args()

    stale: list[str] = []
    try:
        frozen = [stage for stage in STAGES if LEGACY_STAGE.match(stage)]
        for stage in frozen:
            if not (DIST / f"{stage}.sql").is_file():
                raise ValueError(f"{stage}: frozen stage (APP-1 to APP-4) but db/dist/{stage}.sql is missing; restore it from git")
        outputs = [(f"{stage}.sql", build(stage, title, sources), len(sources))
                   for stage, (title, sources) in STAGES.items() if stage not in frozen]
        views = l1_views()
        if views:  # from MIG-1 on: the switch files are generated from the first-level views
            outputs += [(f"mig6_switch_to_{d}.sql", build_switch(d, views), len(views)) for d in ("gold", "dev")]
            n_rules = len([v for v in views if RULES_VIEW.match(v[0])])
            outputs = [(n, t, len(views) - n_rules) if n.startswith("mig6_switch") else (n, t, c) for n, t, c in outputs]
            outputs += [(f"mig7_switch_rules_to_{d}.sql", build_switch(d, views, rules=True), n_rules) for d in ("real", "dev")]
        for name, text, n_sources in outputs:
            target = DIST / name
            if args.check:
                current = target.read_text(encoding="utf-8") if target.is_file() else None
                if current != text:
                    stale.append(target.relative_to(ROOT).as_posix())
            else:
                DIST.mkdir(parents=True, exist_ok=True)
                with open(target, "w", encoding="utf-8", newline="\n") as fh:
                    fh.write(text)
                print(f"wrote {target.relative_to(ROOT).as_posix()}: {n_sources} file(s), {len(text.encode('utf-8')) // 1024} KB")
    except ValueError as err:
        print(f"ERROR {err}")
        return 2

    if args.check:
        if stale:
            print("out of date (run: python tools/bundle_sql.py):")
            for s in stale:
                print("  - " + s)
            return 1
        print("OK: db/dist is up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main())
