import { Check, CornerUpLeft, PenLine, RotateCw, Send, Undo2, X } from 'lucide-react';
import { useId, useState, type ReactNode } from 'react';

import { InfoHint } from '@/components/info-hint.component';
import { Modal } from '@/components/modal.component';
import { button, input } from '@/components/ui';
import { errorText } from '@/lib/act-answer';

import { decide, retryApply, withdraw, type CheckRow, type DetailRow, type ReturnCandidate, type Viewer } from './request-api';
import { approvalBlockers, candidateText, decisionBanner, retryBanner, returnTarget, valueText, withdrawBanner, type ResultBanner } from './request-model';
import { ResubmitDialog } from './resubmit-dialog.component';
import type { ResubmitMode } from './resubmit-model';

type Action = 'APPROVE' | 'REJECT' | 'RETURN' | 'WITHDRAW';

const FALLBACK_REASON = 'You may not decide this request.';
/** The longest comment the procedures accept (nvarchar(1000)). */
const COMMENT_MAX = 1000;

/** Filled red, for the confirm button of Reject and Withdraw (the kit's danger button, UI-1). */
const DESTRUCTIVE = button.danger;

export interface DecisionPanelProps {
  request: DetailRow;
  viewer: Viewer;
  /** The checks now on screen; only used to explain why Approve is off (the server enforces the block). */
  checks: readonly CheckRow[];
  /**
   * Who the person may return the request to (the server's list, app.fn_return_candidates): the submitter, members
   * of both groups, and themselves. Empty = no picker; the request goes to the default recipient.
   */
  returnCandidates?: readonly ReturnCandidate[];
  /** Called after the server accepted the action, with the sentence to show; the page then reloads the request. */
  onDone: (banner: ResultBanner) => void;
  /**
   * APP-7b (NEW-05, D-119): a reason Approve is off that the page knows (a new heater's "Details for SAP" still empty at
   * the final approval). The server refuses too (50145); this only says it before the click.
   */
  approveBlockedNote?: string | null;
  /** APP-7b (D-118): a returned new heater request is corrected on its own form, not in the resubmit dialog. */
  resubmitHref?: string | null;
  /**
   * What happens to the request next, for requests that are approved and wait on something outside the app (the data
   * engineer's build, SAP governance). Shown first in the "i" popover before the buttons, above the reasons the panel
   * itself has; the icon is there while there is any text, from this or from the panel.
   */
  infoNote?: string | null;
}

/**
 * The decision of S-3: Approve, Reject, Return, (for the requester) Withdraw, and (REQ-07, D-76) Resubmit for a
 * returned request or Provide value for a "Needs a value" one, shown to the person the request is held by. It sits in
 * the page header (top right), with its explanations in the popover of an "i" icon that starts the button row.
 *
 * What a person may do comes from the server (`viewer`, worked out by T-SQL from the same rules the decision
 * procedure enforces); this component only shows it. A button that is off always says why, in that popover (the
 * icon is tinted while it does), and the same reason is attached to the button for screen readers. Reject and Return are gated by `canDecide`,
 * Approve by `canApprove` (the same since 18 Nov 2026, when the client allowed one person to approve both stages;
 * kept apart so a future rule can split them again).
 *
 * Return has a recipient picker (client, 18 Nov 2026): the default recipient first, then the server's candidates.
 *
 * Retry apply (admins): on while a build is connected; greyed out with the server's reason while it is not (D-95,
 * `retryApplyBlockedReason`); hidden otherwise.
 */
