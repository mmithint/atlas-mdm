import { ArrowLeft } from 'lucide-react';
import { useId, useState, type ReactNode } from 'react';

import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { BLANK, formatUtc, orBlank } from '@/lib/format';

import { SourceNotice } from './rules-catalog.component';
import { fetchRuleDefinition, fetchRuleResults, type RuleDefinition, type RuleResultRow, type RuleRun, type RuleVersion } from './rules-api';
import {
  outcomeLabel,
  requestModeHint,
  requestModeLabel,
  ruleStatusBadge,
  ruleStatusLabel,
  runStatusBadge,
  severityBadge,
  targetText,
} from './rules-model';

/** Findings shown per page. */
export const FINDINGS_PAGE = 25;

/**
 * S-9 one rule (POC-APP-15; APP-5, read only): what the rule checks, its SQL (readable by everyone), how it routes, its
 * versions, its runs, and what its last successful run found, with the request each finding became.
 */
export function RuleDetail({ idText }: { idText: string }) {
  const ruleId = decodeURIComponent(idText);
  const [version, setVersion] = useState(0);
  const state = useLoad(`rule:${ruleId}:${version}`, () => fetchRuleDefinition(ruleId, version));

  return (
    <div className="space-y-400">
      <nav aria-label="Breadcrumb">
        <a className="inline-flex items-center gap-100 text-300 font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/rules')}>
          <ArrowLeft aria-hidden="true" className="icon-size-200" />
          Rules
        </a>
      </nav>

      {state.status === 'loading' ? <LoadingState rows={6} label="Loading the rule" /> : null}
      {state.status === 'error' ? <ErrorState title="The rule could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' && state.data === null ? (
        <EmptyState
          title="No such rule"
          hint={`There is no rule "${ruleId}"${version > 0 ? ` with version ${version}` : ''}.`}
          action={
            <a className={button.secondary} href={hrefFor('/rules')}>
              All rules
            </a>
          }
        />
      ) : null}
      {state.status === 'ready' && state.data !== null && state.data.version !== null ? (
        <Rule definition={state.data} version={state.data.version} onPickVersion={setVersion} />
      ) : null}
    </div>
  );
}

function Rule({ definition, version: v, onPickVersion }: { definition: RuleDefinition; version: RuleVersion; onPickVersion: (n: number) => void }) {
  const ids = useId();
  return (
    <>
      <header className="space-y-200">
        <h1 className="break-words text-600 font-semibold">{v.ruleName ?? v.ruleId}</h1>
        <p className="flex flex-wrap items-center gap-200">
          <span className="id-plate">{v.ruleId}</span>
          <span className={ruleStatusBadge(v.status)}>
            version {v.ruleVersion}: {ruleStatusLabel(v.status)}
            {v.isInForce ? ', in force' : ''}
          </span>
          {v.severity ? <span className={severityBadge(v.severity)}>{v.severity}</span> : null}
          <span className={badge.neutral} title={requestModeHint(v.requestMode)}>
            {requestModeLabel(v.requestMode)}
          </span>
        </p>
        {v.description ? <p className="max-w-3xl text-300 text-muted-foreground">{v.description}</p> : null}
      </header>

      <SourceNotice rulesSource={v.rulesSource} />

      {definition.versions.length > 1 ? (
        <div className="flex flex-wrap items-center gap-200">
          <label htmlFor={`${ids}-version`} className="text-200 font-medium">
            Version
          </label>
          <select
            id={`${ids}-version`}
            className={`${input} w-auto`}
            value={v.ruleVersion}
            onChange={(event) => onPickVersion(Number(event.target.value))}
          >
            {definition.versions.map((x) => (
              <option key={x.ruleVersion} value={x.ruleVersion}>
                {x.ruleVersion}: {ruleStatusLabel(x.status)}
                {x.isInForce ? ' (in force)' : ''}
              </option>
            ))}
          </select>
        </div>
      ) : null}

      <div className="grid gap-300 md:grid-cols-2 xl:grid-cols-3">
        <Card title="How it routes">
          <Item label="Mode" value={`${requestModeLabel(v.requestMode)}. ${requestModeHint(v.requestMode)}`} />
          <Item label="Owner group (edits the rule)" value={v.ownerGroup} />
          <Item label="Resolution group (gives a missing value)" value={v.resolutionGroup} />
        </Card>
        <Card title="Applies to">
          <Item label="Object" value={v.entityType ? v.entityType.toLowerCase() : null} />
          <Item label="Classes">
            {definition.classes.length === 0 ? (
              BLANK
            ) : (
              <span className="flex flex-wrap gap-100">
                {definition.classes.map((c) => (
                  <span key={`${c.entityType}|${c.classCode}`} className={badge.neutral}>
                    {c.classCode === '*' ? 'every class' : c.classCode}
                  </span>
                ))}
              </span>
            )}
          </Item>
        </Card>
        <Card title="Lifecycle">
          <Item label="Published" value={v.publishedAtUtc ? `${formatUtc(v.publishedAtUtc)} by ${v.publishedBy ?? 'unknown'}` : null} />
          <Item label="Tested">
            {v.testedAtUtc ? (
              <span>
                {formatUtc(v.testedAtUtc)}
                {v.testRowCount !== null ? `, ${v.testRowCount} rows` : ''}{' '}
                {v.testIsCurrent ? <span className={badge.success}>this exact query</span> : <span className={badge.warning}>query changed since</span>}
              </span>
            ) : (
              BLANK
            )}
          </Item>
          <Item label="Why this version" value={v.changeReason} />
        </Card>
      </div>

      <section aria-labelledby={`${ids}-sql`} className={card}>
        <div className="border-b border-border px-400 py-300">
          <h2 id={`${ids}-sql`} className="text-400 font-semibold">
            The rule&apos;s query
          </h2>
          <p className="mt-100 text-200 text-muted-foreground">
            Words in braces such as <code>{'{EQUIPMENT}'}</code> stand for the golden-record tables; the engine fills them in when the rule runs.
          </p>
        </div>
        <pre className="overflow-x-auto whitespace-pre-wrap break-words px-400 py-300 font-mono text-200">{v.queryText ?? BLANK}</pre>
      </section>

      <Runs runs={definition.runs} />

      <Findings ruleId={v.ruleId} />
    </>
  );
}

