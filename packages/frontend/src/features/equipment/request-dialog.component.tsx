import { useId, useState } from 'react';

import { Modal } from '@/components/modal.component';
import { hrefFor } from '@/app/router';
import { badge, button, input } from '@/components/ui';
import { errorText } from '@/lib/act-answer';
import { BLANK } from '@/lib/format';

import { checkAgainstRules, submitChangeRequest, type CreateAnswer, type EntityRef, type RuleFinding, type TargetValue } from './change-request-api';
import {
  REASON_MAX,
  buildCreateArguments,
  canSubmit,
  sameValue,
  valueHint,
  valueProblem,
  validationChanges,
  valuesFor,
  type TargetChoice,
  type TargetGroup,
} from './request-dialog-model';

const GROUP_LABEL: Record<TargetGroup, string> = { FIELDS: 'Fields', CHARACTERISTICS: 'Characteristics', CLASSES: 'Classes' };

export interface RequestDialogProps {
  /** The object the request is about, and what the page calls it (Tech ID, number, FLOC). */
  entity: EntityRef;
  title: string;
  /** Every target the server offered for the object; the ones the person may not request are left out of the picker. */
  choices: readonly TargetChoice[];
  values: readonly TargetValue[];
  /** The target to start on (the row's pencil button), or null to let the person pick. */
  initialTargetCode: string | null;
  /** APP-5 "Fix" on a rule badge: the value and the reason the form starts with (the person may change both). */
  initialValue?: string;
  initialReason?: string;
  onClose: () => void;
  /** Called once when a NEW request was created (not for a suppressed duplicate), so the page can reload its list. */
  onCreated: () => void;
}

/**
 * S-5 "Request change" (POC-APP-09; the client's compressor pattern, REF-15 and REF-18; MIG-3: targets): choose a target, see the
 * current value read-only, give the new value and a reason, and Submit stays disabled until the value differs.
 *
 * The browser only collects and hints; `app.usp_request_create` decides. Its refusal text appears inside the dialog
 * and the dialog stays open. MIG-7 (D-38): before the first submit of a value, the published rules check it; what they
 * find is shown as advice, and "Submit anyway" sends the request (a failing check never stops a submission). A request that already exists (same change, or a different value for the same field) is
 * not an error: the server answers with the OTHER request, shown with a link.
 */
