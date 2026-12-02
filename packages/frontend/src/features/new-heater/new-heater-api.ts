/**
 * PREVIEW version of the New heater request calls: answers from sample data so the screen can be designed without
 * Fabric. Same exports and result shapes as `mig/gold-v2`; to go live, restore that branch's `new-heater-api.ts`
 * (it calls searchParentFloc, getNewRecordForm, findNewRecordCandidates, submitNewRecord, getNewRecord and
 * completeNewRecord). The screen files need no change.
 */
interface Envelope {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
}
export interface ParentFloc {
  atlasFlocId: number;
  functionalLocation: string;
  description: string | null;
  primaryFlocClass: string | null;
  profitCenterName: string | null;
  equipmentCount: number;
}
export interface NewRecordParent {
  atlasFlocId: number;
  functionalLocation: string;
  description: string | null;
  profitCenterName: string | null;
  primaryFlocClass: string | null;
  inSap: boolean;
}
export interface NewRecordField {
  fieldCode: string;
  section: string;
  label: string;
  dataType: string;
  maxLength: number | null;
  decimals: number | null;
  unit: string | null;
  listKind: string;
  domainName: string | null;
  parentFieldCode: string | null;
  isRequiredSubmit: boolean;
  isRequiredFinal: boolean;
  prefillSource: string | null;
  prefillValue: string | null;
  displayOrder: number;
}
export interface NewRecordListValue {
  listKind: string;
  domainName: string | null;
  parentCode: string;
  code: string;
  label: string;
}
export interface NewRecordForm extends Envelope {
  parent: NewRecordParent | null;
  fields: NewRecordField[];
  lists: NewRecordListValue[];
}
export interface NewRecordCandidate {
  source: string;
  matchOn: string;
  isBlocking: boolean;
  atlasEquipmentId: number | null;
  equipmentNumber: string | null;
  equipmentDescription: string | null;
  equipClass: string | null;
  equipmentTagNumber: string | null;
  pidTag: string | null;
  serialNumber: string | null;
  functionalLocation: string | null;
  atlasFlocId: number | null;
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
}
export interface SubmitNewRecordAnswer extends Envelope {
  requestId: number | null;
  requestRef: string | null;
  outcome: string | null;
  responsibleGroup: string | null;
  accountableGroup: string | null;
}
export interface NewRecordHeader {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  parentAtlasFlocId: number | null;
  functionalLocation: string | null;
  flocDescription: string | null;
  profitCenterName: string | null;
  equipClass: string | null;
  requiredSource: string | null;
  missingCount: number;
  canComplete: boolean;
  atlasEquipmentId: number | null;
}
export interface NewRecordValue {
  fieldCode: string;
  section: string;
  label: string;
  dataType: string;
  maxLength: number | null;
  unit: string | null;
  listKind: string;
  domainName: string | null;
  parentFieldCode: string | null;
  isRequiredFinal: boolean;
  prefillSource: string | null;
  value: string | null;
  isMissing: boolean;
  updatedBy: string | null;
  updatedAtUtc: string | null;
}
export interface NewRecordAnswer extends Envelope {
  header: NewRecordHeader | null;
  values: NewRecordValue[];
}
export interface CompleteAnswer extends Envelope {
  changedCount: number;
  missingCount: number;
}

const OK: Envelope = { ok: true, status: 'OK', error: null, errorCode: null };
const later = <T,>(v: T): Promise<T> => Promise.resolve(v);

const PARENTS: ParentFloc[] = [
  { atlasFlocId: 9101, functionalLocation: 'US-PERM-DEL-CF101', description: 'Cedar Flats CTB (sample)', primaryFlocClass: 'FACILITY', profitCenterName: 'Delaware Basin', equipmentCount: 4 },
  { atlasFlocId: 9102, functionalLocation: 'US-PERM-DEL-RR220', description: 'Red Ridge CTB (sample)', primaryFlocClass: 'FACILITY', profitCenterName: 'Delaware Basin', equipmentCount: 2 },
  { atlasFlocId: 9103, functionalLocation: 'US-PERM-MID-SS310', description: 'Spring Station (sample)', primaryFlocClass: 'FACILITY', profitCenterName: 'Midland Basin', equipmentCount: 3 },
  { atlasFlocId: 9201, functionalLocation: 'US-PERM-DEL-CF101-W1', description: 'Cedar Flats 1H (sample)', primaryFlocClass: 'WELL', profitCenterName: 'Delaware Basin', equipmentCount: 1 },
];

