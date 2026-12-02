/**
 * The Admin screen's calls, UI PREVIEW VERSION (brought over from mig/gold-v2 to work on the layout and content).
 *
 * On mig/gold-v2 each of these is one backend function (`getAdminPeople`, `saveRole`, ...). Here they read and change
 * the in-memory sample in `dev-mock/admin-sample.ts` instead, so the screen runs with no Fabric sign-in and no database.
 * Saves only last until the page is reloaded. The exported names, inputs and result shapes are the same as on
 * mig/gold-v2, so wiring real data later means replacing each body with its `unwrapAct(await fn().<name>.invoke(...))`
 * call from that branch and nothing in the tabs changes.
 */
import { sample } from '@/dev-mock/admin-sample';

type Cell = string | number | boolean | null;

type Person = (typeof sample.people)[number];
type Membership = (typeof sample.memberships)[number];

export type AdminPeople = { people: Person[]; accessRequests: typeof sample.accessRequests };
export type AdminPerson = Person;
export type AccessRequestRow = (typeof sample.accessRequests)[number];
export type AdminGroups = { groups: typeof sample.groups; memberships: Membership[] };
export type AdminAssignments = { assignments: typeof sample.assignments; profitCenters: string[] };
export type AdminAssignment = (typeof sample.assignments)[number];
export type AdminRoles = { roles: typeof sample.roles; aliases: typeof sample.aliases };
export type AdminRole = (typeof sample.roles)[number];
export type AdminRoutes = {
  routes: typeof sample.routes;
  ownership: {
    fieldOwnershipKey: string;
    entityType: string | null;
    fieldCode: string | null;
    label: string | null;
    responsibleRole: string | null;
    accountableRole: string | null;
    routeId: number | null;
  }[];
  routeCheck: {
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
  }[];
  stageRoles: typeof sample.stageRoles;
};
export type AdminRoute = (typeof sample.routes)[number];
export type AdminReference = { area: string | null; rows: Record<string, Cell>[]; values: Record<string, Cell>[]; rowCount: number; truncated: boolean; isConfigured: boolean | null };
export type RoleSearchColumns = { mappings: typeof sample.searchColumns; allowedColumns: string[] };
export type AdminAudit = { rows: typeof sample.audit; totalCount: number };
export type GoldStatus = typeof sample.gold;
export type RefreshGoldStatus = { eventsRead: number; statusChanges: number; duplicates: number; unknownRequests: number; lastEventId: number | null };

export type ChangeMode = 'CREATE' | 'UPDATE' | 'DEACTIVATE' | 'REACTIVATE';
export type PersonMode = 'INVITE' | 'UPDATE' | 'DEACTIVATE' | 'REACTIVATE';
export type ReferenceArea = 'DOMAINS' | 'CLASSES' | 'CLASS_VALUES' | 'FIELD_MAP';

/** The nine role permissions, with the label the Roles tab shows (column names as in app.role). */
export const ROLE_FLAGS: readonly { flag: string; label: string }[] = [
  { flag: 'can_view', label: 'View' },
  { flag: 'can_submit_requests', label: 'Submit requests' },
  { flag: 'can_request_edit_business_rules', label: 'Edit rules' },
  { flag: 'can_publish_business_rules', label: 'Publish rules' },
  { flag: 'can_request_edit_evidence_guidance', label: 'Edit evidence guidance' },
  { flag: 'can_publish_evidence_guidance', label: 'Publish evidence guidance' },
  { flag: 'can_responsible_approve', label: 'Responsible approve' },
  { flag: 'can_accountable_approve', label: 'Accountable approve' },
  { flag: 'can_manage_admin', label: 'Admin' },
];

const NOW = () => new Date().toISOString();
const later = <T>(value: T): Promise<T> => new Promise((resolve) => setTimeout(() => resolve(structuredClone(value)), 120));
const done = { ok: true, key: null as string | null, isActive: null as boolean | null };

// ---- reads -------------------------------------------------------------------------------------------------------
// A group's live members: active memberships of people who are not deactivated (deactivating keeps a person's groups).
const liveMembers = (groupKey: string) => sample.memberships.filter((m) => m.groupKey === groupKey && m.isActive && sample.people.find((p) => p.email === m.email)?.status !== 'INACTIVE');

