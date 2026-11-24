import { Wrench } from 'lucide-react';

import { hrefFor } from '@/app/router';
import { badge, button, card } from '@/components/ui';
import { BLANK, formatUtc } from '@/lib/format';

import { fixReason, requestModeLabel, severityBadge, verdictBadge, verdictLabel } from '../rules/rules-model';

import type { RuleStatusRow } from './equipment-api';
import { fixBlock, type FixStart } from './rule-badges-model';

/**
 * S-5 rule badges (APP-5; the client's Valid / Invalid cards, REF-14): one card per rule in force that applies to the
 * equipment, with the latest successful run's verdict. An Invalid card says what the rule found and offers "Fix",
 * which opens the request dialog on the rule's target with the rule's proposal and a reason already filled in.
 */
export function RuleBadges({
  rows,
  requestBlock,
  offered,
  onFix,
}: {
  rows: readonly RuleStatusRow[];
  requestBlock: (targetCode: string | null) => string | null;
  offered: (code: string) => boolean;
  onFix: (start: FixStart) => void;
}) {
  const invalid = rows.filter((r) => r.ruleStatus === 'INVALID').length;
  return (
    <section aria-labelledby="rules-title" className="space-y-300">
      <div className="flex flex-wrap items-baseline justify-between gap-200">
        <h2 id="rules-title" className="text-400 font-semibold">
          Rule checks
        </h2>
        <p className="text-200 text-muted-foreground">
          {rows.length === 0
            ? 'No rule in force applies to this equipment.'
            : `${invalid} of ${rows.length} rule${rows.length === 1 ? '' : 's'} flag this equipment.`}{' '}
          <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/rules')}>
            All rules
          </a>
        </p>
      </div>
      {rows.length > 0 ? (
        <ul className="grid gap-300 md:grid-cols-2 xl:grid-cols-3">
          {rows.map((r) => (
            <li key={r.ruleId}>
              <Badge row={r} block={fixBlock(r, requestBlock, offered)} onFix={onFix} />
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  );
}

function Badge({ row: r, block, onFix }: { row: RuleStatusRow; block: string | null; onFix: (start: FixStart) => void }) {
  const invalid = r.ruleStatus === 'INVALID';
  return (
    <article className={`${card} flex h-full flex-col gap-200 p-400`} aria-label={`${r.ruleName ?? r.ruleId}: ${verdictLabel(r.ruleStatus)}`}>
      <div className="flex items-start justify-between gap-200">
        <a className="font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/rules/${encodeURIComponent(r.ruleId)}`)}>
          {r.ruleName ?? r.ruleId}
        </a>
        <span className={verdictBadge(r.ruleStatus)}>{verdictLabel(r.ruleStatus)}</span>
      </div>
      <p className="flex flex-wrap gap-100 text-200">
        {r.severity ? <span className={severityBadge(r.severity)}>{r.severity}</span> : null}
        <span className={badge.neutral}>{requestModeLabel(r.requestMode)}</span>
      </p>

      {invalid ? (
        <>
          <p className="text-300">
            {r.violationDescription ?? 'Flagged by the rule.'}
            {r.resultCount > 1 ? <span className="text-muted-foreground"> ({r.resultCount} findings; the first is shown)</span> : null}
          </p>
          {r.note ? <p className="text-200 text-muted-foreground">{r.note}</p> : null}
          <dl className="grid grid-cols-2 gap-200 text-200">
            <div>
              <dt className="text-muted-foreground">Now</dt>
              <dd className="mt-100 break-words">{r.currentValue ? <span className="id-plate">{r.currentValue}</span> : BLANK}</dd>
            </div>
            <div>
              <dt className="text-muted-foreground">Rule proposes</dt>
              <dd className="mt-100 break-words">{r.proposedValue ? <span className="id-plate">{r.proposedValue}</span> : 'a value from the field'}</dd>
            </div>
          </dl>
          <div className="mt-auto flex flex-wrap items-center justify-between gap-200 pt-200">
            {r.requestId !== null ? (
              <a className="text-300 text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${r.requestId}`)}>
                {r.requestRef ?? `Request ${r.requestId}`}
                {r.requestStatus ? <span className="text-muted-foreground"> · {r.requestStatus.toLowerCase().replace(/_/g, ' ')}</span> : null}
              </a>
            ) : (
              <span className="text-200 text-muted-foreground">{r.fixTargetLabel ? `Field: ${r.fixTargetLabel}` : 'No request yet'}</span>
            )}
            {r.requestId === null ? (
              <button
                type="button"
                className={button.small}
                disabled={block !== null}
                title={block ?? 'Open a change request for this finding'}
                onClick={() => {
                  if (block === null && r.fixTargetCode !== null) {
                    onFix({ targetCode: r.fixTargetCode, value: r.fixValue ?? '', reason: fixReason(r.ruleId, r.violationDescription) });
                  }
                }}
              >
                <Wrench aria-hidden="true" className="icon-size-100" />
                Fix
              </button>
            ) : null}
          </div>
        </>
      ) : (
        <p className="mt-auto text-200 text-muted-foreground">
          {r.ruleStatus === 'NOT_RUN' ? 'The rule has not run yet.' : `Checked ${formatUtc(r.checkedAtUtc)}.`}
        </p>
      )}
    </article>
  );
}
