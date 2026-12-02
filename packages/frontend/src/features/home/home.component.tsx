/**
 * S-1 Home, redesigned as an operations dashboard (PROTOTYPE, sample data from ./dashboard/sample-data.ts).
 * Reading order: what needs attention, the KPIs with their trend, the insight charts, then activity and SAP sync.
 * Every widget follows the scope (profit centre) and the period (7 / 30 / 90 days). "View as" changes the role:
 * approver (default), field user, HSE lead.
 */
import clsx from 'clsx';
import { ArrowDown, ArrowRight, ArrowUp, CheckCircle2, CircleAlert, Clock, FileWarning, GitMerge, MapPin, RotateCcw, ShieldAlert, ShieldCheck } from 'lucide-react';
import { lazy, Suspense, useMemo, useState, type ReactNode } from 'react';

import { hrefFor } from '@/app/router';
import { useRegisteredProfile } from '@/app/profile.context';
import { button, card } from '@/components/ui';
import { StatIllustration } from '@/features/equipment/stat-illustrations';
import type { TabId } from '@/features/approvals/queue-model';
import { useLoad } from '@/hooks/use-load';

import { AreaBars, ChartCard, GoalChart, Ring, SeverityBars, Sparkline } from './dashboard/charts';
import { bottleneckOf, goalProjection, goalTakeaway } from './dashboard/model';
import { RequestFlow } from './dashboard/request-flow';
import { AREAS, PERIODS, TARGET, dashboard, type Activity, type Attention, type AttentionIcon, type Kpi, type Period, type Role } from './dashboard/sample-data';
import { fetchMyCounts } from './home-api';

const UnverifiedNearMeCard = lazy(() => import('@/features/equipment/map/map-entry-cards').then((m) => ({ default: m.UnverifiedNearMeCard })));

const firstName = (name: string | null | undefined) => (name ?? '').replace(/\(.*?\)/g, '').trim().split(/\s+/)[0] ?? '';
const unitText = (v: number, unit: Kpi['unit']) => (unit === '%' ? `${v}%` : unit === 'days' ? `${v} days` : String(v));
const ago = (min: number) => (min < 60 ? `${min} min ago` : min < 1440 ? `${Math.round(min / 60)} h ago` : `${Math.round(min / 1440)} d ago`);