// A person's direct roles are their active role assignments (principal type USER): derived here as the backend does, so a
// change in Role assignments, or in the Direct roles dropdown, shows on both.
export const loadPeople = (): Promise<AdminPeople> =>
  later({
    people: sample.people.map((p) => ({
      ...p,
      // Their groups are their active memberships, so the Groups section and the Groups dropdown here agree.
      groupKeys: sample.memberships.filter((m) => m.email === p.email && m.isActive).map((m) => m.groupKey),
      directRoles: sample.assignments.filter((a) => a.principalType === 'USER' && a.principalKey === p.email && a.isActive).map((a) => a.roleName),
    })),
    accessRequests: sample.accessRequests,
  });
export const loadGroups = (): Promise<AdminGroups> =>
  later({
    groups: sample.groups.map((g) => ({
      ...g,
      activeMemberCount: liveMembers(g.groupKey).length,
      registeredMemberCount: liveMembers(g.groupKey).filter((m) => sample.people.find((p) => p.email === m.email)?.isLinked).length,
    })),
    memberships: sample.memberships.map((m) => ({ ...m, personStatus: sample.people.find((p) => p.email === m.email)?.status ?? m.personStatus })),
  });
export const loadAssignments = (): Promise<AdminAssignments> => later({ assignments: sample.assignments, profitCenters: sample.profitCenters });
export const loadRoles = (): Promise<AdminRoles> =>
  later({ roles: sample.roles.map((r) => ({ ...r, assignmentCount: sample.assignments.filter((a) => a.roleName === r.roleName && a.isActive).length })), aliases: sample.aliases });

export const loadRoutes = (): Promise<AdminRoutes> => {
  const memberCount = (group: string) => liveMembers(group).length;
  const groupFor = (role: string, pc: string): string => {
    const base = role.replace(/ - .*/, '');
    const hit = sample.assignments.find((a) => a.roleName === base && a.isActive && (a.scopeType === 'ALL_ORCM' || a.profitCenters.includes(pc)));
    return hit?.principalKey ?? '';
  };
  const routeCheck: AdminRoutes['routeCheck'] = [];
  for (const r of sample.routes.filter((x) => x.isActive && x.classScope === 'ANY' && x.fieldOrCharacteristic === '*')) {
    for (const pc of sample.profitCenters) {
      const rg = groupFor(r.responsibleRole, pc);
      const ag = groupFor(r.accountableRole, pc);
      const rc = rg ? memberCount(rg) : 0;
      const ac = ag ? memberCount(ag) : 0;
      routeCheck.push({
        routeCheckKey: `${r.routeId}|${pc}`,
        routeId: r.routeId,
        entityType: r.entityType,
        requestAction: r.requestAction,
        fieldOrCharacteristic: r.fieldOrCharacteristic,
        classScope: r.classScope,
        profitCenterName: pc,
        responsibleRole: r.responsibleRole,
        responsibleGroup: rg,
        responsibleMemberCount: rc,
        accountableRole: r.accountableRole,
        accountableGroup: ag,
        accountableMemberCount: ac,
        isResolved: rc > 0 && ac > 0,
        hasTwoMembers: rc >= 2 && ac >= 2,
      });
    }
  }
  const ownership: AdminRoutes['ownership'] = [
    {
      fieldOwnershipKey: 'EQUIPMENT|OEM_BSFC',
      entityType: 'EQUIPMENT',
      fieldCode: 'OEM_BSFC',
      label: 'OEM BSFC',
      responsibleRole: 'ReliabilityandMaintenance',
      accountableRole: 'AirQuality',
      routeId: 13,
    },
    {
      fieldOwnershipKey: 'EQUIPMENT|MODEL_NUMBER',
      entityType: 'EQUIPMENT',
      fieldCode: 'MODEL_NUMBER',
      label: 'Model number',
      responsibleRole: 'Operations-IOC - NMD',
      accountableRole: 'SAPBusinessSupport',
      routeId: 3,
    },
    {
      fieldOwnershipKey: 'EQUIPMENT|MANUFACTURER',
      entityType: 'EQUIPMENT',
      fieldCode: 'MANUFACTURER',
      label: 'Manufacturer',
      responsibleRole: 'Operations-IOC - NMD',
      accountableRole: 'SAPBusinessSupport',
      routeId: 3,
    },
    {
      fieldOwnershipKey: 'FLOC|PLANNER_GROUP',
      entityType: 'FLOC',
      fieldCode: 'PLANNER_GROUP',
      label: 'Planner group',
      responsibleRole: 'Operations-IOC - NMD',
      accountableRole: 'SAPBusinessSupport',
      routeId: 4,
    },
  ];
  return later({ routes: sample.routes, ownership, routeCheck, stageRoles: sample.stageRoles });
};

export const loadRoleSearchColumns = (): Promise<RoleSearchColumns> => later({ mappings: sample.searchColumns, allowedColumns: sample.allowedColumns });
export const loadGoldStatus = (): Promise<GoldStatus> => later(sample.gold);

