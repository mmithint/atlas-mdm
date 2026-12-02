/**
 * EquipmentIQ: what a conversation is made of. The service (assistant-service.ts) answers with a short sentence
 * plus rich cards; the panel renders them. Kept free of React so a real LLM endpoint can produce the same shapes.
 */

/* ---- where the person is --------------------------------------------------------------------------------------- */

export type PageContext =
  | { kind: 'home' }
  | { kind: 'equipment'; filterCount: number }
  | { kind: 'record'; equipmentId: number; equipmentNumber: string }
  | { kind: 'approvals' }
  | { kind: 'request'; requestId: number; requestRef: string; equipmentId: number | null }
  | { kind: 'field'; equipmentNumber: string | null }
  | { kind: 'page'; label: string };

export function contextLabel(c: PageContext): string {
  switch (c.kind) {
    case 'home':
      return 'Home';
    case 'equipment':
      return c.filterCount > 0 ? `Equipment · ${c.filterCount} ${c.filterCount === 1 ? 'filter' : 'filters'}` : 'Equipment';
    case 'record':
      return c.equipmentNumber;
    case 'approvals':
      return 'Approvals';
    case 'request':
      return `Approvals · ${c.requestRef}`;
    case 'field':
      return c.equipmentNumber ? `Field view · ${c.equipmentNumber}` : 'Field view';
    case 'page':
      return c.label;
  }
}

/** What the person may see and do, so answers respect their role. */
export interface Viewer {
  firstName: string;
  /** Approvers and admins see programme-wide numbers. */
  seesProgramme: boolean;
  canApprove: boolean;
  canSubmit: boolean;
  isAdmin: boolean;
}

/* ---- answer cards ---------------------------------------------------------------------------------------------- */

export interface Link {
  label: string;
  href: string;
}

export interface TableCard {
  type: 'table';
  title: string;
  columns: { key: string; label: string; align?: 'right'; id?: boolean }[];
  /** Up to 8 are shown; the rest are behind `viewAll`. A row's `href` key (not a column) makes its first cell a link. */
  rows: Record<string, string | number | null>[];
  total: number;
  viewAll?: Link;
  exportName: string;
}

export interface ChartCard {
  type: 'chart';
  title: string;
  kind: 'bar' | 'line';
  unit: '%' | 'count';
  series: { label: string; value: number }[];
  target?: { value: number; label: string };
  link?: Link;
}

export interface MapCard {
  type: 'map';
  title: string;
  points: { at: [number, number]; band: 'low' | 'part' | 'done' }[];
  center: [number, number];
  zoom: number;
  link: Link;
}

export interface RecordCard {
  type: 'record';
  equipmentId: number;
  equipmentNumber: string;
  tag: string | null;
  path: string[];
  verificationPct: number | null;
  keyFieldsVerified: number;
  keyFieldsTotal: number;
  openRequests: number;
  ruleBreaks: number;
}

export interface RuleCard {
  type: 'rule';
  ruleId: string;
  ruleName: string;
  version: number;
  checks: string;
  fieldLabel: string;
  found: string;
  expected: string;
  fix: string;
  equipmentNumber: string;
}

export interface DraftCard {
  type: 'draft';
  equipmentId: number;
  equipmentNumber: string;
  fieldCode: string;
  fieldLabel: string;
  current: string;
  proposed: string;
  reason: string;
  evidence: string | null;
}

export interface MatchCard {
  type: 'match';
  photo: { url: string; name: string };
  read: { label: string; value: string; matched: boolean }[];
  candidates: {
    equipmentId: number;
    equipmentNumber: string;
    tag: string | null;
    facility: string | null;
    confidence: number;
    reasons: { text: string; ok: boolean }[];
  }[];
}

/** A write the assistant will not do on its own: the person confirms it. */
export interface ConfirmCard {
  type: 'confirm';
  action: 'follow' | 'saved-view';
  title: string;
  detail: string;
  confirmLabel: string;
  doneText: string;
}

export type Card = TableCard | ChartCard | MapCard | RecordCard | RuleCard | DraftCard | MatchCard | ConfirmCard;

/** "How I got this": the sources, the query in plain English, and the query itself. */
export interface Sources {
  sources: string[];
  plain: string;
  query: string;
}

/* ---- messages -------------------------------------------------------------------------------------------------- */

export interface Attachment {
  url: string;
  name: string;
}

export interface UserMessage {
  id: string;
  role: 'user';
  text: string;
  attachment: Attachment | null;
  context: PageContext | null;
}

export interface AssistantMessage {
  id: string;
  role: 'assistant';
  status: 'working' | 'streaming' | 'done' | 'stopped' | 'error';
  steps: string[];
  text: string;
  cards: Card[];
  options: string[];
  sources: Sources | null;
  error: string | null;
  feedback: { vote: 'up' | 'down'; reason: string } | null;
  /** The user message it answers, for Regenerate and Retry. */
  replyTo: string;
}

export type Message = UserMessage | AssistantMessage;

export interface Conversation {
  id: string;
  title: string;
  updatedAt: number;
  messages: Message[];
}

/* ---- the service's stream -------------------------------------------------------------------------------------- */

export type AssistantEvent =
  | { type: 'step'; text: string }
  | { type: 'text'; delta: string }
  | { type: 'card'; card: Card }
  | { type: 'options'; options: string[] }
  | { type: 'sources'; sources: Sources };

export interface AssistantRequest {
  prompt: string;
  context: PageContext | null;
  attachment: Attachment | null;
  viewer: Viewer;
  history: { role: 'user' | 'assistant'; text: string }[];
}

export interface RecordHit {
  equipmentId: number;
  equipmentNumber: string;
  tag: string | null;
}