export function Home() {
  const profile = useRegisteredProfile();
  const counts = useLoad(`home-counts|${profile?.email ?? ''}`, fetchMyCounts);
  const role: Role = profile?.roles.includes('HSESDS')
    ? 'hse'
    : profile && (profile.canResponsibleApprove || profile.canAccountableApprove || profile.canManageAdmin)
      ? 'approver'
      : 'field';
  const [scope, setScope] = useState('All');
  const [period, setPeriod] = useState<Period>(30);
  const d = useMemo(() => dashboard(role, scope, period), [role, scope, period]);
  const roleLabel = role === 'hse' ? 'HSE lead' : role === 'field' ? 'Field user' : 'Approver';

  return (
    <div className="space-y-500">
      {/* 1 Header */}
      <header className="flex flex-wrap items-end justify-between gap-400">
        <div className="min-w-0">
          <h1 className="text-hero-700 font-semibold leading-hero-700">Welcome, {firstName(profile?.displayName) || 'there'}</h1>
          <p className="mt-100 flex flex-wrap items-center gap-x-300 gap-y-100 text-300 text-muted-foreground">
            <span>
              {roleLabel}
              {profile?.roles.length ? ` · ${profile.roles.join(', ')}` : ''}
            </span>
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-300">
          <label className="flex items-center gap-200 text-300 text-muted-foreground">
            Profit centre
            <select value={scope} onChange={(e) => setScope(e.target.value)} className="h-[36px] rounded-md border border-border bg-card px-200 text-300 text-foreground focus-visible:outline-2 focus-visible:outline-ring">
              <option value="All">All</option>
              {AREAS.map((a) => (
                <option key={a.name}>{a.name}</option>
              ))}
            </select>
          </label>
          <div role="group" aria-label="Period" className="inline-flex rounded-md border border-border bg-muted p-[2px]">
            {PERIODS.map((p) => (
              <button
                key={p}
                type="button"
                aria-pressed={period === p}
                onClick={() => setPeriod(p)}
                className={clsx('h-[30px] rounded-[5px] px-300 text-300 font-medium tabular-nums transition-colors duration-150', period === p ? 'bg-card text-foreground shadow-sm' : 'text-muted-foreground hover:text-foreground')}
              >
                {p}d
              </button>
            ))}
          </div>
          <a href={hrefFor('/approvals')} className={`${button.large} px-400`}>
            Review approvals
            <ArrowRight aria-hidden="true" className="icon-size-200" />
          </a>
        </div>
      </header>

      {/* 2 Needs your attention */}
      <AttentionStrip items={d.attention} />

      {/* 3 KPIs (the "Waiting for me" figures are the My work tiles below) */}
      <ul className="grid gap-400 sm:grid-cols-2 xl:grid-cols-4" aria-label={`Key figures, last ${period} days`}>
        {d.kpis
          .filter((k) => k.id !== 'waiting')
          .map((k) => (
            <KpiCard key={k.id} k={k} period={period} />
          ))}
      </ul>

      {/* The Home layout people know: their own work on the left (30%), the programme on the right. */}
      <div className="grid items-start gap-400 min-[1080px]:grid-cols-[minmax(22rem,3fr)_7fr]">
        <div className="space-y-400">
          <Section title="My work" hint="Requests waiting for you. Select a tile to open the list.">
            {counts.status === 'ready' ? (
              <div className="grid grid-cols-2 gap-300">
                <WorkTile tab="RESPONSIBLE" label="Waiting for me, stage 1" hint="Responsible approval" n={counts.data.responsible} look="featured" />
                <WorkTile tab="ACCOUNTABLE" label="Waiting for me, stage 2" hint="Accountable approval" n={counts.data.accountable} look="tinted" />
                <WorkTile tab="RETURNED" label="Returned to me" hint="Needs correcting" n={counts.data.returned} />
                <WorkTile tab="MY_REQUESTS" label="My requests" hint="Raised by me, any status" n={counts.data.mine} />
              </div>
            ) : (
              <div className="h-[12rem] animate-pulse rounded-lg bg-muted motion-reduce:animate-none" />
            )}
          </Section>
          <SapSync s={d.sap} />
          {role === 'field' ? (
            <Suspense fallback={<div className="h-[12rem] rounded-lg bg-muted" />}>
              <UnverifiedNearMeCard />
            </Suspense>
          ) : null}
          <ActivityFeed items={d.activity} />
        </div>

        <div className="min-w-0 space-y-400">
          <div className="grid items-stretch gap-400 xl:grid-cols-[3fr_2fr]">
            {role === 'hse' ? (
              <Compliance items={d.compliance} />
            ) : (
              <ChartCard
                title="Verification by area"
                takeaway={
                  d.areas.length > 1
                    ? `${d.areas[0]!.name} is furthest from target (${d.areas[0]!.pct}%); ${d.areas.filter((x) => x.pct >= TARGET).length} of ${d.areas.length} areas meet it.`
                    : `${d.areas[0]!.name} is at ${d.areas[0]!.pct}%, ${d.areas[0]!.pct >= TARGET ? 'meeting' : `${TARGET - d.areas[0]!.pct} pts below`} the target.`
                }
                table={{ head: ['Profit centre', 'Key fields verified', 'Against target'], rows: d.areas.map((x) => [x.name, `${x.pct}%`, x.pct >= TARGET ? 'Meets' : `${x.pct - TARGET} pts`]) }}
              >
                <AreaBars areas={d.areas} hrefFor={(x) => hrefFor('/equipment', { 'f.profitCenterName': x })} />
              </ChartCard>
            )}
            <ChartCard
              title="2027 goal tracker"
              takeaway={`Fleet field-verified, last 12 months, projected at ${d.goal.monthlyGain} pts a month.`}
              table={{ head: ['Month', 'Field-verified'], rows: [...d.goal.months.map((m) => [m.label, `${m.pct}%`]), ['Dec 2027 (projected)', `${goalProjection(d.goal.months, d.goal.monthlyGain).dec2027}%`]] }}
            >
              <GoalCallout months={d.goal.months} gain={d.goal.monthlyGain} />
              <GoalChart months={d.goal.months} gain={d.goal.monthlyGain} />
            </ChartCard>
          </div>
          <div className="grid items-stretch gap-400 xl:grid-cols-[3fr_2fr]">
            {role === 'hse' ? null : (
              <ChartCard
                title="Request pipeline"
                takeaway={flowTakeaway(d.flow.waiting, period)}
                table={{ head: ['From', 'To', 'Requests', 'Avg days'], rows: d.flow.links.map((l) => [l.source, l.target, l.value, `${l.days} days`]) }}
              >
                {d.flow.links.length ? <RequestFlow links={d.flow.links} waiting={d.flow.waiting} /> : <p className="text-300 text-muted-foreground">No requests in this scope and period.</p>}
              </ChartCard>
            )}
            <DataQuality q={d.quality} />
          </div>
        </div>
      </div>
    </div>
  );
}

