/**
 * The Admin functions (APP-9a; PLAN_3.0/11 section 5, ADM-01 to ADM-12) and the two functions of the
 * "not registered yet" notice (ADM-01 registration).
 *
 * Thin, like every function (D-03): check the inputs (types, sizes, a short list of words), find out who is calling
 * from the verified token, run ONE procedure, hand the answer back. Every rule, "admin only" and the lock-out guard
 * included (D-105), is in the procedures (db/procs/usp_admin_*.sql, usp_access_request_*.sql). No function takes the
 * caller's e-mail: it comes from the token through app.usp_identity_resolve (runner.ts).
 *
 * The exception is requestAccess / getMyAccessRequest: their caller is NOT registered yet, so they skip the identity
 * step and pass the verified user id from the token (never one from the browser). The e-mail and name the browser
 * reports are passed as hints; only an admin links the user id to a person (usp_access_request_decide).
 *
 * Names and counts only in the log (runner.ts): e-mails are personal data.
 */
import sql from 'mssql';
import type { ConnectionPool } from 'mssql';

import { callerId } from './identity.js';
import {
  act,
  elapsed,
  envelope,
  invalid,
  isRefusal,
  num,
  on,
  orNull,
  str,
  text,
  whole,
  word,
  InputError,
  MAX_SAFE,
  type Envelope,
  type Row,
} from './runner.js';
import { describeSqlError, openPool } from './sql.js';

// ---------------------------------------------------------------------------
// Rows
// ---------------------------------------------------------------------------

export interface AdminPerson {
  identityId: number;
  email: string;
  displayName: string | null;
  /** INVITED, REQUESTED, ACTIVE, INACTIVE (derived, PLAN_3.0/09 section 3.9). */
  status: string;
  isLinked: boolean;
  isAdmin: boolean;
  invitedBy: string | null;
  invitedAtUtc: string | null;
  boundBy: string | null;
  boundAtUtc: string | null;
  groupKeys: string[];
  directRoles: string[];
}

export interface AccessRequestRow {
  accessRequestId: number;
  userId: string;
  reportedEmail: string;
  reportedName: string | null;
  requestedAtUtc: string | null;
  status: string;
  matchedIdentityId: number | null;
  /** The invited person the e-mail matches (null = matches nobody). */
  matchedEmail: string | null;
  decidedBy: string | null;
  decidedAtUtc: string | null;
  decisionNote: string | null;
}

export interface AdminGroup {
  groupKey: string;
  displayName: string;
  groupSource: string | null;
  isActive: boolean;
  roles: string;
  activeMemberCount: number;
  registeredMemberCount: number;
}

export interface AdminMembership {
  groupKey: string;
  email: string;
  displayName: string | null;
  isActive: boolean;
  /** INVITED, ACTIVE, INACTIVE, UNKNOWN (not in principal_identity). */
  personStatus: string;
  addedBy: string | null;
  addedAtUtc: string | null;
}

export interface AdminAssignment {
  assignmentId: number;
  principalType: string;
  principalKey: string;
  principalDisplayName: string | null;
  roleName: string;
  scopeType: string;
  profitCenters: string[];
  plannerGroupDescription: string | null;
  isActive: boolean;
}

export const ROLE_FLAGS = [
  'can_view',
  'can_submit_requests',
  'can_request_edit_business_rules',
  'can_publish_business_rules',
  'can_request_edit_evidence_guidance',
  'can_publish_evidence_guidance',
  'can_responsible_approve',
  'can_accountable_approve',
  'can_manage_admin',
] as const;
export type RoleFlag = (typeof ROLE_FLAGS)[number];

export interface AdminRole {
  roleName: string;
  description: string | null;
  /** The flags that are on, by their column names (ROLE_FLAGS). */
  flags: string[];
  isActive: boolean;
  assignmentCount: number;
}

export interface AdminRoleAlias {
  aliasName: string;
  roleName: string;
  isAssumption: boolean;
  relatedQuestion: string | null;
  note: string | null;
}

export interface AdminRoute {
  routeId: number;
  routeKey: string | null;
  entityType: string;
  requestAction: string;
  fieldOrCharacteristic: string;
  classScope: string;
  classCodes: string[];
  responsibleRole: string;
  accountableRole: string;
  isActive: boolean;
}

export interface FieldOwnershipRow {
  fieldOwnershipKey: string;
  entityType: string | null;
  fieldCode: string | null;
  label: string | null;
  responsibleRole: string | null;
  accountableRole: string | null;
  routeId: number | null;
}