export const loadReference = (area: ReferenceArea, domain = '', className = ''): Promise<AdminReference> => {
  const ref = sample.reference;
  if (area === 'DOMAINS') {
    const values = ref.DOMAIN_VALUES.filter((v) => !domain || v['domain'] === domain);
    return later({ area, rows: ref.DOMAINS, values, rowCount: values.length, truncated: false, isConfigured: true });
  }
  if (area === 'CLASSES') return later({ area, rows: ref.CLASSES, values: [], rowCount: ref.CLASSES.length, truncated: false, isConfigured: true });
  if (area === 'CLASS_VALUES') {
    const rows = className === 'HEATER_ELEC' ? ref.CLASS_VALUES.slice(0, 2) : ref.CLASS_VALUES;
    return later({ area, rows, values: [], rowCount: rows.length, truncated: false, isConfigured: true });
  }
  return later({ area, rows: ref.FIELD_MAP, values: [], rowCount: ref.FIELD_MAP.length, truncated: false, isConfigured: true });
};

export const loadAudit = (filters: { area: string; changedBy: string; fromUtc: string; toUtc: string; page: number; pageSize: number }): Promise<AdminAudit> => {
  const all = sample.audit.filter((a) => (!filters.area || a.area === filters.area) && (!filters.changedBy || a.changedBy.includes(filters.changedBy)));
  const start = Math.max(0, (filters.page - 1) * filters.pageSize);
  return later({ rows: all.slice(start, start + filters.pageSize), totalCount: all.length });
};

// ---- writes (in memory) ------------------------------------------------------------------------------------------
const audit = (area: string, objectKey: string, action: string) => {
  sample.audit.unshift({ auditId: (sample.audit[0]?.auditId ?? 0) + 1, changedAtUtc: NOW(), changedBy: 'alex.kim@example.com', area, objectKey, action, oldValueJson: null, newValueJson: null });
};

/** Puts the person in exactly these groups (adds the missing, switches off the others). */
const syncGroups = (email: string, groupKeys: readonly string[]) => {
  const p = sample.people.find((x) => x.email === email);
  for (const m of sample.memberships) if (m.email === email) m.isActive = groupKeys.includes(m.groupKey);
  for (const g of groupKeys)
    if (!sample.memberships.some((m) => m.email === email && m.groupKey === g))
      sample.memberships.push({ groupKey: g, email, displayName: p?.displayName ?? null, isActive: true, personStatus: p?.status ?? 'ACTIVE', addedBy: 'alex.kim@example.com', addedAtUtc: NOW() });
};

export const savePerson = async (mode: PersonMode, email: string, displayName = '', groupKeys: readonly string[] = []) => {
  const person = sample.people.find((p) => p.email === email);
  if (mode === 'INVITE') {
    if (person) throw new Error('That e-mail is already in the list.');
    sample.people.push({
      identityId: sample.people.length + 1,
      email,
      displayName: displayName || null,
      status: 'INVITED',
      isLinked: false,
      isAdmin: false,
      invitedBy: 'alex.kim@example.com',
      invitedAtUtc: NOW(),
      boundBy: null,
      boundAtUtc: null,
      groupKeys: [...groupKeys],
      directRoles: [],
    });
    syncGroups(email, groupKeys);
  } else if (person) {
    if (mode === 'UPDATE') {
      person.displayName = displayName || person.displayName;
      person.groupKeys = [...groupKeys];
      syncGroups(email, groupKeys);
    } else person.status = mode === 'DEACTIVATE' ? 'INACTIVE' : 'ACTIVE';
  }
  audit('PERSON', email, mode);
  return later({ ...done, key: email });
};

/** identityId 0 = the invited person whose e-mail matches the request. */
export const decideAccessRequest = async (accessRequestId: number, decision: 'CONFIRM' | 'REJECT', identityId = 0, note = '') => {
  const req = sample.accessRequests.find((r) => r.accessRequestId === accessRequestId);
  if (req) {
    req.status = decision === 'CONFIRM' ? 'CONFIRMED' : 'REJECTED';
    req.decidedBy = 'alex.kim@example.com';
    req.decidedAtUtc = NOW();
    req.decisionNote = note || null;
    if (decision === 'CONFIRM') req.matchedIdentityId = identityId || req.matchedIdentityId;
  }
  audit('ACCESS_REQUEST', req?.reportedEmail ?? String(accessRequestId), `ACCESS_${decision}`);
  return later({ ...done });
};