let order = 0;
const f = (section: string, fieldCode: string, label: string, more: Partial<NewRecordField> = {}): NewRecordField => ({
  fieldCode,
  section,
  label,
  dataType: 'TEXT',
  maxLength: 40,
  decimals: null,
  unit: null,
  listKind: 'NONE',
  domainName: null,
  parentFieldCode: null,
  isRequiredSubmit: false,
  isRequiredFinal: false,
  prefillSource: null,
  prefillValue: null,
  displayOrder: ++order,
  ...more,
});

const FIELDS: NewRecordField[] = [
  f('IDENTITY', 'EQUIP_CLASS', 'Class', { listKind: 'CLASS', isRequiredSubmit: true, isRequiredFinal: true }),
  f('IDENTITY', 'EQUIPMENT_DESCRIPTION', 'Description', { isRequiredSubmit: true, isRequiredFinal: true }),
  f('IDENTITY', 'PID_TAG', 'P&ID tag'),
  f('IDENTITY', 'EQUIPMENT_TAG_NUMBER', 'Tech ID'),
  f('OPTIONAL', 'MANUFACTURER', 'Manufacturer'),
  f('OPTIONAL', 'MODEL_NUMBER', 'Model'),
  f('OPTIONAL', 'SERIAL_NUMBER', 'Serial number'),
  f('OPTIONAL', 'NATIONAL_BOARD_NUMBER', 'National Board number'),
  f('OPTIONAL', 'YEAR_BUILT', 'Year built', { dataType: 'INTEGER', maxLength: 4 }),
  f('ATTRIBUTE', 'HEATER_TYPE', 'Heater type', { listKind: 'DOMAIN', domainName: 'HEATER_TYPE' }),
  f('ATTRIBUTE', 'DUTY_MMBTU', 'Duty', { dataType: 'DECIMAL', unit: 'MMBtu/h', decimals: 2 }),
  f('ATTRIBUTE', 'STARTUP_DATE', 'Start-up date', { dataType: 'DATE' }),
  f('SAP', 'PLANNING_PLANT', 'Planning plant', { isRequiredFinal: true, prefillSource: 'FLOC' }),
  f('SAP', 'MAINT_PLANT', 'Maintenance plant', { isRequiredFinal: true, prefillSource: 'FLOC' }),
  f('SAP', 'OBJECT_TYPE', 'Object type', { isRequiredFinal: true, prefillSource: 'CLASS' }),
];

const LISTS: NewRecordListValue[] = [
  { listKind: 'CLASS', domainName: null, parentCode: '', code: 'HEATER', label: 'Heater' },
  { listKind: 'CLASS', domainName: null, parentCode: '', code: 'LINE_HEATER', label: 'Line heater' },
  { listKind: 'CLASS', domainName: null, parentCode: '', code: 'HEATER_TREATER', label: 'Heater treater' },
  { listKind: 'DOMAIN', domainName: 'HEATER_TYPE', parentCode: '', code: 'DIRECT', label: 'Direct fired' },
  { listKind: 'DOMAIN', domainName: 'HEATER_TYPE', parentCode: '', code: 'INDIRECT', label: 'Indirect fired' },
];

const EXISTING: NewRecordCandidate[] = [
  {
    source: 'GOLD',
    matchOn: 'AT_FLOC',
    isBlocking: false,
    atlasEquipmentId: 1042,
    equipmentNumber: '10004521',
    equipmentDescription: 'Line heater 1 (sample)',
    equipClass: 'LINE_HEATER',
    equipmentTagNumber: 'LH-101',
    pidTag: 'H-101',
    serialNumber: 'SN-1001',
    functionalLocation: 'US-PERM-DEL-CF101',
    atlasFlocId: 9101,
    requestId: null,
    requestRef: null,
    requestStatus: null,
  },
];

interface Sent {
  header: NewRecordHeader;
  values: Record<string, string>;
}
const sent: Sent[] = [];
let nextId = 8001;

export const searchParentFloc = (q: string): Promise<ParentFloc[]> => {
  const t = q.trim().toLowerCase();
  return later(PARENTS.filter((p) => !t || `${p.functionalLocation} ${p.description ?? ''}`.toLowerCase().includes(t)));
};

export const loadNewRecordForm = (parentAtlasFlocId: number | null, equipClass: string): Promise<NewRecordForm> => {
  const p = PARENTS.find((x) => x.atlasFlocId === parentAtlasFlocId) ?? null;
  const prefill = (code: string): string | null => {
    if (code === 'PLANNING_PLANT' || code === 'MAINT_PLANT') return p ? 'PL01' : null;
    if (code === 'OBJECT_TYPE') return equipClass ? 'HEATER' : null;
    return null;
  };
  return later({
    ...OK,
    parent: p ? { atlasFlocId: p.atlasFlocId, functionalLocation: p.functionalLocation, description: p.description, profitCenterName: p.profitCenterName, primaryFlocClass: p.primaryFlocClass, inSap: true } : null,
    fields: FIELDS.map((x) => ({ ...x, prefillValue: prefill(x.fieldCode) })),
    lists: LISTS,
  });
};

