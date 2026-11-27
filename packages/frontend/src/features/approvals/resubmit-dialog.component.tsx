import { useId, useState } from 'react';

import { Modal } from '@/components/modal.component';
import { button, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';

import { valueHint, valuesFor } from '../equipment/request-dialog-model';

import { fetchValueRules, resubmit, type DetailRow } from './request-api';
import { valueText, type ResultBanner } from './request-model';
import { COMMENT_MAX, REASON_MAX, VALUE_MAX, changedReason, resubmitBanner, resubmitProblem, valueIsFixed, type ResubmitMode } from './resubmit-model';

export interface ResubmitDialogProps {
  request: DetailRow;
  /** RESUBMIT: a returned request, corrected and sent back. PROVIDE: a "Needs a value" rule request gets its value. */
  mode: ResubmitMode;
  onClose: () => void;
  /** Called after the server accepted it, with the sentence to show; the page then reloads the request. */
  onDone: (banner: ResultBanner) => void;
}

/**
 * REQ-07 (D-76): Resubmit and Provide value, with their confirm step. The value is entered by the request dialog's rules
 * for the request's target (a drop-down when the target has a list, else typed and hinted by type and length); when
 * those rules cannot be read the value is free text and the server checks it. `app.usp_request_resubmit` decides.
 */
export function ResubmitDialog({ request, mode, onClose, onDone }: ResubmitDialogProps) {
  const ids = useId();
  const rules = useLoad(`resubmit-rules:${request.requestId}`, () => fetchValueRules(request));
  const [value, setValue] = useState('');
  const [comment, setComment] = useState('');
  // REQ-07: the person may correct the reason too; it starts as the request's reason.
  const [reason, setReason] = useState(request.reason ?? '');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const ready = rules.status === 'ready' ? rules.data : null;
  const target = ready?.target ?? null;
  const listed = target === null || ready === null ? [] : valuesFor(ready.values, target.targetCode);
  const allowed = listed.map((v) => v.value);
  const fixed = valueIsFixed(request);
  const problem = fixed ? resubmitProblem(mode, '', comment, null, [], reason) : resubmitProblem(mode, value, comment, target, allowed, reason);
  const typed = value.trim() !== '';
  const canSend = !busy && rules.status === 'ready' && (fixed ? mode === 'RESUBMIT' : true) && problem === null;
  const proposed = valueText(request.newValue);
  const label = request.targetLabel || request.fieldCode || 'Change';

  const send = async () => {
    if (!canSend) return;
    setBusy(true);
    setError(null);
    try {
      const answer = await resubmit(request.requestId, fixed ? '' : value.trim(), comment.trim(), changedReason(request.reason, reason));
      onDone(resubmitBanner(mode, answer.requestRef ?? request.requestRef, request.responsibleGroup, answer.newValue));
    } catch (e) {
      setError(errorText(e));
      setBusy(false);
    }
  };

  const valueId = `${ids}-value`;
  const hintId = `${ids}-hint`;
  const commentId = `${ids}-comment`;
  const reasonId = `${ids}-reason`;
  const showProblem = problem !== null && (typed || mode === 'RESUBMIT');

  return (
    <Modal
      title={mode === 'PROVIDE' ? `Provide the value for ${request.requestRef}` : `Resubmit ${request.requestRef}`}
      onClose={onClose}
      busy={busy}
      size="lg"
      footer={
        <>
          <button type="button" className={button.secondary} onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button type="button" className={button.primary} disabled={!canSend} onClick={() => void send()}>
            {busy ? 'Sending…' : mode === 'PROVIDE' ? 'Send the value' : 'Resubmit'}
          </button>
        </>
      }
    >
      <div className="space-y-300">
        <p className="text-300">
          {label}: <span className="id-plate">{valueText(request.oldValue)}</span> <span aria-hidden="true">→</span>
          <span className="sr-only"> to </span> <span className="id-plate">{proposed}</span>
        </p>
        <p className="text-300 text-muted-foreground">
          {mode === 'PROVIDE'
            ? 'A rule flagged this field without proposing a value. The value you give becomes the proposed value, and the request goes to '
            : 'Resubmitting sends the request back to '}
          <strong>{request.responsibleGroup}</strong> (first stage). Both stages approve it again; earlier decisions stay in the history.
        </p>

        {rules.status === 'loading' ? <p className="text-200 text-muted-foreground">Reading what the field accepts…</p> : null}
        {rules.status === 'error' ? (
          <p className="text-200 text-muted-foreground">
            What the field accepts could not be read ({rules.message}).{' '}
            <button type="button" className={button.small} onClick={rules.retry}>
              Try again
            </button>
          </p>
        ) : null}

        {rules.status === 'ready' && fixed ? (
          <p className="text-300 text-muted-foreground">The value of a class addition is the class itself, so it is sent back as it is.</p>
        ) : null}

        {rules.status === 'ready' && !fixed ? (
          <div>
            <label htmlFor={valueId} className="text-300 font-medium">
              {mode === 'PROVIDE' ? 'Value (required)' : 'Corrected value (optional)'}
            </label>
            {target !== null && target.valuesFromList ? (
              <select
                id={valueId}
                className={`${input} mt-100`}
                value={value}
                disabled={busy}
                aria-describedby={hintId}
                onChange={(event) => setValue(event.target.value)}
              >
                <option value="">{mode === 'PROVIDE' ? 'Choose a value' : `Keep the proposed value (${proposed})`}</option>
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
                autoComplete="off"
                maxLength={VALUE_MAX}
                value={value}
                disabled={busy}
                aria-describedby={hintId}
                aria-invalid={showProblem}
                inputMode={target !== null && (target.dataType === 'DECIMAL' || target.dataType === 'INTEGER') ? 'decimal' : 'text'}
                onChange={(event) => setValue(event.target.value)}
              />
            )}
            <p id={hintId} className={`mt-100 text-200 ${showProblem ? 'text-destructive' : 'text-muted-foreground'}`}>
              {showProblem
                ? problem
                : `${target !== null ? valueHint(target) : 'Type the value; the server checks it against the field.'}${
                    mode === 'RESUBMIT' ? ` Leave it empty to keep ${proposed}.` : ''
                  }`}
            </p>
            {ready?.problem ? <p className="mt-100 text-200 text-muted-foreground">The allowed values could not be read ({ready.problem}); the server checks the value.</p> : null}
          </div>
        ) : null}

        <div>
          <label htmlFor={reasonId} className="text-300 font-medium">
            Reason for the change
          </label>
          <textarea
            id={reasonId}
            className={`${input} mt-100`}
            rows={2}
            value={reason}
            maxLength={REASON_MAX}
            disabled={busy}
            onChange={(event) => setReason(event.target.value)}
          />
          <p className="mt-100 text-200 text-muted-foreground">Correct it if needed; left as it is (or empty), the request keeps its reason.</p>
        </div>

        <div>
          <label htmlFor={commentId} className="text-300 font-medium">
            Comment (optional, kept in the history)
          </label>
          <textarea
            id={commentId}
            className={`${input} mt-100 min-h-24`}
            value={comment}
            maxLength={COMMENT_MAX}
            disabled={busy}
            placeholder={mode === 'RESUBMIT' ? 'What you corrected, and why' : 'Where the value comes from'}
            onChange={(event) => setComment(event.target.value)}
          />
          <p className="mt-100 text-200 text-muted-foreground">Your comment is added to the history.</p>
        </div>

        {error !== null ? (
          <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
            <span className="font-medium">It was not sent.</span> {error}
          </p>
        ) : null}
      </div>
    </Modal>
  );
}
