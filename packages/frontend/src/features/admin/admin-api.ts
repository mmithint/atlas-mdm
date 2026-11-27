/**
 * The Admin screen's calls (APP-9a; PLAN_3.0/11 section 5). Each is one function (packages/functions/src/admin.ts),
 * which runs one procedure; "admin only", the lock-out guard and the audit log are decided there, never here.
 * `unwrapAct` turns a refused or failed answer into an exception carrying the server's own sentence.
 */
import type { AppFunctionsSchema } from '@rayfin-app/functions/types';

import { unwrapAct } from '@/lib/act-answer';
import { getRayfinClient } from '@/lib/rayfin-client';

type Out<K extends keyof AppFunctionsSchema> = AppFunctionsSchema[K]['output'];

export type AdminPeople = Out<'getAdminPeople'>;
export type AdminPerson = AdminPeople['people'][number];
export type AccessRequestRow = AdminPeople['accessRequests'][number];
export type AdminGroups = Out<'getAdminGroups'>;
export type AdminAssignments = Out<'getAdminAssignments'>;
export type AdminAssignment = AdminAssignments['assignments'][number];
export type AdminRoles = Out<'getAdminRoles'>;
export type AdminRole = AdminRoles['roles'][number];
export type AdminRoutes = Out<'getAdminRoutes'>;
export type AdminRoute = AdminRoutes['routes'][number];
export type AdminReference = Out<'getAdminReference'>;
export type RoleSearchColumns = Out<'getRoleSearchColumns'>;
export type AdminAudit = Out<'getAdminAudit'>;
export type GoldStatus = Out<'getGoldStatus'>;
export type RefreshGoldStatus = Out<'refreshGoldStatus'>;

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

const fn = async () => (await getRayfinClient()).functions;

// ---- reads -------------------------------------------------------------------------------------------------------
export const loadPeople = async (): Promise<AdminPeople> => unwrapAct(await (await fn()).getAdminPeople.invoke());
export const loadGroups = async (): Promise<AdminGroups> => unwrapAct(await (await fn()).getAdminGroups.invoke());
export const loadAssignments = async (): Promise<AdminAssignments> => unwrapAct(await (await fn()).getAdminAssignments.invoke());
export const loadRoles = async (): Promise<AdminRoles> => unwrapAct(await (await fn()).getAdminRoles.invoke());
export const loadRoutes = async (): Promise<AdminRoutes> => unwrapAct(await (await fn()).getAdminRoutes.invoke());
export const loadRoleSearchColumns = async (): Promise<RoleSearchColumns> => unwrapAct(await (await fn()).getRoleSearchColumns.invoke());
export const loadGoldStatus = async (): Promise<GoldStatus> => unwrapAct(await (await fn()).getGoldStatus.invoke());

export const loadReference = async (area: ReferenceArea, domain = '', className = ''): Promise<AdminReference> =>
  unwrapAct(await (await fn()).getAdminReference.invoke({ area, domain, className }));

export const loadAudit = async (filters: { area: string; changedBy: string; fromUtc: string; toUtc: string; page: number; pageSize: number }): Promise<AdminAudit> =>
  unwrapAct(await (await fn()).getAdminAudit.invoke(filters));

// ---- writes ------------------------------------------------------------------------------------------------------
export const savePerson = async (mode: PersonMode, email: string, displayName = '', groupKeys: readonly string[] = []) =>
  unwrapAct(await (await fn()).saveAdminPerson.invoke({ mode, email, displayName, groupKeys: groupKeys.join(',') }));

/** identityId 0 = the invited person whose e-mail matches the request. */
export const decideAccessRequest = async (accessRequestId: number, decision: 'CONFIRM' | 'REJECT', identityId = 0, note = '') =>
  unwrapAct(await (await fn()).decideAccessRequest.invoke({ accessRequestId, decision, identityId, note }));

export const setMembership = async (groupKey: string, email: string, isMember: boolean) =>
  unwrapAct(await (await fn()).setGroupMembership.invoke({ groupKey, email, isMember: isMember ? 1 : 0 }));

export interface AssignmentInput {
  assignmentId: number;
  principalType: 'GROUP' | 'USER' | '';
  principalKey: string;
  roleName: string;
  scopeType: 'ALL_ORCM' | 'PROFIT_CENTER_LIST' | '';
  profitCenters: readonly string[];
  plannerGroup: string;
}

export const saveAssignment = async (mode: ChangeMode, a: AssignmentInput) =>
  unwrapAct(
    await (await fn()).saveRoleAssignment.invoke({
      mode,
      assignmentId: a.assignmentId,
      principalType: a.principalType,
      principalKey: a.principalKey,
      roleName: a.roleName,
      scopeType: a.scopeType,
      profitCenters: a.profitCenters.join(','),
      plannerGroup: a.plannerGroup,
    })
  );

export const saveRole = async (mode: ChangeMode, roleName: string, description = '', flags: readonly string[] = []) =>
  unwrapAct(await (await fn()).saveRole.invoke({ mode, roleName, description, flags: flags.join(',') }));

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

export const saveRoute = async (mode: ChangeMode, r: RouteInput) =>
  unwrapAct(await (await fn()).saveRoute.invoke({ mode, ...r, classCodes: r.classCodes.join(',') }));

export const saveRoleSearchColumns = async (roleName: string, columnKeys: readonly string[]) =>
  unwrapAct(await (await fn()).saveRoleSearchColumns.invoke({ roleName, columnKeysJson: JSON.stringify(columnKeys) }));

export const refreshGoldStatus = async (): Promise<RefreshGoldStatus> => unwrapAct(await (await fn()).refreshGoldStatus.invoke({ maxEvents: 0 }));
