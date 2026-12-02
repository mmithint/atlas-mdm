import { Info, Play, Plus } from 'lucide-react';
import { useState } from 'react';

import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { badge, button, card } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';
import { BLANK, formatUtc } from '@/lib/format';

import { fetchRules, type CatalogRule } from './rules-api';
import { runRulesNow } from './rule-editor-api';
import { runNote } from './rule-editor-model';
import {
  classesText,
  requestModeHint,
  requestModeLabel,
  ruleStatusBadge,
  ruleStatusLabel,
  runStatusBadge,
  severityBadge,
  sourceNotice,
} from './rules-model';

/**
 * S-9 Rules, the catalogue (POC-APP-15; APP-5). Every business rule with its status, what it applies to, how it routes
 * and what its last run found. Everyone may read it; each rule opens its own page with the SQL. MIG-7 / APP-6: a person
 * who may edit rules starts a new one here; an admin runs every rule now (the nightly run, on demand), and the
 * findings of auto-route rules become requests.
 */
export function RulesCatalog() {
  const [loads, setLoads] = useState(0);
  // The answer of "Run rules now": kept here because the catalogue reloads underneath it.
  const [ranNote, setRanNote] = useState<string | null>(null);
  const state = useLoad(`rules:${loads}`, fetchRules);

  return (
    <div className="space-y-400">
      {/* Same header row as the Approvals and Equipment pages: the title on the left, the actions on the right (always one row). */}
      <header className="flex items-start justify-between gap-300">
        <div className="min-w-0">
          <h1 className="text-600 font-semibold">Rules</h1>
          <p className="mt-100 max-w-3xl text-300 text-muted-foreground">
            The business rules that check the equipment data. A rule run lists what it finds, and an
            auto-route rule turns each finding into a change request.
          </p>
        </div>
        {state.status === 'ready' ? (
          <Toolbar
            canEdit={state.data.canEditRules}
            canRun={state.data.canRunRules}
            onRan={(note) => {
              setRanNote(note);
              setLoads((n) => n + 1);
            }}
          />
        ) : null}
      </header>

      {ranNote !== null ? (
        <p role="status" className="text-300">
          {ranNote}
        </p>
      ) : null}
      {state.status === 'loading' ? <LoadingState rows={5} label="Loading the rules" /> : null}
      {state.status === 'error' ? <ErrorState title="The rules could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' ? (
        <>
          <Notices rulesSource={state.data.rulesSource} />
          {state.data.rules.length === 0 ? (
            <EmptyState title="No rules yet" hint="No business rule has been written yet. Rules arrive with the data engineer's rules tables." />
          ) : (
            <CatalogTable rules={state.data.rules} />
          )}
        </>
      ) : null}
    </div>
  );
}

function Notices({ rulesSource }: { rulesSource: string | null }) {
  return (
    <div className="space-y-200">
      <SourceNotice rulesSource={rulesSource} />
    </div>
  );
}

/** "New rule" (people whose role may edit rules) and "Run rules now" (admins). */
function Toolbar({ canEdit, canRun, onRan }: { canEdit: boolean; canRun: boolean; onRan: (note: string) => void }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  if (!canEdit && !canRun) return null;

  async function run() {
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      onRan(runNote(await runRulesNow('')));
    } catch (failure) {
      setError(errorText(failure));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="shrink-0 space-y-200">
      <div className="flex items-center gap-200">
        {canEdit ? (
          <a className={button.primary} href={hrefFor('/rules/new')}>
            <Plus aria-hidden="true" className="icon-size-200" />
            New rule
          </a>
        ) : null}
        {canRun ? (
          <button type="button" className={button.secondary} onClick={() => void run()} disabled={busy}>
            <Play aria-hidden="true" className="icon-size-200" />
            {busy ? 'Running the rules…' : 'Run rules now'}
          </button>
        ) : null}
      </div>
      {error !== null ? (
        <p role="alert" className="max-w-sm rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
          {error}
        </p>
      ) : null}
    </div>
  );
}

