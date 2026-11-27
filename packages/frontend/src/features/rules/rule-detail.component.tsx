import { ArrowLeft } from 'lucide-react';
import clsx from 'clsx';
import { useId, useState, type ReactNode } from 'react';

import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';
import { BLANK, formatUtc, orBlank } from '@/lib/format';

import { SourceNotice } from './rules-catalog.component';
import { fetchRuleDefinition, fetchRuleResults, type RuleDefinition, type RuleResultRow, type RuleRun, type RuleVersion } from './rules-api';
import { previewRule, publishRule, retireRule, type PreviewAnswer } from './rule-editor-api';
import { lineDiff } from './rule-editor-model';
import { PreviewPanel } from './rule-preview.component';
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
 * S-9 one rule (POC-APP-15; APP-5): what the rule checks, its SQL (readable by everyone), how it routes, its versions,
 * its runs, and what its last successful run found, with the request each finding became. MIG-7 / APP-6 adds, for the
 * people the server allows: edit (opens the editor), preview, publish a tested version, retire, and a diff between two
 * versions of the query.
 */
export function RuleDetail({ idText }: { idText: string }) {
  const ruleId = decodeURIComponent(idText);
  const [version, setVersion] = useState(0);
  const [loads, setLoads] = useState(0);
  // What the last action did (published, retired): kept here because the rule reloads underneath it.
  const [notice, setNotice] = useState<string | null>(null);
  const state = useLoad(`rule:${ruleId}:${version}:${loads}`, () => fetchRuleDefinition(ruleId, version));

  return (
    <div className="space-y-400">
      <nav aria-label="Breadcrumb">
        <a className="inline-flex items-center gap-100 text-300 font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/rules')}>
          <ArrowLeft aria-hidden="true" className="icon-size-200" />
          Rules
        </a>
      </nav>

      {notice !== null ? (
        <p role="status" className={`${badge.success} text-300`}>
          {notice}
        </p>
      ) : null}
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
        <Rule
          definition={state.data}
          version={state.data.version}
          onPickVersion={setVersion}
          onChanged={(note) => {
            setNotice(note);
            setLoads((n) => n + 1);
          }}
        />
      ) : null}
    </div>
  );
}

function Rule({
  definition,
  version: v,
  onPickVersion,
  onChanged,
}: {
  definition: RuleDefinition;
  version: RuleVersion;
  onPickVersion: (n: number) => void;
  onChanged: (note: string) => void;
}) {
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

      <Actions definition={definition} version={v} onChanged={onChanged} />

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
          <Item label="Test objects (known-bad / known-good)">
            {definition.fixtures.length === 0 ? (
              <span className="text-muted-foreground">none named</span>
            ) : (
              <span className="font-mono text-200">
                {definition.fixtures.filter((f) => f.expectedOutcome === 'VIOLATES').map((f) => f.atlasEntityId).join(', ') || BLANK}
                {' / '}
                {definition.fixtures.filter((f) => f.expectedOutcome === 'PASSES').map((f) => f.atlasEntityId).join(', ') || BLANK}
              </span>
            )}
          </Item>
        </Card>
      </div>

      <section aria-labelledby={`${ids}-sql`} className={`${card} overflow-hidden`}>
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

      {definition.versions.length > 1 ? <VersionDiff ruleId={v.ruleId} shown={v} versions={definition.versions.map((x) => x.ruleVersion)} /> : null}

      <Runs runs={definition.runs} />

      <Findings ruleId={v.ruleId} />
    </>
  );
}

