// Clock is not imported while the inline "waiting for the build" note is commented out below (its text is the info icon's now).
import { CircleCheck, ExternalLink, TriangleAlert, X } from 'lucide-react';
import { Fragment, useCallback, useState, type ReactNode } from 'react';

import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { button } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';
import { formatUtc, isBlank } from '@/lib/format';

import { NewFieldPanel } from '../new-field/new-field-panel';
import { SENT_TO_GOVERNANCE_NOTE } from '../new-field/new-field-model';
import { NewRecordPanel } from '../new-heater/new-record-panel';

import { DecisionPanel } from './decision-panel.component';
import { fetchRequest, refreshChecks, type CheckRow, type RequestView } from './request-api';
// stageLabel and StatusBadge (request-tabs.component) are not imported while their header lines are commented out below.
import { APPROVED_WAITING_NOTE, actorText, ageText, isClosed, requestTitle, waitsForGold, type ResultBanner } from './request-model';
import { RequestProgress } from './request-progress.component';
import { ProposedChange, WhyChange } from './request-summary.component';
import { RequestTabs } from './request-tabs.component';

/**
 * S-3 Request detail (POC-APP-09, 11, 12): one change request in full, the live approval checks, the history,
 * and the decision panel. Everything the page shows, including what this person may do, comes from one call to
 * the server (`getRequestDetail`, read path C / D-17); the evidence snapshot is read beside it and may fail on
 * its own without hiding the request. Approving, rejecting, returning and withdrawing are checked again by the
 * procedures, so a stale page can never do what the person was not allowed to do.
 */
export function RequestDetail({ idText }: { idText: string }) {
  const valid = /^\d+$/.test(idText) && Number.isSafeInteger(Number(idText)) && Number(idText) >= 1;
  const requestId = valid ? Number(idText) : -1;
  const state = useLoad(`request:${requestId}`, () => (valid ? fetchRequest(requestId) : Promise.resolve(null)));

  return (
    <div className="space-y-400">
      {state.status === 'loading' ? <LoadingState rows={6} label="Loading the request" /> : null}
      {state.status === 'error' ? (
        <ErrorState title="The request could not be loaded" message={state.message} onRetry={state.retry} />
      ) : null}
      {state.status === 'ready' && state.data === null ? <NoSuchRequest idText={idText} /> : null}
      {state.status === 'ready' && state.data !== null ? <Loaded initial={state.data} requestId={requestId} /> : null}
    </div>
  );
}

function NoSuchRequest({ idText }: { idText: string }) {
  return (
    <EmptyState
      title="No such request"
      hint={`There is no request with the number "${idText}". The link may be wrong.`}
      action={
        <a className={button.secondary} href={hrefFor('/approvals')}>
          Back to the approvals
        </a>
      }
    />
  );
}

