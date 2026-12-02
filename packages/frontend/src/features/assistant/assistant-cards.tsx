/**
 * EquipmentIQ's answer cards: a table, a chart, a map, a record, a rule explanation, a drafted change, a unit match,
 * a write to confirm, and "How I got this". Each is keyboard operable and says what it shows in words, not colour alone.
 */
import clsx from 'clsx';
import { ArrowRight, Check, ChevronDown, CircleCheck, Download, Paperclip, Pencil, ShieldCheck, X } from 'lucide-react';
import { lazy, Suspense, useId, useState } from 'react';

import { hrefFor, navigate } from '@/app/router';
import { badge, button, input } from '@/components/ui';

import type { Card, ChartCard, ConfirmCard, DraftCard, MapCard, MatchCard, RecordCard, RuleCard, Sources, TableCard } from './assistant-types';

const MiniMap = lazy(() => import('@/features/equipment/map/mini-map.component').then((m) => ({ default: m.MiniMap })));

const shell = 'overflow-hidden rounded-lg border border-border bg-card';
const head = 'flex items-center justify-between gap-300 border-b border-border px-400 py-300';
const title = 'text-300 font-semibold';
const linkCls = 'inline-flex items-center gap-100 text-300 font-medium text-link underline-offset-2 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring rounded-sm';
const BAND = { low: 'var(--color-danger-solid)', part: 'var(--color-warning-solid)', done: 'var(--color-success-solid)' } as const;
const bandOf = (v: number | null) => (v !== null && v >= 100 ? 'done' : v !== null && v >= 50 ? 'part' : 'low');

export function AnswerCard({ card }: { card: Card }) {
  switch (card.type) {
    case 'table':
      return <TableView card={card} />;
    case 'chart':
      return <ChartView card={card} />;
    case 'map':
      return <MapView card={card} />;
    case 'record':
      return <RecordView card={card} />;
    case 'rule':
      return <RuleView card={card} />;
    case 'draft':
      return <DraftView card={card} />;
    case 'match':
      return <MatchView card={card} />;
    case 'confirm':
      return <ConfirmView card={card} />;
  }
}

/* ---- 1 table --------------------------------------------------------------------------------------------------- */