/** Says that the rules run on the app's stand-in engine over the seed until the data engineer's rules engine is connected (RUL-09). */
export function SourceNotice({ rulesSource }: { rulesSource: string | null }) {
  const source = sourceNotice(rulesSource);
  if (source === null) return null;
  return (
    <p role="note" className="flex items-start gap-200 rounded-md border border-border bg-info px-400 py-200 text-300 text-info-foreground">
      <Info aria-hidden="true" className="mt-100-nudge icon-size-200 shrink-0" />
      <span>{source}</span>
    </p>
  );
}

function CatalogTable({ rules }: { rules: readonly CatalogRule[] }) {
  return (
    <section aria-labelledby="catalog-title" className={`${card} overflow-hidden`}>
      <h2 id="catalog-title" className="sr-only">
        All rules
      </h2>
      <div className="overflow-x-auto">
        <table className="w-full min-w-max border-collapse text-250 leading-250">
          <caption className="sr-only">Every business rule, its status and its last run</caption>
          <thead>
            <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
              <th scope="col" className="px-400 py-200 font-semibold">Rule</th>
              <th scope="col" className="px-400 py-200 font-semibold">Status</th>
              <th scope="col" className="px-400 py-200 font-semibold">Severity</th>
              <th scope="col" className="px-400 py-200 font-semibold">Mode</th>
              <th scope="col" className="px-400 py-200 font-semibold">Applies to</th>
              <th scope="col" className="px-400 py-200 font-semibold">Last run</th>
              <th scope="col" className="px-400 py-200 text-right font-semibold">Found</th>
              <th scope="col" className="px-400 py-200 text-right font-semibold">Requests</th>
            </tr>
          </thead>
          <tbody>
            {rules.map((r) => (
              <tr key={r.ruleId} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                <th scope="row" className="px-400 py-300 text-left font-medium">
                  <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/rules/${encodeURIComponent(r.ruleId)}`)}>
                    {r.ruleName ?? r.ruleId}
                  </a>
                  <span className="mt-100 block text-200 font-normal text-muted-foreground">
                    <span className="id-plate">{r.ruleId}</span>
                    {r.shownVersion !== null ? ` · version ${r.shownVersion}` : ''}
                    {r.hasDraft ? ' · a newer draft exists' : ''}
                  </span>
                </th>
                <td className="px-400 py-300">
                  <span className={ruleStatusBadge(r.catalogStatus)}>{ruleStatusLabel(r.catalogStatus)}</span>
                </td>
                <td className="px-400 py-300">{r.severity ? <span className={severityBadge(r.severity)}>{r.severity}</span> : BLANK}</td>
                <td className="px-400 py-300" title={requestModeHint(r.requestMode)}>
                  {requestModeLabel(r.requestMode)}
                </td>
                <td className="px-400 py-300">
                  {r.entityType ? <span className="text-200 text-muted-foreground">{r.entityType.toLowerCase()}: </span> : null}
                  {classesText(r.classes)}
                </td>
                <td className="px-400 py-300">
                  {r.lastRunStatus ? (
                    <span className="flex flex-col gap-100">
                      <span className={runStatusBadge(r.lastRunStatus)}>{r.lastRunStatus.toLowerCase()}</span>
                      <span className="text-200 text-muted-foreground">{formatUtc(r.lastRunAtUtc)}</span>
                    </span>
                  ) : (
                    <span className="text-muted-foreground">never run</span>
                  )}
                </td>
                <td className="px-400 py-300 text-right tabular-nums">
                  {r.validRunId === null ? (
                    BLANK
                  ) : (
                    <span title={`${r.resultCount ?? 0} findings on ${r.objectCount ?? 0} objects in the last successful run`}>
                      {r.resultCount ?? 0}
                    </span>
                  )}
                </td>
                <td className="px-400 py-300 text-right tabular-nums">
                  {r.validRunId === null || r.requestMode !== 'CREATE_REQUEST' ? (
                    BLANK
                  ) : (
                    <span title={`${r.requestsCreated ?? 0} created, ${r.requestsSuppressed ?? 0} already requested or blocked`}>
                      {r.requestsCreated ?? 0}
                      {(r.requestsSuppressed ?? 0) > 0 ? <span className={`${badge.neutral} ml-100`}>+{r.requestsSuppressed} held</span> : null}
                    </span>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
