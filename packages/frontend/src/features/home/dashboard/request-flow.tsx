/**
 * PROTOTYPE. Request flow as a Sankey (laid out by d3-sankey): sources → Responsible → Accountable → Approved →
 * In EVOLVE file → Confirmed in SAP, with Returned and Rejected as exits. Band width is the request count; every
 * node is labelled with its count; the stage with the most waiting requests is marked "Bottleneck".
 */
import { sankey, sankeyLeft, sankeyLinkHorizontal, type SankeyLink, type SankeyNode } from 'd3-sankey';
import { useEffect, useMemo, useRef, useState } from 'react';

import { bottleneckOf } from './model';
import type { FlowLink } from './sample-data';

interface N {
  name: string;
}
interface L {
  days: number;
}
type Node = SankeyNode<N, L>;
type Link = SankeyLink<N, L>;

const EXIT: Record<string, string> = { Returned: 'var(--color-warning-border)', Rejected: 'var(--color-danger-border)' };

export function RequestFlow({ links, waiting }: { links: FlowLink[]; waiting: Record<string, number> }) {
  const box = useRef<HTMLDivElement>(null);
  const [width, setWidth] = useState(640);
  const [hot, setHot] = useState<number | null>(null);
  const height = 320;
  const LABEL_ROOM = 136;

  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const ro = new ResizeObserver(() => setWidth(Math.max(360, el.clientWidth)));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  const graph = useMemo(() => {
    const names = [...new Set(links.flatMap((l) => [l.source, l.target]))];
    const layout = sankey<N, L>()
      .nodeId((d) => d.name)
      .nodeAlign(sankeyLeft)
      .nodeWidth(10)
      .nodePadding(28)
      .extent([
        [2, 18],
        [width - LABEL_ROOM, height - 6],
      ]);
    return layout({ nodes: names.map((name) => ({ name })), links: links.map((l) => ({ ...l })) as unknown as Link[] });
  }, [links, width]);

  const bottleneck = bottleneckOf(waiting);
  const path = sankeyLinkHorizontal<N, L>();
  const nameOf = (n: Link['source']) => (n as Node).name;
  const shown = hot === null ? null : graph.links[hot]!;

  return (
    <div ref={box} className="relative">
      <svg width="100%" viewBox={`0 0 ${width} ${height}`} role="img" aria-label={`Request flow: ${links.map((l) => `${l.source} to ${l.target}, ${l.value}`).join('; ')}.${bottleneck ? ` Bottleneck: ${bottleneck}, ${waiting[bottleneck]} waiting.` : ''}`}>
        <g fill="none">
          {graph.links.map((l, i) => {
            const target = nameOf(l.target);
            const color = EXIT[target] ?? 'var(--color-primary-subtle-border)';
            return (
              <path
                key={i}
                d={path(l) ?? undefined}
                stroke={color}
                strokeOpacity={hot === null ? 0.55 : hot === i ? 0.9 : 0.2}
                strokeWidth={Math.max(1.5, l.width ?? 1)}
                tabIndex={0}
                aria-label={`${nameOf(l.source)} to ${target}: ${l.value} requests, ${(l as unknown as FlowLink).days} days on average`}
                onMouseEnter={() => setHot(i)}
                onMouseLeave={() => setHot(null)}
                onFocus={() => setHot(i)}
                onBlur={() => setHot(null)}
                className="flow-band cursor-default outline-none"
              />
            );
          })}
        </g>
        {graph.nodes.map((n) => {
          const isNeck = n.name === bottleneck;
          const exit = EXIT[n.name];
          const x0 = n.x0 ?? 0;
          const y0 = n.y0 ?? 0;
          const h = Math.max(2, (n.y1 ?? 0) - y0);
          const value = n.value ?? 0;
          return (
            <g key={n.name}>
              <rect x={x0} y={y0} width={(n.x1 ?? 0) - x0} height={h} rx="2" fill={exit ?? (isNeck ? 'var(--color-warning-border)' : 'var(--color-primary-subtle-border)')} />
              <text
                x={(n.x1 ?? 0) + 6}
                y={y0 + h / 2}
                dominantBaseline="central"
                paintOrder="stroke"
                stroke="var(--color-card)"
                strokeWidth="4"
                strokeLinejoin="round"
                className="fill-foreground text-[11px]"
              >
                <tspan className="font-medium">{n.name}</tspan>
                <tspan className="fill-muted-foreground tabular-nums"> {value}</tspan>
                {isNeck ? (
                  <tspan x={(n.x1 ?? 0) + 6} dy="14" className="fill-[var(--color-warning-text)] text-[10px] font-semibold">
                    Bottleneck · {waiting[n.name]} waiting
                  </tspan>
                ) : null}
              </text>
            </g>
          );
        })}
      </svg>
      <p aria-live="polite" className="mt-200 min-h-[20px] text-200 text-muted-foreground tabular-nums">
        {shown ? (
          <>
            <span className="font-semibold text-foreground">
              {nameOf(shown.source)} → {nameOf(shown.target)}
            </span>
            : {shown.value} requests · {(shown as unknown as FlowLink).days} days on average
          </>
        ) : (
          'Hover or focus a band to see its count and average days.'
        )}
      </p>
    </div>
  );
}