export interface RouteCheckRow {
  routeCheckKey: string;
  routeId: number;
  entityType: string;
  requestAction: string;
  fieldOrCharacteristic: string;
  classScope: string;
  profitCenterName: string;
  responsibleRole: string | null;
  responsibleGroup: string;
  responsibleMemberCount: number;
  accountableRole: string | null;
  accountableGroup: string;
  accountableMemberCount: number;
  isResolved: boolean;
  hasTwoMembers: boolean;
}

export interface StageRoleName {
  name: string;
  /** ROLE or ALIAS. */
  kind: string;
  roleName: string;
  isActive: boolean;
}

export interface ReferenceRow {
  [column: string]: string | number | boolean | null;
}

export interface SearchColumnMapping {
  roleName: string;
  columnKey: string;
  position: number;
  updatedBy: string | null;
  updatedAtUtc: string | null;
}

export interface AuditRow {
  auditId: number;
  changedAtUtc: string | null;
  changedBy: string;
  area: string;
  objectKey: string;
  action: string;
  oldValueJson: string | null;
  newValueJson: string | null;
}

// ---------------------------------------------------------------------------
// Answers
// ---------------------------------------------------------------------------

export type AdminPeopleResult = Envelope & { people: AdminPerson[]; accessRequests: AccessRequestRow[] };
export type AdminGroupsResult = Envelope & { groups: AdminGroup[]; memberships: AdminMembership[] };
export type AdminAssignmentsResult = Envelope & { assignments: AdminAssignment[]; profitCenters: string[] };
export type AdminRolesResult = Envelope & { roles: AdminRole[]; aliases: AdminRoleAlias[] };
export type AdminRoutesResult = Envelope & {
  routes: AdminRoute[];
  ownership: FieldOwnershipRow[];
  routeCheck: RouteCheckRow[];
  stageRoles: StageRoleName[];
};
export type AdminReferenceResult = Envelope & {
  area: string | null;
  /** DOMAINS: field-to-list rows; FIELD_MAP: the sheet columns; CLASSES / CLASS_VALUES: the rows. */
  rows: ReferenceRow[];
  /** DOMAINS only: the list values. */
  values: ReferenceRow[];
  rowCount: number;
  truncated: boolean;
  /** FIELD_MAP only: false = "not configured by the data engineer yet" (GS9). */
  isConfigured: boolean | null;
};
export type RoleSearchColumnsResult = Envelope & { mappings: SearchColumnMapping[]; allowedColumns: string[] };
export type MySearchColumnsResult = Envelope & { columns: { columnKey: string; position: number }[] };
export type AdminAuditResult = Envelope & { rows: AuditRow[]; totalCount: number };
/** Every Admin write: what changed, as the procedure reports it. */
export type AdminSaveResult = Envelope & { key: string | null; isActive: boolean | null };
export type RequestAccessResult = Envelope & {
  accessRequestId: number | null;
  requestStatus: string | null;
  requestedAtUtc: string | null;
  isNew: boolean;
};
export type MyAccessRequestResult = Envelope & {
  accessRequestId: number | null;
  requestStatus: string | null;
  requestedAtUtc: string | null;
  decidedAtUtc: string | null;
  decisionNote: string | null;
};

// ---------------------------------------------------------------------------
// Input checks (types, sizes, words; never business rules)
// ---------------------------------------------------------------------------

const MODES = ['CREATE', 'UPDATE', 'DEACTIVATE', 'REACTIVATE'] as const;
const PERSON_MODES = ['INVITE', 'UPDATE', 'DEACTIVATE', 'REACTIVATE'] as const;

/** A comma list of short names: each trimmed, empty ones dropped, at most `maxItems`, each at most `maxLength`. */
export function nameList(label: string, value: unknown, maxItems: number, maxLength: number): string {
  const raw = text(label, value, 4000);
  const items = raw
    .split(',')
    .map((s) => s.trim())
    .filter((s) => s !== '');
  if (items.length > maxItems) throw new InputError(`${label} has more than ${maxItems} entries.`);
  if (items.some((s) => s.length > maxLength)) throw new InputError(`An entry of ${label} is longer than ${maxLength} characters.`);
  return items.join(',');
}

/** The role flags that are on, as a comma list of column names (ROLE_FLAGS). */
export function roleFlags(value: unknown): Set<RoleFlag> {
  const list = nameList('The permissions', value, ROLE_FLAGS.length, 64).toLowerCase();
  const out = new Set<RoleFlag>();
  for (const item of list === '' ? [] : list.split(',')) {
    if (!(ROLE_FLAGS as readonly string[]).includes(item)) throw new InputError(`Unknown permission ${item}.`);
    out.add(item as RoleFlag);
  }
  return out;
}

