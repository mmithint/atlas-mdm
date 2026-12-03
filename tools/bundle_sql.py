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
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIST = ROOT / "db" / "dist"
# Read cutover (PLAN_3.0 step 2.2, decision D-94): its bundles go to their own folder; the earlier bundles in db/dist are
# frozen history, deleted by the user at the end of the cutover (they stay in git).
CUTOVER_DIST = DIST / "cutover"
CUTOVER_TAG = "pre-cutover"   # `git tag pre-cutover` (D-94): the rollback bundle is built from the files as they were there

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

# ---- read cutover (PLAN_3.0 step 2.2; decisions D-86 to D-94) -------------------------------------------------------
# Written to db/dist/cutover/ (D-94). Run cutover_1a -> 1b -> 1c -> cutover_2 -> cutover_3 (PLAN_3.0/your_steps/
# 2.2_Read_Cutover.md). cutover_9a and 9b put the pre-cutover versions back while the dev test copy still exists.
CUTOVER_STANDIN_VIEWS = {"vw_rules_business_rule", "vw_rules_business_rule_class", "vw_rules_rule_run", "vw_rules_rule_result",
                         "vw_rules_rule_fixture"}
SECOND_LEVEL_VIEWS = [  # dependency order (a view after the views it reads)
    "vw_dq_exception_summary", "vw_equipment_attribute", "vw_equipment_request", "vw_rule_current", "vw_equipment_rule_status",
    "vw_primary_class", "vw_equipment_search", "vw_field_ownership", "vw_group_member_count", "vw_request_queue",
    "vw_request_detail", "vw_request_event", "vw_route_check", "vw_rule_catalog", "vw_target_value",
]
CUTOVER_PROCS = [
    "db/procs/fn_request_targets.sql", "db/procs/fn_value_check.sql",
    "db/procs/usp_equipment_detail.sql", "db/procs/usp_floc_detail.sql",
    "db/procs/usp_request_apply_approved.sql", "db/procs/usp_gold_status.sql", "db/procs/usp_gold_simulate_event.sql",
    "db/procs/usp_request_from_rule_results.sql", "db/procs/usp_rule_results.sql",
]


def direct_l1_views() -> list[str]:
    return [f for f in files("db/views/l1", "vw_*.sql") if Path(f).stem not in CUTOVER_STANDIN_VIEWS]