function TableView({ card }: { card: TableCard }) {
  const shown = card.rows.slice(0, 8);
  const exportCsv = () => {
    const cell = (v: unknown) => `"${String(v ?? '').replace(/"/g, '""')}"`;
    const csv = [card.columns.map((c) => cell(c.label)).join(','), ...card.rows.map((r) => card.columns.map((c) => cell(r[c.key])).join(','))].join('\r\n');
    const url = URL.createObjectURL(new Blob([csv], { type: 'text/csv' }));
    const a = document.createElement('a');
    a.href = url;
    a.download = `${card.exportName}.csv`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
  };
  return (
    <section className={shell} aria-label={card.title}>
      <div className={head}>
        <h3 className={title}>
          {card.title} <span className="font-normal text-muted-foreground tabular-nums">{card.total}</span>
        </h3>
        <button type="button" className={`${button.ghost} h-auto px-200 py-100 text-200`} onClick={exportCsv}>
          <Download aria-hidden="true" className="icon-size-100" />
          Export
        </button>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full border-collapse text-200">
          <thead>
            <tr className="bg-muted text-left text-muted-foreground">
              {card.columns.map((c) => (
                <th key={c.key} scope="col" className={clsx('whitespace-nowrap px-300 py-200 font-medium', c.align === 'right' && 'text-right')}>
                  {c.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {shown.map((r, i) => (
              <tr key={i} className="border-t border-border">
                {card.columns.map((c, j) => {
                  const v = r[c.key] ?? '—';
                  const href = j === 0 && typeof r['href'] === 'string' ? r['href'] : null;
                  return (
                    <td key={c.key} className={clsx('px-300 py-200 align-top', c.align === 'right' && 'text-right tabular-nums', j > 0 && 'text-foreground')}>
                      {href ? (
                        <a className="id-plate underline-offset-2 hover:underline" href={href}>
                          {v}
                        </a>
                      ) : c.id ? (
                        <span className="id-plate">{v}</span>
                      ) : (
                        <span className="line-clamp-2">{v}</span>
                      )}
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {card.viewAll ? (
        <div className="border-t border-border px-400 py-300">
          <a className={linkCls} href={card.viewAll.href}>
            {card.total > shown.length ? card.viewAll.label : card.viewAll.label.replace(/^View all \d+ in/, 'Open in')}
            <ArrowRight aria-hidden="true" className="icon-size-100" />
          </a>
        </div>
      ) : null}
    </section>
  );
}

/* ---- 2 chart --------------------------------------------------------------------------------------------------- */

function ChartView({ card }: { card: ChartCard }) {
  const [hover, setHover] = useState<number | null>(null);
  const max = card.unit === '%' ? 100 : Math.max(1, ...card.series.map((s) => s.value));
  const fmt = (v: number) => (card.unit === '%' ? `${v}%` : String(v));
  const target = card.target;
  return (
    <section className={shell} aria-label={card.title}>
      <div className={head}>
        <h3 className={title}>{card.title}</h3>
        <div className="flex items-center gap-300 text-200 text-muted-foreground" aria-hidden="true">
          <span className="inline-flex items-center gap-100">
            <span className="h-[8px] w-[12px] rounded-sm bg-primary" />
            {card.unit === '%' ? 'Average verified' : 'Requests'}
          </span>
          {target ? (
            <span className="inline-flex items-center gap-100">
              <span className="h-[10px] w-0 border-l-2 border-dashed border-foreground" />
              {target.label}
            </span>
          ) : null}
        </div>
      </div>
      <ul className="space-y-200 px-400 py-400">
        {card.series.map((s, i) => {
          const below = target ? s.value < target.value : false;
          return (
            <li
              key={s.label}
              tabIndex={0}
              aria-label={`${s.label}: ${fmt(s.value)}${target ? (below ? `, below the ${target.label}` : `, at or above the ${target.label}`) : ''}`}
              onMouseEnter={() => setHover(i)}
              onMouseLeave={() => setHover(null)}
              onFocus={() => setHover(i)}
              onBlur={() => setHover(null)}
              className="grid grid-cols-[7.5rem_minmax(0,1fr)_2.75rem] items-center gap-200 rounded-sm text-200 outline-none focus-visible:ring-2 focus-visible:ring-ring"
            >
              <span className="truncate text-muted-foreground" title={s.label}>
                {s.label}
              </span>
              <span className="relative h-[14px] rounded-sm bg-muted">
                <span
                  className={clsx('absolute inset-y-0 left-0 rounded-sm transition-opacity duration-150', hover !== null && hover !== i && 'opacity-50')}
                  style={{ width: `${(s.value / max) * 100}%`, background: below ? 'var(--color-warning-solid)' : 'var(--color-primary)' }}
                />
                {target ? <span aria-hidden="true" className="absolute -inset-y-[3px] w-0 border-l-2 border-dashed border-foreground/70" style={{ left: `${(target.value / max) * 100}%` }} /> : null}
              </span>
              <span className={clsx('text-right tabular-nums', hover === i ? 'font-semibold text-foreground' : 'text-muted-foreground')}>{fmt(s.value)}</span>
            </li>
          );
        })}
      </ul>
      {target ? <p className="px-400 pb-300 text-200 text-muted-foreground">Amber bars are below the {target.label}.</p> : null}
      {card.link ? (
        <div className="border-t border-border px-400 py-300">
          <a className={linkCls} href={card.link.href}>
            {card.link.label}
            <ArrowRight aria-hidden="true" className="icon-size-100" />
          </a>
        </div>
      ) : null}
    </section>
  );
}

/* ---- 3 map ----------------------------------------------------------------------------------------------------- */

function MapView({ card }: { card: MapCard }) {
  const skeleton = <div aria-hidden="true" className="eqmap-skeleton relative h-full w-full overflow-hidden" />;
  return (
    <section className={shell} aria-label={card.title}>
      <div className={head}>
        <h3 className={title}>
          {card.title} <span className="font-normal text-muted-foreground tabular-nums">{card.points.length}</span>
        </h3>
      </div>
      <div className="h-[11rem] bg-muted">
        <Suspense fallback={skeleton}>
          <MiniMap center={card.center} zoom={card.zoom} dots={card.points} label={`${card.points.length} heaters on a map`} />
        </Suspense>
      </div>
      <div className="border-t border-border px-400 py-300">
        <a className={linkCls} href={card.link.href}>
          {card.link.label}
          <ArrowRight aria-hidden="true" className="icon-size-100" />
        </a>
      </div>
    </section>
  );
}

/* ---- 4 record -------------------------------------------------------------------------------------------------- */

function RecordView({ card }: { card: RecordCard }) {
  const pct = card.verificationPct === null ? null : Math.round(card.verificationPct);
  return (
    <section className={`${shell} p-400`} aria-label={`Record ${card.equipmentNumber}`}>
      <div className="flex flex-wrap items-center gap-200">
        <span className="id-plate">{card.equipmentNumber}</span>
        {card.tag ? <span className="text-300 font-semibold">{card.tag}</span> : null}
      </div>
      {card.path.length ? <p className="mt-100 text-200 text-muted-foreground">{card.path.join(' › ')}</p> : null}
      <div className="mt-300">
        <div className="flex items-baseline justify-between text-200">
          <span className="font-medium">Verification</span>
          <span className="font-semibold tabular-nums">{pct === null ? '—' : `${pct}%`}</span>
        </div>
        <div className="mt-100 h-[6px] overflow-hidden rounded-full bg-muted" aria-hidden="true">
          <div className="h-full rounded-full" style={{ width: `${pct ?? 0}%`, background: BAND[bandOf(pct)] }} />
        </div>
        <p className="mt-100 text-200 text-muted-foreground">
          {card.keyFieldsVerified} of {card.keyFieldsTotal} key fields verified
        </p>
      </div>
      <div className="mt-300 flex flex-wrap items-center justify-between gap-300">
        <div className="flex gap-400 text-200">
          <span>
            <span className="font-semibold tabular-nums">{card.openRequests}</span> <span className="text-muted-foreground">open requests</span>
          </span>
          <span>
            <span className={clsx('font-semibold tabular-nums', card.ruleBreaks > 0 && 'text-danger-text')}>{card.ruleBreaks}</span> <span className="text-muted-foreground">rule breaks</span>
          </span>
        </div>
        <a className={button.secondary} href={hrefFor(`/equipment/${card.equipmentId}`)}>
          Open record
        </a>
      </div>
    </section>
  );
}

/* ---- 5 rule ---------------------------------------------------------------------------------------------------- */

function RuleView({ card }: { card: RuleCard }) {
  return (
    <section className={shell} aria-label={`Rule ${card.ruleId}`}>
      <div className={head}>
        <h3 className={title}>
          {card.ruleName} <span className="font-normal text-muted-foreground">{card.ruleId}</span>
        </h3>
        <span className={badge.neutral}>v{card.version}</span>
      </div>
      <div className="space-y-300 px-400 py-400 text-300">
        <p>
          <span className="text-muted-foreground">It checks: </span>
          {card.checks}
        </p>
        <dl className="grid grid-cols-2 gap-200">
          <div className="rounded-md border border-danger-border bg-danger-bg px-300 py-200">
            <dt className="text-200 text-danger-text">Found on {card.equipmentNumber}</dt>
            <dd className="mt-100 font-semibold text-danger-text">
              <X aria-hidden="true" className="mr-100 inline icon-size-100" />
              {card.found}
            </dd>
          </div>
          <div className="rounded-md border border-success-border bg-success px-300 py-200">
            <dt className="text-200 text-success-foreground">Expected</dt>
            <dd className="mt-100 font-semibold text-success-foreground">
              <Check aria-hidden="true" className="mr-100 inline icon-size-100" />
              {card.expected}
            </dd>
          </div>
        </dl>
        <p className="text-200 text-muted-foreground">
          <span className="font-medium text-foreground">Fix: </span>
          {card.fix}
        </p>
      </div>
    </section>
  );
}

/* ---- 6 drafted change ------------------------------------------------------------------------------------------ */

function DraftView({ card }: { card: DraftCard }) {
  const ids = useId();
  const [editing, setEditing] = useState(false);
  const [proposed, setProposed] = useState(card.proposed);
  const [reason, setReason] = useState(card.reason);
  const [evidence, setEvidence] = useState<string | null>(null);
  const review = () =>
    navigate(`/equipment/${card.equipmentId}`, { request: card.fieldCode, value: proposed, reason: evidence ? `${reason} Evidence: ${evidence}.` : reason });
  return (
    <section className={`${shell} border-primary-subtle-border`} aria-label={`Draft change to ${card.fieldLabel}`}>
      <div className={`${head} bg-primary-subtle-bg`}>
        <h3 className={title}>Draft change request</h3>
        <span className={badge.info}>Not submitted</span>
      </div>
      <dl className="grid grid-cols-[7rem_minmax(0,1fr)] gap-x-300 gap-y-200 px-400 py-400 text-300">
        <dt className="text-muted-foreground">Unit</dt>
        <dd>
          <span className="id-plate">{card.equipmentNumber}</span>
        </dd>
        <dt className="text-muted-foreground">Field</dt>
        <dd className="font-medium">{card.fieldLabel}</dd>
        <dt className="text-muted-foreground">Current</dt>
        <dd className="text-muted-foreground line-through decoration-muted-foreground/50">{card.current}</dd>
        <dt className="text-muted-foreground">
          <label htmlFor={`${ids}-v`}>Proposed</label>
        </dt>
        <dd>
          {editing ? (
            <input id={`${ids}-v`} className={input} value={proposed} onChange={(e) => setProposed(e.target.value)} />
          ) : (
            <span className="rounded-sm bg-success px-100 font-semibold text-success-foreground">{proposed}</span>
          )}
        </dd>
        <dt className="text-muted-foreground">
          <label htmlFor={`${ids}-r`}>Reason</label>
        </dt>
        <dd>
          {editing ? (
            <textarea id={`${ids}-r`} className={`${input} min-h-[4.5rem] py-200`} value={reason} onChange={(e) => setReason(e.target.value)} />
          ) : (
            <span className="text-200 leading-300">{reason}</span>
          )}
        </dd>
        <dt className="text-muted-foreground">Evidence</dt>
        <dd>
          <label className="flex cursor-pointer items-center gap-200 rounded-md border border-dashed border-border px-300 py-200 text-200 text-muted-foreground hover:border-primary focus-within:ring-2 focus-within:ring-ring">
            <Paperclip aria-hidden="true" className="icon-size-100" />
            <span className="truncate">{evidence ?? card.evidence ?? 'Attach a photo or document'}</span>
            <input type="file" accept="image/*,application/pdf" className="sr-only" onChange={(e) => setEvidence(e.target.files?.[0]?.name ?? null)} />
          </label>
        </dd>
      </dl>
      <div className="flex flex-wrap items-center gap-200 border-t border-border px-400 py-300">
        <button type="button" className={button.primary} onClick={review}>
          Review &amp; submit
        </button>
        <button type="button" className={button.secondary} aria-pressed={editing} onClick={() => setEditing(!editing)}>
          <Pencil aria-hidden="true" className="icon-size-100" />
          {editing ? 'Done editing' : 'Edit'}
        </button>
        <span className="text-200 text-muted-foreground">Opens the change request form, filled in. You submit it.</span>
      </div>
    </section>
  );
}

/* ---- 7 unit match ---------------------------------------------------------------------------------------------- */

function MatchView({ card }: { card: MatchCard }) {
  const [choice, setChoice] = useState<number | 'none' | null>(null);
  const picked = typeof choice === 'number' ? card.candidates.find((c) => c.equipmentId === choice) : undefined;
  return (
    <section className={shell} aria-label="Unit match">
      <div className="grid gap-300 p-400 sm:grid-cols-[8.5rem_minmax(0,1fr)]">
        <img src={card.photo.url} alt={`Nameplate photo ${card.photo.name}`} className="aspect-[4/3] w-full rounded-md border border-border bg-muted object-cover" />
        <div>
          <p className="text-200 font-medium text-muted-foreground">Read from the photo</p>
          <dl className="mt-100 space-y-100 text-200">
            {card.read.map((r) => (
              <div key={r.label} className="flex items-center justify-between gap-200">
                <dt className="text-muted-foreground">{r.label}</dt>
                <dd className={clsx('rounded-sm px-100 font-mono', r.matched ? 'bg-success text-success-foreground' : 'bg-warning text-warning-foreground')}>
                  {r.value}
                  <span className="sr-only">{r.matched ? ', matches the top record' : ', differs from the top record'}</span>
                </dd>
              </div>
            ))}
          </dl>
        </div>
      </div>
      <ol className="divide-y divide-border border-t border-border">
        {card.candidates.map((c, i) => (
          <li key={c.equipmentId} className={clsx('px-400 py-300', choice === c.equipmentId && 'bg-success/40')}>
            <div className="flex items-center gap-300">
              <span className="w-[1.25rem] text-200 font-semibold text-muted-foreground tabular-nums">{i + 1}</span>
              <div className="min-w-0 flex-1">
                <div className="flex flex-wrap items-center gap-200">
                  <span className="id-plate">{c.equipmentNumber}</span>
                  <span className="truncate text-200">{c.tag}</span>
                  {c.facility ? <span className="text-200 text-muted-foreground">{c.facility}</span> : null}
                </div>
                <ul className="mt-100 flex flex-wrap gap-100">
                  {c.reasons.map((r) => (
                    <li key={r.text} className={clsx('inline-flex items-center gap-[2px] rounded-sm px-100 text-[11px]', r.ok ? 'bg-success text-success-foreground' : 'bg-muted text-muted-foreground')}>
                      {r.ok ? <Check aria-hidden="true" className="icon-size-100" /> : <X aria-hidden="true" className="icon-size-100" />}
                      {r.text}
                    </li>
                  ))}
                </ul>
              </div>
              <div className="w-[4.5rem] text-right">
                <span className="text-300 font-semibold tabular-nums">{c.confidence}%</span>
                <div className="mt-100 h-[4px] rounded-full bg-muted" aria-hidden="true">
                  <div className="h-full rounded-full bg-primary" style={{ width: `${c.confidence}%` }} />
                </div>
              </div>
            </div>
            {choice === null ? (
              <button type="button" className={`${button.small} ml-[2rem] mt-200`} onClick={() => setChoice(c.equipmentId)}>
                This is the unit
              </button>
            ) : null}
          </li>
        ))}
      </ol>
      <div className="border-t border-border px-400 py-300 text-300" aria-live="polite">
        {choice === null ? (
          <button type="button" className={button.ghost} onClick={() => setChoice('none')}>
            None of these
          </button>
        ) : picked ? (
          <p className="flex flex-wrap items-center gap-200">
            <CircleCheck aria-hidden="true" className="icon-size-200 text-success-solid" />
            Confirmed as {picked.equipmentNumber}.
            <a className={linkCls} href={hrefFor(`/equipment/${picked.equipmentId}`)}>
              Open record
            </a>
            <button type="button" className={`${button.ghost} h-auto px-100 py-0 text-200`} onClick={() => setChoice(null)}>
              Undo
            </button>
          </p>
        ) : (
          <p className="flex flex-wrap items-center gap-200">
            None of these fit. If the unit is missing from the records,
            <a className={linkCls} href={hrefFor('/new-heater')}>
              raise a new heater request
            </a>
            <button type="button" className={`${button.ghost} h-auto px-100 py-0 text-200`} onClick={() => setChoice(null)}>
              Undo
            </button>
          </p>
        )}
      </div>
    </section>
  );
}

/* ---- a write to confirm ---------------------------------------------------------------------------------------- */

function ConfirmView({ card }: { card: ConfirmCard }) {
  const [state, setState] = useState<'ask' | 'done' | 'cancelled'>('ask');
  return (
    <section className={`${shell} p-400`} aria-label={card.title}>
      <p className="flex items-center gap-200 text-300 font-semibold">
        <ShieldCheck aria-hidden="true" className="icon-size-200 text-primary" />
        {card.title}
      </p>
      <p className="mt-100 text-200 text-muted-foreground">{card.detail}</p>
      <div className="mt-300" aria-live="polite">
        {state === 'ask' ? (
          <div className="flex gap-200">
            <button type="button" className={button.primary} onClick={() => setState('done')}>
              {card.confirmLabel}
            </button>
            <button type="button" className={button.secondary} onClick={() => setState('cancelled')}>
              Cancel
            </button>
          </div>
        ) : state === 'done' ? (
          <p className="flex items-center gap-200 text-300">
            <CircleCheck aria-hidden="true" className="icon-size-200 text-success-solid" />
            {card.doneText}
          </p>
        ) : (
          <p className="text-300 text-muted-foreground">Cancelled. Nothing was changed.</p>
        )}
      </div>
    </section>
  );
}

/* ---- how I got this -------------------------------------------------------------------------------------------- */

export function HowIGotThis({ sources }: { sources: Sources }) {
  const [open, setOpen] = useState(false);
  const [query, setQuery] = useState(false);
  const id = useId();
  return (
    <div className="text-200">
      <button type="button" aria-expanded={open} aria-controls={id} onClick={() => setOpen(!open)} className={`${linkCls} text-200 text-muted-foreground`}>
        <ChevronDown aria-hidden="true" className={clsx('icon-size-100 transition-transform duration-150', !open && '-rotate-90')} />
        How I got this
      </button>
      {open ? (
        <div id={id} className="mt-200 space-y-200 rounded-md border border-border bg-muted/50 px-300 py-300">
          <p>
            <span className="text-muted-foreground">Sources: </span>
            {sources.sources.join(', ')}
          </p>
          <p>
            <span className="text-muted-foreground">What I looked for: </span>
            {sources.plain}
          </p>
          <button type="button" aria-pressed={query} className={`${linkCls} text-200`} onClick={() => setQuery(!query)}>
            {query ? 'Hide query' : 'Show query'}
          </button>
          {query ? <pre className="overflow-x-auto whitespace-pre-wrap rounded-sm bg-card p-200 font-mono text-[11px] leading-[16px]">{sources.query}</pre> : null}
        </div>
      ) : null}
    </div>
  );
}
