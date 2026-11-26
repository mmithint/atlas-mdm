# db/

All SQL for the ATLAS database (`ATLAS_SQL_DB` in Fabric). Since 26 Nov 2026 the plan is `PLAN_3.0/` in the project folder `OxyProject -Info`. Conventions (names, keys, types, migrations) are in `PLAN_3.0/03_Architecture_and_Contracts.md` §7 and its Appendix B (the old `FINAL PLAN/01` §5); columns of every `app` table and view are in `PLAN_3.0/09_App_Data_Dictionary.md`. Older citations in code comments (`FINAL PLAN/…`, `FINAL_PLAN_2.0/…`) are mapped to their new home in `PLAN_3.0/00_README.md` §6. This file only says what each folder is for.

| Folder | Holds | Written by |
|---|---|---|
| `migrations/` | numbered, re-runnable table scripts (`0001_…`); never edited after they have run | app track |
| `procs/` | `app.usp_*` stored procedures, each `CREATE OR ALTER` | app track |
| `views/` | `app.vw_*` second-level views (read only `app` tables and first-level views), each `CREATE OR ALTER` | app track |
| `views/l1/` | **first-level views** `app.vw_<schema>_<table>`, one per data-engineer table: a plain column copy of `dev.<schema>_<table>` (from MIG-1). The **only** app files that may name a data-engineer schema, and only through the generated switch file (below) | app track |
| `seed/` | configuration rows (roles, groups, routes, field catalogue, settings) | app track |
| `seed/local/` | people's e-mails and other local-only rows. **Git-ignored; never committed** | you |
| `dev/` | spike and probe scripts, the old synthetic gold stub (dropped in MIG-3), the 0008 backups (`dev.bak0008_*`) | app track |
| `dev/mirror/` | **the stand-in for gold** (from MIG-1, decision D-53): `dev.<schema>_<table>` copies of the data engineer's tables in the handoff's shape, synthetic rows with negative ATLAS ids, and `dev.usp_build_golden`. Never in a data-engineer schema | app track |
| `de/<schema>/` | the data engineer's DDL and procedures for `sap`, `ref`, `gold`, `rules`, `evolve`, `cfg` (handoff G-18). The app never writes these schemas | data engineer |
| `gold/` | superseded by `de/` (empty) | — |
| `tests/` | `t_*.sql` scripts that print `OK` / `FAIL` lines and a final `RESULT:` line; from MIG-1 they run in fixture mode (synthetic rows only, rolled back) | app track (data engineer: `de/` has its own `t_de_contract.sql`) |
| `dist/` | **generated** bundles of the files above, one paste per stage (`app1_1_migrations.sql` …, `mig0_probe.sql` …), and from MIG-1 the two switch files `mig6_switch_to_gold.sql` / `mig6_switch_to_dev.sql`. Never edit; rebuild with `python tools/bundle_sql.py` | `tools/bundle_sql.py` |

Run order and how to run a file: `PLAN_3.0/13_Runbook.md` RB-02. No client row data is ever stored in this repository.

## Conventions every script follows