function Loaded({ initial, requestId }: { initial: RequestView; requestId: number }) {
  const [view, setView] = useState<RequestView>(initial);
  const [gone, setGone] = useState(false);
  const [banner, setBanner] = useState<ResultBanner | null>(null);
  const [reloadError, setReloadError] = useState<string | null>(null);
  // "Check again" replaces the checks until the request itself is read again; derived, so no effect is needed.
  const [again, setAgain] = useState<{ base: readonly CheckRow[]; rows: CheckRow[] } | null>(null);
  // APP-7b: a new heater's "Details for SAP" still empty (NewRecordPanel tells), and a counter to read it again
  const [missing, setMissing] = useState<string[]>([]);
  const [panelVersion, setPanelVersion] = useState(0);
  const checks = again !== null && again.base === view.checks ? again.rows : view.checks;

  // Reads the request again without blanking the page, so the banner and the person's place survive.
  const reload = useCallback(async () => {
    setReloadError(null);
    try {
      const next = await fetchRequest(requestId);
      if (next === null) setGone(true);
      else setView(next);
    } catch (error) {
      setReloadError(errorText(error));
    }
  }, [requestId]);

  const onDone = (result: ResultBanner) => {
    setBanner(result);
    setPanelVersion((n) => n + 1);
    void reload();
  };

  const onRecheck = async () => {
    const rows = await refreshChecks(requestId);
    setAgain({ base: view.checks, rows });
  };

  if (gone) return <NoSuchRequest idText={String(requestId)} />;

  const { request } = view;
  const open = !isClosed(request.requestStatus);
  const newRecord = request.sourceType === 'NEW_RECORD';
  // APP-12: a new field request (D-81): its definition instead of current -> proposed; approved = sent to SAP governance
  const newField = request.sourceType === 'NEW_CHARACTERISTIC';
  const age = open ? ageText(request.ageHours) : null;
  // The line after the status badge: the stage, how long it has been open or who closed it, and the profit centre.
  const closedLine = !open && !isBlank(request.lastDecisionBy)
    ? `Closed${request.lastDecisionAtUtc ? ` ${formatUtc(request.lastDecisionAtUtc)}` : ''} by ${actorText(request.lastDecisionBy)}`
    : null;
  const statusNotes: { key: string; node: ReactNode }[] = [];
  // if (request.approvalStage) statusNotes.push({ key: 'stage', node: stageLabel(request.approvalStage) });
  if (age !== null) statusNotes.push({ key: 'age', node: <>open for {age}</> });
  if (closedLine !== null) statusNotes.push({ key: 'closed', node: closedLine });
  if (!isBlank(request.profitCenterName)) statusNotes.push({ key: 'profit-centre', node: request.profitCenterName });
  // The "i" before the decision buttons says what an approved request waits for: SAP governance for a new field (APP-12,
  // D-81), the data engineer's build for any other (D-95; waitsForGold is false for a new field). These two sentences
  // were green notes above the progress card. The popover does not depend on the decision banner: it is always there.
  const infoNote =
    newField && request.requestStatus === 'APPROVED' ? SENT_TO_GOVERNANCE_NOTE : waitsForGold(request) ? APPROVED_WAITING_NOTE : null;

  return (
    <>
      {banner !== null ? <Banner banner={banner} onDismiss={() => setBanner(null)} /> : null}
      {reloadError !== null ? (
        <ErrorState title="The request could not be refreshed" message={reloadError} onRetry={() => void reload()} />
      ) : null}

      {/* The header sits on the page, as in the mock-up: title, status, the identifiers, and the decision at the top right. */}
      <header className="flex flex-wrap items-start justify-between gap-x-400 gap-y-300">
        {/* basis: beside the buttons this block would shrink to a few letters; with it, the buttons wrap below on a narrow screen. */}
        <div className="min-w-0 flex-1 basis-[18rem] space-y-300">
          <h1 className="break-words text-500 font-semibold">{requestTitle(request)}</h1>
          {request.columnName ? (
            <p className="text-200">
              <span className="id-plate" title="Gold column this changes">{request.columnName}</span>
            </p>
          ) : null}
        </div>

        {/* The buttons land in the header's top right; what explains them is the popover of the "i" that starts the row. */}
        <DecisionPanel
          request={request}
          viewer={view.viewer}
          checks={checks}
          returnCandidates={view.returnCandidates}
          onDone={onDone}
          approveBlockedNote={newRecord && request.requestStatus === 'PENDING_ACCOUNTABLE' && missing.length > 0 ? `Complete "Details for SAP" first: ${missing.join(', ')}.` : null}
          resubmitHref={newRecord ? hrefFor('/new-heater', { request: request.requestId }) : newField ? hrefFor('/new-field', { request: request.requestId }) : null}
          infoNote={infoNote}
        />

        {/* Everything about the request in one row, full width under the title and the buttons (order-1: after the buttons).
            It wraps to a second line only when it must. */}
        <div className="order-1 flex w-full flex-wrap items-center gap-x-500 gap-y-200">
          {/* <StatusBadge status={request.requestStatus} /> */}
          {statusNotes.length > 0 ? (
            <span className="inline-flex flex-wrap items-center gap-x-100 text-300 text-muted-foreground">
              {statusNotes.map((note, index) => (
                <Fragment key={note.key}>
                  {index > 0 ? <span aria-hidden="true">·</span> : null}
                  <span>{note.node}</span>
                </Fragment>
              ))}
            </span>
          ) : null}
          <dl className="flex flex-wrap items-center gap-x-500 gap-y-200 text-200">
            <Identifier label="Request">
              <span className="id-plate">{request.requestRef}</span>
            </Identifier>
            {request.equipmentNumber ? (
              <Identifier label="Equipment">
                <span className="id-plate" title="Equipment number">{request.equipmentNumber}</span>
              </Identifier>
            ) : null}
            {request.equipmentTagNumber ? (
              <Identifier label="Tag">
                <span className="id-plate" title="Engineering tag">{request.equipmentTagNumber}</span>
              </Identifier>
            ) : null}
            {request.functionalLocation ? (
              <Identifier label="FLOC">
                <span className="id-plate" title="Functional location">{request.functionalLocation}</span>
              </Identifier>
            ) : null}
          </dl>
          {/* Was the "Open the equipment" text link under the column name; now an icon at the end of the identifiers row. */}
          {request.atlasEntityId !== null && request.entityType === 'EQUIPMENT' ? (
            <a
              href={hrefFor(`/equipment/${request.atlasEntityId}`)}
              title="Open the equipment"
              aria-label="Open the equipment"
              className="rounded-md p-100 text-brand-foreground hover:bg-hover-overlay focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
            >
              <ExternalLink aria-hidden="true" className="icon-size-300" />
            </a>
          ) : null}
        </div>
      </header>

      {/* These two notes are the "i" popover before the decision buttons now (infoNote above); kept here, commented out.
          D-95: the second one was approved, waiting for the data engineer's build, and not repeated while the decision banner said it.
      {newField && request.requestStatus === 'APPROVED' ? (
        <p role="note" className="flex items-start gap-300 rounded-lg border border-success-border bg-success px-400 py-300 text-300 text-success-foreground">
          <CircleCheck aria-hidden="true" className="icon-size-300 mt-100 shrink-0" />
          <span>{SENT_TO_GOVERNANCE_NOTE}</span>
        </p>
      ) : null}
      {!newField && waitsForGold(request) && banner === null ? (
        <p role="note" className="flex items-start gap-300 rounded-lg border border-success-border bg-success px-400 py-300 text-300 text-success-foreground">
          <Clock aria-hidden="true" className="icon-size-300 mt-100 shrink-0" />
          <span>{APPROVED_WAITING_NOTE}</span>
        </p>
      ) : null}
      */}

      <RequestProgress request={request} events={view.events} />

      {newRecord ? (
        <NewRecordPanel
          requestId={requestId}
          version={`${request.requestStatus}|${panelVersion}`}
          onMissing={setMissing}
          onSaved={() => {
            setPanelVersion((n) => n + 1);
            void reload();
          }}
        />
      ) : null}

      {newField ? <NewFieldPanel requestId={requestId} version={`${request.requestStatus}|${panelVersion}`} /> : null}

      <ProposedChange view={view} checks={checks} />
      <WhyChange request={request} />

      <RequestTabs view={view} checks={checks} onRecheck={onRecheck} />
    </>
  );
}