def tagged(paths: list[str]) -> list[str]:
    """The pre-cutover version of each file that existed at the tag (the rollback bundle)."""
    try:
        out = subprocess.run(["git", "ls-tree", "-r", "--name-only", CUTOVER_TAG], cwd=ROOT, capture_output=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        return []
    at_tag = set(out.stdout.decode("utf-8").split())
    return [f"{CUTOVER_TAG}:{p}" for p in paths if p in at_tag]


CUTOVER_STAGES: dict[str, tuple[str, list[str]]] = {
    "cutover_1a_settings_views": (
        "Read cutover 1a: seed 0115 (BUILD_SOURCE, GOLD_SOURCE removed), fn_gold_source, fn_rules_source, fn_apply_outcome_status, "
        "the 34 first-level views over the data engineer's tables",
        ["db/seed/0115_build_source.sql", "db/procs/fn_gold_source.sql", "db/procs/fn_rules_source.sql",
         "db/procs/fn_apply_outcome_status.sql"] + direct_l1_views(),
    ),
    "cutover_1b_views": (
        "Read cutover 1b: the second-level views (vw_equipment_attribute new; vw_primary_class, vw_equipment_search, vw_target_value "
        "changed; the rest re-created so that they bind to the new first-level views)",
        [f"db/views/{v}.sql" for v in SECOND_LEVEL_VIEWS],
    ),
    "cutover_1c_procs": (
        "Read cutover 1c: the changed functions and procedures, then a refresh of every app view and function",
        CUTOVER_PROCS + ["db/maintenance/refresh_app_modules.sql"],
    ),
    "cutover_2_tests": (
        "Read cutover 2: tests t_view_layer and t_cutover_reads (on the seed, rolled back; PASS / FAIL and counts only)",
        ["db/tests/t_view_layer.sql", "db/tests/t_cutover_reads.sql"],
    ),
    "cutover_3_counts": (
        "Read cutover 3: counts (aggregates only): dev contents, empty reference columns, heaters per characteristic, "
        "FLOC coordinates and levels, no profit centre, search speed",
        ["db/checks/cutover_counts.sql"],
    ),
    "cutover_9a_rollback_views": (
        "Read cutover ROLLBACK part 1 of 2 (only if told to): the pre-cutover settings seed, source functions and all views, from "
        "git tag pre-cutover; valid only while the dev test copy still exists",
        tagged(["db/seed/0111_gold_settings.sql", "db/procs/fn_gold_source.sql", "db/procs/fn_rules_source.sql"]
               + files("db/views/l1", "vw_*.sql") + [f"db/views/{v}.sql" for v in SECOND_LEVEL_VIEWS]),
    ),
    "cutover_9b_rollback_procs": (
        "Read cutover ROLLBACK part 2 of 2 (only if told to): the pre-cutover functions and procedures, then the refresh",
        tagged(CUTOVER_PROCS) + ["db/maintenance/refresh_app_modules.sql"],
    ),
}

# The read cutover ran in Fabric on 26 Nov (PLAN_3.0/08): its bundles are frozen from MIG-9 on (later phases edit the
# files they list), like the stages below. The rollback bundles 9a / 9b stay as written until the dev clean-up.
CUTOVER_FROZEN = True

# ---- Goal 3 phases (PLAN_3.0/04 "Goal 3 phases", D-103): one folder per phase under db/dist/ (D-94) -----------------
# MIG-9 Foundation on the seed (26-27 Nov). Run mig9_1 -> mig9_2 -> mig9_3a -> mig9_3b (PLAN_3.0/your_steps/MIG-9.md).
MIG9_DIST = DIST / "mig9"
MIG9_FUNCTIONS = [  # inline functions first, a function before the functions and views that read it
    "db/procs/fn_gold_source.sql", "db/procs/fn_rules_source.sql", "db/procs/fn_gold_event_status.sql",
    "db/procs/fn_apply_outcome_status.sql", "db/procs/fn_rule_target_code.sql", "db/procs/fn_requester_rights.sql",
    "db/procs/fn_group_for_role.sql", "db/procs/fn_stage_eligibility.sql", "db/procs/fn_rule_rights.sql",
    "db/procs/fn_request_targets.sql", "db/procs/fn_target_current_value.sql", "db/procs/fn_value_check.sql",
    "db/procs/fn_return_rights.sql", "db/procs/fn_return_candidates.sql", "db/procs/fn_request_checks.sql",
    "db/procs/fn_request_actions.sql",
]


def mig9_procs() -> list[str]:
    # app.usp_gold_simulate_event is gone (file deleted, dropped by db/maintenance/mig9_drop_simulate.sql, D-92)
    return files("db/procs", "usp_*.sql")


def mig9_standin() -> list[str]:
    """The rules stand-in's procedures: the engine core first (the others call it)."""
    procs = files("db/dev/mirror", "usp_rules_*.sql")
    return sorted(procs, key=lambda p: (not p.endswith("usp_rules_exec.sql"), p))


BUNDLE_LIMIT_BYTES = 150 * 1024   # the largest bundle run in the Fabric editor so far was 130 KB (mig2_3_tests)


def split_stage(prefix: str, title: str, sources: list[str], tail: list[str] | None = None) -> dict[str, tuple[str, list[str]]]:
    """One stage per run of files that stays under BUNDLE_LIMIT_BYTES, in order: <prefix>_1, <prefix>_2, ...
    `tail` files (e.g. the refresh) go at the end of the last part."""
    parts: list[list[str]] = [[]]
    size = 0
    for rel in sources:
        n = (ROOT / rel).stat().st_size if (ROOT / rel).is_file() else 0
        if parts[-1] and size + n > BUNDLE_LIMIT_BYTES:
            parts.append([])
            size = 0
        parts[-1].append(rel)
        size += n
    parts[-1] += tail or []
    total = len(parts)
    return {f"{prefix}_{i}": (f"{title} (part {i} of {total})", part) for i, part in enumerate(parts, start=1)}


MIG9_STAGES: dict[str, tuple[str, list[str]]] = {
    "mig9_1_schema": (
        "MIG-9 stage 1: migration 0014 (Replace class, gold events), seed 0116 (ADMIN_ONLY_TARGETS), the rules stand-in's "
        "storage in the data engineer's shapes (its MIG-7 mock content deleted, D-97) and its two changed first-level views",
        ["db/migrations/0014_replace_class_gold_events.sql", "db/seed/0116_replace_class_admin_only.sql",
         "db/dev/mirror/rules_standin_storage_v3.sql", "db/views/l1/vw_rules_business_rule.sql",
         "db/views/l1/vw_rules_rule_fixture.sql"],
    ),
}
# stage 2: every app function, the stand-in's procedures, every second-level view and every app procedure re-created
# (CREATE OR ALTER), the Simulate procedure dropped, then the refresh; in parts of at most 150 KB, run in order
MIG9_STAGES.update(split_stage(
    "mig9_2_objects",
    "MIG-9 stage 2: app functions, the rules stand-in's procedures, second-level views and app procedures re-created; "
    "the Simulate procedure dropped; a refresh of every app view and function at the end",
    MIG9_FUNCTIONS + mig9_standin() + [f"db/views/{v}.sql" for v in SECOND_LEVEL_VIEWS] + mig9_procs()
    + ["db/maintenance/mig9_drop_simulate.sql"],
    tail=["db/maintenance/refresh_app_modules.sql"],
))
# stage 3: the tests on the seed (rolled back; PASS / FAIL / SKIP and counts only), in parts of at most 150 KB
MIG9_STAGES.update(split_stage(
    "mig9_3_tests",
    "MIG-9 stage 3: tests on the seed (rolled back; PASS / FAIL / SKIP and counts only)",
    ["db/tests/t_app_schema.sql", "db/tests/t_view_layer.sql", "db/tests/t_cutover_reads.sql",
     "db/tests/t_request_targets.sql", "db/tests/t_request_lifecycle.sql", "db/tests/t_request_views.sql",
     "db/tests/t_request_reads.sql", "db/tests/t_request_approval_rules.sql",
     "db/tests/t_equipment_search.sql", "db/tests/t_equipment_read.sql", "db/tests/t_apply_approved.sql",
     "db/tests/t_ingest_gold_events.sql", "db/tests/t_gold_admin.sql", "db/tests/t_rules_standin.sql",
     "db/tests/t_rule_wrappers.sql", "db/tests/t_rule_reads.sql", "db/tests/t_rule_results_to_requests.sql"],
))

# MIG-9 ran in Fabric on 27 Nov (PLAN_3.0/08): its bundles are frozen from APP-9a on, because APP-9a edits files they list
# (stage 2 re-creates every app procedure, so a new procedure would make them stale).
MIG9_FROZEN = True

# APP-9a Admin (27-28 Nov). Run app9a_1 -> app9a_2 -> app9a_3 (PLAN_3.0/your_steps/APP-9a.md).
APP9A_DIST = DIST / "app9a"
APP9A_STAGES: dict[str, tuple[str, list[str]]] = {
    "app9a_1_schema": (
        "APP-9a stage 1: migration 0015 (principal_identity: invited people without a user id, e-mail unique; access_request, "
        "role_search_column, admin_audit_log)",
        ["db/migrations/0015_admin.sql"],
    ),
}
APP9A_STAGES.update(split_stage(
    "app9a_2_objects",
    "APP-9a stage 2: the registration rule (a person needs a linked user id), the route check, the Admin functions and "
    "procedures, Request access, the search columns by role; a refresh of every app view and function at the end",
    ["db/procs/fn_requester_rights.sql", "db/procs/fn_return_candidates.sql", "db/procs/fn_active_admins.sql",
     "db/procs/fn_profit_center_choices.sql", "db/views/vw_route_check.sql", "db/procs/usp_principal_profile.sql",
     "db/procs/usp_admin_audit_write.sql", "db/procs/usp_admin_people.sql", "db/procs/usp_admin_person_save.sql",
     "db/procs/usp_access_request_create.sql", "db/procs/usp_access_request_mine.sql", "db/procs/usp_access_request_decide.sql",
     "db/procs/usp_admin_membership_set.sql", "db/procs/usp_admin_groups.sql", "db/procs/usp_admin_assignments.sql",
     "db/procs/usp_admin_assignment_save.sql", "db/procs/usp_admin_roles.sql", "db/procs/usp_admin_role_save.sql",
     "db/procs/usp_admin_routes.sql", "db/procs/usp_admin_route_save.sql", "db/procs/usp_admin_reference.sql",
     "db/procs/usp_admin_search_columns.sql", "db/procs/usp_admin_search_columns_save.sql",
     "db/procs/usp_search_default_columns.sql", "db/procs/usp_admin_audit.sql"],
    tail=["db/maintenance/refresh_app_modules.sql"],
))
APP9A_STAGES.update(split_stage(
    "app9a_3_tests",
    "APP-9a stage 3: tests on the seed (rolled back; PASS / FAIL / SKIP and counts only): the schema, the three Admin tests, "
    "and the earlier tests whose objects changed (identity, approval rules, route resolution)",
    ["db/tests/t_app_schema.sql", "db/tests/t_admin_people.sql", "db/tests/t_admin_access.sql",
     "db/tests/t_admin_search_columns.sql", "db/tests/t_identity_resolve.sql", "db/tests/t_route_resolve.sql",
     "db/tests/t_request_approval_rules.sql"],
))

# APP-9a's SQL ran in Fabric on 27 Nov (PLAN_3.0/08): frozen from APP-7a on, because APP-7a edits files they list.
APP9A_FROZEN = True

# APP-7a Field view (27-29 Nov). Run app7a_0 (counts, any time) -> app7a_1 -> app7a_2 -> app7a_3
# (PLAN_3.0/your_steps/APP-7a.md).
APP7A_DIST = DIST / "app7a"
APP7A_STAGES: dict[str, tuple[str, list[str]]] = {
    "app7a_0_counts": (
        "APP-7a step 0: count K8, the Field view location cascade (D-107, DA-47); aggregates only, reads only",
        ["db/checks/app7a_cascade_counts.sql"],
    ),
    "app7a_1_schema": (
        "APP-7a stage 1: migration 0016 (field catalogue INTEGER / ATTRIBUTE / form_label; visit search mode and checks; "
        "VALUE_ENTERED and request_outcome; indexes), seed 0117 (the field form's catalogue rows, FIELD_CASCADE_LEVELS)",
        ["db/migrations/0016_field_view.sql", "db/seed/0117_field_catalog_v3.sql"],
    ),
    "app7a_1b_setting": (
        "APP-7a stage 1b: seed 0118, the Field view's sub asset is the profit centre (D-111, counts K8 and K9)",
        ["db/seed/0118_field_cascade_pc.sql"],
    ),
}
APP7A_STAGES.update(split_stage(
    "app7a_2_objects",
    "APP-7a stage 2: the cascade function, ATLAS attribute targets, the field-visit exception in request create, the "
    "verification % view and Equipment search, the Field view procedures and the photo index; a refresh at the end",
    ["db/procs/fn_field_cascade_levels.sql", "db/procs/fn_request_targets.sql",
     "db/views/vw_verification_score.sql", "db/views/vw_equipment_search.sql",
     "db/procs/usp_request_create.sql", "db/procs/usp_field_locations.sql", "db/procs/usp_field_nearest.sql",
     "db/procs/usp_field_equipment.sql", "db/procs/usp_field_form.sql", "db/procs/usp_field_form_lists.sql",
     "db/procs/usp_field_submission_read.sql", "db/procs/usp_field_verification_submit.sql",
     "db/procs/usp_file_register.sql", "db/procs/usp_file_list.sql", "db/procs/usp_file_get.sql",
     "db/procs/usp_equipment_verification.sql"],
    tail=["db/maintenance/refresh_app_modules.sql"],
))
APP7A_STAGES.update(split_stage(
    "app7a_3_tests",
    "APP-7a stage 3: tests on the seed (rolled back; PASS / FAIL / SKIP and counts only): the schema, the three Field view "
    "tests, and the earlier tests whose objects changed (targets, request lifecycle, Equipment search)",
    ["db/tests/t_app_schema.sql", "db/tests/t_field_submission.sql", "db/tests/t_verification_score.sql",
     "db/tests/t_file_register.sql", "db/tests/t_request_targets.sql", "db/tests/t_request_lifecycle.sql",
     "db/tests/t_equipment_search.sql"],
))

# APP-7a's SQL ran in Fabric on 27-28 Nov (PLAN_3.0/08, steps 1 to 4b): frozen from APP-7b on, because APP-7b edits files
# they list (usp_file_register, and stage 2 re-creates every app procedure).
APP7A_FROZEN = True

# APP-7b New heater request (29 Nov-). Run app7b_1 -> app7b_2 -> app7b_3 (PLAN_3.0/your_steps/APP-7b.md).
APP7B_DIST = DIST / "app7b"
APP7B_STAGES: dict[str, tuple[str, list[str]]] = {
    "app7b_1_seed": (
        "APP-7b stage 1: seed 0119 (the P&ID tag field, submit tier 1, NEW_EQUIPMENT_SAP_FALLBACK; D-113, D-114)",
        ["db/seed/0119_new_heater.sql"],
    ),
    "app7b_1b_schema": (
        "APP-7b stage 1b: migration 0017, app.field_submission.submission_kind nvarchar(12) -> nvarchar(16) ('NEW_EQUIPMENT' has "
        "13 characters; found by t_new_record), and the schema test again",
        ["db/migrations/0017_field_submission_kind.sql", "db/tests/t_app_schema.sql"],
    ),
}
APP7B_STAGES.update(split_stage(
    "app7b_2_objects",
    "APP-7b stage 2: the new heater fields and checks, parent search, candidates, form, read, submit, Details for SAP; the "
    "final-approval check and column fix (D-115, D-119), the resubmit redirect, a new heater's photos; a refresh at the end",
    ["db/procs/fn_new_record_fields.sql", "db/procs/fn_new_record_problem.sql", "db/procs/fn_new_record_missing.sql",
     "db/procs/usp_new_record_parent_search.sql", "db/procs/usp_new_record_candidates.sql", "db/procs/usp_new_record_form.sql",
     "db/procs/usp_new_record_read.sql", "db/procs/usp_new_record_submit.sql", "db/procs/usp_new_record_complete.sql",
     "db/procs/usp_request_decide.sql", "db/procs/usp_request_resubmit.sql", "db/procs/usp_file_register.sql",
     "db/procs/usp_file_list.sql"],
    tail=["db/maintenance/refresh_app_modules.sql"],
))
APP7B_STAGES.update(split_stage(
    "app7b_3_tests",
    "APP-7b stage 3: tests on the seed (rolled back; PASS / FAIL / SKIP and counts only): the new heater test, and the earlier "
    "tests whose objects changed (request lifecycle: decide and resubmit; photos)",
    ["db/tests/t_new_record.sql", "db/tests/t_request_lifecycle.sql", "db/tests/t_file_register.sql"],
))

# APP-7b's SQL ran in Fabric on 29 Nov (PLAN_3.0/08, steps 1 to 3): frozen from APP-12 on, because APP-12 edits files they
# list (usp_request_decide, usp_request_resubmit, t_app_schema).
APP7B_FROZEN = True

# APP-12 New field request (29 Nov-). Run app12_0 (counts, any time) -> app12_1 -> app12_2 -> app12_3
# (PLAN_3.0/your_steps/APP-12.md).
APP12_DIST = DIST / "app12"
APP12_STAGES: dict[str, tuple[str, list[str]]] = {
    "app12_0_counts": (
        "APP-12 step 0: count K10, HEATING_METHOD's classes in SAP's class list and whether the name exists (D-121, D-124, "
        "D-127); aggregates only, reads only",
        ["db/checks/app12_counts.sql"],
    ),
    "app12_1_schema": (
        "APP-12 stage 1: migration 0018 (app.characteristic_request re-created in the client's format, its class and value "
        "tables), and the schema test",
        ["db/migrations/0018_characteristic_request.sql", "db/tests/t_app_schema.sql"],
    ),
}
APP12_STAGES.update(split_stage(
    "app12_2_objects",
    "APP-12 stage 2: the class list and the 'already exists' check, the new field form, matches, submit and read; only admins "
    "decide (50146), the resubmit redirect (50168), notifications to the admins, approved new fields closed in the queue; a "
    "refresh at the end",
    ["db/procs/fn_characteristic_class_list.sql", "db/procs/fn_characteristic_matches.sql",
     "db/procs/usp_characteristic_request_form.sql", "db/procs/usp_characteristic_request_matches.sql",
     "db/procs/usp_notification_enqueue.sql", "db/procs/usp_characteristic_request_submit.sql",
     "db/procs/usp_characteristic_request_read.sql", "db/views/vw_request_queue.sql", "db/procs/fn_request_actions.sql",
     "db/procs/usp_request_queue.sql", "db/procs/usp_request_decide.sql", "db/procs/usp_request_resubmit.sql"],
    tail=["db/maintenance/refresh_app_modules.sql"],
))
APP12_STAGES.update(split_stage(
    "app12_3_tests",
    "APP-12 stage 3: tests on the seed (rolled back; PASS / FAIL / SKIP and counts only): the new field test, and the earlier "
    "tests whose objects changed (decide, resubmit, request actions, the queue, notifications; the new heater flow)",
    ["db/tests/t_characteristic_request.sql", "db/tests/t_request_lifecycle.sql", "db/tests/t_request_approval_rules.sql",
     "db/tests/t_request_views.sql", "db/tests/t_request_reads.sql", "db/tests/t_new_record.sql"],
))

# APP-12's SQL ran in Fabric on 29 Nov (PLAN_3.0/08): frozen from APP-8 on, like the phases before it.
APP12_FROZEN = True

# APP-8 Home (29 Nov-). Run app8_1 -> app8_2 (PLAN_3.0/your_steps/APP-8.md). No schema change (D-136).
APP8_DIST = DIST / "app8"
APP8_STAGES: dict[str, tuple[str, list[str]]] = {
    "app8_1_objects": (
        "APP-8 stage 1: the Home read app.usp_home_summary (D-130 to D-136); a refresh at the end",
        ["db/procs/usp_home_summary.sql", "db/maintenance/refresh_app_modules.sql"],
    ),
    "app8_2_tests": (
        "APP-8 stage 2: the Home test on the seed (rolled back; PASS / FAIL / SKIP and counts only)",
        ["db/tests/t_home_summary.sql"],
    ),
}

# APP-8's SQL ran in Fabric on 29 Nov (PLAN_3.0/08): frozen from APP-9b on, like the phases before it.
APP8_FROZEN = True

# APP-9b EVOLVE export (29 Nov-, D-137 to D-140). Run app9b_1 -> app9b_2 (PLAN_3.0/your_steps/APP-9b.md). No schema change:
# the procedures read the first-level views over evolve.* and gold.applied_change built in step 2.2.
APP9B_DIST = DIST / "app9b"
APP9B_STAGES: dict[str, tuple[str, list[str]]] = {
    "app9b_1_objects": (
        "APP-9b stage 1: the EVOLVE export reads (batches, lines, waiting for a file, the file's place; admins only); a "
        "refresh at the end",
        ["db/procs/usp_export_batches.sql", "db/procs/usp_export_lines.sql", "db/procs/usp_export_pending.sql",
         "db/procs/usp_export_file.sql", "db/maintenance/refresh_app_modules.sql"],
    ),
    "app9b_2_tests": (
        "APP-9b stage 2: the export test on the seed (rolled back; PASS / FAIL / SKIP and counts only)",
        ["db/tests/t_export_reads.sql"],
    ),
}

# V4-1 view fixes (2 Dec, Goal 4, D-149): his spec v0.3 of 1 Dec (handoff v0.4 section 4). The first-level views are
# regenerated by tools/gen_de_views.py from the 2 Dec metadata; only these five changed. Run v41_1 -> v41_2
# (PLAN_3.0/your_steps/V4-1.md).
V41_DIST = DIST / "v41"
V41_STAGES: dict[str, tuple[str, list[str]]] = {
    "v41_1_views": (
        "V4-1 stage 1: new app.vw_ref_class; app.vw_ref_cost_center, vw_sap_floc, vw_gold_floc and "
        "vw_rules_class_combination_map regenerated on his spec v0.3; a refresh at the end",
        ["db/views/l1/vw_ref_class.sql", "db/views/l1/vw_ref_cost_center.sql", "db/views/l1/vw_sap_floc.sql",
         "db/views/l1/vw_gold_floc.sql", "db/views/l1/vw_rules_class_combination_map.sql",
         "db/maintenance/refresh_app_modules.sql"],
    ),
    "v41_2_tests": (
        "V4-1 stage 2: the view-layer test (every first-level view against his live table; PASS / FAIL and counts only)",
        ["db/tests/t_view_layer.sql"],
    ),
}

# V4-5 rules switch (2 Dec, Goal 4, D-150). Run v45_1 -> switch_rules_to_de.sql -> copy_demo_rules_to_de.sql -> v45_2
# (PLAN_3.0/your_steps/V4-5.md). The two maintenance scripts run on their own (not bundled): they name dev and rules.
V45_DIST = DIST / "v45"
V45_STAGES: dict[str, tuple[str, list[str]]] = {
    "v45_1_objects": (
        "V4-5 stage 1: the five rules-engine views over his rules tables; the test wrapper reads his TESTED / fixture "
        "status; Run now makes no requests while RULE_RUN_REQUESTS = OFF; a refresh at the end",
        ["db/views/l1/vw_rules_business_rule.sql", "db/views/l1/vw_rules_business_rule_class.sql",
         "db/views/l1/vw_rules_rule_run.sql", "db/views/l1/vw_rules_rule_result.sql", "db/views/l1/vw_rules_rule_fixture.sql",
         "db/procs/usp_rule_test.sql", "db/procs/usp_rules_run_now.sql", "db/maintenance/refresh_app_modules.sql"],
    ),
    "v45_1b_guard": (
        "V4-5 stage 1b (D-151): app.usp_request_from_rule_results makes requests only when RULE_RUN_REQUESTS = ON, for "
        "every caller (Run now, his pipeline, a call by hand); Run now: a missing setting counts as OFF",
        ["db/procs/usp_request_from_rule_results.sql", "db/procs/usp_rules_run_now.sql",
         "db/maintenance/refresh_app_modules.sql"],
    ),
    "v45_3_targets": (
        "V4-5 stage 3 (D-153, D-154): header targets match his field map (gold.equipment); FIRED_UNFIRED becomes an ATLAS "
        "attribute field (values FIRED, UNFIRED, UNKNOWN); a rule naming an attribute without a class maps to that field; "
        "a refresh; then the targets test",
        ["db/procs/fn_request_targets.sql", "db/procs/fn_value_check.sql", "db/procs/fn_rule_target_code.sql",
         "db/seed/0120_fired_unfired_attribute.sql", "db/maintenance/refresh_app_modules.sql",
         "db/tests/t_request_targets.sql"],
    ),
    "v45_2_tests": (
        "V4-5 stage 2: the view-layer test (now 40 views on his tables) and the rule tests (SKIP on his engine, D-150 F)",
        ["db/tests/t_view_layer.sql", "db/tests/t_rule_wrappers.sql", "db/tests/t_rule_reads.sql",
         "db/tests/t_rules_standin.sql", "db/tests/t_rule_results_to_requests.sql"],
    ),
}

# V4-3a "Details for SAP" (2 Dec, Goal 4, D-155): his standard class is the identity class picker. Run v43a_1
# (PLAN_3.0/your_steps/V4-3.md).
V43_DIST = DIST / "v43"
V43_STAGES: dict[str, tuple[str, list[str]]] = {
    "v43a_1_new_heater": (
        "V4-3a: the new heater form takes his 9 required creation columns without asking the standard class twice; a "
        "refresh; then the new-heater test",
        ["db/procs/fn_new_record_fields.sql", "db/maintenance/refresh_app_modules.sql", "db/tests/t_new_record.sql"],
    ),
    "v43b_1_class_lists": (
        "V4-3b (D-156): every class picker and class check reads his ref.class (622 classes, the 14 without "
        "characteristics included); class descriptions too; a refresh; then the four tests that touch class lists",
        ["db/procs/fn_characteristic_class_list.sql", "db/procs/fn_new_record_problem.sql", "db/procs/fn_request_targets.sql",
         "db/procs/fn_value_check.sql", "db/procs/usp_field_form_lists.sql", "db/procs/usp_new_record_form.sql",
         "db/procs/usp_request_form_options.sql", "db/procs/usp_equipment_detail.sql", "db/procs/usp_floc_detail.sql",
         "db/maintenance/refresh_app_modules.sql",
         "db/tests/t_request_targets.sql", "db/tests/t_characteristic_request.sql", "db/tests/t_new_record.sql",
         "db/tests/t_field_submission.sql"],
    ),
    "v43b_2_field_test": (
        "V4-3b fix: t_field_submission picks a heater that is not flagged for deletion (his POV_HEATER definition 1 "
        "includes them; the field form leaves them out)",
        ["db/tests/t_field_submission.sql"],
    ),
}

# V4-RC approval checks against handoff v0.4 (2 Dec, D-157, D-158): check 7 BUILD_WILL_ACCEPT; the attribute value read
# where his build reads it. Run v4rc_1_checks (PLAN_3.0/your_steps/V4-RC.md).
V4RC_DIST = DIST / "v4rc"
V4RC_STAGES: dict[str, tuple[str, list[str]]] = {
    "v4rc_1_checks": (
        "V4-RC (D-157, D-158): approval check 7 BUILD_WILL_ACCEPT (his NOT_ELIGIBLE reasons the app can see); "
        "app.vw_equipment_attribute without the fallback list and without #ATLAS where a class is mapped; a refresh; "
        "then the tests that touch the checks and the attribute view",
        ["db/views/vw_equipment_attribute.sql", "db/procs/fn_request_checks.sql",
         "db/maintenance/refresh_app_modules.sql",
         "db/tests/t_request_checks.sql", "db/tests/t_request_lifecycle.sql", "db/tests/t_request_reads.sql",
         "db/tests/t_equipment_search.sql"],
    ),
    "v4rc_2_checks_test": (
        "V4-RC fix: t_request_checks K2 reads check 7 through OUTER APPLY (a function cannot take an outer column in a "
        "JOIN, Msg 4104); samples 100 requests instead of 300",
        ["db/tests/t_request_checks.sql"],
    ),
    "v4rc_3_units": (
        "V4-RC (D-163): check 4 passes where SAP defines no unit (unitless); it fails only on the app's own catalogue "
        "fields; a refresh; then t_request_checks (K6 new)",
        ["db/procs/fn_request_checks.sql", "db/maintenance/refresh_app_modules.sql", "db/tests/t_request_checks.sql"],
    ),
}

# FROZEN stages: their db/dist files are history, never rebuilt and never checked.
#   APP-1 to APP-4 (14-19 Nov): frozen from MIG-2 on, because MIG-2 rewrote many of the source files they list.
#   MIG-0 to MIG-7 and APP-5 (22-24 Nov): frozen from the read cutover on (26 Nov, D-94), because the cutover rewrites the
#   first-level views and several procedures they list. The user deletes them at the end of the cutover (git keeps them),
#   together with the mig6_switch_* and mig7_switch_rules_* files, which are no longer generated (D-92: no switch).
LEGACY_STAGE = re.compile(r"^(?:app[1-5]|mig\d)_")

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
# A first-level view file (PLAN_3.0/03 section 3.1, D-92): exactly one SELECT of plain columns, aliased t, from
#   - the data engineer's own table <schema>.<table> (generated by tools/gen_de_views.py), or
#   - for the rules-engine views only, the rules stand-in's storage dev.rules_<table> (D-77, until his engine lands).
L1_SHAPE = re.compile(
    r"^\s*CREATE\s+OR\s+ALTER\s+VIEW\s+app\.vw_(?P<view>[a-z0-9_]+)\s+AS\s+SELECT\s+(?P<cols>.+?)\s+"
    r"FROM\s+(?P<schema>[a-z]+)\.(?P<src>[a-z0-9_]+)\s+AS\s+t\s*;?\s*$",
    re.I | re.S,
)
L1_STANDIN = {"rules_business_rule", "rules_business_rule_class", "rules_rule_run", "rules_rule_result", "rules_rule_fixture"}
L1_FORBIDDEN = re.compile(r"\b(JOIN|WHERE|UNION|GROUP|HAVING|ORDER|APPLY|TOP|DISTINCT|OVER)\b", re.I)
# app.approved_change and app.approved_change_value are append-only (03 section 7 rule 6).
APPROVED_WRITE = re.compile(
    r"\b(?:UPDATE|DELETE\s+(?:FROM\s+)?|DELETE\s+\w+\s+FROM|TRUNCATE\s+TABLE|MERGE\s+(?:INTO\s+)?)\s*app\.approved_change(?:_value)?\b",
    re.I,
)
# The only files that may update or delete them: the cutover purge of synthetic rows, the one-off removal of test
# approvals before REQUEST goes on (D-143, D-148), and tests (which roll back and check that the trigger refuses).
APPROVED_WRITE_ALLOWED = ("db/dev/mig6_purge_synthetic.sql", "db/maintenance/purge_test_approvals.sql", "db/tests/")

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
                "SELECT <columns> FROM <schema>.<table> AS t` (PLAN_3.0/03 section 3.1)"]
    problems = []
    view, schema, src = m.group("view").lower(), m.group("schema").lower(), m.group("src").lower()
    if schema == "dev":
        if view not in L1_STANDIN or src != view:
            problems.append(f"only the rules-engine views read the rules stand-in (dev.<rules_table>, D-77); app.vw_{view} "
                            f"must read his table {view.replace('_', '.', 1)} directly (D-92)")
    elif schema not in DE_SCHEMAS:
        problems.append(f"{schema}.{src} is not a data-engineer schema ({', '.join(DE_SCHEMAS)})")
    elif f"{schema}_{src}" != view:
        problems.append(f"view app.vw_{view} must read {view.replace('_', '.', 1)}, not {schema}.{src}")
    if Path(rel).stem != f"vw_{view}":
        problems.append(f"file name must be vw_{view}.sql")
    bad = L1_FORBIDDEN.search(code)
    if bad or len(re.findall(r"\bSELECT\b", code, re.I)) != 1:
        problems.append(f"a first-level view is a plain column copy: no {bad.group(1) if bad else 'second SELECT'}")
    return problems


