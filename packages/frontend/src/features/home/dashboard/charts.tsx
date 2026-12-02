/**
 * PROTOTYPE. The Home dashboard's charts, drawn in SVG and HTML like the rest of ATLAS (no chart library). Every
 * chart has a one-line takeaway, an aria-label summary, tooltips on hover and focus, and "View as table".
 * Colour only carries status; numbers are always written out, with their unit.
 */
import clsx from 'clsx';
import { Table2, Target } from 'lucide-react';
import { useId, useState, type ReactNode } from 'react';

import { card } from '@/components/ui';

import { goalProjection } from './model';
import { TARGET } from './sample-data';
import './dashboard.css';

/* ---- the frame every chart sits in ------------------------------------------------------------------------------ */

export function ChartCard({
  title,
  takeaway,
  table,
  action,
  children,
  className,
}: {
  title: string;
  takeaway: string;
  /** Header row, then rows: the same numbers as the chart. */
  table?: { head: string[]; rows: (string | number)[][] };
  action?: ReactNode;
  children: ReactNode;
  className?: string;
}) {
  const [asTable, setAsTable] = useState(false);
  const id = useId();
  return (
    <section aria-labelledby={`${id}-t`} className={clsx(card, 'dash-card flex flex-col p-500', className)}>
      <header className="flex items-start gap-300">
        <div className="min-w-0 flex-1">
          <h2 id={`${id}-t`} className="text-400 font-semibold leading-400">
            {title}
          </h2>
          <p className="mt-100 text-300 text-muted-foreground">{takeaway}</p>
        </div>
        {action}
        {table ? (
          <button
            type="button"
            aria-pressed={asTable}
            onClick={() => setAsTable(!asTable)}
            className="inline-flex shrink-0 items-center gap-100 rounded-md px-200 py-100 text-200 text-muted-foreground transition-colors duration-150 hover:bg-hover-overlay hover:text-foreground focus-visible:outline-2 focus-visible:outline-ring"
          >
            <Table2 aria-hidden="true" className="icon-size-100" />
            {asTable ? 'View as chart' : 'View as table'}
          </button>
        ) : null}
      </header>
      <div className="mt-400 flex-1">
        {asTable && table ? (
          <div className="overflow-x-auto rounded-md border border-border">
            <table className="w-full text-300 tabular-nums">
              <thead className="bg-muted text-left text-200 text-muted-foreground">
                <tr>
                  {table.head.map((h, i) => (
                    <th key={h} className={clsx('px-300 py-200 font-medium', i > 0 && 'text-right')}>
                      {h}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {table.rows.map((r, i) => (
                  <tr key={i} className="border-t border-border">
                    {r.map((c, j) => (
                      <td key={j} className={clsx('px-300 py-200', j > 0 && 'text-right')}>
                        {c}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : (
          children
        )}
      </div>
    </section>
  );
}

/** A small hover/focus tooltip for HTML marks: put it inside a `group relative` element. */
export function Tip({ children, side = 'top' }: { children: ReactNode; side?: 'top' | 'right' }) {
  return (
    <span
      role="tooltip"
      className={clsx(
        'pointer-events-none absolute z-20 whitespace-nowrap rounded-md bg-foreground px-200 py-100 text-200 font-medium text-card opacity-0 shadow-md transition-opacity duration-150 group-hover:opacity-100 group-focus-visible:opacity-100 tabular-nums',
        side === 'top' ? 'bottom-full left-1/2 mb-100 -translate-x-1/2' : 'left-full top-1/2 ml-200 -translate-y-1/2'
      )}
    >
      {children}
    </span>
  );
}

/* ---- sparkline -------------------------------------------------------------------------------------------------- */

export function Sparkline({ series, tone, label }: { series: number[]; tone: 'good' | 'bad' | 'flat'; label: string }) {
  // At most 24 points (averaged buckets), so 90 days reads as a trend, not noise; the last point stays exact.
  const size = Math.ceil(series.length / 24);
  const pts0: number[] = [];
  for (let i = 0; i < series.length - 1; i += size) {
    const chunk = series.slice(i, Math.min(i + size, series.length - 1));
    pts0.push(chunk.reduce((t, v) => t + v, 0) / chunk.length);
  }
  pts0.push(series[series.length - 1]!);
  const w = 120;
  const h = 32;
  const min = Math.min(...pts0);
  const span = Math.max(...pts0) - min || 1;
  const pts = pts0.map((v, i) => [(i / (pts0.length - 1)) * (w - 6), h - 4 - ((v - min) / span) * (h - 8)] as const);
  const d = pts.map(([x, y], i) => `${i ? 'L' : 'M'}${x.toFixed(1)},${y.toFixed(1)}`).join('');
  const last = pts[pts.length - 1]!;
  const color = tone === 'good' ? 'var(--color-success-foreground)' : tone === 'bad' ? 'var(--color-danger-text)' : 'var(--color-muted-foreground)';
  return (
    <span className="relative block h-[32px] w-full" role="img" aria-label={label}>
      <svg viewBox={`0 0 ${w} ${h}`} className="dash-reveal absolute inset-0 h-full w-full overflow-visible" preserveAspectRatio="none" aria-hidden="true">
        <path d={`${d}L${last[0]},${h}L0,${h}Z`} fill={color} opacity="0.08" />
        <path d={d} fill="none" stroke={color} strokeWidth="1.75" strokeLinejoin="round" strokeLinecap="round" vectorEffect="non-scaling-stroke" />
      </svg>
      {/* The last point, drawn outside the stretched SVG so it stays round. */}
      <span
        aria-hidden="true"
        className="absolute h-[7px] w-[7px] -translate-x-1/2 -translate-y-1/2 rounded-full ring-2 ring-card"
        style={{ left: `${(last[0] / w) * 100}%`, top: `${(last[1] / h) * 100}%`, background: color }}
      />
    </span>
  );
}

/* ---- verification by area --------------------------------------------------------------------------------------- */

export function AreaBars({ areas, hrefFor }: { areas: { name: string; pct: number }[]; hrefFor: (area: string) => string }) {
  return (
    <div role="img" aria-label={`Key fields verified by profit centre: ${areas.map((a) => `${a.name} ${a.pct}%`).join(', ')}. Target ${TARGET}%.`}>
      <div className="grid grid-cols-[9.5rem_minmax(0,1fr)] gap-x-300">
        <span />
        {/* The target line spans every bar; its label sits on top. */}
        <div className="relative h-[20px]">
          <span className="absolute -translate-x-1/2 whitespace-nowrap text-200 font-medium text-foreground" style={{ left: `${TARGET}%` }}>
            <Target aria-hidden="true" className="mr-100 inline icon-size-100" />
            2027 target {TARGET}%
          </span>
        </div>
      </div>
      <ul className="relative grid grid-cols-[9.5rem_minmax(0,1fr)] gap-x-300 gap-y-200">
        <span aria-hidden="true" className="pointer-events-none absolute -top-100 bottom-0 z-10 border-l-2 border-dashed border-foreground/60" style={{ left: `calc(9.5rem + 0.75rem + (100% - 9.5rem - 0.75rem) * ${TARGET / 100})` }} />
        {areas.map((a, i) => {
          const met = a.pct >= TARGET;
          return (
            <li key={a.name} className="contents">
              <span className="truncate text-right text-200 leading-[24px] text-muted-foreground" title={a.name}>
                {a.name}
              </span>
              <a
                href={hrefFor(a.name)}
                aria-label={`${a.name}: ${a.pct}% verified, ${met ? 'at or above' : 'below'} target. Open in Equipment.`}
                className="group relative flex h-[24px] items-center rounded-sm bg-muted/60 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring"
              >
                <span
                  className="bar-grow flex h-full items-center justify-end rounded-sm pr-200 transition-[filter] duration-150 group-hover:brightness-95"
                  style={{ width: `${a.pct}%`, background: met ? 'var(--color-success-border)' : 'var(--color-warning-border)', animationDelay: `${i * 30}ms` }}
                >
                  <span className={clsx('text-200 font-semibold tabular-nums', met ? 'text-success-foreground' : 'text-warning-foreground')}>{a.pct}%</span>
                </span>
                <Tip>
                  {a.name}: {a.pct}% verified · {met ? 'meets target' : `${TARGET - a.pct} pts to target`}
                </Tip>
              </a>
            </li>
          );
        })}
      </ul>
      <div className="mt-200 grid grid-cols-[9.5rem_minmax(0,1fr)] gap-x-300 text-200 text-muted-foreground tabular-nums" aria-hidden="true">
        <span />
        <span className="flex justify-between">
          <span>0%</span>
          <span>50%</span>
          <span>100%</span>
        </span>
      </div>
    </div>
  );
}

/* ---- 2027 goal tracker ------------------------------------------------------------------------------------------ */

export function GoalChart({ months, gain }: { months: { label: string; pct: number }[]; gain: number }) {
  const [hot, setHot] = useState<number | null>(null);
  const W = 320;
  const H = 170;
  const L = 30;
  const B = 22;
  const total = months.length + 12; // 12 months of history, 12 projected to Dec 2027
  const x = (i: number) => L + (i / (total - 1)) * (W - L - 8);
  const y = (v: number) => H - B - (v / 100) * (H - B - 10);
  const hist = months.map((m, i) => [x(i), y(m.pct)] as const);
  const p = goalProjection(months, gain);
  const end = [x(total - 1), y(p.dec2027)] as const;
  const line = hist.map(([a, b], i) => `${i ? 'L' : 'M'}${a.toFixed(1)},${b.toFixed(1)}`).join('');
  const last = hist[hist.length - 1]!;
  const pts = [...months.map((m) => ({ label: m.label, pct: m.pct, projected: false })), { label: 'Dec 2027', pct: p.dec2027, projected: true }];
  const coords = [...hist, end];
  const shown = hot === null ? null : pts[hot]!;
  return (
    <div className="relative">
      <svg viewBox={`0 0 ${W} ${H}`} className="w-full" role="img" aria-label={`Fleet field-verified rose from ${months[0]!.pct}% to ${p.now}% over 12 months. At this rate it reaches ${p.dec2027}% by Dec 2027 against a ${TARGET}% target.`}>
        {[0, 25, 50, 75, 100].map((t) => (
          <g key={t}>
            <line x1={L} x2={W - 8} y1={y(t)} y2={y(t)} stroke="var(--color-border)" strokeWidth="1" />
            <text x={L - 6} y={y(t)} textAnchor="end" dominantBaseline="central" className="fill-muted-foreground text-[10px] tabular-nums">
              {t}%
            </text>
          </g>
        ))}
        <line x1={L} x2={W - 8} y1={y(TARGET)} y2={y(TARGET)} stroke="var(--color-foreground)" strokeWidth="1.5" strokeDasharray="5 4" opacity="0.7" />
        <text x={W - 10} y={y(TARGET) - 5} textAnchor="end" className="fill-foreground text-[10px] font-semibold">
          Target {TARGET}%
        </text>
        <path d={line} fill="none" stroke="var(--color-primary)" strokeWidth="2.25" strokeLinejoin="round" className="dash-draw" pathLength={1} />
        <path d={`M${last[0]},${last[1]}L${end[0]},${end[1]}`} fill="none" stroke="var(--color-primary)" strokeWidth="2" strokeDasharray="2 4" strokeLinecap="round" opacity="0.8" />
        <circle cx={last[0]} cy={last[1]} r="4" fill="var(--color-primary)" stroke="var(--color-card)" strokeWidth="2" />
        <circle cx={end[0]} cy={end[1]} r="3.5" fill="var(--color-card)" stroke="var(--color-primary)" strokeWidth="1.5" />
        {[0, months.length - 1, total - 1].map((i) => (
          <text key={i} x={x(i)} y={H - 6} textAnchor={i === 0 ? 'start' : i === total - 1 ? 'end' : 'middle'} className="fill-muted-foreground text-[10px]">
            {i === 0 ? months[0]!.label.replace(' 20', " '") : i === total - 1 ? "Dec '27" : 'Now'}
          </text>
        ))}
        {/* Focus and hover targets for each point. */}
        {coords.map(([cx, cy], i) => (
          <circle
            key={i}
            cx={cx}
            cy={cy}
            r="9"
            fill="transparent"
            tabIndex={0}
            aria-label={`${pts[i]!.label}: ${pts[i]!.pct}%${pts[i]!.projected ? ' projected' : ''}`}
            onMouseEnter={() => setHot(i)}
            onMouseLeave={() => setHot(null)}
            onFocus={() => setHot(i)}
            onBlur={() => setHot(null)}
            className="cursor-default outline-none focus-visible:stroke-[var(--color-ring)] focus-visible:stroke-2"
          />
        ))}
      </svg>
      {shown && hot !== null ? (
        <span
          role="tooltip"
          className="pointer-events-none absolute z-20 -translate-x-1/2 -translate-y-full whitespace-nowrap rounded-md bg-foreground px-200 py-100 text-200 font-medium text-card shadow-md tabular-nums"
          style={{ left: `${(coords[hot]![0] / W) * 100}%`, top: `${(coords[hot]![1] / H) * 100 - 4}%` }}
        >
          {shown.label}: {shown.pct}%{shown.projected ? ' (projected)' : ''}
        </span>
      ) : null}
    </div>
  );
}

/* ---- data quality ------------------------------------------------------------------------------------------------ */

/** The clean share as a ring (kept from the previous Home). */
export function Ring({ value }: { value: number }) {
  const r = 42;
  const length = 2 * Math.PI * r;
  return (
    <svg viewBox="0 0 100 100" className="w-[6.5rem] shrink-0" role="img" aria-label={`${value}% of heaters are clean`}>
      <circle cx="50" cy="50" r={r} fill="none" stroke="var(--color-muted)" strokeWidth="9" />
      <circle cx="50" cy="50" r={r} fill="none" stroke="var(--color-success-foreground)" strokeWidth="9" strokeLinecap="round" strokeDasharray={`${(value / 100) * length} ${length}`} transform="rotate(-90 50 50)" className="ring-draw" />
      <text x="50" y="50" textAnchor="middle" dominantBaseline="central" className="fill-foreground text-[22px] font-semibold tabular-nums">
        {value}%
      </text>
    </svg>
  );
}

const SEVERITY_SHADE = { High: 'var(--oxy-red-300)', Medium: 'var(--oxy-red-200)', Low: 'var(--color-danger-bg)' } as const;

/** High, Medium, Low as one red family from dark to light; the count is written on every bar, 0 included. */
export function SeverityBars({ rows }: { rows: { tier: 'High' | 'Medium' | 'Low'; count: number }[] }) {
  const max = Math.max(1, ...rows.map((r) => r.count));
  return (
    <ul className="space-y-200" aria-label={`Open violations by severity: ${rows.map((r) => `${r.tier} ${r.count}`).join(', ')}`}>
      {rows.map((r, i) => (
        <li key={r.tier} className="grid grid-cols-[3.75rem_minmax(0,1fr)] items-center gap-200">
          <span className="text-200 text-muted-foreground">{r.tier}</span>
          <span tabIndex={0} className="group relative flex h-[22px] items-center rounded-sm bg-muted/60 outline-none focus-visible:ring-2 focus-visible:ring-ring">
            {r.count > 0 ? (
              <span className="bar-grow flex h-full items-center justify-end rounded-sm pr-200" style={{ width: `${Math.max(14, (r.count / max) * 100)}%`, background: SEVERITY_SHADE[r.tier], animationDelay: `${i * 40}ms` }}>
                <span className="text-200 font-semibold tabular-nums text-danger-text">{r.count}</span>
              </span>
            ) : (
              <span className="pl-200 text-200 font-semibold tabular-nums text-muted-foreground">0</span>
            )}
            <Tip>
              {r.tier}: {r.count} {r.count === 1 ? 'violation' : 'violations'}
            </Tip>
          </span>
        </li>
      ))}
    </ul>
  );
}