/** A JSON array of column names (the procedure checks them against the view). */
export function columnKeysJson(value: unknown): string {
  const raw = text('The columns', value, 4000, true);
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new InputError('The columns must be a list.');
  }
  if (!Array.isArray(parsed) || parsed.length > 99 || parsed.some((c) => typeof c !== 'string' || !/^[a-z_][a-z0-9_]{0,63}$/.test(c))) {
    throw new InputError('The columns must be a list of at most 99 column names.');
  }
  return JSON.stringify(parsed);
}

/** An ISO date-time or '' (no limit). */
export function dateOrNull(label: string, value: unknown): Date | null {
  const raw = text(label, value, 40);
  if (raw === '') return null;
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) throw new InputError(`${label} is not a date.`);
  return d;
}

const idOrNull = (label: string, value: unknown): number | null => (value === 0 ? null : whole(label, value, 0, MAX_SAFE));
const list = (v: unknown): string[] => (typeof v === 'string' && v !== '' ? v.split(',').map((s) => s.trim()).filter(Boolean) : []);
const sets = (r: { recordsets?: unknown }): Row[][] => (r.recordsets ?? []) as Row[][];

// ---------------------------------------------------------------------------
// Reads
// ---------------------------------------------------------------------------

export async function runAdminPeople(accessToken: string | null | undefined, getSqlToken: () => string): Promise<AdminPeopleResult> {
  return act('getAdminPeople', 'read the people', accessToken, getSqlToken, { people: [] as AdminPerson[], accessRequests: [] as AccessRequestRow[] }, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_people'));
    return {
      people: (s[0] ?? []).map((p) => ({
        identityId: num(p['identity_id']) ?? 0,
        email: str(p['user_email']) ?? '',
        displayName: str(p['display_name']),
        status: str(p['status']) ?? '',
        isLinked: on(p['is_linked']),
        isAdmin: on(p['is_admin']),
        invitedBy: str(p['invited_by']),
        invitedAtUtc: str(p['invited_at_utc']),
        boundBy: str(p['bound_by']),
        boundAtUtc: str(p['bound_at_utc']),
        groupKeys: list(p['group_keys']),
        directRoles: list(p['direct_roles']),
      })),
      accessRequests: (s[1] ?? []).map((q) => ({
        accessRequestId: num(q['access_request_id']) ?? 0,
        userId: str(q['external_id']) ?? '',
        reportedEmail: str(q['reported_email']) ?? '',
        reportedName: str(q['reported_name']),
        requestedAtUtc: str(q['requested_at_utc']),
        status: str(q['status']) ?? '',
        matchedIdentityId: num(q['matched_identity_id']),
        matchedEmail: str(q['matched_email']),
        decidedBy: str(q['decided_by']),
        decidedAtUtc: str(q['decided_at_utc']),
        decisionNote: str(q['decision_note']),
      })),
    };
  });
}

export async function runAdminGroups(accessToken: string | null | undefined, getSqlToken: () => string): Promise<AdminGroupsResult> {
  return act('getAdminGroups', 'read the groups', accessToken, getSqlToken, { groups: [] as AdminGroup[], memberships: [] as AdminMembership[] }, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_groups'));
    return {
      groups: (s[0] ?? []).map((g) => ({
        groupKey: str(g['group_key']) ?? '',
        displayName: str(g['display_name']) ?? '',
        groupSource: str(g['group_source']),
        isActive: on(g['is_active']),
        roles: str(g['roles']) ?? '',
        activeMemberCount: num(g['active_member_count']) ?? 0,
        registeredMemberCount: num(g['registered_member_count']) ?? 0,
      })),
      memberships: (s[1] ?? []).map((m) => ({
        groupKey: str(m['group_key']) ?? '',
        email: str(m['user_email']) ?? '',
        displayName: str(m['display_name']),
        isActive: on(m['is_active']),
        personStatus: str(m['person_status']) ?? '',
        addedBy: str(m['added_by']),
        addedAtUtc: str(m['added_at_utc']),
      })),
    };
  });
}

