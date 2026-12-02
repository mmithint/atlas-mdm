/**
 * Home (S-1; APP-8; PLAN_3.0/11 section 6, HOME-01 to HOME-06; decisions D-67, D-72, D-130 to D-136).
 *
 * The look follows the Home mock-up (layout only, D-72); the wording and every figure are ours. One call,
 * `getHomeSummary`: "My work" is the caller's own Approvals counts, the other blocks are the same for everyone
 * (HOME-06). The page only reads; nothing is stored (11 section 6.4).
 */
import { hrefFor } from '@/app/router';
import { useRegisteredProfile } from '@/app/profile.context';
import { ErrorState, LoadingState } from '@/components/states';
import { button, card } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { formatDecimal, formatPercent, formatUtc } from '@/lib/format';

import { loadHomeSummary, type HomeMyWork, type HomeSummary } from './home-api';
import { VERIFIED_TARGET_PCT, barWidth, cleanPct, plural, runStatusLabel } from './home-model';

export function Home() {
  const profile = useRegisteredProfile();
  const load = useLoad('home', loadHomeSummary);
  const name = profile?.displayName || profile?.email || 'there';

  return (
    <div className="space-y-600">
      <header className="flex flex-wrap items-start justify-between gap-400">
        {/* <div> */}
        <h1 className="font-semibold">Welcome, {name}</h1>
        {/* <p className="mt-100 text-300 text-muted-foreground">Roles: {roles.length > 0 ? roles.join(', ') : 'none yet'}</p> */}
        {/* </div> */}
        <a className={button.primary} href={hrefFor('/approvals')}>
          Review approvals <span aria-hidden="true">→</span>
        </a>
      </header>

      {load.status === 'loading' ? <LoadingState rows={6} label="Loading the home page" /> : null}
      {load.status === 'error' ? <ErrorState message={load.message} onRetry={load.retry} /> : null}
      {load.status === 'ready' ? <HomeBody myWork={load.data.myWork} summary={load.data.summary} canOpenExport={profile?.canManageAdmin === true} /> : null}
    </div>
  );
}

function HomeBody({ myWork, summary, canOpenExport }: { myWork: HomeMyWork | null; summary: HomeSummary | null; canOpenExport: boolean }) {
  return (
    <div className="grid gap-500 lg:grid-cols-[minmax(0,22rem)_minmax(0,1fr)]">
      <div className="space-y-500">
        <MyWork myWork={myWork} />
        {summary ? <AwaitingExport count={summary.awaitingExport} canOpen={canOpenExport} /> : null}
      </div>
      <div className="space-y-500">
        {summary ? <DataQuality s={summary} /> : null}
        {summary ? <Pipeline s={summary} /> : null}
      </div>
    </div>
  );
}

/* ---- HOME-02 My work ------------------------------------------------------------------------------------------ */

function MyWork({ myWork }: { myWork: HomeMyWork | null }) {
  const w = myWork ?? { responsible: 0, accountable: 0, returned: 0, mine: 0 };
  return (
    <section className={`${card} p-500`} aria-labelledby="home-my-work">
      <h2 id="home-my-work" className="text-500 font-semibold">My work</h2>
      {/* <p className="mt-100 text-300 text-muted-foreground">Requests waiting for you. Select a tile to open the list.</p> */}
      <div className="mt-400 grid grid-cols-2 gap-300">
        <WorkTile tab="RESPONSIBLE" title="Waiting for me, stage 1" count={w.responsible} note="Responsible approval" strong wide />
        <WorkTile tab="ACCOUNTABLE" title="Waiting for me, stage 2" count={w.accountable} note="Accountable approval" wide />
        <WorkTile tab="RETURNED" title="Returned to me" count={w.returned} note="" />
        <WorkTile tab="MY_REQUESTS" title="My requests" count={w.mine} note="" />
      </div>
    </section>
  );
}

function WorkTile(props: { tab: string; title: string; count: number; note: string; strong?: boolean; wide?: boolean }) {
  const look = props.strong
    ? 'border-transparent bg-primary text-primary-foreground hover:bg-primary-hover'
    : props.wide
      ? 'border-primary-subtle-border bg-primary-subtle-bg text-foreground hover:border-primary'
      : 'border-border bg-card text-foreground hover:border-primary';
  return (
    <a
      href={hrefFor('/approvals', { tab: props.tab })}
      className={`${props.wide ? 'col-span-2' : ''} ${props.strong ? 'relative isolate overflow-hidden' : ''} block rounded-lg border p-400 transition-colors focus:outline-none focus-visible:ring-4 focus-visible:ring-focus-ring ${look}`}
      aria-label={`${props.title}: ${props.count}`}
    >
      {/* The stage 1 tile is the only `strong` one; its decoration sits behind the text (isolate + -z-10). */}
      {props.strong ? <ClipboardTickIllustration /> : null}
      <span className="block text-300">{props.title}</span>
      <span className="mt-200 block text-700 font-semibold tabular-nums">{props.count}</span>
      <span className={`mt-200 flex items-center justify-between text-200 ${props.strong ? '' : 'text-muted-foreground'}`}>
        {props.note}
        <span aria-hidden="true">→</span>
      </span>
    </a>
  );
}

