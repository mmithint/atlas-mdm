/**
 * Sample data for the Admin screen taken from `mig/gold-v2` (UI preview only: no backend, nothing is saved anywhere).
 * Roles, groups, assignments and routes come from the committed seeds in `admin-seed.ts`; people are "(sample)".
 * The Admin API (`features/admin/admin-api.ts`) reads and changes this in memory; a reload of the page resets it.
 * To connect real data, swap the bodies in admin-api.ts for the `getAdmin*` / `save*` functions of mig/gold-v2.
 */
import { ASSIGNMENTS, GROUPS, ROLES, ROUTES, ROUTE_ROLES } from './admin-seed';

const NOW = '2026-11-28T09:30:00Z';
const FLAG_KEYS = [
  'can_view',
  'can_submit_requests',
  'can_request_edit_business_rules',
  'can_publish_business_rules',
  'can_request_edit_evidence_guidance',
  'can_publish_evidence_guidance',
  'can_responsible_approve',
  'can_accountable_approve',
  'can_manage_admin',
];
const PROFIT_CENTERS = ['OP RES MB', 'OP RES DB TX', 'OP RES MB CROWNROCK', 'OP RES DB NM', 'OP EOR GAS PLANT', 'OP EOR', 'OP EOR CO2 OPS', 'ROCKIES-DJ BASIN', 'ROCKIES-OTHER', 'ROCKIES-PRB'];

const names = ['Alex Kim', 'Priya Nair', 'Marcus Webb', 'Sofia Alvarez', 'Daniel Okafor', 'Hannah Lee', 'Tomas Rivera', 'Grace Chen', 'Omar Haddad', 'Lena Fischer', 'Ravi Patel', 'Emily Stone'];
const personRows = names.map((n, i) => ({
  identityId: i + 1,
  email: `${n.toLowerCase().replace(/[^a-z]+/g, '.')}@example.com`,
  displayName: `${n} (sample)` as string | null,
  status: i === 10 ? 'INVITED' : i === 11 ? 'INACTIVE' : 'ACTIVE',
  isLinked: i < 10,
  isAdmin: i === 0,
  invitedBy: 'alex.kim@example.com' as string | null,
  invitedAtUtc: NOW as string | null,
  boundBy: (i < 10 ? 'system' : null) as string | null,
  boundAtUtc: (i < 10 ? NOW : null) as string | null,
  groupKeys: [GROUPS[(i * 3) % GROUPS.length], GROUPS[(i * 5 + 1) % GROUPS.length]],
  directRoles: i === 0 ? ['Admin'] : [],
}));

const memberships = personRows.flatMap((p) =>
  p.groupKeys.map((g) => ({
    groupKey: g,
    email: p.email,
    displayName: p.displayName,
    isActive: true,
    personStatus: p.status,
    addedBy: 'alex.kim@example.com' as string | null,
    addedAtUtc: NOW as string | null,
  })),
);