export const setMembership = async (groupKey: string, email: string, isMember: boolean) => {
  const hit = sample.memberships.find((m) => m.groupKey === groupKey && m.email === email);
  if (hit) hit.isActive = isMember;
  else if (isMember) {
    const p = sample.people.find((x) => x.email === email);
    sample.memberships.push({ groupKey, email, displayName: p?.displayName ?? null, isActive: true, personStatus: p?.status ?? 'ACTIVE', addedBy: 'alex.kim@example.com', addedAtUtc: NOW() });
  }
  audit('MEMBERSHIP', `${groupKey}:${email}`, isMember ? 'ADD_MEMBER' : 'REMOVE_MEMBER');
  return later({ ...done });
};

export interface AssignmentInput {
  assignmentId: number;
  principalType: 'GROUP' | 'USER' | '';
  principalKey: string;
  roleName: string;
  scopeType: 'ALL_ORCM' | 'PROFIT_CENTER_LIST' | '';
  profitCenters: readonly string[];
  plannerGroup: string;
}

export const saveAssignment = async (mode: ChangeMode, a: AssignmentInput) => {
  const hit = sample.assignments.find((x) => x.assignmentId === a.assignmentId);
  if (mode === 'CREATE') {
    sample.assignments.push({
      assignmentId: sample.assignments.length + 1,
      principalType: a.principalType,
      principalKey: a.principalKey,
      principalDisplayName: (a.principalType === 'USER' ? sample.people.find((p) => p.email === a.principalKey)?.displayName : null) ?? a.principalKey,
      roleName: a.roleName,
      scopeType: a.scopeType,
      profitCenters: [...a.profitCenters],
      plannerGroupDescription: a.plannerGroup || null,
      isActive: true,
    });
  } else if (hit) {
    if (mode === 'UPDATE') Object.assign(hit, { roleName: a.roleName, scopeType: a.scopeType, profitCenters: [...a.profitCenters] });
    else hit.isActive = mode === 'REACTIVATE';
  }
  audit('ROLE_ASSIGNMENT', `${a.principalKey}/${a.roleName}`, mode);
  return later({ ...done });
};

export const saveRole = async (mode: ChangeMode, roleName: string, description = '', flags: readonly string[] = []) => {
  const hit = sample.roles.find((r) => r.roleName === roleName);
  if (mode === 'CREATE') sample.roles.push({ roleName, description, flags: [...flags], isActive: true, assignmentCount: 0 });
  else if (hit) {
    if (mode === 'UPDATE') Object.assign(hit, { description, flags: [...flags] });
    else hit.isActive = mode === 'REACTIVATE';
  }
  audit('ROLE', roleName, mode);
  return later({ ...done });
};

export interface RouteInput {
  routeId: number;
  entityType: string;
  requestAction: string;
  fieldOrCharacteristic: string;
  classScope: 'ANY' | 'LIST';
  classCodes: readonly string[];
  responsibleRole: string;
  accountableRole: string;
}

export const saveRoute = async (mode: ChangeMode, r: RouteInput) => {
  const hit = sample.routes.find((x) => x.routeId === r.routeId);
  if (mode === 'CREATE')
    sample.routes.push({
      routeId: Math.max(0, ...sample.routes.map((x) => x.routeId)) + 1,
      routeKey: null,
      entityType: r.entityType,
      requestAction: r.requestAction,
      fieldOrCharacteristic: r.fieldOrCharacteristic,
      classScope: r.classScope,
      classCodes: [...r.classCodes],
      responsibleRole: r.responsibleRole,
      accountableRole: r.accountableRole,
      isActive: true,
    });
  else if (hit) {
    if (mode === 'UPDATE') Object.assign(hit, { ...r, classCodes: [...r.classCodes] });
    else hit.isActive = mode === 'REACTIVATE';
  }
  audit('ROUTE', `route ${r.routeId}`, mode);
  return later({ ...done });
};

export const saveRoleSearchColumns = async (roleName: string, columnKeys: readonly string[]) => {
  for (let i = sample.searchColumns.length - 1; i >= 0; i--) if (sample.searchColumns[i].roleName === roleName) sample.searchColumns.splice(i, 1);
  columnKeys.forEach((columnKey, i) => sample.searchColumns.push({ roleName, columnKey, position: i + 1, updatedBy: 'alex.kim@example.com', updatedAtUtc: NOW() }));
  audit('SEARCH_COLUMNS', roleName, 'UPDATE');
  return later({ ...done });
};

export const refreshGoldStatus = (): Promise<RefreshGoldStatus> => later({ eventsRead: 3, statusChanges: 2, duplicates: 0, unknownRequests: 1, lastEventId: 18423 });