/**
 * Decorative clipboard-with-tick outline for the top-right of the stage 1 tile. White (the on-primary token) at 20%
 * opacity, set on the whole SVG so crossing strokes do not double up. Taken out of the flow (absolute), so it cannot
 * change the tile's height; hidden from assistive technology and never focusable.
 */
function ClipboardTickIllustration() {
  return (
    <svg
      viewBox="0 0 80 80"
      aria-hidden="true"
      focusable="false"
      className="pointer-events-none absolute right-300 top-200 -z-10 size-[calc(var(--spacing-1000)*2)] rotate-12 text-primary-foreground opacity-20"
      fill="none"
      stroke="currentColor"
      strokeWidth="3"
      strokeLinecap="round"
      strokeLinejoin="round"
    >
      <rect x="14" y="12" width="52" height="62" rx="6" />
      <rect x="28" y="6" width="24" height="12" rx="4" />
      <path d="M26 32h28M26 41h20" />
      <path d="M28 57l8 8 16-18" />
    </svg>
  );
}

/* ---- HOME-03 Awaiting SAP export (D-132; D-139: a link to EVOLVE export for admins, who alone may open it) ---------- */

function AwaitingExport({ count, canOpen }: { count: number; canOpen: boolean }) {
  const body = (
    <>
      <h2 id="home-export" className="text-400 font-semibold">Awaiting SAP export</h2>
      <p className="mt-200 flex items-baseline gap-300">
        <span className="text-700 font-semibold tabular-nums text-primary">{count}</span>
        <span className="text-300 text-muted-foreground">Approved, waiting for gold or the export</span>
        {canOpen ? <span aria-hidden="true" className="ml-auto text-primary">→</span> : null}
      </p>
    </>
  );
  const look = 'rounded-lg border border-primary-subtle-border bg-primary-subtle-bg p-500';
  return canOpen ? (
    <a
      href={hrefFor('/export')}
      aria-labelledby="home-export"
      className={`${look} block transition-colors hover:border-primary focus:outline-none focus-visible:ring-4 focus-visible:ring-focus-ring`}
    >
      {body}
    </a>
  ) : (
    <section className={look} aria-labelledby="home-export">
      {body}
    </section>
  );
}

/* ---- HOME-04 Data quality ------------------------------------------------------------------------------------------ */

function DataQuality({ s }: { s: HomeSummary }) {
  const clean = cleanPct(s);
  const verified = s.verifiedAvgPct;
  const sevMax = Math.max(s.openErrors, s.openWarnings);
  const run = runStatusLabel(s.lastRunStatus);
  return (
    <section className={`${card} p-500`} aria-labelledby="home-dq">
      <h2 id="home-dq" className="text-500 font-semibold">Data quality</h2>
      {/* <p className="mt-100 border-b border-divider pb-300 text-300 text-muted-foreground">
        Heaters ({s.populationCode}, {plural(s.heaterCount, 'heater', 'heaters')}). Rule results come from the latest run of each rule in force.
      </p> */}

      <div className="mt-400 grid gap-500 md:grid-cols-2">
        <div className="space-y-500">
          <div className="flex items-center gap-400">
            <Ring pct={clean} />
            <div>
              <p className="text-400 font-semibold">Clean heaters</p>
              {clean === null ? (
                <p className="mt-100 text-200 text-muted-foreground">
                  {s.rulesInForce === 0 ? 'No rules in force yet' : 'No heaters in the population'}
                </p>
              ) : (
                <>
                  <p className="mt-100 text-200 text-muted-foreground">
                    {s.heatersClean} of {s.heaterCount} pass every rule
                  </p>
                  <p className="mt-100 text-200 text-muted-foreground">{plural(s.heatersAttention, 'needs', 'need')} attention</p>
                </>
              )}
              <p className="mt-100 text-200 text-muted-foreground">{plural(s.rulesInForce, 'rule', 'rules')} in force</p>
            </div>
          </div>

          <div>
            <div className="flex items-baseline justify-between">
              <p className="text-400 font-semibold">Key fields verified</p>
              <p className="text-600 font-semibold tabular-nums">{formatPercent(verified)}</p>
            </div>
            <div className="relative mt-200 h-200 rounded-full bg-muted" role="img" aria-label={`Verified ${formatPercent(verified)}, target ${VERIFIED_TARGET_PCT}%`}>
              <div className="h-full rounded-full bg-primary" style={{ width: `${barWidth(verified ?? 0, 100)}%` }} />
              <div className="absolute -top-100 h-400 w-px bg-foreground" style={{ left: `${VERIFIED_TARGET_PCT}%` }} />
            </div>
            <p className="mt-200 text-200 text-muted-foreground">
              Average across all heaters (target {VERIFIED_TARGET_PCT}%) · visited: {s.heatersVisited} of {s.heaterCount}
            </p>
          </div>
        </div>

        <div className="md:border-l md:border-divider md:pl-500">
          <p className="flex items-baseline gap-300">
            <span className="text-700 font-semibold tabular-nums text-warning-text">{s.openViolations}</span>
            <span>
              <span className="block text-300">Open rule violations</span>
              <span className="block text-200 text-muted-foreground">Invalid rule results on heaters</span>
            </span>
          </p>
          <p className="mt-400 text-300 font-semibold">Open violations by severity</p>
          <div className="mt-300 space-y-300">
            <SeverityBar label="Error" value={s.openErrors} max={sevMax} tone="bg-danger-solid" />
            <SeverityBar label="Warning" value={s.openWarnings} max={sevMax} tone="bg-warning-solid" />
          </div>
        </div>
      </div>

      <p className="mt-500 flex flex-wrap gap-x-400 gap-y-100 rounded-md bg-muted px-300 py-200 text-200">
        <span className="text-muted-foreground">Last rule run</span>
        {run ? (
          <>
            <span className={`font-semibold ${run === 'Succeeded' ? 'text-success-text' : run === 'Failed' ? 'text-danger-text' : ''}`}>{run}</span>
            <span>
              {formatUtc(s.lastRunAtUtc)} · {s.lastRunResultCount ?? 0} found
            </span>
          </>
        ) : (
          <span>No rule has run yet</span>
        )}
      </p>
    </section>
  );
}