export function RequestDialog({ entity, title, choices, values, initialTargetCode, initialValue = '', initialReason = '', onClose, onCreated }: RequestDialogProps) {
  const ids = useId();
  const available = choices.filter((c) => c.unavailableReason === null);
  const [targetCode, setTargetCode] = useState(() => (available.some((c) => c.targetCode === initialTargetCode) ? (initialTargetCode ?? '') : ''));
  const startsOnTarget = available.some((c) => c.targetCode === initialTargetCode);
  const [newValue, setNewValue] = useState(() => (startsOnTarget ? initialValue : ''));
  const [reason, setReason] = useState(initialReason);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [answer, setAnswer] = useState<CreateAnswer | null>(null);
  // The advisory rule check: the change it was run for, and what it found.
  const [advice, setAdvice] = useState<{ key: string; findings: RuleFinding[] } | null>(null);

  const field = available.find((c) => c.targetCode === targetCode) ?? null;
  const listed = field === null ? [] : valuesFor(values, field.targetCode);
  const allowed = listed.map((v) => v.value);
  const problem = field === null ? null : valueProblem(field, newValue, allowed);
  const unchanged = field !== null && newValue.trim() !== '' && sameValue(field, newValue);
  const ready = canSubmit(field, newValue, reason, allowed);

  const adviceKey = field === null ? '' : `${field.targetCode}|${newValue.trim()}`;
  const advised = advice !== null && advice.key === adviceKey && advice.findings.length > 0;

  async function submit() {
    if (field === null || !ready || busy) return;
    setBusy(true);
    setError(null);
    try {
      if (advice === null || advice.key !== adviceKey) {
        let findings: RuleFinding[] = [];
        try {
          findings = (await checkAgainstRules(validationChanges(entity, field, newValue))) ?? [];
        } catch {
          findings = []; // advisory only: a check that cannot run never stops the request
        }
        setAdvice({ key: adviceKey, findings });
        if (findings.length > 0) return; // show the advice; the next click is "Submit anyway"
      }
      const result = await submitChangeRequest(buildCreateArguments(entity, field, newValue, reason));
      setAnswer(result);
      if (result.outcome === 'CREATED') onCreated();
    } catch (failure) {
      // A refusal ("only an admin may ...", "the value is not in the allowed list") or a failure: keep the form open.
      setError(errorText(failure));
    } finally {
      setBusy(false);
    }
  }

  if (answer !== null) {
    return (
      <Modal
        title="Change request"
        onClose={onClose}
        footer={
          <button type="button" data-autofocus className={button.primary} onClick={onClose}>
            Close
          </button>
        }
      >
        <Outcome answer={answer} />
      </Modal>
    );
  }

  const valueId = `${ids}-value`;
  const hintId = `${ids}-hint`;
  const reasonId = `${ids}-reason`;

  return (
    <Modal
      title={`Request a change to ${title}`}
      onClose={onClose}
      busy={busy}
      size="lg"
      footer={
        <>
          <button type="button" className={button.secondary} onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button type="button" className={button.primary} onClick={() => void submit()} disabled={!ready || busy}>
            {busy ? 'Submitting…' : advised ? 'Submit anyway' : 'Submit request'}
          </button>
        </>
      }
    >
      <form
        className="space-y-400"
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <div>
          <label htmlFor={`${ids}-field`} className="text-200 font-medium">
            What to change
          </label>
          <select
            id={`${ids}-field`}
            className={`${input} mt-100`}
            value={targetCode}
            disabled={busy}
            onChange={(event) => {
              setTargetCode(event.target.value);
              setNewValue('');
              setError(null);
            }}
          >
            <option value="">Choose a field, characteristic or class</option>
            {(['FIELDS', 'CHARACTERISTICS', 'CLASSES'] as const).map((g) => {
              const inGroup = available.filter((c) => c.group === g);
              return inGroup.length === 0 ? null : (
                <optgroup key={g} label={GROUP_LABEL[g]}>
                  {inGroup.map((c) => (
                    <option key={c.targetCode} value={c.targetCode}>
                      {c.label}
                    </option>
                  ))}
                </optgroup>
              );
            })}
          </select>
          {available.length === 0 ? <p className="mt-100 text-200 text-muted-foreground">Nothing on this object can be requested by you.</p> : null}
        </div>

        {field !== null ? (
          <>
            <dl className="grid gap-300 rounded-md bg-muted px-300 py-300 sm:grid-cols-2">
              <div>
                <dt className="text-200 text-muted-foreground">Current value</dt>
                <dd className="mt-100 break-words text-300">
                  {field.current ? (
                    <span className="id-plate">{field.unit ? `${field.current} ${field.unit}` : field.current}</span>
                  ) : (
                    <span className="text-muted-foreground">{BLANK} (blank)</span>
                  )}
                </dd>
              </div>
              <div>
                <dt className="text-200 text-muted-foreground">Answers first, signs off second</dt>
                <dd className="mt-100 text-300">
                  {field.responsibleRole && field.accountableRole ? (
                    <span>
                      {field.responsibleRole} <span aria-hidden="true">→</span>
                      <span className="sr-only"> then </span> {field.accountableRole}
                    </span>
                  ) : (
                    <span className={badge.warning} title="No approval route matches this field. An admin sees it on the route check.">
                      no route
                    </span>
                  )}
                </dd>
              </div>
            </dl>

            <div>
              <label htmlFor={valueId} className="text-200 font-medium">
                New value
              </label>
              {field.valuesFromList ? (
                <select
                  id={valueId}
                  className={`${input} mt-100`}
                  value={newValue}
                  disabled={busy}
                  aria-describedby={hintId}
                  onChange={(event) => setNewValue(event.target.value)}
                >
                  <option value="">Choose a value</option>
                  {listed.map((v) => (
                    <option key={v.value} value={v.value}>
                      {v.description && v.description !== v.value ? `${v.value} (${v.description})` : v.value}
                    </option>
                  ))}
                </select>
              ) : (
                <input
                  id={valueId}
                  type="text"
                  className={`${input} mt-100`}
                  inputMode={field.dataType === 'DECIMAL' || field.dataType === 'INTEGER' ? 'decimal' : 'text'}
                  autoComplete="off"
                  value={newValue}
                  disabled={busy}
                  aria-describedby={hintId}
                  aria-invalid={problem !== null}
                  onChange={(event) => setNewValue(event.target.value)}
                />
              )}
              <p id={hintId} className={`mt-100 text-200 ${problem !== null || unchanged ? 'text-destructive' : 'text-muted-foreground'}`}>
                {problem ?? (unchanged ? 'This is the value it already has: type a different one.' : valueHint(field))}
              </p>
            </div>

            <div>
              <label htmlFor={reasonId} className="text-200 font-medium">
                Reason for the change
              </label>
              <textarea
                id={reasonId}
                className={`${input} mt-100`}
                rows={3}
                maxLength={REASON_MAX}
                value={reason}
                disabled={busy}
                onChange={(event) => setReason(event.target.value)}
              />
              <p className="mt-100 text-right text-200 text-muted-foreground" aria-live="off">
                {reason.length} / {REASON_MAX}
              </p>
            </div>
          </>
        ) : null}

        {advised ? <RuleAdvice findings={advice.findings} /> : null}

        {error !== null ? (
          <p role="alert" className="rounded-md border border-destructive bg-card px-300 py-200 text-300">
            {error}
          </p>
        ) : null}
      </form>
    </Modal>
  );
}