export async function runAdminAssignments(accessToken: string | null | undefined, getSqlToken: () => string): Promise<AdminAssignmentsResult> {
  return act('getAdminAssignments', 'read the role assignments', accessToken, getSqlToken, { assignments: [] as AdminAssignment[], profitCenters: [] as string[] }, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_assignments'));
    return {
      assignments: (s[0] ?? []).map((a) => ({
        assignmentId: num(a['assignment_id']) ?? 0,
        principalType: str(a['principal_type']) ?? '',
        principalKey: str(a['principal_key']) ?? '',
        principalDisplayName: str(a['principal_display_name']),
        roleName: str(a['role_name']) ?? '',
        scopeType: str(a['scope_type']) ?? '',
        profitCenters: list(a['profit_centers']),
        plannerGroupDescription: str(a['planner_group_description']),
        isActive: on(a['is_active']),
      })),
      profitCenters: (s[1] ?? []).map((p) => str(p['profit_center_name']) ?? '').filter(Boolean),
    };
  });
}

export async function runAdminRoles(accessToken: string | null | undefined, getSqlToken: () => string): Promise<AdminRolesResult> {
  return act('getAdminRoles', 'read the roles', accessToken, getSqlToken, { roles: [] as AdminRole[], aliases: [] as AdminRoleAlias[] }, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_roles'));
    return {
      roles: (s[0] ?? []).map((r) => ({
        roleName: str(r['role_name']) ?? '',
        description: str(r['description']),
        flags: ROLE_FLAGS.filter((f) => on(r[f])),
        isActive: on(r['is_active']),
        assignmentCount: num(r['assignment_count']) ?? 0,
      })),
      aliases: (s[1] ?? []).map((a) => ({
        aliasName: str(a['alias_name']) ?? '',
        roleName: str(a['role_name']) ?? '',
        isAssumption: on(a['is_assumption']),
        relatedQuestion: str(a['related_question']),
        note: str(a['note']),
      })),
    };
  });
}

export async function runAdminRoutes(accessToken: string | null | undefined, getSqlToken: () => string): Promise<AdminRoutesResult> {
  const empty = { routes: [] as AdminRoute[], ownership: [] as FieldOwnershipRow[], routeCheck: [] as RouteCheckRow[], stageRoles: [] as StageRoleName[] };
  return act('getAdminRoutes', 'read the approval routes', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_routes'));
    return {
      routes: (s[0] ?? []).map((r) => ({
        routeId: num(r['route_id']) ?? 0,
        routeKey: str(r['route_key']),
        entityType: str(r['entity_type']) ?? '',
        requestAction: str(r['request_action']) ?? '',
        fieldOrCharacteristic: str(r['field_or_characteristic']) ?? '*',
        classScope: str(r['class_scope']) ?? 'ANY',
        classCodes: list(r['class_codes']),
        responsibleRole: str(r['responsible_role']) ?? '',
        accountableRole: str(r['accountable_role']) ?? '',
        isActive: on(r['is_active']),
      })),
      ownership: (s[1] ?? []).map((o) => ({
        fieldOwnershipKey: str(o['field_ownership_key']) ?? '',
        entityType: str(o['entity_type']),
        fieldCode: str(o['field_code']),
        label: str(o['label']),
        responsibleRole: str(o['responsible_role']),
        accountableRole: str(o['accountable_role']),
        routeId: num(o['route_id']),
      })),
      routeCheck: (s[2] ?? []).map((c) => ({
        routeCheckKey: str(c['route_check_key']) ?? '',
        routeId: num(c['route_id']) ?? 0,
        entityType: str(c['entity_type']) ?? '',
        requestAction: str(c['request_action']) ?? '',
        fieldOrCharacteristic: str(c['field_or_characteristic']) ?? '',
        classScope: str(c['class_scope']) ?? '',
        profitCenterName: str(c['profit_center_name']) ?? '',
        responsibleRole: str(c['responsible_role']),
        responsibleGroup: str(c['responsible_group']) ?? 'UNROUTED',
        responsibleMemberCount: num(c['responsible_member_count']) ?? 0,
        accountableRole: str(c['accountable_role']),
        accountableGroup: str(c['accountable_group']) ?? 'UNROUTED',
        accountableMemberCount: num(c['accountable_member_count']) ?? 0,
        isResolved: on(c['is_resolved']),
        hasTwoMembers: on(c['has_two_members']),
      })),
      stageRoles: (s[3] ?? []).map((n) => ({
        name: str(n['name']) ?? '',
        kind: str(n['kind']) ?? '',
        roleName: str(n['role_name']) ?? '',
        isActive: on(n['is_active']),
      })),
    };
  });
}