export interface CandidateQuery {
  parentAtlasFlocId: number | null;
  pidTag: string;
  techId: string;
  serial: string;
  includeAtFloc: boolean;
  excludeRequestId: number | null;
}

export const findCandidates = (q: CandidateQuery): Promise<NewRecordCandidate[]> => {
  const same = (a: string | null, b: string) => b.trim() !== '' && (a ?? '').toLowerCase() === b.trim().toLowerCase();
  const hits = EXISTING.filter((c) => same(c.pidTag, q.pidTag) || same(c.equipmentTagNumber, q.techId) || same(c.serialNumber, q.serial)).map((c) => ({
    ...c,
    matchOn: same(c.pidTag, q.pidTag) ? 'PID_TAG' : same(c.equipmentTagNumber, q.techId) ? 'TECH_ID' : 'SERIAL',
    isBlocking: true,
  }));
  const atFloc = q.includeAtFloc ? EXISTING.filter((c) => c.atlasFlocId === q.parentAtlasFlocId && !hits.some((h) => h.atlasEquipmentId === c.atlasEquipmentId)) : [];
  return later([...hits, ...atFloc]);
};

export interface FieldFacts {
  searchMode: string;
  businessUnit: string;
  subAsset: string;
  facility: string;
  well: string;
  latitude: string;
  longitude: string;
}

export const NO_FIELD_FACTS: FieldFacts = { searchMode: '', businessUnit: '', subAsset: '', facility: '', well: '', latitude: '', longitude: '' };

export interface SubmitInput {
  submissionId: string;
  parentAtlasFlocId: number;
  valuesJson: string;
  reason: string;
  facts: FieldFacts;
  requestId: number | null;
}

const missingOf = (values: Record<string, string>) => FIELDS.filter((x) => x.isRequiredFinal && !(values[x.fieldCode] ?? '').trim()).length;

export const submitNewRecord = (i: SubmitInput): Promise<SubmitNewRecordAnswer> => {
  const requestId = i.requestId ?? nextId++;
  const values = JSON.parse(i.valuesJson || '{}') as Record<string, string>;
  const p = PARENTS.find((x) => x.atlasFlocId === i.parentAtlasFlocId);
  const entry: Sent = {
    header: {
      requestId,
      requestRef: `NH-${requestId}`,
      requestStatus: 'SUBMITTED',
      parentAtlasFlocId: i.parentAtlasFlocId,
      functionalLocation: p?.functionalLocation ?? null,
      flocDescription: p?.description ?? null,
      profitCenterName: p?.profitCenterName ?? null,
      equipClass: values['EQUIP_CLASS'] ?? null,
      requiredSource: 'CLASS',
      missingCount: missingOf(values),
      canComplete: true,
      atlasEquipmentId: null,
    },
    values,
  };
  const at = sent.findIndex((s) => s.header.requestId === requestId);
  if (at >= 0) sent[at] = entry;
  else sent.push(entry);
  return later({
    ...OK,
    requestId,
    requestRef: entry.header.requestRef,
    outcome: i.requestId ? 'RESUBMITTED' : 'CREATED',
    responsibleGroup: 'Delaware Field Ops (sample)',
    accountableGroup: 'Master Data Admins (sample)',
  });
};

export const loadNewRecord = (requestId: number): Promise<NewRecordAnswer> => {
  const s = sent.find((x) => x.header.requestId === requestId);
  if (!s) return later({ ...OK, header: null, values: [] });
  return later({
    ...OK,
    header: { ...s.header, missingCount: missingOf(s.values) },
    values: FIELDS.map((x) => {
      const value = s.values[x.fieldCode]?.trim() || null;
      return { ...x, value, isMissing: x.isRequiredFinal && value === null, updatedBy: null, updatedAtUtc: null };
    }),
  });
};

export const completeNewRecord = (requestId: number, valuesJson: string, _expectedStatus: string): Promise<CompleteAnswer> => {
  const s = sent.find((x) => x.header.requestId === requestId);
  const changes = JSON.parse(valuesJson || '{}') as Record<string, string>;
  if (s) Object.assign(s.values, changes);
  return later({ ...OK, changedCount: Object.keys(changes).length, missingCount: s ? missingOf(s.values) : 0 });
};
