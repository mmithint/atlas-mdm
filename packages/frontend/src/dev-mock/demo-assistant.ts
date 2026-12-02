/**
 * The sample EquipmentIQ (`npm run dev:mock` only): scripted intents answered from the demo store, with status steps,
 * realistic pauses and a streamed sentence, then the cards. It implements `AssistantService`, so a real LLM endpoint
 * can replace it without touching the panel. It never writes; writes come back as cards the person confirms.
 *
 * Intents: attention today, areas against the 75% target, unverified heaters in an area, missing heat duty, summarise
 * a unit, changes in the last 90 days, why a rule fails (with a drafted fix), conflicting requests, summarise my queue,
 * summarise this request, is this the right unit (nameplate photo), follow a unit / save a view (confirm), role
 * refusals, a clarifying question for vague asks, a simulated error, and a fallback with suggestions.
 */
import { hrefFor } from '@/app/router';
import type { AssistantService } from '@/features/assistant/assistant-service';
import type { AssistantEvent, AssistantRequest, Card, RecordCard, RecordHit, Sources, TableCard } from '@/features/assistant/assistant-types';
import type { SearchRow } from '@/features/equipment/equipment-api';
import type { EquipmentLocation } from '@/features/equipment/map/map-types';

import { equipmentMap } from './demo-geo';
import { PROFIT_CENTRES, demo, displayNameOf, eligibility, isOpen, me } from './demo-store';
import { SAMPLE_IMAGES } from './sample-images';

/* ---- playing an answer out --------------------------------------------------------------------------------------- */

interface Plan {
  steps: string[];
  text: string;
  cards?: Card[];
  options?: string[];
  sources?: Sources;
}

function sleep(ms: number, signal: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    if (signal.aborted) return reject(new DOMException('Stopped', 'AbortError'));
    const t = window.setTimeout(resolve, ms);
    signal.addEventListener(
      'abort',
      () => {
        window.clearTimeout(t);
        reject(new DOMException('Stopped', 'AbortError'));
      },
      { once: true }
    );
  });
}

async function play(plan: Plan, emit: (e: AssistantEvent) => void, signal: AbortSignal) {
  await sleep(250, signal);
  for (const step of plan.steps) {
    emit({ type: 'step', text: step });
    await sleep(420 + Math.random() * 380, signal);
  }
  const words = plan.text.split(/(?<=\s)/);
  for (let i = 0; i < words.length; i += 2) {
    emit({ type: 'text', delta: words.slice(i, i + 2).join('') });
    await sleep(28, signal);
  }
  for (const card of plan.cards ?? []) {
    await sleep(160, signal);
    emit({ type: 'card', card });
  }
  if (plan.options?.length) emit({ type: 'options', options: plan.options });
  if (plan.sources) emit({ type: 'sources', sources: plan.sources });
}

/* ---- the data -------------------------------------------------------------------------------------------------- */