const REFERENCE_AREAS = ['DOMAINS', 'CLASSES', 'CLASS_VALUES', 'FIELD_MAP'] as const;

function plainRow(row: Row): ReferenceRow {
  const out: ReferenceRow = {};
  for (const [k, v] of Object.entries(row)) {
    out[k] = v === null || v === undefined ? null : typeof v === 'number' || typeof v === 'boolean' ? v : v instanceof Date ? v.toISOString() : String(v);
  }
  return out;
}

export async function runAdminReference(
  input: { area: string; domain: string; className: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminReferenceResult> {
  const started = performance.now();
  const empty = { area: null as string | null, rows: [] as ReferenceRow[], values: [] as ReferenceRow[], rowCount: 0, truncated: false, isConfigured: null as boolean | null };
  let area: string, domain: string, className: string;
  try {
    area = word('The list', input.area, REFERENCE_AREAS);
    domain = text('The list name', input.domain, 40);
    className = text('The class', input.className, 20);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getAdminReference', 'read the list', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(
      await pool
        .request()
        .input('actor_email', sql.NVarChar(256), email)
        .input('area', sql.NVarChar(20), area)
        .input('domain', sql.NVarChar(40), orNull(domain))
        .input('class', sql.NVarChar(20), orNull(className))
        .execute<Row>('app.usp_admin_reference')
    );
    const rows = (s[0] ?? []).map(plainRow);
    if (area === 'DOMAINS') {
      const meta = s[2]?.[0];
      return { area, rows, values: (s[1] ?? []).map(plainRow), rowCount: num(meta?.['row_count']) ?? 0, truncated: on(meta?.['truncated']), isConfigured: null };
    }
    if (area === 'FIELD_MAP') {
      return { area, rows, values: [], rowCount: rows.length, truncated: false, isConfigured: on(s[1]?.[0]?.['is_configured']) };
    }
    return { area, rows, values: [], rowCount: rows.length, truncated: false, isConfigured: null };
  });
}