function Runs({ runs }: { runs: readonly RuleRun[] }) {
  return (
    <section aria-labelledby="runs-title" className={`${card} overflow-hidden`}>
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
          <table className="w-full min-w-max border-collapse text-250 leading-250">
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
                <tr key={r.runId} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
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
    <section aria-labelledby={`${ids}-findings`} className={`${card} overflow-hidden`}>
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
      <table className="w-full min-w-max border-collapse text-250 leading-250">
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
            <tr key={r.resultId} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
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


/**
 * What the caller may do with the shown version (the server's answer, app.fn_rule_rights): edit (the editor opens the
 * open draft, or starts the next version), preview, publish a tested version, retire the version in force.
 */
function Actions({ definition, version: v, onChanged }: { definition: RuleDefinition; version: RuleVersion; onChanged: (note: string) => void }) {
  const ids = useId();
  const r = definition.rights;
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [preview, setPreview] = useState<PreviewAnswer | null>(null);
  const [retiring, setRetiring] = useState(false);
  const [reason, setReason] = useState('');

  const canPublish = r.mayPublish && v.status === 'TESTED' && v.testIsCurrent;
  const canRetire = r.mayPublish && v.isInForce;
  if (!r.mayEdit && !r.mayPreview && !canPublish && !canRetire) return null;

  async function run(name: string, work: () => Promise<string | null>) {
    if (busy !== null) return;
    setBusy(name);
    setError(null);
    try {
      const message = await work();
      if (message !== null) onChanged(message);
    } catch (failure) {
      setError(errorText(failure));
    } finally {
      setBusy(null);
    }
  }

  return (
    <section aria-label="Rule actions" className="space-y-300">
      <div className="flex flex-wrap items-center gap-200">
        {r.mayEdit ? (
          <a className={button.secondary} href={hrefFor(`/rules/${encodeURIComponent(v.ruleId)}/edit`)}>
            {r.openDraftVersion !== null ? `Edit draft (version ${r.openDraftVersion})` : 'Edit (starts a new version)'}
          </a>
        ) : null}
        {r.mayPreview ? (
          <button
            type="button"
            className={button.secondary}
            disabled={busy !== null}
            onClick={() =>
              void run('preview', async () => {
                setPreview(await previewRule(v.ruleId, v.ruleVersion));
                return null;
              })
            }
          >
            {busy === 'preview' ? 'Previewing…' : `Preview version ${v.ruleVersion}`}
          </button>
        ) : null}
        {canPublish ? (
          <button
            type="button"
            className={button.primary}
            disabled={busy !== null}
            onClick={() =>
              void run('publish', async () => {
                const a = await publishRule(v.ruleId, v.ruleVersion);
                return a.outcome === 'ALREADY_PUBLISHED' ? `Version ${v.ruleVersion} was already published.` : `Version ${v.ruleVersion} is published and in force.`;
              })
            }
          >
            {busy === 'publish' ? 'Publishing…' : `Publish version ${v.ruleVersion}`}
          </button>
        ) : null}
        {canRetire && !retiring ? (
          <button type="button" className={button.dangerOutline} disabled={busy !== null} onClick={() => setRetiring(true)}>
            Retire…
          </button>
        ) : null}
        {r.mayPublish && v.status === 'TESTED' && !v.testIsCurrent ? (
          <span className={badge.warning}>The query changed since the test: test it again before publishing.</span>
        ) : null}
        {r.mayPublish && v.status === 'DRAFT' ? <span className="text-200 text-muted-foreground">Publishing needs a passing test first.</span> : null}
      </div>

      {retiring ? (
        <form
          className="flex flex-wrap items-end gap-200"
          onSubmit={(event) => {
            event.preventDefault();
            if (reason.trim() === '') return;
            void run('retire', async () => {
              const a = await retireRule(v.ruleId, reason.trim());
              setRetiring(false);
              setReason('');
              return `Version ${a.ruleVersion ?? v.ruleVersion} is retired: the rule no longer runs.`;
            });
          }}
        >
          <div className="min-w-64 flex-1">
            <label htmlFor={`${ids}-why`} className="text-200 font-medium">
              Why retire the rule
            </label>
            <input id={`${ids}-why`} className={`${input} mt-100`} value={reason} maxLength={400} onChange={(e) => setReason(e.target.value)} />
          </div>
          <button type="submit" className={button.danger} disabled={reason.trim() === '' || busy !== null}>
            {busy === 'retire' ? 'Retiring…' : 'Retire the rule'}
          </button>
          <button type="button" className={button.secondary} disabled={busy !== null} onClick={() => setRetiring(false)}>
            Cancel
          </button>
        </form>
      ) : null}

      {error !== null ? (
        <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
          {error}
        </p>
      ) : null}
      {preview !== null ? <PreviewPanel answer={preview} /> : null}
    </section>
  );
}

/** V-23: the query of the shown version against another version, line by line. */
function VersionDiff({ ruleId, shown, versions }: { ruleId: string; shown: RuleVersion; versions: readonly number[] }) {
  const ids = useId();
  const others = versions.filter((n) => n !== shown.ruleVersion);
  const [other, setOther] = useState<number>(() => others.find((n) => n < shown.ruleVersion) ?? others[0] ?? 0);
  const state = useLoad(`rule-diff:${ruleId}:${other}`, () => fetchRuleDefinition(ruleId, other));
  if (others.length === 0) return null;
  const otherText = state.status === 'ready' ? (state.data?.version?.queryText ?? '') : '';
  const older = other < shown.ruleVersion;
  const lines = state.status === 'ready' ? (older ? lineDiff(otherText, shown.queryText ?? '') : lineDiff(shown.queryText ?? '', otherText)) : [];
  return (
    <section aria-labelledby={`${ids}-diff`} className={`${card} overflow-hidden`}>
      <div className="flex flex-wrap items-end justify-between gap-300 border-b border-border px-400 py-300">
        <div>
          <h2 id={`${ids}-diff`} className="text-400 font-semibold">
            Changes between versions
          </h2>
          <p className="mt-100 text-200 text-muted-foreground">Lines marked + are only in the newer version, lines marked - only in the older one.</p>
        </div>
        <div>
          <label htmlFor={`${ids}-other`} className="text-200 font-medium">
            Compare version {shown.ruleVersion} with
          </label>
          <select id={`${ids}-other`} className={`${input} mt-100 w-auto`} value={other} onChange={(e) => setOther(Number(e.target.value))}>
            {others.map((n) => (
              <option key={n} value={n}>
                version {n}
              </option>
            ))}
          </select>
        </div>
      </div>
      {state.status === 'loading' ? <LoadingState rows={3} label="Loading the other version" /> : null}
      {state.status === 'error' ? <ErrorState title="The other version could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' ? (
        lines.every((l) => l.kind === 'same') ? (
          <p className="px-400 py-300 text-300 text-muted-foreground">The two queries are the same.</p>
        ) : (
          <pre className="overflow-x-auto px-400 py-300 font-mono text-200" aria-label="Line differences">
            {lines.map((l, i) => (
              <div key={i} className={clsx(l.kind === 'added' && 'bg-success text-success-foreground', l.kind === 'removed' && 'bg-warning text-warning-foreground')}>
                {l.kind === 'added' ? '+ ' : l.kind === 'removed' ? '- ' : '  '}
                {l.text}
              </div>
            ))}
          </pre>
        )
      ) : null}
    </section>
  );
}