function Ring({ pct }: { pct: number | null }) {
  const r = 52;
  const c = 2 * Math.PI * r;
  const shown = pct ?? 0;
  return (
    <svg viewBox="0 0 120 120" className="h-[7.5rem] w-[7.5rem] shrink-0" role="img" aria-label={pct === null ? 'Clean heaters: no figure' : `Clean heaters ${formatPercent(pct)}`}>
      <circle cx="60" cy="60" r={r} fill="none" strokeWidth="10" className="stroke-muted" />
      {pct !== null ? (
        <circle
          cx="60" cy="60" r={r} fill="none" strokeWidth="10" strokeLinecap="round"
          className="stroke-success-solid"
          strokeDasharray={`${(c * shown) / 100} ${c}`}
          transform="rotate(-90 60 60)"
        />
      ) : null}
      <text x="60" y="66" textAnchor="middle" className="fill-foreground text-500 font-semibold">
        {pct === null ? '—' : `${Math.round(pct)}%`}
      </text>
    </svg>
  );
}

function SeverityBar({ label, value, max, tone }: { label: string; value: number; max: number; tone: string }) {
  return (
    <div>
      <div className="flex justify-between text-200">
        <span>{label}</span>
        <span className="tabular-nums">{value}</span>
      </div>
      <div className="mt-100 h-200 rounded-full bg-muted">
        <div className={`h-full rounded-full ${tone}`} style={{ width: `${barWidth(value, max)}%` }} />
      </div>
    </div>
  );
}

/* ---- HOME-05 Request pipeline ------------------------------------------------------------------------------------ */

function Pipeline({ s }: { s: HomeSummary }) {
  const max = Math.max(s.openResponsible, s.openAccountable, s.openReturned);
  return (
    <section className={`${card} p-500`} aria-labelledby="home-pipeline">
      <h2 id="home-pipeline" className="text-500 font-semibold">Request pipeline</h2>
      <p className="mt-100 border-b border-divider pb-300 text-300 text-muted-foreground">All requests, every profit centre.</p>
      <div className="mt-400 grid gap-500 md:grid-cols-2">
        <div className="space-y-400">
          <Figure value={String(s.openRequests)} label="Open requests" note="Waiting at a stage or returned" />
          <Figure
            value={String(s.openOver7Days)}
            label="Ageing"
            note="Open more than 7 days"
            tone={s.openOver7Days > 0 ? 'text-warning-text' : 'text-success-text'}
          />
          <Figure
            value={s.cycleAvgDays === null ? '—' : `${formatDecimal(s.cycleAvgDays, 1)} d`}
            label="Cycle time"
            note={
              s.cycleCount === 0
                ? 'No request has reached final approval yet'
                : `${formatPercent(s.cycleWithin7Pct)} within 7 days · to final approval, ${plural(s.cycleCount, 'request', 'requests')}`
            }
          />
        </div>
        <div className="md:border-l md:border-divider md:pl-500">
          <p className="text-300 font-semibold">Open requests by stage</p>
          <div className="mt-300 space-y-300">
            <SeverityBar label="Stage 1, responsible" value={s.openResponsible} max={max} tone="bg-primary" />
            <SeverityBar label="Stage 2, accountable" value={s.openAccountable} max={max} tone="bg-info-solid" />
            <SeverityBar label="Returned or needs a value" value={s.openReturned} max={max} tone="bg-warning-solid" />
          </div>
        </div>
      </div>
    </section>
  );
}

function Figure({ value, label, note, tone }: { value: string; label: string; note: string; tone?: string }) {
  return (
    <div className="grid grid-cols-[6rem_1fr] items-baseline gap-300">
      <p className={`text-700 font-semibold tabular-nums ${tone ?? ''}`}>{value}</p>
      <p>
        <span className="block text-300">{label}</span>
        <span className="block text-200 text-muted-foreground">{note}</span>
      </p>
    </div>
  );
}