- One batch per file, **no `GO`** (the Fabric SQL editor's support for it is not confirmed). `CREATE OR ALTER` procedure, function and view files hold that one statement only; anything conditional uses `EXEC (N'…')`.
- Fabric SQL engine rules found in APP-1 (filtered-index predicates, `PRINT` takes plain values only): `PLAN_3.0/03` Appendix B (was `FINAL PLAN/01` §5).
- Starts with the engine guard (stops in the SQL analytics endpoint or a warehouse) and prints `OK` / `FAIL` / `INFO` lines; tests end with `<name> RESULT: …`.
- Tables: one column per line inside `CREATE TABLE app.<name> ( … );`, so `tools/schema_check.py` can compare them with the data dictionary. A later migration changes a table only with `DROP TABLE` + `CREATE TABLE` or `ALTER TABLE … ADD / DROP COLUMN / ALTER COLUMN` (never `sp_rename`); the tool replays them in order.
- **Gold v2 boundary rules** (`PLAN_3.0/03` §7), enforced by `bundle_sql.py` for every stage from `mig0` on: only `views/l1/` files may name `sap.`, `ref.`, `gold.`, `rules.`, `evolve.`, `cfg.` (so never use those six words as table aliases); a first-level view file is exactly `CREATE OR ALTER VIEW app.vw_<x> AS SELECT <columns> FROM dev.<x> AS t`; nothing updates, deletes, merges or truncates `app.approved_change` / `app.approved_change_value` except `dev/mig6_purge_synthetic.sql` and tests. Synthetic ATLAS ids are negative.
- Seeds are re-runnable (`INSERT … WHERE NOT EXISTS`, never an overwrite of something an admin changed). People, e-mails and user ids live **only** in `seed/local/`.
- Test data is obviously fake (`SYN-…` heaters, `@example.test` people) and tests that insert roll back.

## Tools (`tools/`, offline, standard library only)

| Tool | What it does |
|---|---|
| `schema_check.py` | replays `db/migrations` and compares the result with the data dictionary (name, type, null, identity, order); default dictionary: `PLAN_3.0/09_App_Data_Dictionary.md` (since 26 Nov 2026). `--emit-test` writes a test (`tests/t_app_schema.sql` is the version-1 one; MIG-2 writes the version-2 one) |
| `gen_ref46_seed.py` | reads the REF-46 extract and writes `seed/0101`–`0105` (never reads or writes e-mails) |
| `bundle_sql.py` | builds `dist/*.sql` and checks the engine and boundary rules; from MIG-1 also generates the two switch files from `views/l1/`; `--check` fails when they are out of date |

## MIG-7 files (24 Nov): the rules stand-in and the rule wrappers

| Kind | Files |
|---|---|
| Mirror tables (generated) | `dev/mirror/de_mirror_ddl.sql` now also creates the five tables only the rules stand-in reads (`dev.sap_equipment`, `dev.sap_floc`, `dev.rules_class_combination_map`, `dev.rules_value_alias`, `dev.rules_data_correction`; D-55) and `dev.rules_rule_fixture` (DA-15). On a mirror in use: `dev/mirror/de_mirror_ddl_standin.sql` creates only what is missing |
| Mock rows | `dev/mirror/de_mirror_seed_standin.sql` (loads each empty table; data plan in its header) |
| Stand-in procedures | `dev/mirror/usp_rules_exec.sql` (the engine core: checks, rolled-back run), `usp_rules_save_draft`, `_test` (also preview), `_publish`, `_retire`, `_run`, `_validate_change` |
| App side | `procs/fn_rules_source.sql`, `fn_rule_rights.sql`, the wrappers `usp_rule_save_draft`, `_test`, `_preview`, `_publish`, `_retire`, `usp_rules_run_now`, `usp_request_validate`; seed `seed/0114_rules_settings.sql` |
| Tests | `t_rules_standin`, `t_rule_wrappers` |
| Bundles | `dist/mig7_1_standin.sql` to `mig7_4_tests.sql`; the generated G3 switch `mig7_switch_rules_to_real.sql` / `_to_dev.sql` (the four `rules_*` first-level views and `RULES_SOURCE`; the MIG-6 switch leaves them alone) |

Never run `mig1_1_mirror.sql` again on a mirror in use: its `de_mirror_ddl` drops every mirror table (the app's requests point at those rows).

## MIG-1 files (22 Nov)

| Kind | Files |
|---|---|
| Generator | `tools/gen_mirror.py`: one transcription of the handoff §8; writes the four generated items below (`--check` fails when they are out of date). Change a mirror column there, never in the generated files |
| Mirror (generated) | `dev/mirror/de_mirror_ddl.sql`: 20 `dev.<schema>_<table>` tables + `dev.mirror_defect`; drops and re-creates them only |
| Mirror rows | `dev/mirror/de_mirror_seed.sql`: synthetic, deterministic (data plan in its header); loads only into an empty mirror |
| Stand-in procedures | `dev/mirror/usp_build_golden.sql` (REQUEST mode on the mirror), `usp_simulate_gold_event.sql` (SAP lifecycle events), `usp_test_fixture.sql` (fixture STANDIN, ids -900001..) |
| First-level views (generated) | `views/l1/vw_<schema>_<table>.sql` × 20 |
| Function | `procs/fn_gold_source.sql` (DEV / GOLD and the build procedure; a test session always gets DEV) |
| Tests | `t_dev_mirror` (generated; `@against_real = 1` at G1), `t_view_layer` (generated), `t_build_standin` |
| Bundles | `dist/mig1_1_mirror.sql`, `mig1_2_views.sql`, `mig1_3_tests.sql`; and the generated `mig6_switch_to_gold.sql` / `mig6_switch_to_dev.sql` |

## MIG-0 files (22 Nov)

| Kind | Files |
|---|---|
| Probe | `dev/probe_mig0.sql`: P1 append-only trigger (and disable / enable for the purge), P2 fixture flag inside a `UNION ALL` view with timings, P3 `EXEC @proc_name` with OUTPUT, P4 computed column NOT NULL, P5 filtered unique index with eight `AND`ed `<>`, P6 savepoint inside an outer transaction, P7 `UPDLOCK, HOLDLOCK`, P8 view change undone by rollback. Creates and drops only `dev.probe_mig0_*` |
| Bundle | `dist/mig0_probe.sql` |
| Tools | `schema_check.py` (replay, v2 dictionary), `bundle_sql.py` (boundary rules, switch generator) |

## APP-1 files

| Kind | Files |
|---|---|
| Migrations | `0001_schemas` (app, dev), `0002_settings_catalog`, `0003_security` (incl. `app.principal_identity`), `0004_requests`, `0005_evidence`, `0006_rules` (incl. the run-id sequence), `0007_notifications` |
| Seeds | `0101_roles`, `0102_groups`, `0103_routes`, `0104_assignments`, `0105_role_alias` (generated from REF-46); `0106_field_catalog_v1`, `0107_app_settings` |
| Local seed | `seed/local/pov_members.sql` (git-ignored; you fill six values) |
| Procedures and function | `fn_group_for_role` (the one place that chooses a group), `usp_identity_resolve`, `usp_principal_profile`, `usp_route_resolve` |
| Views | `vw_route_check`, `vw_group_member_count` |
| Stub (temporary) | `dev/gold_stub.sql`, `dev/merge_stub.sql`, `dev/drop_stub.sql` (removes only objects marked `-- ATLAS-STUB`) |
| Tests | `t_app_schema` (generated), `t_security_seed`, `t_identity_resolve`, `t_route_resolve`, `t_gold_contract` |

## APP-2 files

| Kind | Files |
|---|---|
| Views | `vw_field_ownership` (owners per catalogue field, read by S-5 and later S-13), `vw_equipment_search` (the 26 gold columns plus three counters; reads `gold.vw_equipment_current` and `gold.vw_verification_score`, so it needs the gold stub or the real gold first) |
| Tests | `t_field_ownership` (21 checks, agrees with `usp_route_resolve`), `t_equipment_search` (9 checks; inserts three fake requests in a transaction and rolls them back) |
| Bundle | `dist/app2_1_views_tests.sql` (views, then tests) |
| Read procedures (read path C, D-17) | `usp_equipment_search` (searchable columns, closest-match order, row caps, offset paging; refusals 50011 to 50016), `usp_equipment_detail` (four result sets: heater, location, field values, field owners) |
| Test | `t_equipment_read` (12 checks; R8 changes four stub rows inside a transaction and rolls them back) |
| Bundle | `dist/app2_2_read_procs_tests.sql` (the two procedures, then the test; run after `app2_1`) |

## APP-3 files

| Kind | Files |
|---|---|
| Seed (stage 0, decided 16 Nov, D-18) | `0108_equipment_status_values` (EQUIPMENT_USER_STATUS becomes a list: AVFS, NOPE, OPER, DECM, the codes the EVOLVE equipment header accepts; re-runnable, never overwrites an admin's change) |
| Bundle | `dist/app3_0_seed_status.sql` (run after `app1_2`, before the APP-3 procedures and tests). `app1_2` now lists 0101 to 0107 explicitly, so later seeds never change a finished phase's bundle |

## APP-4 files

| Kind | Files |
|---|---|
| Function | `fn_request_actions` (what one person may do with one request, and why not; used by the queue and the detail procedure) |
| Read procedures (read path C, D-17) | `usp_request_queue` (refusals 50311 to 50315), `usp_request_detail` (50301), `usp_notification_list` (50321, 50322), `usp_request_form_options` (50331), `usp_equipment_requests`. Each has an optional `@only_set` (testing aid) |
| Test | `t_request_reads` (13 checks; makes its own people and eight requests inside a transaction and rolls them back) |
| Bundles | `dist/app4_1_read_objects.sql` (function and procedures; run after the APP-3 bundles), `dist/app4_2_request_reads_test.sql` |
| Approval rules of 18 Nov (client: Q-479, Q-465) | New functions `fn_return_candidates` (who a request may be returned to) and `fn_return_rights` (who may resubmit, including orphaned returns); changed APP-3 objects `fn_stage_eligibility` (admin override), `fn_request_checks`, `usp_request_decide` (picked recipient, `decided_as`; 50143 retired), `usp_request_resubmit`, `usp_request_cancel` (submitter or admin). Bundle `dist/app4_0_approval_rules.sql` (run first on a database that has APP-3); test `t_request_approval_rules` (7 checks, bundle `dist/app4_3_approval_rules_test.sql`) |
| Helper (not bundled) | `dev/app4_make_test_requests.sql` (makes up to 50 test requests as you on synthetic heaters; you type your own e-mail in the editor window only) |

## APP-0 spike scripts (`dev/`)

| File | Spike | Run when |
|---|---|---|
| `spike_s2_setup.sql` | S2: creates the empty `dev.spike` table that `sqlPing` writes to and rolls back | before the `sqlPing` test |
| `spike_s3_rule_reader.sql` | S3: proves a read-only user can run draft SQL; prints `PASS` / `FAIL` per step | once, then paste the Messages tab to Claude |
| `probe_engine.sql` | diagnostic: which engine the editor is connected to and which `CREATE TABLE` forms it accepts | only if a spike script fails with Msg 24584 |
| `probe_s7_views.sql`, `probe_s7_views_drop.sql` | S7 follow-up (15 Nov): a control table and four views in schema `dev` for `tools/probe_view_vs_table.ps1`, and their removal | B3c of `your_steps/APP-2.md`; the drop script when the result is recorded |