function Section({ title, hint, children }: { title: string; hint: string; children: ReactNode }) {
  return (
    <section className={`${card} dash-card p-500`}>
      <h2 className="text-400 font-semibold leading-400">{title}</h2>
      <p className="mt-100 text-300 text-muted-foreground">{hint}</p>
      <div className="mt-400">{children}</div>
    </section>
  );
}

const TILE = {
  featured: 'col-span-2 border-primary bg-primary text-primary-foreground hover:bg-primary-hover',
  tinted: 'col-span-2 border-info-border bg-info hover:border-ring',
  plain: 'border-border bg-card hover:border-secondary-hover-text',
} as const;

/** A count that opens Approvals on its tab. Stage 1 leads (filled), stage 2 follows (tinted), the rest are plain. */
function WorkTile({ tab, label, hint, n, look = 'plain' }: { tab: TabId; label: string; hint: string; n: number; look?: keyof typeof TILE }) {
  const strong = look !== 'plain';
  return (
    <a
      href={hrefFor('/approvals', { tab: tab === 'RESPONSIBLE' ? undefined : tab })}
      className={clsx('group relative isolate flex flex-col overflow-hidden rounded-lg border p-400 transition-colors duration-150 motion-reduce:transition-none focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring', TILE[look])}
    >
      {look === 'featured' ? <StatIllustration id="verified" tone="neutral" onSelected className="pointer-events-none absolute -right-200 -top-300 -z-10 w-28 rotate-12 opacity-30" /> : null}
      <span className={clsx('text-300', look === 'featured' ? 'text-card-selected-muted' : 'text-muted-foreground')}>{label}</span>
      <span className={clsx('mt-200 font-semibold tabular-nums', strong ? 'text-hero-800 leading-hero-800' : 'text-600 leading-600')}>{n}</span>
      <span className={clsx('mt-200 flex items-center justify-between gap-200 text-200', look === 'featured' ? 'text-card-selected-muted' : 'text-muted-foreground')}>
        {hint}
        {strong ? <ArrowRight aria-hidden="true" className={clsx('icon-size-300 shrink-0 transition-transform duration-150 group-hover:translate-x-100', look === 'tinted' && 'text-link')} /> : null}
      </span>
    </a>
  );
}

/* ---- attention ------------------------------------------------------------------------------------------------ */

const ICONS: Record<AttentionIcon, ReactNode> = {
  clock: <Clock aria-hidden="true" className="icon-size-200" />,
  conflict: <GitMerge aria-hidden="true" className="icon-size-200" />,
  export: <FileWarning aria-hidden="true" className="icon-size-200" />,
  rule: <ShieldAlert aria-hidden="true" className="icon-size-200" />,
  pin: <MapPin aria-hidden="true" className="icon-size-200" />,
  return: <RotateCcw aria-hidden="true" className="icon-size-200" />,
  shield: <ShieldAlert aria-hidden="true" className="icon-size-200" />,
};