function Outcome({ answer }: { answer: CreateAnswer }) {
  const link =
    answer.requestId !== null ? (
      <a className="id-plate text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${answer.requestId}`)}>
        {answer.requestRef ?? `Request ${answer.requestId}`}
      </a>
    ) : null;

  if (answer.outcome === 'CREATED') {
    return (
      <div role="status" className="space-y-200 text-300">
        <p className={`${badge.success} text-300`}>Request created</p>
        <p>
          Request {link} was created. It now waits for <strong>{answer.responsibleGroup ?? 'the responsible group'}</strong>, then for{' '}
          <strong>{answer.accountableGroup ?? 'the accountable group'}</strong>.
        </p>
      </div>
    );
  }
  if (answer.outcome === 'DUPLICATE_SUPPRESSED') {
    return (
      <div role="status" className="space-y-200 text-300">
        <p className={`${badge.info} text-300`}>Already requested</p>
        <p>An open request already proposes this change: {link}. Nothing new was created.</p>
      </div>
    );
  }
  if (answer.outcome === 'BLOCKED_INCOMPATIBLE') {
    return (
      <div role="status" className="space-y-200 text-300">
        <p className={`${badge.warning} text-300`}>Blocked by another request</p>
        <p>Another open request proposes a different value for this target: {link}. Nothing new was created.</p>
      </div>
    );
  }
  return (
    <p role="status" className="text-300">
      The server answered &ldquo;{answer.outcome ?? 'nothing'}&rdquo;. Nothing new was created.
    </p>
  );
}

/** What the published rules say about the change (advisory, D-38): the person may still submit. */
function RuleAdvice({ findings }: { findings: readonly RuleFinding[] }) {
  return (
    <section aria-label="What the rules say" className="space-y-200 rounded-md border border-border bg-warning px-300 py-200 text-warning-foreground">
      <p className="text-300 font-medium">
        {findings.length === 1 ? 'A business rule flags this change.' : `${findings.length} business rule findings on this change.`} You can still submit it.
      </p>
      <ul className="list-disc space-y-100 pl-400 text-200">
        {findings.map((f, i) => (
          <li key={`${f.ruleId}|${i}`}>
            <span className="font-medium">{f.severity ?? 'WARN'}</span> {f.ruleName ?? f.ruleId}: {f.violationDescription ?? 'flagged'}
            {f.proposedValue ? ` (the rule proposes ${f.proposedValue})` : ''}
          </li>
        ))}
      </ul>
    </section>
  );
}
