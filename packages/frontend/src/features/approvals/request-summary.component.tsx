import { ArrowRight, Check, Minus, TriangleAlert, X } from 'lucide-react';
import { useId, type ReactNode } from 'react';

import { badge, card } from '@/components/ui';
import { BLANK, formatUtc, isBlank, orBlank } from '@/lib/format';
import { targetText } from '@/lib/request-status';

import type { CheckRow, DetailRow, RequestView } from './request-api';
import { actorText, checkLabel, oldValueMismatch, summarizeChecks, valueText } from './request-model';

/**
 * The two cards above the tabs of S-3: what is proposed (the value the requester saw, the proposed value and the
 * approval checks at a glance) and why (the reason, who raised it and when). Both are made of fields the request
 * tab already showed; nothing here is read from anywhere new. The full checks table, its "Check again" button and
 * the golden record stay on the Equipment & FLOC tab.
 */

type Tone = 'old' | 'new';

const TONE: Readonly<Record<Tone, { box: string; text: string }>> = {
  old: { box: 'border-danger-border bg-danger-bg', text: 'text-danger-text' },
  new: { box: 'border-success-border bg-success', text: 'text-success-foreground' },
};

/** One side of the change: red for what the requester saw, green for what is proposed. */
function ChangeBox({ tone, label, value }: { tone: Tone; label: string; value: string }) {
  return (
    <div className={`min-w-0 rounded-md border px-300 py-200 ${TONE[tone].box}`}>
      <p className="text-200 font-medium uppercase leading-200 tracking-wide text-muted-foreground">{label}</p>
      <p className={`mt-100 break-words font-monospace text-300 font-medium leading-300 ${value === BLANK ? 'text-muted-foreground' : TONE[tone].text}`}>{value}</p>
    </div>
  );
}

/** Pass is quiet, a failure is red, anything not checked is quiet too (the checks table says which is which). */
function chipOf(status: string): { className: string; Icon: typeof Check; said: string } {
  if (status === 'PASS') return { className: badge.neutral, Icon: Check, said: 'passed' };
  if (status === 'FAIL') return { className: badge.danger, Icon: X, said: 'failed' };
  return { className: badge.neutral, Icon: Minus, said: 'not checked' };
}

function CheckChips({ checks }: { checks: readonly CheckRow[] }) {
  if (checks.length === 0) return null;
  const summary = summarizeChecks(checks);
  const rows = [...checks].sort((a, b) => a.order - b.order);
  return (
    <div className="mt-300 border-t border-divider pt-300">
      <div className="space-y-200">
        <h3 className="text-300 font-medium">
          Approval checks <span className="font-normal text-muted-foreground tabular-nums">{summary.pass} of {checks.length} passed</span>
        </h3>
        <ul className="flex flex-wrap items-center gap-200" aria-label="Approval checks">
          {rows.map((row) => {
            const chip = chipOf(row.checkStatus);
            return (
              <li key={row.code}>
                <span className={chip.className} title={row.message}>
                  <chip.Icon aria-hidden="true" className="mr-100 icon-size-100" />
                  {checkLabel(row.code)}
                  <span className="sr-only">: {chip.said}</span>
                </span>
              </li>
            );
          })}
        </ul>
      </div>
    </div>
  );
}

export interface ProposedChangeProps {
  view: RequestView;
  /** The checks now on screen (the page keeps them, so the chips, the table and the decision buttons never disagree). */
  checks: readonly CheckRow[];
}

/** "What is proposed": the field, where the request came from, the two values, a warning if gold moved, the checks. */
export function ProposedChange({ view, checks }: ProposedChangeProps) {
  const id = useId();
  const { request, gold } = view;
  const unit = gold?.targetUnit ?? null;
  const mismatch = oldValueMismatch(checks);
  const plate = request.columnName || request.characteristicName ? (request.columnName ?? `${request.className ?? ''} ${request.characteristicName ?? ''}`.trim()) : null;

  return (
    <section aria-labelledby={id} className={`${card} p-400`}>
      <div className="flex flex-wrap items-start justify-between gap-200">
        <div className="min-w-0">
          <h2 id={id} className="text-400 font-semibold">
            What is proposed
          </h2>
          <p className="mt-100 text-200 text-muted-foreground">
            <span className="flex flex-wrap items-center gap-200">
              <span className="text-200 font-medium text-foreground">{orBlank(targetText(request))}</span>
              {plate !== null ? (
                <span className="id-plate" title="The gold column or class characteristic this changes">
                  {plate}
                </span>
              ) : null}
            </span>
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-200">
          <span className={badge.info} title="Where the request came from">
            {request.sourceLabel}
          </span>
        </div>
      </div>

      <div className="mt-300">
        <div className="grid items-center justify-start gap-200 md:grid-cols-[16rem_auto_16rem]">
          <ChangeBox tone="old" label="Value the requester saw" value={valueText(request.oldValue, unit)} />
          <ArrowRight role="img" aria-label="changes to" className="mx-auto icon-size-200 rotate-90 text-muted-foreground md:rotate-0" />
          <ChangeBox tone="new" label="Proposed value" value={valueText(request.newValue, unit)} />
        </div>

        {mismatch !== null ? (
          <p role="alert" className="mt-300 flex flex-wrap items-center gap-200 rounded-md border border-border bg-card px-300 py-200 text-250">
            <TriangleAlert aria-hidden="true" className="icon-size-200 shrink-0 text-warning-foreground" />
            <span>
              <span className="font-semibold">The golden value changed after this request was raised:</span> {mismatch}
            </span>
          </p>
        ) : null}

        <CheckChips checks={checks} />
      </div>
    </section>
  );
}

function Fact({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="min-w-0">
      <dt className="text-200 text-muted-foreground">{label}</dt>
      <dd className="break-words">{children}</dd>
    </div>
  );
}

/** "Why this change": the reason as a quotation, then who raised it, when, and whether a rule found it. */
export function WhyChange({ request }: { request: DetailRow }) {
  const id = useId();
  return (
    <section aria-labelledby={id} className={`${card} p-400`}>
      <h2 id={id} className="text-400 font-semibold">
        Why this change
      </h2>
      <div className="mt-300">
        <h3 className="sr-only">Reason</h3>
        {isBlank(request.reason) ? (
          <p className="text-300 text-muted-foreground">{BLANK}</p>
        ) : (
          <blockquote className="mt-200 border-l-2 border-ring pl-300 text-400 leading-400">“{request.reason}”</blockquote>
        )}
        <dl className="mt-400 grid gap-300 border-t border-divider pt-300 text-300 sm:grid-cols-3">
          <Fact label="Raised by">
            {request.sourceLabel} <span className="text-muted-foreground">by {actorText(request.requestedBy)}</span>
          </Fact>
          <Fact label="Submitted">{formatUtc(request.requestedAtUtc)}</Fact>
          <Fact label="Detected by a rule">{request.detectedAtUtc ? formatUtc(request.detectedAtUtc) : 'Not from a rule'}</Fact>
        </dl>
      </div>
    </section>
  );
}
