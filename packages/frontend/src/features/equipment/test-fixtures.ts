/**
 * Synthetic rows for the equipment tests. Everything here is invented (SYN- identifiers, "SYNTHETIC MFR" manufacturers,
 * negative ATLAS ids); nothing comes from the client.
 */
import type { FormOptions, RelatedRequestRow, TargetOption, TargetValue } from './change-request-api';
import type { EquipmentDetail, SearchRow } from './equipment-api';

export function searchRow(n: number, over: Partial<Record<string, unknown>> = {}): SearchRow {
  const code = String(n).padStart(4, '0');
  return {
    atlasEquipmentId: -n,
    equipmentNumber: `SYN-EQ-${code}`,
    equipmentNumberText: `SYN-EQ-${code}`,
    equipmentDescription: `SYNTHETIC HEATER ${code}`,
    equipmentTagNumber: `SYN-TAG-${code}`,
    functionalLocation: `SYN-FL-${code}`,
    atlasFlocId: -1000 - n,
    flocDescription: `SYNTHETIC SLOT ${code}`,
    parentFunctionalLocation: 'SYN-FL-AREA-01',
    primaryEquipClass: 'SYN_HEATER_CLASS',
    classCount: 1,
    classType: '002',
    objectType: 'SYN-OBJ',
    primaryFlocClass: 'SYN_FLOC_CLASS',
    manufacturer: 'SYNTHETIC MFR A',
    modelNumber: 'SYN-MODEL-1',
    manufacturerSerialNumber: `SYN-SN-${code}`,
    equipmentUserStatus: 'OPER',
    userStatusPrimary: 'OPER',
    profitCenterName: 'SYN PROFIT CENTRE',
    plannerGroup: 'SYN-PG-01',
    planningPlant: 'SYN1',
    criticality: null,
    recordOrigin: 'SAP',
    sapSyncStatus: null,
    isDeleted: false,
    isInactive: false,
    inHeaterPopulation: true,
    populationSubgroup: 'SYN-SUBGROUP',
    firedUnfired: 'FIRED',
    heatDuty: '2.5',
    openRequestCount: 0,
    pendingSapCount: 0,
    invalidRuleCount: null,
    verificationPct: 60,
    rebuiltAtUtc: '2026-11-20T00:00:00.000Z',
    ...over,
  } as unknown as SearchRow;
}

/** One target of the request form (app.fn_request_targets). Defaults: a catalogued text field. */
export function target(over: Partial<TargetOption> = {}): TargetOption {
  return {
    targetCode: 'F:MANUFACTURER',
    targetKind: 'F',
    fieldCode: 'MANUFACTURER',
    label: 'Manufacturer',
    targetTable: 'EQUIPMENT',
    columnName: 'manufacturer',
    className: null,
    characteristicName: null,
    changeAction: 'SET',
    dataType: 'TEXT',
    maxLength: 30,
    decimals: null,
    unit: null,
    listSource: 'NONE',
    currentValue: 'SYNTHETIC MFR A',
    isKeyField: true,
    isAdminOnly: false,
    isBlocked: false,
    blockedReason: null,
    displayGroup: 'KEY',
    displayOrder: 1,
    ...over,
  };
}

export const FIRED_TARGET = (): TargetOption =>
  target({
    targetCode: 'C:SYN_HEATER_CLASS:FIRED_UNFIRED',
    targetKind: 'C',
    fieldCode: null,
    label: 'Fired or unfired',
    targetTable: 'CHARACTERISTIC',
    columnName: null,
    className: 'SYN_HEATER_CLASS',
    characteristicName: 'FIRED_UNFIRED',
    dataType: 'CODE',
    maxLength: 30,
    listSource: 'CHARACTERISTIC_VALUES',
    currentValue: 'FIRED',
    isKeyField: false,
    displayGroup: 'CHARACTERISTICS',
    displayOrder: 20,
  });

export const FIRED_VALUES = (): TargetValue[] => [
  { targetCode: 'C:SYN_HEATER_CLASS:FIRED_UNFIRED', value: 'FIRED', description: 'Fired', order: 1 },
  { targetCode: 'C:SYN_HEATER_CLASS:FIRED_UNFIRED', value: 'UNFIRED', description: 'Unfired', order: 2 },
];

