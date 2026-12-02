import { ChevronRight, Wrench } from 'lucide-react';
import { Fragment, useId, useState } from 'react';

import { hrefFor } from '@/app/router';
import { button, card } from '@/components/ui';
import { BLANK, formatUtc } from '@/lib/format';
import { statusBadge } from '@/lib/request-status';

import { severityBadge, verdictBadge, verdictLabel } from '../rules/rules-model';

import type { RuleStatusRow } from './equipment-api';
import { fixBlock, fixStart, type FixStart } from './rule-badges-model';

/** Rule, Verdict, Severity and Finding; the detail row under an opened rule spans all of them. */
const COLUMNS = 4;

/**
 * S-5 rule checks (APP-5; the client's Valid / Invalid cards, REF-14): one table row per rule in force that applies to
 * the equipment, with the latest successful run's verdict, severity and what the rule found. Clicking a row opens the
 * rest underneath it: the note, the value now and the one the rule proposes, the request already raised (or the field
 * it would change) and, on an Invalid rule, "Fix", which opens the request dialog on the rule's target with the rule's
 * proposal and a reason already filled in. A Valid or Not-run rule says there when it was checked.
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
    <section aria-labelledby="rules-title" className={`${card} overflow-hidden`}>
      <div className="border-b border-border px-400 py-300">
        <h2 id="rules-title" className="text-400 font-semibold">
          Rule checks
        </h2>
        <p className="mt-100 text-200 text-muted-foreground">
          {rows.length === 0
            ? 'No rule in force applies to this equipment.'
            : `${invalid} of ${rows.length} rule${rows.length === 1 ? '' : 's'} flag this equipment.`}{' '}
          <a className="text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/rules')}>
            All rules
          </a>
        </p>
      </div>
      {rows.length > 0 ? (
        <div className="overflow-x-auto">
          <table className="w-full border-collapse text-250 leading-250">
            <caption className="sr-only">The rules in force for this equipment and their latest verdicts. Open a rule to see the rest.</caption>
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-400 py-200 font-semibold">Rule</th>
                <th scope="col" className="px-400 py-200 font-semibold">Verdict</th>
                <th scope="col" className="px-400 py-200 font-semibold">Severity</th>
                <th scope="col" className="px-400 py-200 font-semibold">Finding</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <RuleRow key={r.ruleId} row={r} block={fixBlock(r, requestBlock, offered)} onFix={onFix} />
              ))}
            </tbody>
          </table>
        </div>
      ) : null}
    </section>
  );
}

function RuleRow({ row: r, block, onFix }: { row: RuleStatusRow; block: string | null; onFix: (start: FixStart) => void }) {
  const [open, setOpen] = useState(false);
  const detailId = useId();
  const name = r.ruleName ?? r.ruleId;
  const invalid = r.ruleStatus === 'INVALID';
  return (
    <Fragment>
      {/* The whole row opens and closes the detail. The chevron button is the keyboard and screen-reader way in: its
          click bubbles to the row, so it needs no handler of its own. */}
      <tr
        className={`cursor-pointer border-t border-divider align-top transition-colors hover:bg-row-hover ${open ? 'bg-row-hover' : ''}`}
        onClick={() => setOpen((was) => !was)}
      >
        <th scope="row" className="px-400 py-300 text-left font-medium">
          <span className="flex items-start gap-200">
            <button
              type="button"
              className="-ml-100 shrink-0 rounded-md p-100 text-muted-foreground hover:bg-hover-overlay focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
              aria-expanded={open}
              aria-controls={open ? detailId : undefined}
              aria-label={`Details of ${name}`}
            >
              <ChevronRight aria-hidden="true" className={`icon-size-200 transition-transform motion-reduce:transition-none ${open ? 'rotate-90' : ''}`} />
            </button>
            <a
              className="text-brand-foreground underline-offset-2 hover:underline"
              href={hrefFor(`/rules/${encodeURIComponent(r.ruleId)}`)}
              onClick={(event) => event.stopPropagation()}
            >
              {name}
            </a>
          </span>
        </th>
        <td className="px-400 py-300">
          <span className={verdictBadge(r.ruleStatus)}>{verdictLabel(r.ruleStatus)}</span>
        </td>
        <td className="px-400 py-300">{r.severity ? <span className={severityBadge(r.severity)}>{r.severity}</span> : BLANK}</td>
        <td className="break-words px-400 py-300">
          {invalid ? (
            <>
              {r.violationDescription ?? 'Flagged by the rule.'}
              {r.resultCount > 1 ? <span className="text-muted-foreground"> ({r.resultCount} findings; the first is shown)</span> : null}
            </>
          ) : (
            BLANK
          )}
        </td>
      </tr>
      {open ? (
        <tr id={detailId} className="border-t border-divider bg-muted">
          <td colSpan={COLUMNS} className="px-400 py-300">
            {invalid ? <InvalidDetail row={r} block={block} onFix={onFix} /> : (
              <p className="text-200 text-muted-foreground">
                {r.ruleStatus === 'NOT_RUN' ? 'The rule has not run yet.' : `Checked ${formatUtc(r.checkedAtUtc)}.`}
              </p>
            )}
          </td>
        </tr>
      ) : null}
    </Fragment>
  );
}

function InvalidDetail({ row: r, block, onFix }: { row: RuleStatusRow; block: string | null; onFix: (start: FixStart) => void }) {
  return (
    <div className="space-y-300">
      {r.note ? <p className="text-200 text-muted-foreground">{r.note}</p> : null}
      <dl className="grid gap-300 text-200 sm:grid-cols-2">
        <div>
          <dt className="text-muted-foreground">Now</dt>
          <dd className="mt-100 break-words">{r.currentValue ? <span className="id-plate">{r.currentValue}</span> : BLANK}</dd>
        </div>
        <div>
          <dt className="text-muted-foreground">Rule proposes</dt>
          <dd className="mt-100 break-words">{r.proposedValue ? <span className="id-plate">{r.proposedValue}</span> : 'a value from the field'}</dd>
        </div>
      </dl>
      <div className="flex flex-wrap items-center justify-between gap-200">
        {r.requestId !== null ? (
          <a className="text-300 text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${r.requestId}`)}>
            {r.requestRef ?? `Request ${r.requestId}`}
            {r.requestStatus ? <span className="text-muted-foreground"> · {statusBadge(r.requestStatus).text.toLowerCase()}</span> : null}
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
              const start = block === null ? fixStart(r) : null;
              if (start !== null) onFix(start);
            }}
          >
            <Wrench aria-hidden="true" className="icon-size-100" />
            Fix
          </button>
        ) : null}
      </div>
    </div>
  );
}