const heaters = (): SearchRow[] => demo().heaters;
const openRequestsOf = (id: number) => demo().requests.filter((r) => r.equipmentId === id && isOpen(r)).length;
const breaksOf = (id: number) => (demo().ruleResults.get(id) ?? []).filter((r) => r.result === 'INVALID');
const geo = (): Map<number, EquipmentLocation> => new Map(equipmentMap().locations.map((l) => [l.equipmentId, l]));
const fmtDate = (iso: string | null | undefined) => (iso ? new Date(iso).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', year: 'numeric' }) : '—');
const lastRun = () => fmtDate(demo().runs[0]?.startedAtUtc);
const pct = (v: number | null) => (v === null ? '—' : `${Math.round(v)}%`);
const band = (v: number | null): 'low' | 'part' | 'done' => (v !== null && v >= 100 ? 'done' : v !== null && v >= 50 ? 'part' : 'low');
const eqHref = (q: Record<string, string>) => hrefFor('/equipment', q);

function source(...extra: string[]): string[] {
  const goldVersion = Math.max(...heaters().map((h) => h.goldenVersionId ?? 1));
  return [`Golden record (version ${goldVersion})`, `Rule run ${lastRun()}`, 'SAP baseline', ...extra];
}

function findUnit(req: AssistantRequest): SearchRow | null {
  const m = /SYN-EQ-(\d{1,6})/i.exec(req.prompt);
  if (m) return heaters().find((h) => h.equipmentNumber?.toUpperCase() === `SYN-EQ-${m[1]!.padStart(4, '0')}`) ?? null;
  const c = req.context;
  if (c?.kind === 'record') return heaters().find((h) => h.equipmentId === c.equipmentId) ?? null;
  if (c?.kind === 'request' && c.equipmentId !== null) return heaters().find((h) => h.equipmentId === c.equipmentId) ?? null;
  if (c?.kind === 'field' && c.equipmentNumber) return heaters().find((h) => h.equipmentNumber === c.equipmentNumber) ?? null;
  return null;
}

function areaOf(prompt: string): string | null {
  const p = prompt.toUpperCase();
  // The longest name first, so "OP RES MB CROWNROCK" wins over "OP RES MB".
  return [...PROFIT_CENTRES].sort((a, b) => b.length - a.length).find((a) => p.includes(a)) ?? null;
}

function recordCard(h: SearchRow): RecordCard {
  const loc = geo().get(h.equipmentId);
  return {
    type: 'record',
    equipmentId: h.equipmentId,
    equipmentNumber: h.equipmentNumber ?? `Equipment ${h.equipmentId}`,
    tag: h.equipmentTagNumber,
    path: loc ? [loc.businessUnit, loc.subAsset, loc.facility].filter((x): x is string => !!x) : [h.profitCenterName ?? ''].filter(Boolean),
    verificationPct: h.verificationPct,
    keyFieldsVerified: loc?.keyFieldsVerified ?? 0,
    keyFieldsTotal: loc?.keyFieldsTotal ?? 5,
    openRequests: openRequestsOf(h.equipmentId),
    ruleBreaks: breaksOf(h.equipmentId).length,
  };
}

function heaterTable(title: string, rows: SearchRow[], viewAll: { label: string; href: string } | undefined, exportName: string): TableCard {
  const g = geo();
  return {
    type: 'table',
    title,
    columns: [
      { key: 'no', label: 'Equipment no.', id: true },
      { key: 'tag', label: 'Tag' },
      { key: 'facility', label: 'Facility' },
      { key: 'pct', label: 'Verified', align: 'right' },
    ],
    rows: rows.map((h) => ({
      no: h.equipmentNumber,
      tag: h.equipmentTagNumber,
      facility: g.get(h.equipmentId)?.facility ?? h.profitCenterName,
      pct: pct(h.verificationPct),
      href: hrefFor(`/equipment/${h.equipmentId}`),
    })),
    total: rows.length,
    viewAll,
    exportName,
  };
}

const SUGGESTIONS = ['What needs my attention today?', 'Show unverified heaters in OP RES MB', 'Which heaters are missing heat duty?', 'Summarise SYN-EQ-0012'];

/* ---- intents --------------------------------------------------------------------------------------------------- */

const failedOnce = new Set<string>();

function answer(req: AssistantRequest): Plan {
  const p = req.prompt.trim();
  const q = p.toLowerCase();
  const v = req.viewer;

  // A test path for the error state: the first try fails, Retry works.
  if (/simulate (an )?error/.test(q)) {
    if (!failedOnce.has(p)) {
      failedOnce.add(p);
      throw new Error('The sample data did not answer in time.');
    }
    return { steps: ['Trying again…'], text: 'That worked this time. Ask me anything about the sample heaters.', options: SUGGESTIONS.slice(0, 3) };
  }

  // Role guardrails: say what is not allowed and who can.
  if (/\b(publish|delete|deactivate|grant|give .* role)\b/.test(q) && !v.isAdmin) {
    return {
      steps: ['Checking what you can do…'],
      text: 'That needs an admin or a rule publisher, and I only read data for you. An ATLAS admin (the Admin page lists them) can do it, or you can raise a change request for a field value.',
      options: ['What needs my attention today?', 'Which heaters are missing heat duty?'],
    };
  }
  if (/\bapprove\b/.test(q) && !v.canApprove) {
    return {
      steps: ['Checking what you can do…'],
      text: 'Approving is for the responsible and accountable groups of each request. You can follow a request from Approvals to see when it is decided.',
      options: ['Summarise my queue', 'What needs my attention today?'],
    };
  }

  // Is this the right unit? (nameplate photo)
  if (req.attachment || /right unit|nameplate|which unit is this/.test(q)) {
    if (!req.attachment && req.context?.kind !== 'field') {
      return {
        steps: [],
        text: 'Attach a photo of the nameplate with the paperclip and I will match it to the records.',
        options: ['Use the sample nameplate photo'],
      };
    }
    return unitMatch(req);
  }
  if (/use the sample nameplate/.test(q)) return unitMatch({ ...req, attachment: { url: SAMPLE_IMAGES[0]!.url, name: SAMPLE_IMAGES[0]!.fileName } });

  // Writes come back as a card to confirm.
  if (/\bfollow\b/.test(q)) {
    const h = findUnit(req);
    if (!h) return { steps: [], text: 'Which unit should I set you up to follow?', options: ['Follow SYN-EQ-0012', 'Follow SYN-EQ-0007'] };
    return {
      steps: ['Preparing the change…'],
      text: `I can set you up to follow ${h.equipmentNumber}. Nothing changes until you confirm.`,
      cards: [
        {
          type: 'confirm',
          action: 'follow',
          title: `Follow ${h.equipmentNumber}?`,
          detail: 'You get a notification in the bell when a request on this unit is raised, returned or decided.',
          confirmLabel: 'Follow unit',
          doneText: `You now follow ${h.equipmentNumber}.`,
        },
      ],
    };
  }
  if (/save .*view/.test(q)) {
    return {
      steps: ['Preparing the change…'],
      text: 'I can save the current Equipment filters as a view. Nothing is saved until you confirm.',
      cards: [
        {
          type: 'confirm',
          action: 'saved-view',
          title: 'Save these filters as a view?',
          detail: 'The view keeps the search, the filters and the columns, and shows under Saved views on Equipment.',
          confirmLabel: 'Save view',
          doneText: 'Saved as "My EquipmentIQ view". Find it under Saved views on Equipment.',
        },
      ],
    };
  }

  const check = /why did the check "(.+?)" fail\? it says: (.+)$/i.exec(p);
  if (check) {
    return {
      steps: ['Reading the approval checks…'],
      text: `The check "${check[1]}" failed: ${check[2]!.replace(/\.$/, '')}. Approval checks run when the request is opened and again on "Check again"; once the cause is fixed, check again and it clears.`,
      options: ['Summarise this request', 'Which requests conflict with each other?'],
      sources: { sources: ['Approval checks', 'Golden record'], plain: 'The latest approval checks of this request.', query: 'SELECT * FROM app.vw_request_checks WHERE request_id = @request' },
    };
  }
  if (/why .*fail|failing|rule break|explain .*rule/.test(q)) return whyFailing(req);
  if (/chang|history|last \d+ days/.test(q)) return changes(req);
  if (/summari[sz]e (this )?request/.test(q) || (req.context?.kind === 'request' && /summari[sz]e|explain this/.test(q) && !/queue/.test(q))) return summariseRequest(req);
  if (/queue/.test(q)) return queue();
  if (/conflict/.test(q)) return conflicts();
  if (/attention|today|to do|what should i/.test(q)) return attention();
  if (/target|furthest|75|by area|areas/.test(q)) return areas(v.seesProgramme);
  if (/heat duty|\bduty\b/.test(q)) return missingDuty();
  if (/unverified|not verified|under 100/.test(q)) return unverified(req);
  if (/summari[sz]e|tell me about|this unit|syn-eq-/.test(q)) {
    const h = findUnit(req);
    if (!h) return { steps: [], text: 'Which unit do you mean? Type @ and the equipment number, or pick one.', options: ['Summarise SYN-EQ-0012', 'Summarise SYN-EQ-0007', 'Summarise SYN-EQ-0021'] };
    return summariseUnit(h);
  }
  if (/^(show|find|list|get)?\s*(me\s*)?(the\s*)?(heaters?|equipment|units?)\??$/.test(q)) {
    return {
      steps: [],
      text: 'Which heaters do you want to see?',
      options: ['Show unverified heaters in OP RES MB', 'Which heaters are missing heat duty?', 'Which areas are furthest from the 75% target?'],
    };
  }

  return {
    steps: [],
    text: 'I did not catch that one. I can find heaters, explain rule breaks, summarise requests and draft changes for you to review. Try one of these:',
    options: SUGGESTIONS,
  };
}

function attention(): Plan {
  const all = demo().requests;
  const mine = me();
  const waiting = all.filter((r) => eligibility(r).ok);
  const returned = all.filter((r) => r.requestStatus === 'RETURNED' && r.requestedBy === mine);
  const stale = waiting.filter((r) => (r.ageHours ?? 0) > 7 * 24);
  const text =
    waiting.length + returned.length === 0
      ? 'Nothing is waiting for you right now. Your returned requests and your queue are both clear.'
      : `${waiting.length} ${waiting.length === 1 ? 'request is' : 'requests are'} waiting for your decision${stale.length ? `, ${stale.length} of them open more than 7 days` : ''}, and ${returned.length} ${returned.length === 1 ? 'was' : 'were'} returned to you to correct.`;
  const rows = [...returned, ...waiting].sort((a, b) => (b.ageHours ?? 0) - (a.ageHours ?? 0));
  return {
    steps: ['Reading your queue…', 'Checking returned requests…'],
    text,
    cards: rows.length
      ? [
          {
            type: 'table',
            title: 'Waiting for you',
            columns: [
              { key: 'ref', label: 'Request', id: true },
              { key: 'heater', label: 'Heater' },
              { key: 'field', label: 'Field' },
              { key: 'state', label: 'Status' },
              { key: 'age', label: 'Open', align: 'right' },
            ],
            rows: rows.map((r) => ({
              ref: r.requestRef,
              heater: r.equipmentNumber,
              field: r.fieldLabel,
              state: r.requestStatus === 'RETURNED' ? 'Returned to you' : r.requestStatus === 'PENDING_RESPONSIBLE' ? 'Stage 1' : 'Stage 2',
              age: r.ageHours === null ? '—' : `${Math.max(1, Math.round(r.ageHours / 24))} d`,
              href: hrefFor(`/requests/${r.requestId}`),
            })),
            total: rows.length,
            viewAll: { label: `View all ${rows.length} in Approvals`, href: hrefFor('/approvals') },
            exportName: 'waiting-for-me',
          },
        ]
      : [],
    sources: { sources: ['Request queue', 'Approval routes'], plain: 'Open requests whose current stage you may decide, plus requests returned to you.', query: "SELECT * FROM app.vw_request_queue WHERE (can_decide = 1) OR (request_status = 'RETURNED' AND requested_by = @me) ORDER BY age_hours DESC" },
  };
}

function areas(seesProgramme: boolean): Plan {
  if (!seesProgramme) {
    return {
      steps: ['Checking what you can see…'],
      text: 'Programme-wide verification numbers are shown to approvers and admins. I can show the heaters in your own area instead.',
      options: ['Show unverified heaters in OP RES DB NM', 'What needs my attention today?'],
    };
  }
  const by = new Map<string, number[]>();
  for (const h of heaters()) {
    const a = h.profitCenterName ?? 'Not set';
    by.set(a, [...(by.get(a) ?? []), h.verificationPct ?? 0]);
  }
  const series = [...by.entries()].map(([label, xs]) => ({ label, value: Math.round(xs.reduce((t, x) => t + x, 0) / xs.length) })).sort((a, b) => a.value - b.value);
  const worst = series.slice(0, 3);
  return {
    steps: [`Reading ${heaters().length} heaters…`, 'Averaging verification by area…'],
    text: `${worst.map((w) => `${w.label} (${w.value}%)`).join(', ')} are furthest from the 75% target.`,
    cards: [{ type: 'chart', title: 'Verification by area', kind: 'bar', unit: '%', series, target: { value: 75, label: '75% target' }, link: { label: 'Open Equipment', href: hrefFor('/equipment') } }],
    sources: {
      sources: source(),
      plain: 'The average verification % of the heaters in each profit centre, lowest first.',
      query: 'SELECT profit_center_name, AVG(verification_pct) AS avg_pct FROM gold.equipment GROUP BY profit_center_name ORDER BY avg_pct',
    },
  };
}

function unverified(req: AssistantRequest): Plan {
  const area = areaOf(req.prompt);
  if (!area) {
    return {
      steps: [],
      text: 'Which area should I look in?',
      options: ['Show unverified heaters in OP RES MB', 'Show unverified heaters in OP RES DB NM', 'Show unverified heaters in OP EOR'],
    };
  }
  const rows = heaters()
    .filter((h) => (h.profitCenterName ?? '').toUpperCase().includes(area) && (h.verificationPct ?? 0) < 100)
    .sort((a, b) => (a.verificationPct ?? 0) - (b.verificationPct ?? 0));
  const g = geo();
  const points = rows.flatMap((h) => {
    const l = g.get(h.equipmentId);
    return l && l.latitude !== null && l.longitude !== null ? [{ at: [l.longitude, l.latitude] as [number, number], band: band(h.verificationPct) }] : [];
  });
  const center: [number, number] = points.length ? [points.reduce((t, p2) => t + p2.at[0], 0) / points.length, points.reduce((t, p2) => t + p2.at[1], 0) / points.length] : [-103.72, 32.18];
  const q = { 'f.profitCenterName': area, 'sel.verificationPct': 'low,part' };
  const low = rows.filter((h) => (h.verificationPct ?? 0) < 50).length;
  return {
    steps: [`Searching ${heaters().length} heaters…`, `Filtering to ${area}…`],
    text: rows.length
      ? `${rows.length} heaters in ${area} are not fully verified; ${low} of them are under 50%.`
      : `Every heater in ${area} is fully verified.`,
    cards: rows.length
      ? [
          heaterTable(`Unverified in ${area}`, rows, { label: `View all ${rows.length} in Equipment`, href: eqHref(q) }, `unverified-${area}`),
          { type: 'map', title: 'Where they are', points, center, zoom: 9.6, link: { label: 'Open in Map view', href: eqHref({ ...q, view: 'map' }) } },
        ]
      : [],
    sources: {
      sources: source(),
      plain: `Heaters whose profit centre contains "${area}" and whose verification is under 100%, lowest first.`,
      query: `SELECT equipment_number, equipment_tag_number, verification_pct FROM gold.equipment WHERE profit_center_name LIKE '%${area}%' AND verification_pct < 100 ORDER BY verification_pct`,
    },
  };
}

function missingDuty(): Plan {
  const rows = heaters().filter((h) => h.heatDutyMmbtuHr === null);
  return {
    steps: [`Searching ${heaters().length} heaters…`, 'Checking rule HEATER_DUTY…'],
    text: `${rows.length} heaters have no heat duty, so they fail HEATER_DUTY. Each needs the MMBtu/hr from its nameplate or design sheet.`,
    cards: [heaterTable('Missing heat duty', rows, { label: `View all ${rows.length} in Equipment`, href: eqHref({ 'sel.heatDutyMmbtuHr': '__blank__' }) }, 'missing-heat-duty')],
    options: rows[0] ? [`Why is ${rows[0].equipmentNumber} failing HEATER_DUTY?`] : [],
    sources: { sources: source(), plain: 'Heaters whose heat duty (MMBtu/hr) is empty.', query: 'SELECT equipment_number, equipment_tag_number FROM gold.equipment WHERE heat_duty_mmbtu_hr IS NULL' },
  };
}

function summariseUnit(h: SearchRow): Plan {
  const c = recordCard(h);
  const breaks = breaksOf(h.equipmentId);
  const text = `${c.equipmentNumber} is ${pct(h.verificationPct)} verified (${c.keyFieldsVerified} of ${c.keyFieldsTotal} key fields), with ${c.openRequests} open ${c.openRequests === 1 ? 'request' : 'requests'} and ${breaks.length ? `${breaks.length} rule ${breaks.length === 1 ? 'break' : 'breaks'} (${breaks.map((b) => b.ruleId).join(', ')})` : 'no rule breaks'}.`;
  return {
    steps: [`Reading ${c.equipmentNumber}…`, 'Checking its rules and requests…'],
    text,
    cards: [c],
    options: breaks.length ? [`Why is ${c.equipmentNumber} failing ${breaks[0]!.ruleId}?`, `What changed on ${c.equipmentNumber} in the last 90 days?`] : [`What changed on ${c.equipmentNumber} in the last 90 days?`],
    sources: { sources: source(), plain: `The golden record of ${c.equipmentNumber}, its latest rule results and its open requests.`, query: `SELECT * FROM gold.equipment WHERE equipment_number = '${c.equipmentNumber}'` },
  };
}

function changes(req: AssistantRequest): Plan {
  const h = findUnit(req);
  if (!h) return { steps: [], text: 'Which unit should I look at?', options: ['What changed on SYN-EQ-0012 in the last 90 days?', 'What changed on SYN-EQ-0003 in the last 90 days?'] };
  const since = Date.now() - 90 * 86_400_000;
  const rows = demo()
    .requests.filter((r) => r.equipmentId === h.equipmentId && r.requestedAtUtc && Date.parse(r.requestedAtUtc) >= since)
    .sort((a, b) => Date.parse(b.requestedAtUtc ?? '') - Date.parse(a.requestedAtUtc ?? ''));
  return {
    steps: [`Reading the history of ${h.equipmentNumber}…`],
    text: rows.length ? `${rows.length} ${rows.length === 1 ? 'change was' : 'changes were'} requested on ${h.equipmentNumber} in the last 90 days.` : `No changes were requested on ${h.equipmentNumber} in the last 90 days.`,
    cards: rows.length
      ? [
          {
            type: 'table',
            title: `Changes on ${h.equipmentNumber}`,
            columns: [
              { key: 'ref', label: 'Request', id: true },
              { key: 'field', label: 'Field' },
              { key: 'change', label: 'Change' },
              { key: 'status', label: 'Status' },
              { key: 'when', label: 'Raised', align: 'right' },
            ],
            rows: rows.map((r) => ({
              ref: r.requestRef,
              field: r.fieldLabel,
              change: `${r.oldValue ?? 'Empty'} → ${r.newValue ?? 'Empty'}`,
              status: r.requestStatus.replace('PENDING_', 'Pending ').replace('_', ' ').toLowerCase().replace(/^\w/, (x) => x.toUpperCase()),
              when: fmtDate(r.requestedAtUtc),
              href: hrefFor(`/requests/${r.requestId}`),
            })),
            total: rows.length,
            viewAll: { label: 'Open the record', href: hrefFor(`/equipment/${h.equipmentId}`) },
            exportName: `changes-${h.equipmentNumber}`,
          },
        ]
      : [],
    sources: { sources: ['Change requests', 'Request history'], plain: `Change requests on ${h.equipmentNumber} raised in the last 90 days, newest first.`, query: `SELECT * FROM app.change_request WHERE equipment_id = ${h.equipmentId} AND requested_at_utc >= DATEADD(day, -90, SYSUTCDATETIME())` },
  };
}

const RULE_TEXT: Record<string, { checks: string; fieldCode: string | null; fieldLabel: string; expected: string; fix: string }> = {
  HEATER_DUTY: { checks: 'Every heater has a heat duty, in MMBtu/hr.', fieldCode: 'HEAT_DUTY', fieldLabel: 'Heat duty (MMBtu/hr)', expected: 'A number in MMBtu/hr', fix: 'Add the heat duty from the nameplate or the design sheet.' },
  HEATER_CLASS_FIRED: { checks: 'A unit classed HEATER is marked as fired.', fieldCode: 'FIRED_UNFIRED', fieldLabel: 'Fired / unfired', expected: 'FIRED', fix: 'Mark the unit as fired, or change its class if it is not a heater.' },
  ENGINEERING_TAG_UNIQUE: { checks: 'No two units under one facility share an engineering tag (ignoring case, hyphens and slashes).', fieldCode: null, fieldLabel: 'Engineering tag', expected: 'A tag no other unit at the facility uses', fix: 'Check which unit really carries the tag and correct the other one.' },
};

function whyFailing(req: AssistantRequest): Plan {
  const h = findUnit(req);
  const asked = /\b([A-Z][A-Z0-9]+(?:_[A-Z0-9]+)+)\b/.exec(req.prompt)?.[1] ?? null;
  if (!h) {
    const failing = heaters().filter((x) => breaksOf(x.equipmentId).some((b) => !asked || b.ruleId === asked)).slice(0, 3);
    return { steps: [], text: 'Which unit do you mean?', options: failing.map((x) => `Why is ${x.equipmentNumber} failing ${asked ?? breaksOf(x.equipmentId)[0]!.ruleId}?`) };
  }
  const breaks = breaksOf(h.equipmentId);
  const hit = breaks.find((b) => !asked || b.ruleId === asked);
  const steps = [`Reading ${h.equipmentNumber}…`, `Checking rule ${asked ?? 'results'}…`];
  if (!hit) {
    const passes = asked ? `${h.equipmentNumber} passes ${asked} in the latest run (${lastRun()}).` : `${h.equipmentNumber} passes every published rule in the latest run (${lastRun()}).`;
    return {
      steps,
      text: breaks.length ? `${passes} It does break ${breaks.map((b) => b.ruleId).join(', ')}.` : passes,
      options: breaks.length ? [`Why is ${h.equipmentNumber} failing ${breaks[0]!.ruleId}?`] : [`Summarise ${h.equipmentNumber}`],
      sources: { sources: [`Rule run ${lastRun()}`], plain: `The latest result of each published rule on ${h.equipmentNumber}.`, query: `SELECT * FROM app.vw_equipment_rule_status WHERE equipment_id = ${h.equipmentId}` },
    };
  }
  const t = RULE_TEXT[hit.ruleId] ?? { checks: hit.message ?? hit.ruleName, fieldCode: hit.fieldCode, fieldLabel: hit.fieldCode ?? 'Field', expected: hit.proposedValue ?? 'A valid value', fix: 'Correct the value by change request.' };
  const found =
    hit.ruleId === 'HEATER_DUTY' ? `Empty (source: ${h.heatDutySource ?? 'MISSING'})` : hit.ruleId === 'HEATER_CLASS_FIRED' ? (h.firedUnfired ?? 'Empty') : hit.ruleId === 'ENGINEERING_TAG_UNIQUE' ? `${h.equipmentTagNumber} (shared)` : (hit.message ?? '—');
  const cards: Card[] = [
    { type: 'rule', ruleId: hit.ruleId, ruleName: hit.ruleName, version: hit.version, checks: t.checks, fieldLabel: t.fieldLabel, found, expected: t.expected, fix: t.fix, equipmentNumber: h.equipmentNumber ?? '' },
  ];
  const fieldCode = hit.fieldCode ?? t.fieldCode;
  if (fieldCode) {
    let proposed = hit.proposedValue ?? t.expected;
    let reason = `Fixes ${hit.ruleId}: ${t.checks.toLowerCase()}`;
    let evidence: string | null = null;
    if (hit.ruleId === 'HEATER_DUTY') {
      const peers = heaters().filter((x) => x.modelNumber === h.modelNumber && x.heatDutyMmbtuHr !== null).map((x) => x.heatDutyMmbtuHr!).sort((a, b) => a - b);
      const median = peers.length ? peers[Math.floor(peers.length / 2)]! : 2.5;
      proposed = median.toFixed(2);
      reason = `Fixes HEATER_DUTY. Other ${h.modelNumber} heaters run ${median.toFixed(2)} MMBtu/hr (median of ${peers.length}); confirm against the nameplate.`;
      evidence = 'Attach a nameplate photo before submitting.';
    }
    cards.push({
      type: 'draft',
      equipmentId: h.equipmentId,
      equipmentNumber: h.equipmentNumber ?? '',
      fieldCode,
      fieldLabel: t.fieldLabel,
      current: hit.ruleId === 'HEATER_CLASS_FIRED' ? (h.firedUnfired ?? 'Empty') : 'Empty',
      proposed,
      reason,
      evidence,
    });
  }
  return {
    steps,
    text: `${h.equipmentNumber} fails ${hit.ruleId} because ${t.fieldLabel.toLowerCase()} is ${found.toLowerCase().startsWith('empty') ? 'empty' : `"${found}"`}. ${fieldCode ? 'I drafted a fix for you to review; nothing is sent until you submit it.' : t.fix}`,
    cards,
    sources: {
      sources: [`Rule ${hit.ruleId} v${hit.version}`, `Rule run ${lastRun()}`, 'Golden record'],
      plain: `The latest result of ${hit.ruleId} on ${h.equipmentNumber}, the rule's definition and similar heaters for the suggested value.`,
      query: `SELECT * FROM app.vw_equipment_rule_status WHERE equipment_id = ${h.equipmentId} AND rule_id = '${hit.ruleId}'`,
    },
  };
}

function conflicts(): Plan {
  const open = demo().requests.filter(isOpen);
  const groups = new Map<string, typeof open>();
  for (const r of open) {
    const key = `${r.equipmentId}|${r.fieldCode}`;
    groups.set(key, [...(groups.get(key) ?? []), r]);
  }
  const clash = [...groups.values()].filter((g) => g.length > 1);
  const sameHeater = new Map<number, typeof open>();
  for (const r of open) if (r.equipmentId !== null) sameHeater.set(r.equipmentId, [...(sameHeater.get(r.equipmentId) ?? []), r]);
  const busy = [...sameHeater.values()].filter((g) => g.length > 1);
  const rows = (clash.length ? clash : busy).map((g) => ({
    heater: g[0]!.equipmentNumber,
    field: clash.length ? g[0]!.fieldLabel : [...new Set(g.map((r) => r.fieldLabel))].join(', '),
    requests: g.map((r) => r.requestRef).join(', '),
    values: clash.length ? g.map((r) => r.newValue ?? 'Empty').join(' / ') : `${g.length} open`,
    href: g[0]!.equipmentId !== null ? hrefFor(`/equipment/${g[0]!.equipmentId}`) : null,
  }));
  return {
    steps: [`Reading ${open.length} open requests…`, 'Comparing heaters and fields…'],
    text: clash.length
      ? `${clash.length} ${clash.length === 1 ? 'pair of requests changes' : 'groups of requests change'} the same field on the same heater. Decide them together so one does not undo the other.`
      : busy.length
        ? `No two open requests change the same field, but ${busy.length} heaters have more than one open request. Worth reviewing them together.`
        : 'No open requests conflict with each other.',
    cards: rows.length
      ? [{ type: 'table', title: clash.length ? 'Conflicting requests' : 'Heaters with several open requests', columns: [{ key: 'heater', label: 'Heater', id: true }, { key: 'field', label: 'Field' }, { key: 'requests', label: 'Requests' }, { key: 'values', label: clash.length ? 'Proposed values' : 'Open' }], rows, total: rows.length, viewAll: { label: 'Open Approvals', href: hrefFor('/approvals') }, exportName: 'conflicting-requests' }]
      : [],
    sources: { sources: ['Request queue'], plain: 'Open requests grouped by heater and field; a group with more than one request is a conflict.', query: 'SELECT equipment_id, field_code, COUNT(*) FROM app.vw_request_queue WHERE is_open = 1 GROUP BY equipment_id, field_code HAVING COUNT(*) > 1' },
  };
}

function queue(): Plan {
  const all = demo().requests;
  const mine = me();
  const waiting = all.filter((r) => eligibility(r).ok);
  const stage1 = waiting.filter((r) => r.requestStatus === 'PENDING_RESPONSIBLE').length;
  const stage2 = waiting.length - stage1;
  const raised = all.filter((r) => r.requestedBy === mine && isOpen(r)).length;
  const oldest = [...waiting].sort((a, b) => (b.ageHours ?? 0) - (a.ageHours ?? 0))[0];
  return {
    steps: ['Reading your queue…'],
    text: `You have ${waiting.length} to decide (${stage1} at stage 1, ${stage2} at stage 2) and ${raised} of your own still open.${oldest ? ` The oldest is ${oldest.requestRef}, open ${Math.round((oldest.ageHours ?? 0) / 24)} days.` : ''}`,
    cards: [
      {
        type: 'chart',
        title: 'Your queue',
        kind: 'bar',
        unit: 'count',
        series: [
          { label: 'Stage 1', value: stage1 },
          { label: 'Stage 2', value: stage2 },
          { label: 'Mine, open', value: raised },
        ],
        link: { label: 'Open Approvals', href: hrefFor('/approvals') },
      },
    ],
    options: ['Which requests conflict with each other?', 'What needs my attention today?'],
    sources: { sources: ['Request queue', 'Approval routes'], plain: 'Your open requests and the ones at a stage you may decide.', query: 'SELECT request_status, COUNT(*) FROM app.vw_request_queue WHERE can_decide = 1 OR requested_by = @me GROUP BY request_status' },
  };
}

function summariseRequest(req: AssistantRequest): Plan {
  const c = req.context;
  const r = c?.kind === 'request' ? demo().requests.find((x) => x.requestId === c.requestId) : undefined;
  if (!r) return { steps: [], text: 'Open a request in Approvals and ask again, or tell me its reference (for example CR-000001).', options: ['Summarise my queue'] };
  const h = heaters().find((x) => x.equipmentId === r.equipmentId);
  const stage = r.requestStatus === 'PENDING_RESPONSIBLE' ? 'waiting for stage 1 (responsible)' : r.requestStatus === 'PENDING_ACCOUNTABLE' ? 'waiting for stage 2 (accountable)' : r.requestStatus.toLowerCase().replace('_', ' ');
  return {
    steps: [`Reading ${r.requestRef}…`, 'Checking the heater…'],
    text: `${r.requestRef} changes ${r.fieldLabel ?? 'a field'} on ${r.equipmentNumber} from "${r.oldValue ?? 'Empty'}" to "${r.newValue ?? 'Empty'}". It was raised by ${displayNameOf(r.requestedBy)} ${r.ageHours !== null ? `${Math.max(1, Math.round(r.ageHours / 24))} days ago` : ''} and is ${stage}. Reason given: ${r.reason ?? 'none'}.`,
    cards: h ? [recordCard(h)] : [],
    options: ['Which requests conflict with each other?'],
    sources: { sources: ['Request queue', 'Golden record'], plain: `Request ${r.requestRef} and the current golden record of its heater.`, query: `SELECT * FROM app.vw_request_queue WHERE request_id = ${r.requestId}` },
  };
}

function unitMatch(req: AssistantRequest): Plan {
  const target = findUnit(req) ?? heaters().find((h) => h.equipmentId === 12) ?? heaters()[0]!;
  const photo = req.attachment ?? { url: SAMPLE_IMAGES[0]!.url, name: SAMPLE_IMAGES[0]!.fileName };
  const read = { manufacturer: target.manufacturer ?? '', model: target.modelNumber ?? '', serial: target.manufacturerSerialNumber ?? '' };
  const g = geo();
  const facility = g.get(target.equipmentId)?.facility ?? null;
  const scored = heaters()
    .map((h) => {
      const serial = h.manufacturerSerialNumber === read.serial;
      const maker = h.manufacturer === read.manufacturer;
      const model = h.modelNumber === read.model;
      const same = facility !== null && g.get(h.equipmentId)?.facility === facility;
      const score = (serial ? 58 : 0) + (maker ? 14 : 0) + (model ? 14 : 0) + (same ? 10 : 0);
      return {
        h,
        score,
        reasons: [
          { text: serial ? 'Serial matches' : 'Serial differs', ok: serial },
          { text: same ? 'Same facility' : 'Other facility', ok: same },
          { text: model ? 'Model matches' : 'Model differs', ok: model },
          ...(maker ? [{ text: 'Same manufacturer', ok: true }] : []),
        ],
      };
    })
    .sort((a, b) => b.score - a.score || a.h.equipmentId - b.h.equipmentId)
    .slice(0, 3);
  const best = scored[0]!;
  return {
    steps: ['Reading the nameplate…', `Matching against ${heaters().length} heaters…`],
    text: `The nameplate reads serial ${read.serial}. ${best.h.equipmentNumber} is the closest match at ${Math.min(97, best.score)}%. Confirm it, or say none of these fit.`,
    cards: [
      {
        type: 'match',
        photo,
        read: [
          { label: 'Manufacturer', value: read.manufacturer, matched: best.h.manufacturer === read.manufacturer },
          { label: 'Model', value: read.model, matched: best.h.modelNumber === read.model },
          { label: 'Serial', value: read.serial, matched: best.h.manufacturerSerialNumber === read.serial },
        ],
        candidates: scored.map((s) => ({
          equipmentId: s.h.equipmentId,
          equipmentNumber: s.h.equipmentNumber ?? '',
          tag: s.h.equipmentTagNumber,
          facility: g.get(s.h.equipmentId)?.facility ?? null,
          confidence: Math.max(5, Math.min(97, s.score)),
          reasons: s.reasons,
        })),
      },
    ],
    sources: { sources: ['Nameplate photo (sample reading)', 'Golden record'], plain: 'The values read from the photo compared with every heater: serial first, then facility, model and manufacturer.', query: "SELECT TOP 3 * FROM gold.equipment ORDER BY (serial = @serial) * 58 + (manufacturer = @mfr) * 14 + (model = @model) * 14 + (facility = @facility) * 10 DESC" },
  };
}

/* ---- the service ----------------------------------------------------------------------------------------------- */

export const demoAssistant: AssistantService = {
  ask: async (req, emit, signal) => {
    const plan = answer(req);
    await play(plan, emit, signal);
  },
  findRecords: (text) => {
    const t = text.trim().toLowerCase();
    const hits: RecordHit[] = heaters()
      .filter((h) => !t || (h.equipmentNumber ?? '').toLowerCase().includes(t) || (h.equipmentTagNumber ?? '').toLowerCase().includes(t))
      .slice(0, 6)
      .map((h) => ({ equipmentId: h.equipmentId, equipmentNumber: h.equipmentNumber ?? '', tag: h.equipmentTagNumber }));
    return Promise.resolve(hits);
  },
};