/** "Replace class" (D-75): the class assigned now is the target and its current value; the value is the new class. */
export const REPLACE_TARGET = (): TargetOption =>
  target({
    targetCode: 'R:SYN_HEATER_CLASS',
    targetKind: 'R',
    fieldCode: null,
    label: 'Replace class SYN_HEATER_CLASS',
    targetTable: 'equipment_class',
    columnName: null,
    className: 'SYN_HEATER_CLASS',
    characteristicName: null,
    changeAction: 'REPLACE_CLASS',
    dataType: 'CLASS',
    maxLength: null,
    listSource: 'CLASS',
    currentValue: 'SYN_HEATER_CLASS',
    isKeyField: false,
    displayGroup: 'CLASSES',
    displayOrder: 90,
  });

export const REPLACE_VALUES = (): TargetValue[] => [
  { targetCode: 'R:SYN_HEATER_CLASS', value: 'SYN_OTHER_CLASS', description: 'Synthetic other class', order: 1 },
];

/** What the request form gets for a person who may submit: a text field, a heat duty and one drop-down characteristic. */
export function formOptions(over: Partial<FormOptions> = {}): FormOptions {
  return {
    canSubmit: true,
    isAdmin: false,
    targets: [
      target(),
      target({
        targetCode: 'F:HEAT_DUTY',
        fieldCode: 'HEAT_DUTY',
        label: 'Heat duty',
        dataType: 'DECIMAL',
        maxLength: null,
        decimals: 4,
        unit: 'MMBTU/hr',
        currentValue: '2.5',
        displayOrder: 5,
      }),
      FIRED_TARGET(),
    ],
    values: FIRED_VALUES(),
    ...over,
  };
}

/** Everything the detail screen reads for one equipment. */
export function equipmentDetail(over: Partial<EquipmentDetail> = {}): EquipmentDetail {
  return {
    equipment: searchRow(1, { equipmentTagNumber: 'SYN-TAG-0001' }) as unknown as EquipmentDetail['equipment'],
    floc: {
      atlasFlocId: -1001,
      functionalLocation: 'SYN-FL-0001',
      flocDescription: 'SYNTHETIC SLOT 0001',
      parentFunctionalLocation: 'SYN-FL-AREA-01',
      profitCenterName: 'SYN PROFIT CENTRE',
      userStatusPrimary: 'ACTV',
      primaryFlocClass: 'SYN_FLOC_CLASS',
      sapSyncStatus: null,
    } as unknown as EquipmentDetail['floc'],
    classes: [],
    characteristics: [
      {
        className: 'SYN_HEATER_CLASS',
        characteristic: 'FIRED_UNFIRED',
        description: 'Fired or unfired',
        dataType: 'CHAR',
        unit: null,
        currentValue: 'FIRED',
        sapSyncStatus: null,
        hasDefinition: true,
      },
    ] as unknown as EquipmentDetail['characteristics'],
    openChanges: [],
    ownership: [
      { fieldCode: 'MANUFACTURER', responsibleRole: 'Operations-IOC', accountableRole: 'SAPBusinessSupport' },
    ] as unknown as EquipmentDetail['ownership'],
    ruleStatus: [],
    catalog: [],
    ...over,
  };
}

/** A request on an object, as the list of requests shows it. Invented. */
export function requestRow(n: number, over: Partial<RelatedRequestRow> = {}): RelatedRequestRow {
  return {
    requestId: n,
    requestRef: `CR-${String(n).padStart(6, '0')}`,
    requestStatus: 'PENDING_RESPONSIBLE',
    statusGroup: 'OPEN',
    sapStatus: null,
    isOpen: true,
    entityType: 'EQUIPMENT',
    atlasEntityId: -1,
    functionalLocation: 'SYN-FL-0001',
    fieldCode: 'MANUFACTURER',
    targetLabel: 'Manufacturer',
    targetKey: 'F:MANUFACTURER',
    sourceLabel: 'Manual request',
    requestedAtUtc: '2026-11-17T09:30:00.000Z',
    otherOpenRequestsSameTarget: 0,
    changeAction: 'SET',
    oldValue: 'SYNTHETIC MFR A',
    newValue: 'SYNTHETIC MFR B',
    ...over,
  } as RelatedRequestRow;
}