/** One labelled identifier of the header: "Equipment  SYN-EQ-0018". */
function Identifier({ label, children }: { label: string; children: ReactNode }) {
  return (
    <div className="flex items-center gap-200">
      <dt className="text-muted-foreground">{label}</dt>
      <dd>{children}</dd>
    </div>
  );
}

function Banner({ banner, onDismiss }: { banner: ResultBanner; onDismiss: () => void }) {
  const warning = banner.tone === 'warning';
  const Icon = warning ? TriangleAlert : CircleCheck;
  return (
    <div
      role="status"
      className={`flex items-start gap-300 rounded-lg border px-400 py-300 text-300 ${warning ? 'border-warning-border bg-warning text-warning-foreground' : 'border-success-border bg-success text-success-foreground'}`}
    >
      <Icon aria-hidden="true" className="icon-size-300 mt-100 shrink-0" />
      <div className="min-w-0 flex-1">
        <p className="font-semibold">{banner.title}</p>
        {banner.detail ? <p className="mt-100">{banner.detail}</p> : null}
      </div>
      <button
        type="button"
        aria-label="Dismiss this message"
        onClick={onDismiss}
        className="rounded-md p-100 hover:bg-hover-overlay focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
      >
        <X aria-hidden="true" className="icon-size-200" />
      </button>
    </div>
  );
}