def read_source(rel: str, check_boundary: bool = False) -> str:
    if rel.startswith(CUTOVER_TAG + ":"):
        # the file as it was at the tag: the rollback bundle (D-94). Read with git; never checked against the new rules.
        try:
            text = subprocess.run(["git", "show", rel], cwd=ROOT, capture_output=True, check=True).stdout.decode("utf-8")
        except (OSError, subprocess.CalledProcessError) as err:
            raise ValueError(f"{rel}: cannot read it from git (is the tag {CUTOVER_TAG} there? `git tag --list {CUTOVER_TAG}`): {err}")
        check_boundary = False
    else:
        path = ROOT / rel
        if not path.is_file():
            raise ValueError(f"{rel}: file not found")
        text = path.read_text(encoding="utf-8")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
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
        outputs = [(DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                   for stage, (title, sources) in STAGES.items() if stage not in frozen]
        if CUTOVER_FROZEN:
            for stage in CUTOVER_STAGES:
                if not (CUTOVER_DIST / f"{stage}.sql").is_file():
                    raise ValueError(f"{stage}: frozen read-cutover stage but db/dist/cutover/{stage}.sql is missing; restore it from git")
        else:
            outputs += [(CUTOVER_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in CUTOVER_STAGES.items()]
        if MIG9_FROZEN:
            # the split into parts depends on today's files, so the frozen bundles are checked as a folder, not by name
            if not any(MIG9_DIST.glob("mig9_*.sql")):
                raise ValueError("MIG-9 is frozen but db/dist/mig9/ holds no bundle; restore it from git")
        else:
            outputs += [(MIG9_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in MIG9_STAGES.items()]
        if APP9A_FROZEN:
            if not any(APP9A_DIST.glob("app9a_*.sql")):
                raise ValueError("APP-9a is frozen but db/dist/app9a/ holds no bundle; restore it from git")
        else:
            outputs += [(APP9A_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in APP9A_STAGES.items()]
        if APP7A_FROZEN:
            if not any(APP7A_DIST.glob("app7a_*.sql")):
                raise ValueError("APP-7a is frozen but db/dist/app7a/ holds no bundle; restore it from git")
        else:
            outputs += [(APP7A_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in APP7A_STAGES.items()]
        if APP7B_FROZEN:
            if not any(APP7B_DIST.glob("app7b_*.sql")):
                raise ValueError("APP-7b is frozen but db/dist/app7b/ holds no bundle; restore it from git")
        else:
            outputs += [(APP7B_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in APP7B_STAGES.items()]
        if APP12_FROZEN:
            if not any(APP12_DIST.glob("app12_*.sql")):
                raise ValueError("APP-12 is frozen but db/dist/app12/ holds no bundle; restore it from git")
        else:
            outputs += [(APP12_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in APP12_STAGES.items()]
        if APP8_FROZEN:
            if not any(APP8_DIST.glob("app8_*.sql")):
                raise ValueError("APP-8 is frozen but db/dist/app8/ holds no bundle; restore it from git")
        else:
            outputs += [(APP8_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                        for stage, (title, sources) in APP8_STAGES.items()]
        outputs += [(APP9B_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                    for stage, (title, sources) in APP9B_STAGES.items()]
        outputs += [(V41_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                    for stage, (title, sources) in V41_STAGES.items()]
        outputs += [(V45_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                    for stage, (title, sources) in V45_STAGES.items()]
        outputs += [(V43_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                    for stage, (title, sources) in V43_STAGES.items()]
        outputs += [(V4RC_DIST / f"{stage}.sql", build(stage, title, sources), len(sources))
                    for stage, (title, sources) in V4RC_STAGES.items()]
        for target, text, n_sources in outputs:
            if args.check:
                current = target.read_text(encoding="utf-8") if target.is_file() else None
                if current != text:
                    stale.append(target.relative_to(ROOT).as_posix())
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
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