export const sample = {
  people: personRows,
  accessRequests: [
    {
      accessRequestId: 1,
      userId: 'u-4411',
      reportedEmail: 'jordan.blake@example.com',
      reportedName: 'Jordan Blake (sample)' as string | null,
      requestedAtUtc: NOW as string | null,
      status: 'PENDING',
      matchedIdentityId: null as number | null,
      matchedEmail: null as string | null,
      decidedBy: null as string | null,
      decidedAtUtc: null as string | null,
      decisionNote: null as string | null,
    },
    {
      accessRequestId: 2,
      userId: 'u-4398',
      reportedEmail: 'ravi.patel@example.com',
      reportedName: 'Ravi Patel (sample)' as string | null,
      requestedAtUtc: NOW as string | null,
      status: 'PENDING',
      matchedIdentityId: 11 as number | null,
      matchedEmail: 'ravi.patel@example.com' as string | null,
      decidedBy: null as string | null,
      decidedAtUtc: null as string | null,
      decisionNote: null as string | null,
    },
    {
      accessRequestId: 3,
      userId: 'u-4302',
      reportedEmail: 'sam.ortiz@example.com',
      reportedName: 'Sam Ortiz (sample)' as string | null,
      requestedAtUtc: NOW as string | null,
      status: 'REJECTED',
      matchedIdentityId: null as number | null,
      matchedEmail: null as string | null,
      decidedBy: 'alex.kim@example.com' as string | null,
      decidedAtUtc: NOW as string | null,
      decisionNote: 'Not a contractor of this site.' as string | null,
    },
  ],
  groups: GROUPS.map((g) => ({
    groupKey: g,
    displayName: g,
    groupSource: 'APP' as string | null,
    isActive: true,
    roles: ASSIGNMENTS.filter((a) => a.groupKey === g)
      .map((a) => a.roleName)
      .join(', '),
    activeMemberCount: personRows.filter((p) => p.groupKeys.includes(g)).length,
    registeredMemberCount: personRows.filter((p) => p.groupKeys.includes(g) && p.isLinked).length,
  })),
  memberships,
  assignments: [
    ...ASSIGNMENTS.map((a, i) => ({
      assignmentId: i + 1,
      principalType: 'GROUP',
      principalKey: a.groupKey,
      principalDisplayName: a.groupKey as string | null,
      roleName: a.roleName,
      scopeType: a.area === 'All ORCM' ? 'ALL_ORCM' : 'PROFIT_CENTER_LIST',
      profitCenters:
        a.area === 'All ORCM'
          ? []
          : a.area
              .replace(/\(.*\)/, '')
              .split(',')
              .map((s) => s.trim()),
      plannerGroupDescription: null as string | null,
      isActive: true,
    })),
    {
      assignmentId: ASSIGNMENTS.length + 1,
      principalType: 'USER',
      principalKey: 'alex.kim@example.com',
      principalDisplayName: 'Alex Kim (sample)' as string | null,
      roleName: 'Admin',
      scopeType: 'ALL_ORCM',
      profitCenters: [] as string[],
      plannerGroupDescription: null as string | null,
      isActive: true,
    },
  ],
  profitCenters: PROFIT_CENTERS,
  roles: ROLES.map((r) => ({
    roleName: r.roleName,
    description: r.description as string | null,
    flags: FLAG_KEYS.filter(
      (_, i) =>
        [
          r.canView,
          r.canSubmitRequests,
          r.canRequestEditBusinessRules,
          r.canPublishBusinessRules,
          r.canRequestEditEvidenceGuidance,
          r.canPublishEvidenceGuidance,
          r.canResponsibleApprove,
          r.canAccountableApprove,
          r.canManageAdmin,
        ][i],
    ),
    isActive: r.isActive,
    assignmentCount: ASSIGNMENTS.filter((a) => a.roleName === r.roleName).length,
  })),
  aliases: [
    {
      aliasName: 'Operations-IOC - NMD',
      roleName: 'Operations-IOC',
      isAssumption: true,
      relatedQuestion: 'Q-12' as string | null,
      note: "The regional Operations-IOC group of the heater's profit centre." as string | null,
    },
  ],
  routes: ROUTES.map((r) => ({
    routeId: r.routeId,
    routeKey: `R${r.routeId}` as string | null,
    entityType: r.entityType as string,
    requestAction: r.requestAction as string,
    fieldOrCharacteristic: r.field,
    classScope: r.classScope as string,
    classCodes: [...r.classes],
    responsibleRole: r.responsibleRole,
    accountableRole: r.accountableRole,
    isActive: true,
  })),
  stageRoles: ROUTE_ROLES.map((n) => ({ name: n, kind: n.includes(' - ') ? 'ALIAS' : 'ROLE', roleName: n.replace(/ - .*/, ''), isActive: true })),
  allowedColumns: ['equipment_number', 'equipment_tag_number', 'equipment_description', 'class', 'functional_location', 'profit_center_name', 'manufacturer', 'model_number', 'operating_status'],
  searchColumns: ROLES.slice(0, 8).flatMap((r) =>
    ['equipment_number', 'equipment_tag_number', 'equipment_description', 'functional_location', 'class']
      .slice(0, 3 + (r.roleName.length % 3))
      .map((c, p) => ({ roleName: r.roleName, columnKey: c, position: p + 1, updatedBy: 'alex.kim@example.com' as string | null, updatedAtUtc: NOW as string | null })),
  ),
  audit: Array.from({ length: 24 }, (_, i) => ({
    auditId: 240 - i,
    changedAtUtc: `2026-11-${String(28 - (i % 12)).padStart(2, '0')}T${String(8 + (i % 9)).padStart(2, '0')}:15:00Z` as string | null,
    changedBy: 'alex.kim@example.com',
    area: ['PERSON', 'MEMBERSHIP', 'ROLE_ASSIGNMENT', 'ROLE', 'ROUTE', 'SEARCH_COLUMNS'][i % 6],
    objectKey: ['marcus.webb@example.com', 'HSESDS', 'Operations-IOC-Midland', 'GeneralViewer', 'route 3', 'Operations-PT'][i % 6],
    action: ['UPDATE', 'CREATE', 'DEACTIVATE', 'UPDATE', 'UPDATE', 'UPDATE'][i % 6],
    oldValueJson: '{"isActive":true}' as string | null,
    newValueJson: '{"isActive":false}' as string | null,
  })),
  reference: {
    DOMAINS: [
      { target_table: 'equipment', column_name: 'operating_status', domain: 'OPERATING_STATUS', parent_column: '' },
      { target_table: 'equipment', column_name: 'manufacturer', domain: 'MANUFACTURER', parent_column: '' },
      { target_table: 'equipment', column_name: 'model_number', domain: 'MODEL', parent_column: 'manufacturer' },
      { target_table: 'floc', column_name: 'planner_group', domain: 'PLANNER_GROUP', parent_column: '' },
    ] as Record<string, string | number | boolean | null>[],
    DOMAIN_VALUES: [
      { domain: 'OPERATING_STATUS', parent_code: '', code: 'ACTIVE', description: 'In service', allowed_in_template: true, allowed_on_create: true, is_active: true },
      { domain: 'OPERATING_STATUS', parent_code: '', code: 'STANDBY', description: 'Standby', allowed_in_template: true, allowed_on_create: true, is_active: true },
      { domain: 'OPERATING_STATUS', parent_code: '', code: 'DECOM', description: 'Decommissioned', allowed_in_template: true, allowed_on_create: false, is_active: true },
      { domain: 'MANUFACTURER', parent_code: '', code: 'KOCH', description: 'Koch Heat Transfer', allowed_in_template: true, allowed_on_create: true, is_active: true },
      { domain: 'MANUFACTURER', parent_code: '', code: 'NATCO', description: 'NATCO Group', allowed_in_template: true, allowed_on_create: true, is_active: true },
      { domain: 'PLANNER_GROUP', parent_code: '', code: 'PG01', description: 'Permian operations', allowed_in_template: true, allowed_on_create: true, is_active: true },
    ] as Record<string, string | number | boolean | null>[],
    CLASSES: [
      { class_type: '002', class: 'HEATER_FIRED', class_description: 'Fired heater', characteristic_count: 14 },
      { class_type: '002', class: 'HEATER_ELEC', class_description: 'Electric heater', characteristic_count: 9 },
      { class_type: '002', class: 'PRDV_PRV', class_description: 'Pressure relief valve', characteristic_count: 11 },
    ] as Record<string, string | number | boolean | null>[],
    CLASS_VALUES: [
      { characteristic: 'FUEL_TYPE', characteristic_value: 'NG', characteristic_value_description: 'Natural gas' },
      { characteristic: 'FUEL_TYPE', characteristic_value: 'FG', characteristic_value_description: 'Fuel gas' },
      { characteristic: 'DRAFT_TYPE', characteristic_value: 'NATURAL', characteristic_value_description: 'Natural draft' },
      { characteristic: 'DRAFT_TYPE', characteristic_value: 'FORCED', characteristic_value_description: 'Forced draft' },
    ] as Record<string, string | number | boolean | null>[],
    FIELD_MAP: [
      {
        template_name: 'EQUIPMENT_UPDATE',
        sheet_name: 'Equipment',
        column_order: 1,
        column_header: 'Equipment number',
        source_table: 'equipment',
        source_column: 'equipment_number',
        is_key: true,
        is_required_on_create: false,
        is_active: true,
      },
      {
        template_name: 'EQUIPMENT_UPDATE',
        sheet_name: 'Equipment',
        column_order: 2,
        column_header: 'Description',
        source_table: 'equipment',
        source_column: 'description',
        is_key: false,
        is_required_on_create: true,
        is_active: true,
      },
      {
        template_name: 'EQUIPMENT_UPDATE',
        sheet_name: 'Equipment',
        column_order: 3,
        column_header: 'Manufacturer',
        source_table: 'equipment',
        source_column: 'manufacturer',
        is_key: false,
        is_required_on_create: true,
        is_active: true,
      },
      {
        template_name: 'EQUIPMENT_UPDATE',
        sheet_name: 'Equipment',
        column_order: 4,
        column_header: 'Model number',
        source_table: 'equipment',
        source_column: 'model_number',
        is_key: false,
        is_required_on_create: false,
        is_active: true,
      },
    ] as Record<string, string | number | boolean | null>[],
  },
  gold: {
    goldSource: 'GOLD' as string | null,
    goldSourceSetting: 'AUTO' as string | null,
    l1Views: 47,
    l1OnMirror: 12,
    l1OnGold: 35,
    pendingEvents: 3,
    approvedNotApplied: 1,
    lastIngestAtUtc: NOW as string | null,
    buildSource: 'GOLD' as string | null,
    rulesSource: 'GOLD' as string | null,
    watermarks: [{ sourceKey: 'gold_events', lastEventId: 18420 as number | null, eventsIngested: 18420 as number | null, updatedBy: 'nightly' as string | null, updatedAtUtc: NOW as string | null }],
    buildRuns: [
      {
        buildRunId: 311 as number | null,
        mode: 'NIGHTLY' as string | null,
        changeRequestId: null as number | null,
        runStatus: 'COMPLETED' as string | null,
        startedAtUtc: NOW as string | null,
        completedAtUtc: NOW as string | null,
        changesApplied: 42 as number | null,
        changesStale: 1 as number | null,
        errorMessage: null as string | null,
      },
      {
        buildRunId: 310 as number | null,
        mode: 'NIGHTLY' as string | null,
        changeRequestId: null as number | null,
        runStatus: 'COMPLETED' as string | null,
        startedAtUtc: NOW as string | null,
        completedAtUtc: NOW as string | null,
        changesApplied: 37 as number | null,
        changesStale: 0 as number | null,
        errorMessage: null as string | null,
      },
      {
        buildRunId: 309 as number | null,
        mode: 'MANUAL' as string | null,
        changeRequestId: 118 as number | null,
        runStatus: 'FAILED' as string | null,
        startedAtUtc: NOW as string | null,
        completedAtUtc: NOW as string | null,
        changesApplied: 0 as number | null,
        changesStale: 0 as number | null,
        errorMessage: 'The SAP system did not answer in time.' as string | null,
      },
    ],
  },
};