export async function runRoleSearchColumns(accessToken: string | null | undefined, getSqlToken: () => string): Promise<RoleSearchColumnsResult> {
  return act('getRoleSearchColumns', 'read the search columns', accessToken, getSqlToken, { mappings: [] as SearchColumnMapping[], allowedColumns: [] as string[] }, async (pool, email) => {
    const s = sets(await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_admin_search_columns'));
    return {
      mappings: (s[0] ?? []).map((m) => ({
        roleName: str(m['role_name']) ?? '',
        columnKey: str(m['column_key']) ?? '',
        position: num(m['position']) ?? 0,
        updatedBy: str(m['updated_by']),
        updatedAtUtc: str(m['updated_at_utc']),
      })),
      allowedColumns: (s[1] ?? []).map((c) => str(c['column_key']) ?? '').filter(Boolean),
    };
  });
}

/** SRCH-10: the columns Equipment search opens with for the caller. Any registered person. */
export async function runMySearchColumns(accessToken: string | null | undefined, getSqlToken: () => string): Promise<MySearchColumnsResult> {
  return act('getMySearchColumns', 'read your search columns', accessToken, getSqlToken, { columns: [] as { columnKey: string; position: number }[] }, async (pool, email) => {
    const r = await pool.request().input('actor_email', sql.NVarChar(256), email).execute<Row>('app.usp_search_default_columns');
    return { columns: (r.recordset ?? []).map((c) => ({ columnKey: str(c['column_key']) ?? '', position: num(c['position']) ?? 0 })) };
  });
}

const AUDIT_AREAS = ['', 'PERSON', 'ACCESS_REQUEST', 'MEMBERSHIP', 'ROLE_ASSIGNMENT', 'ROLE', 'ROUTE', 'SEARCH_COLUMNS', 'PURGE'] as const;

export async function runAdminAudit(
  input: { area: string; changedBy: string; fromUtc: string; toUtc: string; page: number; pageSize: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminAuditResult> {
  const started = performance.now();
  const empty = { rows: [] as AuditRow[], totalCount: 0 };
  let area: string, who: string, from: Date | null, to: Date | null, page: number, size: number;
  try {
    area = text('The area', input.area, 20).toUpperCase();
    if (!(AUDIT_AREAS as readonly string[]).includes(area)) throw new InputError('The area is not known.');
    who = text('The admin', input.changedBy, 256);
    from = dateOrNull('From', input.fromUtc);
    to = dateOrNull('To', input.toUtc);
    page = whole('The page', input.page, 1, 100_000);
    size = whole('The page size', input.pageSize, 1, 200);
  } catch (err) {
    return invalid(err, started, empty);
  }
  return act('getAdminAudit', 'read the admin log', accessToken, getSqlToken, empty, async (pool, email) => {
    const s = sets(
      await pool
        .request()
        .input('actor_email', sql.NVarChar(256), email)
        .input('area', sql.NVarChar(20), orNull(area))
        .input('changed_by', sql.NVarChar(256), orNull(who))
        .input('from_utc', sql.DateTime2(3), from)
        .input('to_utc', sql.DateTime2(3), to)
        .input('page', sql.Int, page)
        .input('page_size', sql.Int, size)
        .execute<Row>('app.usp_admin_audit')
    );
    return {
      rows: (s[0] ?? []).map((a) => ({
        auditId: num(a['audit_id']) ?? 0,
        changedAtUtc: str(a['changed_at_utc']),
        changedBy: str(a['changed_by']) ?? '',
        area: str(a['area']) ?? '',
        objectKey: str(a['object_key']) ?? '',
        action: str(a['action']) ?? '',
        oldValueJson: str(a['old_value_json']),
        newValueJson: str(a['new_value_json']),
      })),
      totalCount: num(s[1]?.[0]?.['total_count']) ?? 0,
    };
  });
}

// ---------------------------------------------------------------------------
// Writes
// ---------------------------------------------------------------------------

const EMPTY_SAVE = { key: null as string | null, isActive: null as boolean | null };

async function save(
  name: string,
  verb: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string,
  run: (pool: ConnectionPool, email: string) => Promise<{ recordset?: Row[] }>,
  keyOf: (row: Row | undefined) => string | null
): Promise<AdminSaveResult> {
  return act(name, verb, accessToken, getSqlToken, { ...EMPTY_SAVE }, async (pool, email) => {
    const row = (await run(pool, email)).recordset?.[0];
    return { key: keyOf(row), isActive: row && 'is_active' in row ? on(row['is_active']) : null };
  });
}

export async function runSaveAdminPerson(
  input: { mode: string; email: string; displayName: string; groupKeys: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let mode: string, mail: string, name: string, groups: string;
  try {
    mode = word('The change', input.mode, PERSON_MODES);
    mail = text('The e-mail', input.email, 256, true);
    name = text('The name', input.displayName, 100);
    groups = nameList('The groups', input.groupKeys, 50, 64);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('saveAdminPerson', 'save the person', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('mode', sql.NVarChar(12), mode)
      .input('user_email', sql.NVarChar(256), mail)
      .input('display_name', sql.NVarChar(200), orNull(name))
      .input('group_keys', sql.NVarChar(2000), orNull(groups))
      .execute<Row>('app.usp_admin_person_save'),
    (row) => str(row?.['user_email'])
  );
}

export async function runDecideAccessRequest(
  input: { accessRequestId: number; decision: string; identityId: number; note: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let id: number, decision: string, identity: number | null, note: string;
  try {
    id = whole('The access request', input.accessRequestId, 1, MAX_SAFE);
    decision = word('The decision', input.decision, ['CONFIRM', 'REJECT']);
    identity = idOrNull('The person', input.identityId);
    note = text('The note', input.note, 400);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('decideAccessRequest', 'decide the access request', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('access_request_id', sql.Int, id)
      .input('decision', sql.NVarChar(10), decision)
      .input('identity_id', sql.Int, identity)
      .input('note', sql.NVarChar(1000), orNull(note))
      .execute<Row>('app.usp_access_request_decide'),
    (row) => str(row?.['status'])
  );
}

export async function runSetGroupMembership(
  input: { groupKey: string; email: string; isMember: number },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let group: string, mail: string, member: number;
  try {
    group = text('The group', input.groupKey, 64, true);
    mail = text('The e-mail', input.email, 256, true);
    member = whole('Member', input.isMember, 0, 1);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('setGroupMembership', 'change the membership', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('group_key', sql.NVarChar(64), group)
      .input('user_email', sql.NVarChar(256), mail)
      .input('is_member', sql.Bit, member)
      .execute<Row>('app.usp_admin_membership_set'),
    (row) => str(row?.['group_key'])
  );
}

export async function runSaveRoleAssignment(
  input: {
    mode: string;
    assignmentId: number;
    principalType: string;
    principalKey: string;
    roleName: string;
    scopeType: string;
    profitCenters: string;
    plannerGroup: string;
  },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let mode: string, id: number | null, ptype: string, pkey: string, role: string, scope: string, pcs: string, planner: string;
  try {
    mode = word('The change', input.mode, MODES);
    id = idOrNull('The assignment', input.assignmentId);
    ptype = text('Who', input.principalType, 10).toUpperCase();
    if (ptype !== '' && ptype !== 'GROUP' && ptype !== 'USER') throw new InputError('Who must be GROUP or USER.');
    pkey = text('The group or e-mail', input.principalKey, 256);
    role = text('The role', input.roleName, 64);
    scope = text('The scope', input.scopeType, 20).toUpperCase();
    pcs = nameList('The profit centres', input.profitCenters, 20, 40);
    planner = text('The planner group', input.plannerGroup, 100);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('saveRoleAssignment', 'save the role assignment', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('mode', sql.NVarChar(12), mode)
      .input('assignment_id', sql.Int, id)
      .input('principal_type', sql.NVarChar(10), orNull(ptype))
      .input('principal_key', sql.NVarChar(256), orNull(pkey))
      .input('role_name', sql.NVarChar(64), orNull(role))
      .input('scope_type', sql.NVarChar(20), orNull(scope))
      .input('profit_centers', sql.NVarChar(2000), orNull(pcs))
      .input('planner_group_description', sql.NVarChar(200), orNull(planner))
      .execute<Row>('app.usp_admin_assignment_save'),
    (row) => (row ? String(num(row['assignment_id']) ?? '') : null)
  );
}

export async function runSaveRole(
  input: { mode: string; roleName: string; description: string; flags: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let mode: string, role: string, description: string, flags: Set<RoleFlag>;
  try {
    mode = word('The change', input.mode, MODES);
    role = text('The role name', input.roleName, 64, true);
    description = text('The description', input.description, 400);
    flags = roleFlags(input.flags);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('saveRole', 'save the role', accessToken, getSqlToken, (pool, email) => {
    const req = pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('mode', sql.NVarChar(12), mode)
      .input('role_name', sql.NVarChar(100), role)
      .input('description', sql.NVarChar(1000), orNull(description));
    // Only CREATE and UPDATE write the flags; the procedure ignores them otherwise.
    for (const f of ROLE_FLAGS) req.input(f, sql.Bit, flags.has(f) ? 1 : 0);
    return req.execute<Row>('app.usp_admin_role_save');
  }, (row) => str(row?.['role_name']));
}

export async function runSaveRoute(
  input: {
    mode: string;
    routeId: number;
    entityType: string;
    requestAction: string;
    fieldOrCharacteristic: string;
    classScope: string;
    classCodes: string;
    responsibleRole: string;
    accountableRole: string;
  },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let mode: string, id: number | null, entity: string, action: string, field: string, scope: string, classes: string, resp: string, acc: string;
  try {
    mode = word('The change', input.mode, MODES);
    id = idOrNull('The route', input.routeId);
    entity = text('The entity', input.entityType, 10).toUpperCase();
    action = text('The action', input.requestAction, 10).toUpperCase();
    field = text('The field', input.fieldOrCharacteristic, 64);
    scope = text('The class scope', input.classScope, 10).toUpperCase();
    classes = nameList('The classes', input.classCodes, 50, 30);
    resp = text('The responsible role', input.responsibleRole, 64);
    acc = text('The accountable role', input.accountableRole, 64);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('saveRoute', 'save the route', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('mode', sql.NVarChar(12), mode)
      .input('route_id', sql.Int, id)
      .input('entity_type', sql.NVarChar(10), orNull(entity))
      .input('request_action', sql.NVarChar(10), orNull(action))
      .input('field_or_characteristic', sql.NVarChar(100), orNull(field))
      .input('class_scope', sql.NVarChar(10), orNull(scope))
      .input('class_codes', sql.NVarChar(2000), orNull(classes))
      .input('responsible_role', sql.NVarChar(64), orNull(resp))
      .input('accountable_role', sql.NVarChar(64), orNull(acc))
      .execute<Row>('app.usp_admin_route_save'),
    (row) => (row ? String(num(row['route_id']) ?? '') : null)
  );
}

export async function runSaveRoleSearchColumns(
  input: { roleName: string; columnKeysJson: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<AdminSaveResult> {
  const started = performance.now();
  let role: string, columns: string;
  try {
    role = text('The role', input.roleName, 64, true);
    columns = columnKeysJson(input.columnKeysJson);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_SAVE });
  }
  return save('saveRoleSearchColumns', 'save the search columns', accessToken, getSqlToken, (pool, email) =>
    pool
      .request()
      .input('actor_email', sql.NVarChar(256), email)
      .input('role_name', sql.NVarChar(64), role)
      .input('column_keys_json', sql.NVarChar(4000), columns)
      .execute<Row>('app.usp_admin_search_columns_save'),
    (row) => str(row?.['role_name'])
  );
}

// ---------------------------------------------------------------------------
// The caller is not registered yet: requestAccess, getMyAccessRequest
// ---------------------------------------------------------------------------

/**
 * Runs `work` for a signed-in caller WITHOUT the identity step: the verified user id from the token is all there is.
 * Used only by the two functions a person who is not registered may call.
 */
async function actSignedIn<P extends object>(
  name: string,
  verb: string,
  accessToken: string | null | undefined,
  getSqlToken: () => string,
  empty: P,
  work: (pool: ConnectionPool, userId: string) => Promise<P>
): Promise<Envelope & P> {
  const started = performance.now();
  const caller = callerId(accessToken);
  if (caller.status !== 'OK') {
    return { ...envelope('NOT_AUTHENTICATED', started, 'You are not signed in.', null, null), ...empty };
  }
  let token: string | undefined;
  let pool: ConnectionPool | undefined;
  try {
    token = getSqlToken();
    const connectStart = performance.now();
    pool = await openPool(token);
    const connectMs = elapsed(connectStart);
    const queryStart = performance.now();
    const value = await work(pool, caller.id);
    const done = envelope('OK', started, null, null, caller.id, connectMs, elapsed(queryStart));
    console.log(`${name}: OK totalMs=${done.timing.totalMs}`);
    return { ...done, ...value };
  } catch (err) {
    const info = describeSqlError(err, token);
    if (isRefusal(info.number)) {
      console.log(`${name}: REFUSED ${info.number}`);
      return { ...envelope('REFUSED', started, info.message, info.number, caller.id), ...empty };
    }
    console.error(`${name}: FAILED ${info.number ?? 'no number'}: ${info.message}`);
    return { ...envelope('FAILED', started, `Could not ${verb} (${info.number ?? 'no error number'}): ${info.message}`, info.number, caller.id), ...empty };
  } finally {
    if (pool) await pool.close().catch(() => undefined);
  }
}

const EMPTY_ACCESS = { accessRequestId: null as number | null, requestStatus: null as string | null, requestedAtUtc: null as string | null, isNew: false };

export async function runRequestAccess(
  input: { reportedEmail: string; reportedName: string },
  accessToken: string | null | undefined,
  getSqlToken: () => string
): Promise<RequestAccessResult> {
  const started = performance.now();
  let mail: string, name: string;
  try {
    mail = text('Your e-mail', input.reportedEmail, 256, true);
    name = text('Your name', input.reportedName, 100);
  } catch (err) {
    return invalid(err, started, { ...EMPTY_ACCESS });
  }
  return actSignedIn('requestAccess', 'send the access request', accessToken, getSqlToken, { ...EMPTY_ACCESS }, async (pool, userId) => {
    const r = await pool
      .request()
      .input('external_id', sql.NVarChar(64), userId)
      .input('reported_email', sql.NVarChar(256), mail)
      .input('reported_name', sql.NVarChar(200), orNull(name))
      .execute<Row>('app.usp_access_request_create');
    const row = r.recordset?.[0];
    return {
      accessRequestId: num(row?.['access_request_id']),
      requestStatus: str(row?.['status']),
      requestedAtUtc: str(row?.['requested_at_utc']),
      isNew: on(row?.['is_new']),
    };
  });
}

const EMPTY_MINE = { accessRequestId: null as number | null, requestStatus: null as string | null, requestedAtUtc: null as string | null, decidedAtUtc: null as string | null, decisionNote: null as string | null };

export async function runMyAccessRequest(accessToken: string | null | undefined, getSqlToken: () => string): Promise<MyAccessRequestResult> {
  return actSignedIn('getMyAccessRequest', 'read your access request', accessToken, getSqlToken, { ...EMPTY_MINE }, async (pool, userId) => {
    const r = await pool.request().input('external_id', sql.NVarChar(64), userId).execute<Row>('app.usp_access_request_mine');
    const row = r.recordset?.[0];
    return {
      accessRequestId: num(row?.['access_request_id']),
      requestStatus: str(row?.['status']),
      requestedAtUtc: str(row?.['requested_at_utc']),
      decidedAtUtc: str(row?.['decided_at_utc']),
      decisionNote: str(row?.['decision_note']),
    };
  });
}