function AttentionStrip({ items }: { items: Attention[] }) {
  return (
    <section aria-labelledby="attn-h">
      <h2 id="attn-h" className="mb-200 text-300 font-semibold text-muted-foreground">
        Needs your attention
      </h2>
      {items.length === 0 ? (
        <p className="flex items-center gap-200 rounded-lg border border-success-border bg-success px-400 py-300 text-300 font-medium text-success-foreground">
          <CheckCircle2 aria-hidden="true" className="icon-size-200" />
          All clear. Nothing needs you right now.
        </p>
      ) : (
        <ul className="grid gap-300 sm:grid-cols-2 xl:grid-cols-4">
          {items.map((a) => (
            <li key={a.id}>
              <a
                href={a.href}
                className="group flex h-full items-center gap-300 rounded-lg border border-warning-border bg-warning/60 px-300 py-200 transition-colors duration-150 hover:border-warning-solid focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring"
              >
                <span className="flex h-[32px] w-[32px] shrink-0 items-center justify-center rounded-md bg-card text-warning-foreground">{ICONS[a.icon]}</span>
                <span className="min-w-0 flex-1 text-300 leading-300">
                  <span className="font-semibold tabular-nums">{a.count}</span> {a.text}
                </span>
                <ArrowRight aria-hidden="true" className="icon-size-200 shrink-0 text-warning-foreground transition-transform duration-150 group-hover:translate-x-[2px]" />
              </a>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

/* ---- KPI ------------------------------------------------------------------------------------------------------ */

function KpiCard({ k, period }: { k: Kpi; period: Period }) {
  const up = k.delta > 0;
  const good = k.delta === 0 ? null : up === (k.goodWhen === 'up');
  const change = `${Math.abs(k.delta)}${k.unit === '%' ? ' pts' : k.unit === 'days' ? ' days' : ''}`;
  return (
    <li>
      <a
        href={k.href}
        aria-label={`${k.label}: ${unitText(k.value, k.unit)}. ${k.delta === 0 ? 'No change' : `${up ? 'Up' : 'Down'} ${change}`} against the previous ${period} days. Open the list.`}
        className={clsx(card, 'dash-card group relative isolate flex h-full flex-col overflow-hidden p-400 transition-colors duration-150 hover:border-primary focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring')}
      >
        {k.illustrated ? <StatIllustration id="verified" tone="neutral" className="pointer-events-none absolute -right-300 -top-300 -z-10 w-24 rotate-12 opacity-15" /> : null}
        <span className="flex items-center gap-200 text-300 text-muted-foreground">
          {k.label}
          {k.tag ? <span className="rounded-full border border-border bg-muted px-100 text-[11px] font-medium">{k.tag}</span> : null}
        </span>
        <span className="mt-200 flex items-baseline gap-200">
          <span className="text-hero-700 font-semibold leading-hero-700 tabular-nums">{k.unit === '%' ? `${k.value}%` : k.value}</span>
          {k.unit === 'days' ? <span className="text-300 text-muted-foreground">days</span> : null}
        </span>
        <span className="mt-100 flex min-h-[20px] flex-wrap items-center gap-200 text-200">
          {good === null ? (
            <span className="text-muted-foreground">No change</span>
          ) : (
            <span className={clsx('inline-flex items-center gap-[2px] rounded-full px-200 font-semibold tabular-nums', good ? 'bg-success text-success-foreground' : 'bg-danger-bg text-danger-text')}>
              {up ? <ArrowUp aria-hidden="true" className="icon-size-100" /> : <ArrowDown aria-hidden="true" className="icon-size-100" />}
              {change}
            </span>
          )}
          <span className="text-muted-foreground">{k.sub ?? `vs previous ${period}d`}</span>
        </span>
        <span className="mt-auto pt-300">
          <Sparkline series={k.series} tone={good === null ? 'flat' : good ? 'good' : 'bad'} label={`${k.label} over the last ${period} days, ending at ${unitText(k.value, k.unit)}`} />
        </span>
      </a>
    </li>
  );
}

/* ---- goal callout, flow takeaway ------------------------------------------------------------------------------ */

function GoalCallout({ months, gain }: { months: { pct: number }[]; gain: number }) {
  const p = goalProjection(months, gain);
  return (
    <p className={clsx('mb-300 flex items-center gap-200 rounded-md px-300 py-200 text-400 font-semibold', p.onTrack ? 'bg-success text-success-foreground' : 'bg-warning text-warning-foreground')}>
      {p.onTrack ? <CheckCircle2 aria-hidden="true" className="icon-size-200" /> : <CircleAlert aria-hidden="true" className="icon-size-200" />}
      {goalTakeaway(months, gain)}
    </p>
  );
}

function flowTakeaway(waiting: Record<string, number>, period: number): string {
  const neck = bottleneckOf(waiting);
  return neck ? `${neck} holds the most waiting requests (${waiting[neck]}). Flows cover the last ${period} days.` : `Nothing is waiting. Flows cover the last ${period} days.`;
}

/* ---- data quality --------------------------------------------------------------------------------------------- */

function DataQuality({ q }: { q: ReturnType<typeof dashboard>['quality'] }) {
  const clean = q.heaters ? Math.round((q.clean / q.heaters) * 100) : 0;
  const open = q.severity.reduce((n, s) => n + s.count, 0);
  return (
    <ChartCard
      title="Data quality"
      takeaway={`${clean}% of heaters pass every rule; ${open} open violations.`}
      table={{ head: ['Measure', 'Count'], rows: [['Clean heaters', `${q.clean} of ${q.heaters}`], ...q.severity.map((s) => [`${s.tier} severity`, s.count]), ...q.topRules.map((r) => [r.ruleId, r.count])] }}
    >
      <div className="flex items-center gap-400">
        <Ring value={clean} />
        <p className="text-300">
          <span className="block font-semibold">Clean heaters</span>
          <span className="text-muted-foreground tabular-nums">
            {q.clean} of {q.heaters} pass every rule
          </span>
        </p>
      </div>
      <h3 className="mt-500 text-200 font-semibold text-muted-foreground">Open violations by severity</h3>
      <div className="mt-200">
        <SeverityBars rows={q.severity} />
      </div>
      <h3 className="mt-500 text-200 font-semibold text-muted-foreground">Top failing rules</h3>
      <ul className="mt-200 divide-y divide-border">
        {q.topRules.map((r) => (
          <li key={r.ruleId}>
            <a href={hrefFor(`/rules/${r.ruleId}`)} className="flex items-center gap-200 py-200 text-300 hover:text-link">
              <span className="id-plate">{r.ruleId}</span>
              <span className="min-w-0 flex-1 truncate text-muted-foreground">{r.name}</span>
              <span className="font-semibold tabular-nums">{r.count}</span>
            </a>
          </li>
        ))}
      </ul>
      <p className="mt-400 flex flex-wrap items-center gap-x-300 rounded-md bg-muted px-300 py-200 text-200 text-muted-foreground">
        Last rule run
        <span className={clsx('inline-flex items-center gap-100 font-semibold', q.lastRun.ok ? 'text-success-foreground' : 'text-destructive')}>
          {q.lastRun.ok ? <ShieldCheck aria-hidden="true" className="icon-size-100" /> : <CircleAlert aria-hidden="true" className="icon-size-100" />}
          {q.lastRun.ok ? 'Succeeded' : 'Failed'}
        </span>
        <span className="tabular-nums">
          {ago(q.lastRun.minutesAgo)} · {q.lastRun.found} found
        </span>
      </p>
    </ChartCard>
  );
}

/* ---- HSE: compliance ------------------------------------------------------------------------------------------ */

function Compliance({ items }: { items: ReturnType<typeof dashboard>['compliance'] }) {
  const soon = items.filter((i) => i.dueDays <= 7).length;
  return (
    <section className={clsx(card, 'dash-card p-500')} aria-labelledby="comp-h">
      <h2 id="comp-h" className="text-400 font-semibold">
        Compliance due next 30 days
      </h2>
      <p className="mt-100 text-300 text-muted-foreground">
        {items.length} items due; {soon} within a week.
      </p>
      <ul className="mt-400 divide-y divide-border">
        {items.map((c) => (
          <li key={c.id} className="flex items-center gap-300 py-300 text-300">
            <span className={clsx('w-[4.5rem] shrink-0 rounded-md px-200 py-100 text-center text-200 font-semibold tabular-nums', c.dueDays <= 7 ? 'bg-danger-bg text-danger-text' : 'bg-muted text-muted-foreground')}>
              {c.dueDays} days
            </span>
            <span className="min-w-0 flex-1">
              <span className="block font-medium">{c.what}</span>
              <span className="text-200 text-muted-foreground">{c.where}</span>
            </span>
            {c.tag ? <span className="rounded-full border border-border bg-muted px-100 text-[11px] font-medium text-muted-foreground">{c.tag}</span> : null}
          </li>
        ))}
      </ul>
    </section>
  );
}

/* ---- activity and SAP sync ------------------------------------------------------------------------------------ */

const KIND_STYLE: Record<Activity['kind'], string> = {
  approval: 'bg-primary-subtle-bg text-primary',
  verification: 'bg-success text-success-foreground',
  sap: 'bg-muted text-muted-foreground',
};

function ActivityFeed({ items }: { items: Activity[] }) {
  return (
    <section className={clsx(card, 'dash-card p-500')} aria-labelledby="act-h">
      <div className="flex items-baseline justify-between gap-300">
        <h2 id="act-h" className="text-400 font-semibold">
          Recent activity
        </h2>
        <a href={hrefFor('/approvals', { tab: 'APPROVED' })} className="text-300 font-medium text-link underline-offset-2 hover:underline">
          View all
        </a>
      </div>
      {items.length === 0 ? (
        <p className="mt-300 text-300 text-muted-foreground">Nothing happened in this scope yet.</p>
      ) : (
        <ul className="mt-300 divide-y divide-border">
          {items.slice(0, 8).map((a) => (
            <li key={a.id}>
              <a href={a.href} className="flex items-center gap-300 py-200 text-300 hover:bg-row-hover focus-visible:outline-2 focus-visible:outline-ring">
                <span aria-hidden="true" className={clsx('flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-full text-200 font-semibold', KIND_STYLE[a.kind])}>
                  {a.who
                    .split(' ')
                    .map((w) => w[0])
                    .join('')
                    .slice(0, 2)}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="font-medium">{a.who}</span> <span className="text-muted-foreground">{a.text}</span>
                </span>
                <span className="shrink-0 text-200 text-muted-foreground tabular-nums">{ago(a.minutesAgo)}</span>
              </a>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

function SapSync({ s }: { s: ReturnType<typeof dashboard>['sap'] }) {
  const steps = [
    { label: 'Approved', n: s.approved, hint: 'awaiting export' },
    { label: 'In file', n: s.inFile },
    { label: 'Loaded', n: s.loaded },
    { label: 'Confirmed', n: s.confirmed },
  ];
  const canOpen = useRegisteredProfile()?.canManageAdmin === true;
  return (
    <section className={clsx(card, 'dash-card p-500')} aria-labelledby="sap-h">
      <div className="flex items-baseline justify-between gap-300">
        <h2 id="sap-h" className="text-400 font-semibold">
          SAP sync
        </h2>
        {canOpen ? (
          <a href={hrefFor('/export')} className="text-300 font-medium text-link underline-offset-2 hover:underline">
            EVOLVE export
          </a>
        ) : null}
      </div>
      <ol className="mt-400 grid grid-cols-4 gap-100" aria-label="SAP sync status">
        {steps.map((st, i) => (
          <li key={st.label} className="relative rounded-md bg-muted px-200 py-200 text-center">
            <span className="block text-500 font-semibold tabular-nums">{st.n}</span>
            <span className="block text-200 text-muted-foreground">{st.label}</span>
            {i < steps.length - 1 ? <ArrowRight aria-hidden="true" className="absolute -right-[10px] top-1/2 z-10 icon-size-100 -translate-y-1/2 rounded-full bg-card text-muted-foreground" /> : null}
          </li>
        ))}
      </ol>
      <p className="mt-400 flex items-center gap-200 text-200 text-muted-foreground">
        {s.failed ? <span aria-hidden="true" className="h-[8px] w-[8px] rounded-full bg-danger-solid" /> : <span aria-hidden="true" className="h-[8px] w-[8px] rounded-full bg-success-solid" />}
        <span>
          Last batch {s.batch} {ago(s.minutesAgo)} ·{' '}
          <span className={clsx('font-semibold', s.failed ? 'text-danger-text' : 'text-success-foreground')}>{s.failed ? 'failed' : 'loaded'}</span>
        </span>
      </p>
      <p className="mt-100 text-200 text-muted-foreground tabular-nums">{s.approved} approved changes are waiting for the next EVOLVE file.</p>
    </section>
  );
}
