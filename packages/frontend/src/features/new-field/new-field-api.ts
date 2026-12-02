/**
 * PREVIEW version of the New field request calls: answers from sample data so the screen can be designed without
 * Fabric. Same exports and result shapes as `mig/gold-v2`; to go live, restore that branch's `new-field-api.ts`
 * (it calls `getNewFieldForm`, `checkNewFieldName`, `submitNewField` and `getNewField`). The screen files need no change.
 */
export interface NewFieldClass {
  classCode: string;
  classDescription: string | null;
}
export interface NewFieldMatch {
  source: string;
  matchKind: string;
  isBlocking: boolean;
  name: string;
  description: string | null;
  className: string | null;
  classCount: number | null;
  requestId: number | null;
  requestRef: string | null;
  requestStatus: string | null;
}
export interface SubmitNewFieldInput {
  objectType: string;
  proposedName: string;
  description: string;
  dataType: string;
  inputType: string;
  unit: string;
  requirement: string;
  justification: string;
  notes: string;
  sampleData: string;
  classesJson: string;
  valuesJson: string;
  requestId: number;
}
export interface SubmitNewFieldAnswer {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  requestId: number | null;
  requestRef: string | null;
  outcome: string | null;
}
export interface NewFieldHeader {
  requestId: number;
  requestRef: string;
  requestStatus: string;
  objectType: string;
  fieldKind: string;
  proposedName: string;
  description: string;
  dataType: string;
  inputType: string;
  unit: string | null;
  requirement: string;
  justification: string;
  notes: string | null;
  sampleData: string | null;
  requestedBy: string | null;
  requestedAtUtc: string | null;
  canResend: boolean;
  isSentToGovernance: boolean;
}
export interface NewFieldRequestClass {
  classCode: string;
  classDescription: string | null;
  inList: boolean;
}
export interface NewFieldAnswer {
  ok: boolean;
  status: string;
  error: string | null;
  errorCode: number | null;
  header: NewFieldHeader | null;
  classes: NewFieldRequestClass[];
  values: string[];
}

const CLASSES: Record<string, NewFieldClass[]> = {
  EQUIPMENT: [
    { classCode: 'HEATER', classDescription: 'Fired heater (sample)' },
    { classCode: 'PUMP', classDescription: 'Centrifugal pump (sample)' },
    { classCode: 'VALVE', classDescription: 'Control valve (sample)' },
  ],
  FLOC: [
    { classCode: 'FACILITY', classDescription: 'Facility (sample)' },
    { classCode: 'WELL', classDescription: 'Well (sample)' },
  ],
};

const EXISTING = ['DESIGN_PRESSURE', 'MANUFACTURER', 'MODEL_NUMBER', 'SERIAL_NUMBER'];
const sent: NewFieldAnswer[] = [];
let nextId = 7001;
const later = <T,>(v: T): Promise<T> => Promise.resolve(v);

export const loadClassList = (objectType: string): Promise<NewFieldClass[]> => later(CLASSES[objectType] ?? []);

export const checkName = (name: string, _excludeRequestId: number | null): Promise<NewFieldMatch[]> => {
  const n = name.trim().toUpperCase();
  const hit = EXISTING.find((e) => e === n);
  if (hit)
    return later([
      { source: 'SAP', matchKind: 'EXACT', isBlocking: true, name: hit, description: 'Already a characteristic in SAP (sample)', className: 'HEATER', classCount: 2, requestId: null, requestRef: null, requestStatus: null },
    ]);
  const near = EXISTING.find((e) => n.length >= 4 && (e.includes(n) || n.includes(e)));
  return later(
    near
      ? [{ source: 'SAP', matchKind: 'SIMILAR', isBlocking: false, name: near, description: 'A similar name exists (sample)', className: null, classCount: 1, requestId: null, requestRef: null, requestStatus: null }]
      : []
  );
};

export const submitNewField = (input: SubmitNewFieldInput): Promise<SubmitNewFieldAnswer> => {
  const requestId = input.requestId || nextId++;
  const requestRef = `NF-${requestId}`;
  const classes: string[] = input.classesJson ? (JSON.parse(input.classesJson) as string[]) : [];
  const values: string[] = input.valuesJson ? (JSON.parse(input.valuesJson) as string[]) : [];
  const i = sent.findIndex((s) => s.header?.requestId === requestId);
  const entry: NewFieldAnswer = {
    ok: true,
    status: 'OK',
    error: null,
    errorCode: null,
    header: {
      requestId,
      requestRef,
      requestStatus: 'SUBMITTED',
      objectType: input.objectType,
      fieldKind: 'CHARACTERISTIC',
      proposedName: input.proposedName,
      description: input.description,
      dataType: input.dataType,
      inputType: input.inputType,
      unit: input.unit || null,
      requirement: input.requirement,
      justification: input.justification,
      notes: input.notes || null,
      sampleData: input.sampleData || null,
      requestedBy: 'Alex Kim (sample)',
      requestedAtUtc: new Date().toISOString(),
      canResend: false,
      isSentToGovernance: true,
    },
    classes: classes.map((c) => ({ classCode: c, classDescription: null, inList: true })),
    values,
  };
  if (i >= 0) sent[i] = entry;
  else sent.push(entry);
  return later({ ok: true, status: 'OK', error: null, errorCode: null, requestId, requestRef, outcome: input.requestId ? 'RESUBMITTED' : 'SUBMITTED' });
};

export const loadNewField = (requestId: number): Promise<NewFieldAnswer> =>
  later(sent.find((s) => s.header?.requestId === requestId) ?? { ok: true, status: 'OK', error: null, errorCode: null, header: null, classes: [], values: [] });
