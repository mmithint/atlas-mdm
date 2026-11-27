import { hrefFor } from '@/app/router';
import { card } from '@/components/ui';
import { BLANK } from '@/lib/format';

import type { PreviewAnswer } from './rule-editor-api';
import { wouldBeBadge, wouldBeLabel } from './rule-editor-model';
import { requestModeLabel, targetText } from './rules-model';

/**
 * S-9 preview (POC-APP-16, AC-7, AC-11): what a rule version finds now and what each finding would become in the app,
 * worked out by the server by trying the requests and undoing them. Nothing is created.
 */
export function PreviewPanel({ answer }: { answer: PreviewAnswer }) {
  const counts: [string, number][] = [
    ['New requests', answer.wouldCreate],
    ['Need a value', answer.wouldNeedValue],
    ['Already requested', answer.duplicates],
    ['Rejected before', answer.rejectedBefore],
    ['Blocked', answer.blocked],
    ['Cannot be requested', answer.cannotRequest],
    ['Errors', answer.errors],
  ];
  return (
    <section aria-label="Preview" className={`${card} overflow-hidden`}>
      <div className="space-y-200 border-b border-border px-400 py-300">
        <h2 className="text-400 font-semibold">Preview: what version {answer.ruleVersion ?? '?'} would do now</h2>
        <p className="text-300">
          {answer.rowCount} finding{answer.rowCount === 1 ? '' : 's'}, {requestModeLabel(answer.requestMode)}. Nothing was created: the outcome below is
          what a run would give today.
        </p>
        {answer.previewError ? (
          <p role="alert" className="text-300">
            {answer.previewError}
          </p>
        ) : null}
        {answer.requestMode === 'CREATE_REQUEST' ? (
          <dl className="flex flex-wrap gap-400">
            {counts.map(([label, n]) => (
              <div key={label}>
                <dt className="text-200 text-muted-foreground">{label}</dt>
                <dd className="text-400 font-semibold tabular-nums">{n}</dd>
              </div>
            ))}
          </dl>
        ) : null}
      </div>
      {answer.rows.length === 0 ? (
        <p className="px-400 py-300 text-300 text-muted-foreground">The rule finds nothing now.</p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full min-w-max border-collapse text-250 leading-250">
            <caption className="sr-only">What each finding would become</caption>
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-400 py-200 font-semibold">Object</th>
                <th scope="col" className="px-400 py-200 font-semibold">Field</th>
                <th scope="col" className="px-400 py-200 font-semibold">Now</th>
                <th scope="col" className="px-400 py-200 font-semibold">Proposed</th>
                <th scope="col" className="px-400 py-200 font-semibold">Would be</th>
              </tr>
            </thead>
            <tbody>
              {answer.rows.map((r, i) => (
                <tr key={`${r.atlasEntityId}|${i}`} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                  <th scope="row" className="px-400 py-300 text-left font-normal">
                    {r.entityType === 'EQUIPMENT' ? (
                      <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/equipment/${r.atlasEntityId}`)}>
                        {r.atlasEntityId}
                      </a>
                    ) : (
                      <span className="font-mono">{r.atlasEntityId}</span>
                    )}
                    {r.profitCenterName ? <span className="block text-200 text-muted-foreground">{r.profitCenterName}</span> : null}
                  </th>
                  <td className="px-400 py-300">{targetText(r)}</td>
                  <td className="px-400 py-300">{r.currentValue ?? BLANK}</td>
                  <td className="px-400 py-300">{r.proposedValue ?? <span className="text-muted-foreground">needs a value</span>}</td>
                  <td className="px-400 py-300">
                    <span className={wouldBeBadge(r.wouldBe)}>{wouldBeLabel(r.wouldBe)}</span>
                    {r.requestRef ? <span className="block text-200 text-muted-foreground">{r.requestRef}</span> : null}
                    {r.message ? <span className="block text-200 text-muted-foreground">{r.message}</span> : null}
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