function Runs({ runs }: { runs: readonly RuleRun[] }) {
  return (
    <section aria-labelledby="runs-title" className={card}>
      <div className="border-b border-border px-400 py-300">
        <h2 id="runs-title" className="text-400 font-semibold">
          Runs
        </h2>
        <p className="mt-100 text-200 text-muted-foreground">The last 20 runs over the golden record, latest first.</p>
      </div>
      {runs.length === 0 ? (
        <p className="px-400 py-300 text-300 text-muted-foreground">The rule has not run yet.</p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full min-w-max border-collapse text-300">
            <caption className="sr-only">The rule&apos;s runs</caption>
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-400 py-200 font-semibold">Started</th>
                <th scope="col" className="px-400 py-200 font-semibold">Status</th>
                <th scope="col" className="px-400 py-200 text-right font-semibold">Findings</th>
                <th scope="col" className="px-400 py-200 text-right font-semibold">Heaters / others</th>
                <th scope="col" className="px-400 py-200 text-right font-semibold">Requests</th>
                <th scope="col" className="px-400 py-200 font-semibold">Note</th>
              </tr>
            </thead>
            <tbody>
              {runs.map((r) => (
                <tr key={r.runId} className="border-t border-border align-top">
                  <th scope="row" className="px-400 py-300 text-left font-normal">
                    {formatUtc(r.startedAtUtc)}
                    <span className="block text-200 text-muted-foreground">
                      {r.triggerSource ? r.triggerSource.toLowerCase() : ''}
                      {r.ruleVersion !== null ? ` · version ${r.ruleVersion}` : ''}
                    </span>
                  </th>
                  <td className="px-400 py-300">
                    <span className={runStatusBadge(r.runStatus)}>{orBlank(r.runStatus?.toLowerCase())}</span>
                  </td>
                  <td className="px-400 py-300 text-right tabular-nums">{r.resultCount}</td>
                  <td className="px-400 py-300 text-right tabular-nums">
                    {r.inPopulation} / {r.outsidePopulation}
                  </td>
                  <td className="px-400 py-300 text-right tabular-nums">
                    <span title={`${r.requestsCreated} created, ${r.requestsSuppressed} already requested or blocked, ${r.notTurned} could not be requested, ${r.notProcessed} not processed yet`}>
                      {r.requestsCreated}
                    </span>
                  </td>
                  <td className="px-400 py-300 text-200">
                    {r.errorMessage ?? (r.notProcessed > 0 ? `${r.notProcessed} findings not turned into requests yet` : r.notTurned > 0 ? `${r.notTurned} could not be requested` : '')}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function Findings({ ruleId }: { ruleId: string }) {
  const ids = useId();
  const [population, setPopulation] = useState<'ALL' | 'POV_HEATER'>('ALL');
  const [offset, setOffset] = useState(0);
  const state = useLoad(`rule-results:${ruleId}:${population}:${offset}`, () =>
    fetchRuleResults(ruleId, { runId: '', population, offset, pageSize: FINDINGS_PAGE })
  );

  return (
    <section aria-labelledby={`${ids}-findings`} className={card}>
      <div className="flex flex-wrap items-end justify-between gap-300 border-b border-border px-400 py-300">
        <div>
          <h2 id={`${ids}-findings`} className="text-400 font-semibold">
            What the last successful run found
          </h2>
          <p className="mt-100 text-200 text-muted-foreground">Each finding names one object and one field, with the value the rule proposes when it can.</p>
        </div>
        <div>
          <label htmlFor={`${ids}-pop`} className="text-200 font-medium">
            Show
          </label>
          <select
            id={`${ids}-pop`}
            className={`${input} mt-100 w-auto`}
            value={population}
            onChange={(event) => {
              setPopulation(event.target.value === 'POV_HEATER' ? 'POV_HEATER' : 'ALL');
              setOffset(0);
            }}
          >
            <option value="ALL">All equipment</option>
            <option value="POV_HEATER">Heaters only</option>
          </select>
        </div>
      </div>

      {state.status === 'loading' ? <LoadingState rows={4} label="Loading the findings" /> : null}
      {state.status === 'error' ? <ErrorState title="The findings could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' && state.data.runId === null ? (
        <p className="px-400 py-300 text-300 text-muted-foreground">The rule has no successful run yet, so there is nothing to show.</p>
      ) : null}
      {state.status === 'ready' && state.data.runId !== null ? (
        <>
          <p className="px-400 pt-300 text-200 text-muted-foreground">
            Run of {formatUtc(state.data.completedAtUtc ?? state.data.startedAtUtc)}: {state.data.totalRows} finding{state.data.totalRows === 1 ? '' : 's'}
            {population === 'POV_HEATER' ? ' on heaters' : ''}.
          </p>
          {state.data.rows.length === 0 ? (
            <p className="px-400 py-300 text-300 text-muted-foreground">Nothing found{population === 'POV_HEATER' ? ' on heaters' : ''}.</p>
          ) : (
            <FindingsTable rows={state.data.rows} />
          )}
          <div className="flex items-center justify-between gap-200 px-400 py-300">
            <button type="button" className={button.small} disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - FINDINGS_PAGE))}>
              Previous
            </button>
            <span className="text-200 text-muted-foreground">
              {state.data.totalRows === 0 ? '0' : `${offset + 1} to ${offset + state.data.rows.length}`} of {state.data.totalRows}
            </span>
            <button type="button" className={button.small} disabled={!state.data.hasMore} onClick={() => setOffset(offset + FINDINGS_PAGE)}>
              Next
            </button>
          </div>
        </>
      ) : null}
    </section>
  );
}

function FindingsTable({ rows }: { rows: readonly RuleResultRow[] }) {
  return (
    <div className="overflow-x-auto">
      <table className="w-full min-w-max border-collapse text-300">
        <caption className="sr-only">The findings of the run</caption>
        <thead>
          <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
            <th scope="col" className="px-400 py-200 font-semibold">Object</th>
            <th scope="col" className="px-400 py-200 font-semibold">Field</th>
            <th scope="col" className="px-400 py-200 font-semibold">Now</th>
            <th scope="col" className="px-400 py-200 font-semibold">Proposed</th>
            <th scope="col" className="px-400 py-200 font-semibold">Finding</th>
            <th scope="col" className="px-400 py-200 font-semibold">In the app</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.resultId} className="border-t border-border align-top">
              <th scope="row" className="px-400 py-300 text-left font-normal">
                <ObjectLink row={r} />
                <span className="block text-200 text-muted-foreground">
                  {r.functionalLocation ?? ''}
                  {r.inHeaterPopulation ? '' : ' · not a heater'}
                </span>
              </th>
              <td className="px-400 py-300">{targetText(r)}</td>
              <td className="px-400 py-300">{r.currentValue ? <span className="id-plate">{r.currentValue}</span> : <span className="text-muted-foreground">{BLANK}</span>}</td>
              <td className="px-400 py-300">
                {r.proposedValue ? <span className="id-plate">{r.proposedValue}</span> : <span className="text-muted-foreground">needs a value</span>}
              </td>
              <td className="px-400 py-300">
                {orBlank(r.violationDescription)}
                {r.note ? <span className="block text-200 text-muted-foreground">{r.note}</span> : null}
              </td>
              <td className="px-400 py-300">
                {r.requestId !== null ? (
                  <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${r.requestId}`)}>
                    {r.requestRef ?? `Request ${r.requestId}`}
                  </a>
                ) : null}
                <span className="block text-200 text-muted-foreground">{outcomeLabel(r.outcome, r.requestMode)}</span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function ObjectLink({ row }: { row: RuleResultRow }) {
  const label = row.techId || row.objectNumber || `${row.entityType.toLowerCase()} ${row.atlasEntityId}`;
  if (row.entityType !== 'EQUIPMENT') return <span className="id-plate">{label}</span>;
  return (
    <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/equipment/${row.atlasEntityId}`)} title={row.objectDescription ?? undefined}>
      {label}
    </a>
  );
}

function Card({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className={`${card} p-400`} aria-label={title}>
      <h2 className="text-200 font-semibold uppercase tracking-wide text-muted-foreground">{title}</h2>
      <dl className="mt-300 space-y-300">{children}</dl>
    </section>
  );
}

function Item({ label, value, children }: { label: string; value?: string | null; children?: ReactNode }) {
  return (
    <div>
      <dt className="text-200 text-muted-foreground">{label}</dt>
      <dd className="mt-100 break-words text-300">{children !== undefined ? children : orBlank(value)}</dd>
    </div>
  );
}