export function DecisionPanel({ request, viewer, checks, returnCandidates = [], onDone, approveBlockedNote = null, resubmitHref = null, infoNote = null }: DecisionPanelProps) {
  const reasonId = useId();
  const approveReasonId = useId();
  const commentId = useId();
  const recipientId = useId();
  const retryReasonId = useId();
  const [action, setAction] = useState<Action | null>(null);
  const [resubmitMode, setResubmitMode] = useState<ResubmitMode | null>(null);
  const [comment, setComment] = useState('');
  const [returnTo, setReturnTo] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const blockers = approvalBlockers(checks);
  const rejectReason = viewer.canDecide ? null : (viewer.decideBlockedReason ?? FALLBACK_REASON);
  const approveReason = !viewer.canApprove
    ? (viewer.approveBlockedReason ?? viewer.decideBlockedReason ?? FALLBACK_REASON)
    : blockers.length > 0
      ? `A failed approval check blocks approval: ${blockers.join(', ')}.`
      : approveBlockedNote;
  const sameReason = approveReason !== null && approveReason === rejectReason;
  const retryBlocked = viewer.canRetryApply ? null : (viewer.retryApplyBlockedReason ?? null);
  const showRetry = viewer.canRetryApply || retryBlocked !== null;
  // can_provide_value is can_resubmit on a NEEDS_VALUE request (app.fn_request_actions): one button, never both.
  const resubmitChoice: ResubmitMode | null = viewer.canProvideValue ? 'PROVIDE' : viewer.canResubmit ? 'RESUBMIT' : null;

  // What the "i" before the buttons holds (it is there only when something below is true). A refusal of an action that has
  // no dialog open (Retry apply) is `showError`: it opens the popover by itself, so it is not missed. The icon is tinted
  // while the popover says why a button is off, or an error; the admin note and `infoNote` are information only.
  const showError = action === null && error !== null;
  const showAdminNote = viewer.canDecide && viewer.decidedAs === 'ADMIN';
  const hasReason = showError || retryBlocked !== null || approveReason !== null || rejectReason !== null;
  const hasHint = Boolean(infoNote) || showAdminNote || hasReason;

  const open = (next: Action) => {
    setAction(next);
    setComment('');
    setReturnTo('');
    setError(null);
  };
  const close = () => {
    if (!busy) setAction(null);
  };

  const stage = viewer.stage ?? request.approvalStage;
  const defaultTarget = returnTarget(viewer);
  const picked = returnCandidates.find((c) => c.email === returnTo);
  const target = picked ? candidateText(picked) : defaultTarget;
  const required = action === 'REJECT' || action === 'RETURN';
  const trimmed = comment.trim();

  // MIG-4: an admin applies an APPROVED request again in gold (the procedure checks the role and the status).
  const retry = async () => {
    setBusy(true);
    setError(null);
    try {
      const answer = await retryApply(request.requestId);
      onDone(retryBanner(request.requestRef, answer));
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  const submit = async () => {
    if (action === null || (required && trimmed === '')) return;
    setBusy(true);
    setError(null);
    try {
      let banner: ResultBanner;
      if (action === 'WITHDRAW') {
        const answer = await withdraw(request.requestId, trimmed);
        banner = withdrawBanner(answer.requestRef ?? request.requestRef);
      } else {
        // `expectedStatus`: the procedure refuses when somebody decided the request after this page loaded.
        const answer = await decide(request.requestId, action, trimmed, request.requestStatus, action === 'RETURN' ? returnTo : '');
        banner = decisionBanner({ ...answer, requestRef: answer.requestRef ?? request.requestRef });
      }
      setAction(null);
      setComment('');
      onDone(banner);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  // The page header (request-detail) is a wrapping flex row. This returns the button group (top right, as in the mock-up)
  // as a direct child; what explains the buttons is the popover of the "i" that starts the group.
  return (
    <>
      <div className="sm:self-start">
        <div role="group" aria-label="Your decision" className="flex flex-wrap items-center gap-200">
          {hasHint ? (
            <InfoHint label="More information" tone={hasReason ? 'warning' : 'neutral'} attention={showError}>
              {/* What explains the buttons used to be a full-width row under the header (order-last); it is the popover now,
                  with the same paragraphs, classes and ids (the buttons' aria-describedby still points at them). */}
              <div className="space-y-200">
                {infoNote ? <p className="text-300">{infoNote}</p> : null}

                {/* <p className="text-200 text-muted-foreground">
                  A decision applies to the submitted value, not to a different suggestion. Reject and Return need a comment.
                </p> */}

                {showError ? (
                  <p role="alert" className="text-300 text-destructive">
                    The change was not applied: {error}
                  </p>
                ) : null}

                {retryBlocked !== null ? (
                  <p id={retryReasonId} className="text-300 text-muted-foreground">
                    <span className="font-medium text-foreground">Retry apply is off:</span> {retryBlocked}
                  </p>
                ) : null}

                {showAdminNote ? (
                  <p className="text-300 text-muted-foreground">
                    You may decide this stage as an admin: you are not a member of{' '}
                    {stage === 'ACCOUNTABLE' ? request.accountableGroup : request.responsibleGroup}. The history will say so.
                  </p>
                ) : null}

                {sameReason ? (
                  <p id={reasonId} className="text-300 text-muted-foreground">
                    <span className="font-medium text-foreground">Approve, Reject and Return are off:</span> {approveReason}
                  </p>
                ) : (
                  <>
                    {approveReason !== null ? (
                      <p id={approveReasonId} className="text-300 text-muted-foreground">
                        <span className="font-medium text-foreground">Approve is off:</span> {approveReason}
                      </p>
                    ) : null}
                    {rejectReason !== null ? (
                      <p id={reasonId} className="text-300 text-muted-foreground">
                        <span className="font-medium text-foreground">Reject and Return are off:</span> {rejectReason}
                      </p>
                    ) : null}
                  </>
                )}
              </div>
            </InfoHint>
          ) : null}
          {showRetry ? (
            <button
              type="button"
              className={button.secondary}
              disabled={busy || retryBlocked !== null}
              aria-describedby={retryBlocked === null ? undefined : retryReasonId}
              title={retryBlocked ?? undefined}
              onClick={() => void retry()}
            >
              <RotateCw aria-hidden="true" className="icon-size-200" />
              {busy ? 'Applying…' : 'Retry apply in gold'}
            </button>
          ) : null}
          {viewer.canCancel ? (
            <button type="button" className={button.ghost} onClick={() => open('WITHDRAW')}>
              <Undo2 aria-hidden="true" className="icon-size-200" />
              Withdraw request
            </button>
          ) : null}
          {showRetry || viewer.canCancel ? <span aria-hidden="true" className="mx-100 h-600 w-px bg-border" /> : null}
          <button
            type="button"
            className={button.dangerOutline}
            disabled={rejectReason !== null}
            aria-describedby={rejectReason === null ? undefined : reasonId}
            onClick={() => open('REJECT')}
          >
            <X aria-hidden="true" className="icon-size-200" />
            Reject
          </button>
          <button
            type="button"
            className={button.secondary}
            disabled={rejectReason !== null}
            aria-describedby={rejectReason === null ? undefined : reasonId}
            onClick={() => open('RETURN')}
          >
            <CornerUpLeft aria-hidden="true" className="icon-size-200" />
            Return for correction
          </button>
          <button
            type="button"
            className={button.primary}
            disabled={approveReason !== null}
            aria-describedby={approveReason === null ? undefined : sameReason ? reasonId : approveReasonId}
            onClick={() => open('APPROVE')}
          >
            <Check aria-hidden="true" className="icon-size-200" />
            Approve
          </button>
          {resubmitChoice === 'RESUBMIT' && resubmitHref !== null ? (
            <a className={button.primary} href={resubmitHref}>
              <Send aria-hidden="true" className="icon-size-200" />
              Correct and resubmit
            </a>
          ) : resubmitChoice !== null ? (
            <button type="button" className={button.primary} onClick={() => setResubmitMode(resubmitChoice)}>
              {resubmitChoice === 'PROVIDE' ? <PenLine aria-hidden="true" className="icon-size-200" /> : <Send aria-hidden="true" className="icon-size-200" />}
              {resubmitChoice === 'PROVIDE' ? 'Provide value' : 'Resubmit'}
            </button>
          ) : null}
        </div>
      </div>

      {resubmitMode !== null ? (
        <ResubmitDialog
          request={request}
          mode={resubmitMode}
          onClose={() => setResubmitMode(null)}
          onDone={(banner) => {
            setResubmitMode(null);
            onDone(banner);
          }}
        />
      ) : null}

      {action !== null ? (
        <Modal
          title={titleFor(action, request.requestRef)}
          onClose={close}
          busy={busy}
          footer={
            <>
              <button type="button" className={button.secondary} onClick={close} disabled={busy}>
                Cancel
              </button>
              <button
                type="button"
                className={action === 'REJECT' || action === 'WITHDRAW' ? DESTRUCTIVE : button.primary}
                disabled={busy || (required && trimmed === '')}
                onClick={() => void submit()}
              >
                {busy ? 'Working…' : confirmLabel(action)}
              </button>
            </>
          }
        >
          <div className="space-y-300">
            <p className="text-300">
              {request.targetLabel || request.fieldCode || 'Change'}:{' '}
              <span className="id-plate">{valueText(request.oldValue)}</span> <span aria-hidden="true">→</span>
              <span className="sr-only"> to </span> <span className="id-plate">{valueText(request.newValue)}</span>
            </p>
            <p className="text-300 text-muted-foreground">{explain(action, stage, request.accountableGroup, target)}</p>
            {action === 'RETURN' && returnCandidates.length > 0 ? (
              <div>
                <label htmlFor={recipientId} className="text-300 font-medium">
                  Return to
                </label>
                <select
                  id={recipientId}
                  className={`${input} mt-100`}
                  value={returnTo}
                  disabled={busy}
                  onChange={(event) => setReturnTo(event.target.value)}
                >
                  <option value="">{defaultTarget ? `${defaultTarget} (default)` : 'The default recipient'}</option>
                  {returnCandidates.map((c) => (
                    <option key={c.email} value={c.email}>
                      {candidateText(c)}
                    </option>
                  ))}
                </select>
                <p className="mt-100 text-200 text-muted-foreground">
                  The person you pick corrects and resubmits it. The requester keeps the request and is the only one,
                  with an admin, who may withdraw it.
                </p>
              </div>
            ) : null}
            <div>
              <label htmlFor={commentId} className="text-300 font-medium">
                {required ? 'Comment (required)' : 'Comment (optional)'}
              </label>
              <textarea
                id={commentId}
                className={`${input} mt-100 min-h-24`}
                value={comment}
                maxLength={COMMENT_MAX}
                aria-required={required}
                disabled={busy}
                onChange={(event) => setComment(event.target.value)}
              />
            </div>
            {error !== null ? (
              <Alert>
                <span className="font-medium">It was not recorded.</span> {error}
              </Alert>
            ) : null}
          </div>
        </Modal>
      ) : null}
    </>
  );
}

function Alert({ children }: { children: ReactNode }) {
  return (
    <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
      {children}
    </p>
  );
}

function titleFor(action: Action, ref: string): string {
  switch (action) {
    case 'APPROVE':
      return `Approve ${ref}`;
    case 'REJECT':
      return `Reject ${ref}`;
    case 'RETURN':
      return `Return ${ref} for correction`;
    case 'WITHDRAW':
      return `Withdraw ${ref}`;
  }
}

function confirmLabel(action: Action): string {
  switch (action) {
    case 'APPROVE':
      return 'Approve';
    case 'REJECT':
      return 'Reject';
    case 'RETURN':
      return 'Return for correction';
    case 'WITHDRAW':
      return 'Withdraw request';
  }
}

/** What will happen, in plain words, for the confirm dialog. */
function explain(action: Action, stage: string | null, accountableGroup: string, target: string | null): string {
  switch (action) {
    case 'APPROVE':
      return stage === 'ACCOUNTABLE'
        ? "This is the final approval. The request becomes Approved and the proposed value goes to the golden record; while the data engineer's build is not connected, it waits for it."
        : `You are approving at the responsible stage. The request then goes to ${accountableGroup} for the second approval.`;
    case 'REJECT':
      return 'Rejecting closes the request. Nothing changes in the golden record, and the requester sees your comment.';
    case 'RETURN':
      return `Returning sends the request back for correction. It will be returned to ${target ?? 'the person or group that raised it'}.`;
    case 'WITHDRAW':
      return 'Withdrawing closes the request. It stays in the history, and the same change can be raised again.';
  }
}
