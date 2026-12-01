import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { fetchRequest, refreshChecks, decide, withdraw } = vi.hoisted(() => ({
  fetchRequest: vi.fn(),
  refreshChecks: vi.fn(),
  decide: vi.fn(),
  withdraw: vi.fn(),
}));
vi.mock('./request-api', () => ({ fetchRequest, refreshChecks, decide, withdraw }));
// APP-7a: the Evidence tab's gallery reads through the Field view's calls
const { loadPhotos } = vi.hoisted(() => ({ loadPhotos: vi.fn() }));
vi.mock('@/features/field/field-api', () => ({ loadPhotos, loadPhotoUrl: vi.fn().mockResolvedValue('data:image/jpeg;base64,') }));
// a new field request shows its own panel (its calls are not what these tests are about)
vi.mock('../new-field/new-field-panel', () => ({ NewFieldPanel: () => null }));

import { RequestDetail } from './request-detail.component';
import { checkRows, detailRow, eventRow, goldRow, relatedRow, requestView, viewer } from './request-fixtures';

const panel = () => screen.getByRole('tabpanel');
const openTab = (name: string) => fireEvent.click(screen.getByRole('tab', { name }));

async function show(view = requestView()) {
  fetchRequest.mockResolvedValue(view);
  render(<RequestDetail idText="12" />);
  await screen.findByRole('heading', { level: 1 });
}

/**
 * The header no longer shows a status badge (commented out in da0c205): the status is the current step of the
 * "Request progress" card. Both its narrow and wide layouts are in the page (CSS picks one), so take the first.
 */
const progress = () => screen.queryByRole('navigation', { name: 'Request progress' });
const currentStep = () => {
  const card = progress();
  return card ? (within(card).getAllByRole('listitem').find((li) => li.getAttribute('aria-current') === 'step') ?? null) : null;
};

beforeEach(() => {
  for (const mock of [fetchRequest, refreshChecks, decide, withdraw]) mock.mockReset();
  loadPhotos.mockReset().mockResolvedValue([]);
});

describe('the page', () => {
  it('shows the reference, the status, what changes and where, and links back to the approvals and to the heater', async () => {
    await show();
    expect(fetchRequest).toHaveBeenCalledWith(12);
    expect(screen.getByRole('heading', { level: 1, name: 'Manufacturer on SYN-TAG-0007' })).toBeInTheDocument();
    expect(screen.getByText('CR-000012')).toBeInTheDocument();
    // The stage is the progress card's current step (the header's stage label is commented out).
    expect(currentStep()).toHaveTextContent('Responsible (first stage)');
    expect(screen.getByText('open for 5 hours')).toBeInTheDocument();
    expect(screen.getByTitle('Equipment number')).toHaveTextContent('SYN-EQ-0007');
    expect(screen.getByTitle('Functional location')).toHaveTextContent('SYN-FL-0007');
    expect(screen.getByTitle('Gold column this changes')).toHaveTextContent('manufacturer');
    // The way back to the list is the breadcrumb the app frame puts above every page (Home > Approvals > Request).
    expect(screen.queryByRole('navigation', { name: 'Breadcrumb' })).toBeNull();
    expect(screen.queryByRole('link', { name: 'Approvals' })).toBeNull();
    expect(screen.getByRole('link', { name: 'Open the equipment' })).toHaveAttribute('href', '#/equipment/-7');
  });

  it('explains an approved request that is not in gold yet in the "i" before the decision buttons, not in a note (D-95)', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null }) }));
    // Both approval stages are done; what is left is the SAP export.
    expect(currentStep()).toHaveTextContent('SAP export');
    expect(screen.queryByRole('note')).toBeNull();
    const group = screen.getByRole('group', { name: 'Your decision' });
    const hint = within(group).getAllByRole('button')[0];
    expect(hint).toHaveAccessibleName('More information');
    expect(screen.getByRole('tooltip', { hidden: true })).toHaveTextContent("Approved by both stages. It is applied when the data engineer's build is connected.");
    expect(screen.queryByRole('tooltip')).toBeNull();
    fireEvent.mouseEnter(hint);
    expect(screen.getByRole('tooltip')).toHaveTextContent("Approved by both stages. It is applied when the data engineer's build is connected.");
  });

  it('says in the "i" that an approved new field request went to SAP governance (APP-12)', async () => {
    await show(requestView({ request: detailRow({ sourceType: 'NEW_CHARACTERISTIC', requestStatus: 'APPROVED', approvalStage: null }) }));
    const hint = within(screen.getByRole('group', { name: 'Your decision' })).getAllByRole('button')[0];
    expect(hint).toHaveAccessibleName('More information');
    expect(hint).toHaveAccessibleDescription('Approved, sent to SAP governance. Nothing further is tracked in the app.');
    expect(screen.queryByRole('note')).toBeNull();
  });

  it('has no "i" while the request waits for a decision, or once an apply was tried and failed', async () => {
    await show();
    expect(screen.queryByRole('button', { name: 'More information' })).toBeNull();
    cleanup();
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, applyOutcome: 'ERROR' }) }));
    expect(screen.queryByRole('button', { name: 'More information' })).toBeNull();
    expect(screen.queryByRole('note')).toBeNull();
  });

  it('titles a class replacement "Replace class: old → new" (D-75)', async () => {
    await show(
      requestView({
        request: detailRow({ changeAction: 'REPLACE_CLASS', fieldCode: null, columnName: null, className: 'SYN_CLASS_NEW', oldValue: 'SYN_CLASS_OLD', newValue: 'SYN_CLASS_NEW', targetLabel: 'Replace class SYN_CLASS_OLD' }),
      })
    );
    expect(screen.getByRole('heading', { level: 1, name: 'Replace class: SYN_CLASS_OLD → SYN_CLASS_NEW on SYN-TAG-0007' })).toBeInTheDocument();
  });

  it('does not offer a heater link for a location request, and does not say a closed request is open', async () => {
    await show(requestView({ request: detailRow({ entityType: 'FLOC', atlasEntityId: null, requestStatus: 'APPROVED', approvalStage: null }) }));
    expect(screen.queryByRole('link', { name: 'Open the equipment' })).toBeNull();
    expect(screen.queryByText(/open for/)).toBeNull();
  });

  it('puts the decision in the header, the two cards above the tabs, and the four tabs by their names', async () => {
    await show();
    const header = screen.getByRole('heading', { level: 1 }).closest('header');
    expect(header).not.toBeNull();
    expect(within(header as HTMLElement).getByRole('group', { name: 'Your decision' })).toBeInTheDocument();
    const proposed = screen.getByRole('region', { name: 'What is proposed' });
    const why = screen.getByRole('region', { name: 'Why this change' });
    const tabs = screen.getByRole('tablist', { name: 'Request sections' });
    expect(proposed.compareDocumentPosition(why) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(why.compareDocumentPosition(tabs) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
    expect(screen.getAllByRole('tab').map((t) => t.textContent)).toEqual(['Request & related', 'Equipment & FLOC', 'Evidence', 'Audit & routing']);
    expect(screen.getByRole('tab', { name: 'Request & related' })).toHaveAttribute('aria-selected', 'true');
  });

  it('labels the identifiers in the header and ends the status line with the profit centre', async () => {
    await show();
    const header = within(screen.getByRole('heading', { level: 1 }).closest('header') as HTMLElement);
    for (const label of ['Request', 'Equipment', 'Tag', 'FLOC']) expect(header.getByText(label)).toBeInTheDocument();
    expect(header.getByText('SYN PROFIT CENTRE')).toBeInTheDocument();
    expect(header.queryByText(/^Closed/)).toBeNull();
  });

  it('says in the header who closed a closed request and when', async () => {
    await show(
      requestView({
        request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, lastDecisionBy: 't3.accountable@example.test', lastDecisionAtUtc: '2026-11-17T11:00:00.000Z' }),
      })
    );
    const header = within(screen.getByRole('heading', { level: 1 }).closest('header') as HTMLElement);
    expect(header.getByText('Closed 17 Nov 2026, 11:00 UTC by t3.accountable@example.test')).toBeInTheDocument();
  });

  it('moves between the tabs with the arrow keys, Home and End', async () => {
    await show();
    const first = screen.getByRole('tab', { name: 'Request & related' });
    first.focus();
    fireEvent.keyDown(first, { key: 'ArrowRight' });
    expect(screen.getByRole('tab', { name: 'Equipment & FLOC' })).toHaveAttribute('aria-selected', 'true');
    fireEvent.keyDown(screen.getByRole('tab', { name: 'Equipment & FLOC' }), { key: 'End' });
    expect(screen.getByRole('tab', { name: 'Audit & routing' })).toHaveAttribute('aria-selected', 'true');
    fireEvent.keyDown(screen.getByRole('tab', { name: 'Audit & routing' }), { key: 'ArrowRight' });
    expect(screen.getByRole('tab', { name: 'Request & related' })).toHaveAttribute('aria-selected', 'true');
    fireEvent.keyDown(screen.getByRole('tab', { name: 'Request & related' }), { key: 'ArrowLeft' });
    expect(screen.getByRole('tab', { name: 'Audit & routing' })).toHaveAttribute('aria-selected', 'true');
  });
});

describe('the request progress', () => {
  const stepper = () => screen.getByRole('navigation', { name: 'Request progress' });
  const waitingStep = () => Array.from(stepper().querySelectorAll('[aria-current="step"]'));

  it('marks the step that is waiting, with who submitted the request and the group that must act', async () => {
    await show();
    const nav = within(stepper());
    // drawn twice (a list for narrow screens and a track for wide ones); the stylesheet shows one of them
    expect(nav.getAllByText('1. Submitted')).toHaveLength(2);
    expect(nav.getAllByText('t3.requester@example.test · 17 Nov, 09:30')).toHaveLength(2);
    expect(nav.getAllByText('2. Responsible (first stage)')).toHaveLength(2);
    expect(nav.getAllByText('SYN-RESPONSIBLE-GROUP')).toHaveLength(2);
    expect(nav.getAllByText('3. Accountable (second stage)')).toHaveLength(2);
    expect(nav.getAllByText('4. SAP export')).toHaveLength(2);
    expect(nav.getAllByText('Not in the SAP flow yet')).toHaveLength(2);
    expect(waitingStep()).toHaveLength(2);
    for (const step of waitingStep()) expect(step).toHaveTextContent('2. Responsible (first stage)');
  });

  it('shows who approved a stage once it is done, and moves on to the next', async () => {
    await show(
      requestView({
        request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }),
        events: [eventRow(1), eventRow(2, { eventType: 'RESPONSIBLE_APPROVED', actor: 't3.responsible@example.test', occurredAtUtc: '2026-11-17T10:00:00.000Z' })],
      })
    );
    expect(within(stepper()).getAllByText('t3.responsible@example.test · 17 Nov, 10:00')).toHaveLength(2);
    expect(within(stepper()).getAllByText('SYN-ACCOUNTABLE-GROUP')).toHaveLength(2);
    for (const step of waitingStep()) expect(step).toHaveTextContent('3. Accountable (second stage)');
  });

  it('waits on the SAP export once approved, in the words gold gives', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, sapSyncStatus: 'Submitted' }) }));
    expect(within(stepper()).getAllByText('In an EVOLVE file')).toHaveLength(2);
    for (const step of waitingStep()) expect(step).toHaveTextContent('4. SAP export');
  });

  it('has nothing left to wait for once SAP matches', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, sapSyncStatus: 'InSync' }) }));
    expect(within(stepper()).getAllByText('SAP matches')).toHaveLength(2);
    expect(waitingStep()).toHaveLength(0);
  });

  it('is left out for a request that is not moving through the approval', async () => {
    for (const requestStatus of ['RETURNED', 'REJECTED', 'CANCELLED', 'DRAFT']) {
      await show(requestView({ request: detailRow({ requestStatus, approvalStage: null }) }));
      expect(screen.queryByRole('navigation', { name: 'Request progress' })).toBeNull();
      cleanup();
    }
  });
});

describe('the cards above the tabs', () => {
  const proposed = () => within(screen.getByRole('region', { name: 'What is proposed' }));
  const why = () => within(screen.getByRole('region', { name: 'Why this change' }));

  it('shows what is proposed: the field and its column, where it came from, the value the requester saw and the proposed value', async () => {
    await show(requestView({ request: detailRow({ sourceLabel: 'Rule HEATER_CLASS_FIRED v1' }) }));
    const card = proposed();
    expect(card.getByText('Manufacturer')).toBeInTheDocument();
    expect(card.getByTitle('The gold column or class characteristic this changes')).toHaveTextContent('manufacturer');
    expect(card.getByTitle('Where the request came from')).toHaveTextContent('Rule HEATER_CLASS_FIRED v1');
    expect(card.getByText('Value the requester saw')).toBeInTheDocument();
    expect(card.getByText('SYNTHETIC MFR A')).toBeInTheDocument();
    expect(card.getByText('Proposed value')).toBeInTheDocument();
    expect(card.getByText('SYNTHETIC MFR B')).toBeInTheDocument();
    expect(card.getByRole('img', { name: 'changes to' })).toBeInTheDocument();
  });

  it('puts the unit after both values', async () => {
    await show(requestView({ gold: goldRow({ targetUnit: 'MMBTU/hr' }), request: detailRow({ oldValue: '2.5', newValue: '3' }) }));
    expect(proposed().getByText('2.5 MMBTU/hr')).toBeInTheDocument();
    expect(proposed().getByText('3 MMBTU/hr')).toBeInTheDocument();
  });

  it('shows the approval checks as chips with how many passed, and marks a failed one', async () => {
    await show(requestView({ checks: checkRows({ VALUE_ALLOWED: { checkStatus: 'FAIL', message: 'the value is not in the allowed list' }, UNITS_EXPLICIT: { checkStatus: 'NOT_CHECKED' } }) }));
    const card = proposed();
    expect(card.getByText('4 of 6 passed')).toBeInTheDocument();
    const chips = within(card.getByRole('list', { name: 'Approval checks' })).getAllByRole('listitem');
    expect(chips).toHaveLength(6);
    expect(chips[0]).toHaveTextContent('Heater is still at the same location (FLOC): passed');
    expect(chips[2]).toHaveTextContent('Proposed value is allowed: failed');
    expect(within(chips[2] as HTMLElement).getByTitle('the value is not in the allowed list')).toHaveClass('bg-danger-bg');
    expect(chips[3]).toHaveTextContent('Unit is stated for a numeric field: not checked');
    // the table and "Check again" stay on the Equipment & FLOC tab
    expect(screen.queryByRole('button', { name: 'Check again' })).toBeNull();
  });

  it('warns, in the server\'s words, when the golden value moved on since the request was raised', async () => {
    const message = 'the current value is "SYNTHETIC MFR C", the request expected "SYNTHETIC MFR A"';
    await show(requestView({ checks: checkRows({ OLD_VALUE_CURRENT: { checkStatus: 'FAIL', message } }) }));
    expect(proposed().getByRole('alert')).toHaveTextContent('The golden value changed after this request was raised');
    expect(proposed().getByRole('alert')).toHaveTextContent(message);
  });

  it('has no warning while the golden value is the one the requester saw', async () => {
    await show();
    expect(proposed().queryByRole('alert')).toBeNull();
  });

  it('shows the reason as a quotation, then who raised it and when', async () => {
    await show(requestView({ request: detailRow({ detectedAtUtc: '2026-11-17T06:00:00.000Z', sourceLabel: 'Rule HEATER_CLASS_FIRED v1', requestedBy: 'system:rule-run' }) }));
    const card = why();
    expect(card.getByText('“Nameplate photo shows a different maker”')).toBeInTheDocument();
    expect(card.getByText('Rule HEATER_CLASS_FIRED v1')).toBeInTheDocument();
    expect(card.getByText(/by Rule run \(system\)/)).toBeInTheDocument();
    expect(card.getByText('17 Nov 2026, 09:30 UTC')).toBeInTheDocument();
    expect(card.getByText('17 Nov 2026, 06:00 UTC')).toBeInTheDocument();
  });

  it('says so when no rule found the request, and shows a blank reason as a blank', async () => {
    await show(requestView({ request: detailRow({ reason: null }) }));
    expect(why().getByText('Not from a rule')).toBeInTheDocument();
    expect(why().queryByText(/^“/)).toBeNull();
    expect(why().getByText('—')).toBeInTheDocument();
  });
});

describe('tab "Request & related"', () => {
  it('keeps the note, the comment from when the request was created and the profit centre', async () => {
    await show(requestView({ request: detailRow({ note: 'TBD' }) }));
    const tab = within(panel());
    expect(tab.getByText('TBD')).toBeInTheDocument();
    expect(tab.getByText('Checked on site')).toBeInTheDocument();
    expect(tab.getByText('SYN PROFIT CENTRE')).toBeInTheDocument();
    // the submission time stays here as the time of the evidence snapshot
    expect(tab.getByText('17 Nov 2026, 09:30 UTC')).toBeInTheDocument();
  });

  it('shows the evidence snapshot with its watermark facts and what was attached', async () => {
    await show();
    const tab = within(panel());
    expect(tab.getByText('Snapshot taken')).toBeInTheDocument();
    expect(tab.getByText('FIELD')).toBeInTheDocument(); // route used
    expect(tab.getByText('1 Nov 2026, 00:00 UTC')).toBeInTheDocument(); // SAP baseline
    expect(tab.getByText('seen on')).toBeInTheDocument();
    expect(tab.getByText('nameplate')).toBeInTheDocument();
    expect(tab.getByText('photo taken')).toBeInTheDocument();
    expect(tab.getByText('true')).toBeInTheDocument();
  });

  it('shows evidence that is not JSON as it was stored, and says when there is none', async () => {
    await show(requestView({ evidence: { createdAtUtc: null, createdBy: null, detailsJson: '{not json at all' } }));
    expect(within(panel()).getByText('{not json at all')).toBeInTheDocument();
    expect(within(panel()).getByText(/not in the usual shape/)).toBeInTheDocument();
  });

  it('says no snapshot was kept when there is none', async () => {
    await show(requestView({ evidence: null }));
    expect(within(panel()).getByText('No evidence snapshot was kept for this request.')).toBeInTheDocument();
  });

  it('does not break the page when only the evidence could not be read', async () => {
    await show(requestView({ evidence: null, evidenceError: 'The evidence is not available.' }));
    expect(within(panel()).getByText(/The evidence snapshot could not be read \(The evidence is not available\.\)/)).toBeInTheDocument();
    // the rest still works
    expect(screen.getByText('SYNTHETIC MFR B')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Approve' })).toBeEnabled();
  });

  it('lists the related requests, each linking to its own page, with an overlap badge only where there is one', async () => {
    await show(requestView({ related: [relatedRow(5, { otherOpenRequestsSameTarget: 2 }), relatedRow(6, { requestStatus: 'APPROVED', isOpen: false })] }));
    const table = within(panel()).getByRole('table', { name: 'Related requests' });
    expect(within(table).getByRole('link', { name: 'CR-000005' })).toHaveAttribute('href', '#/requests/5');
    expect(within(table).getByRole('link', { name: 'CR-000006' })).toHaveAttribute('href', '#/requests/6');
    expect(within(table).getByText('overlaps 2 open')).toBeInTheDocument();
    expect(within(table).getAllByText(/overlaps/)).toHaveLength(1);
    expect(within(table).getByText('Approved, waiting for gold')).toBeInTheDocument();
  });

  it('shows a related class replacement as "Replace class: old → new" (D-75)', async () => {
    await show(requestView({ related: [relatedRow(8, { changeAction: 'REPLACE_CLASS', oldValue: 'SYN_CLASS_OLD', newValue: 'SYN_CLASS_NEW', targetLabel: 'Replace class SYN_CLASS_OLD' })] }));
    const table = within(panel()).getByRole('table', { name: 'Related requests' });
    expect(within(table).getByText('Replace class: SYN_CLASS_OLD → SYN_CLASS_NEW')).toBeInTheDocument();
  });

  it('says there is no other request when there is none', async () => {
    await show();
    expect(within(panel()).getByText('No other request on this heater or location.')).toBeInTheDocument();
  });
});

describe('tab "Equipment & FLOC"', () => {
  it('shows the golden values now and the value the requester saw beside the golden value of the field', async () => {
    await show(requestView({ gold: goldRow({ targetCurrentValue: '2.5', targetUnit: 'MMBTU/hr' }), request: detailRow({ oldValue: '2.5', newValue: '3' }) }));
    openTab('Equipment & FLOC');
    const tab = within(panel());
    expect(tab.getByText('SYNTHETIC HEATER 0007')).toBeInTheDocument();
    expect(tab.getByText('SYN_HEATER_CLASS')).toBeInTheDocument();
    expect(tab.getByText('no ATLAS change pending')).toBeInTheDocument();
    expect(tab.getByText('Value the requester saw')).toBeInTheDocument();
    expect(tab.getByText('Value in the golden record now')).toBeInTheDocument();
    expect(tab.getAllByText('2.5 MMBTU/hr')).toHaveLength(2);
    expect(tab.queryByRole('alert')).toBeNull();
  });

  it('warns, in the server\'s words, when the golden value moved on since the request was raised', async () => {
    const message = 'the current value is "SYNTHETIC MFR C", the request expected "SYNTHETIC MFR A"';
    await show(requestView({ checks: checkRows({ OLD_VALUE_CURRENT: { checkStatus: 'FAIL', message } }), gold: goldRow({ targetCurrentValue: 'SYNTHETIC MFR C' }) }));
    openTab('Equipment & FLOC');
    const alert = within(panel()).getByRole('alert');
    expect(alert).toHaveTextContent('The golden value changed after this request was raised');
    expect(alert).toHaveTextContent(message);
    expect(within(panel()).getByText('SYNTHETIC MFR C')).toBeInTheDocument();
  });

  it('says the values are not compared once the request is closed', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null }), checks: checkRows({ ASSOCIATION_MATCH: { checkStatus: 'NOT_CHECKED' } }) }));
    openTab('Equipment & FLOC');
    expect(within(panel()).getByText(/The request is closed, so the values are not compared/)).toBeInTheDocument();
    expect(within(panel()).queryByRole('alert')).toBeNull();
  });

  it('says so when the heater is no longer in the golden record', async () => {
    await show(requestView({ gold: null }));
    openTab('Equipment & FLOC');
    expect(within(panel()).getByText('The heater or location is no longer in the golden record.')).toBeInTheDocument();
  });

  it('lists the six approval checks in plain words with their codes, results, messages and times', async () => {
    await show(requestView({ checks: checkRows({ VALUE_ALLOWED: { checkStatus: 'FAIL', message: 'the value is not in the allowed list' }, UNITS_EXPLICIT: { checkStatus: 'NOT_CHECKED' } }) }));
    openTab('Equipment & FLOC');
    const table = within(panel()).getByRole('table', { name: 'Approval checks' });
    expect(within(table).getAllByRole('row')).toHaveLength(7);
    const failed = within(table).getByRole('row', { name: /Proposed value is allowed/ });
    expect(within(failed).getByText('Fail')).toBeInTheDocument();
    expect(within(failed).getByText('VALUE_ALLOWED')).toBeInTheDocument();
    expect(within(failed).getByText('the value is not in the allowed list')).toBeInTheDocument();
    expect(within(table).getByText('Not checked')).toBeInTheDocument();
    expect(within(table).getAllByText('Pass')).toHaveLength(4);
    expect(within(panel()).getByText('4 passed, 1 failed, 1 not checked')).toBeInTheDocument();
    expect(within(table).getAllByText('17 Nov 2026, 14:00 UTC')).toHaveLength(6);
  });

  it('reads the checks again on "Check again", replaces the rows, and lets the decision panel follow', async () => {
    await show();
    openTab('Equipment & FLOC');
    expect(screen.getByRole('button', { name: 'Approve' })).toBeEnabled();
    refreshChecks.mockResolvedValue(checkRows({ VALUE_ALLOWED: { checkStatus: 'FAIL', message: 'the value is not in the allowed list for this field' } }));
    fireEvent.click(screen.getByRole('button', { name: 'Check again' }));
    expect(await within(panel()).findByText('the value is not in the allowed list for this field')).toBeInTheDocument();
    expect(refreshChecks).toHaveBeenCalledWith(12);
    expect(within(panel()).getByText('5 passed, 1 failed, 0 not checked')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Approve' })).toBeDisabled();
    expect(screen.getByText('A failed approval check blocks approval: VALUE_ALLOWED.')).toBeInTheDocument();
  });

  it('shows why the checks could not be read again', async () => {
    await show();
    openTab('Equipment & FLOC');
    refreshChecks.mockRejectedValue(new Error('Could not read the checks (229): permission denied.'));
    fireEvent.click(screen.getByRole('button', { name: 'Check again' }));
    expect(await within(panel()).findByRole('alert')).toHaveTextContent(/could not be read again.*permission denied/);
    expect(screen.getByRole('button', { name: 'Check again' })).toBeEnabled();
  });
});

describe('tab "Evidence"', () => {
  it('says no photo is attached, in plain words (D-76)', async () => {
    loadPhotos.mockResolvedValue([]);
    await show();
    openTab('Evidence');
    expect(await within(panel()).findByText('No photo is attached to this request.')).toBeInTheDocument();
    expect(within(panel()).queryByText(/APP-\d/)).toBeNull();
  });

  it('shows the photos of the request, from the field visit that created it (FV-16)', async () => {
    loadPhotos.mockResolvedValue([
      { fileId: 5, photoSlot: 'VESSEL_NAMEPLATE', fileName: 'plate.jpg', contentType: 'image/jpeg', sizeBytes: 1000, capturedAtUtc: '2026-11-27T10:00:00.000Z', uploadedAtUtc: null, uploadedBy: null, submissionId: null },
    ]);
    await show();
    openTab('Evidence');
    expect(await within(panel()).findByText('Vessel Nameplate')).toBeInTheDocument();
    expect(loadPhotos).toHaveBeenCalledWith({ atlasEquipmentId: undefined, requestId: detailRow().requestId });
  });
});

describe('tab "Audit & routing"', () => {
  it('lists the history oldest first, with who, when, the comment and the status change', async () => {
    const events = [
      eventRow(3, { eventType: 'ACCOUNTABLE_APPROVED', approvalStage: 'ACCOUNTABLE', actor: 't3.accountable@example.test', actorGroup: 'SYN-ACCOUNTABLE-GROUP', comments: null, statusFrom: 'PENDING_ACCOUNTABLE', statusTo: 'APPROVED', occurredAtUtc: '2026-11-17T11:00:00.000Z' }),
      eventRow(1),
      eventRow(2, { eventType: 'RESPONSIBLE_APPROVED', approvalStage: 'RESPONSIBLE', actor: 't3.responsible@example.test', actorGroup: 'SYN-RESPONSIBLE-GROUP', comments: 'looks right', statusFrom: 'PENDING_RESPONSIBLE', statusTo: 'PENDING_ACCOUNTABLE', occurredAtUtc: '2026-11-17T10:00:00.000Z' }),
    ];
    await show(requestView({ events }));
    openTab('Audit & routing');
    const items = within(screen.getByRole('list', { name: 'Request history' })).getAllByRole('listitem');
    expect(items).toHaveLength(3);
    expect(items[0]).toHaveTextContent('Request created');
    expect(items[1]).toHaveTextContent('Approved by the responsible stage');
    expect(items[1]).toHaveTextContent('t3.responsible@example.test');
    expect(items[1]).toHaveTextContent('SYN-RESPONSIBLE-GROUP');
    expect(items[1]).toHaveTextContent('“looks right”');
    expect(items[1]).toHaveTextContent(/Waiting for responsible approval.*Waiting for accountable approval/);
    expect(items[2]).toHaveTextContent('Approved by the accountable stage');
    expect(items[2]).toHaveTextContent('Approved');
  });

  it('shows the route applied and both groups', async () => {
    await show();
    openTab('Audit & routing');
    const tab = within(panel());
    expect(tab.getByText('SYN-RESPONSIBLE-GROUP')).toBeInTheDocument();
    expect(tab.getByText('SYN-ACCOUNTABLE-GROUP')).toBeInTheDocument();
    expect(tab.getByText(/Route 3: equipment update, any field, any class/)).toBeInTheDocument();
    expect(tab.getByText('Operations-IOC', { exact: false })).toBeInTheDocument();
    expect(tab.getByText('No decision yet')).toBeInTheDocument();
    expect(tab.getByText('Not applied yet.')).toBeInTheDocument();
  });

  it('says so when no route was recorded or its details are missing', async () => {
    await show(requestView({ request: detailRow({ routeId: null }), route: null }));
    openTab('Audit & routing');
    expect(within(panel()).getByText('No route was recorded for this request.')).toBeInTheDocument();
  });

  it('says the route details are not available when only its number is known', async () => {
    await show(requestView({ route: null }));
    openTab('Audit & routing');
    expect(within(panel()).getByText('Route 3 (its details are not available).')).toBeInTheDocument();
  });

  it('shows the last decision, the merge outcome, the golden version and the export when they exist', async () => {
    const request = detailRow({
      requestStatus: 'APPROVED',
      approvalStage: null,
      lastDecisionBy: 't3.accountable@example.test',
      lastDecisionAtUtc: '2026-11-17T11:00:00.000Z',
      applyOutcome: 'APPLIED',
      appliedAtUtc: '2026-11-17T11:01:00.000Z',
      appliedBuildRunId: 5,
      sapSyncStatus: 'Submitted',
      exportBatchId: 9,
      exportSheetName: 'SYN_SHEET',
      exportExcelRow: 2,
    });
    await show(requestView({ request }));
    openTab('Audit & routing');
    const tab = within(panel());
    expect(tab.getByText(/t3\.accountable@example\.test, 17 Nov 2026, 11:00 UTC/)).toBeInTheDocument();
    expect(tab.getByText('In the golden record.')).toBeInTheDocument();
    expect(tab.getByText(/Applied 17 Nov 2026, 11:01 UTC/)).toBeInTheDocument();
    expect(tab.getByText('Gold build run 5')).toBeInTheDocument();
    expect(tab.getByText('in an EVOLVE file')).toBeInTheDocument();
    expect(tab.getByText(/Batch 9, sheet SYN_SHEET, row 2/)).toBeInTheDocument();
  });

  it('says an approved request waits for gold when nothing was applied yet (D-95)', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, applyOutcome: null }) }));
    openTab('Audit & routing');
    expect(within(panel()).getByText("Waiting for gold. It is applied when the data engineer's build is connected.")).toBeInTheDocument();
  });

  it("names gold's new events in the history: applied, held back from the SAP file, possible SAP match (D-98)", async () => {
    const events = [
      eventRow(1),
      eventRow(2, { eventType: 'APPLIED', actor: 'system:gold', comments: null, statusFrom: 'APPROVED', statusTo: 'APPLIED' }),
      eventRow(3, { eventType: 'EXPORT_HELD', actor: 'system:gold', comments: 'Held back from the SAP file. SYN reason', statusFrom: 'APPLIED', statusTo: 'APPLIED' }),
      eventRow(4, { eventType: 'MATCH_CANDIDATE', actor: 'system:gold', comments: 'Possible SAP match: SAP equipment 900000001. SYN note', statusFrom: 'APPLIED', statusTo: 'APPLIED' }),
    ];
    await show(requestView({ events }));
    openTab('Audit & routing');
    const items = within(screen.getByRole('list', { name: 'Request history' })).getAllByRole('listitem');
    expect(items[1]).toHaveTextContent('Applied in gold');
    expect(items[2]).toHaveTextContent('Held back from the SAP file');
    expect(items[2]).toHaveTextContent('SYN reason');
    expect(items[2]).toHaveTextContent('Status unchanged');
    expect(items[3]).toHaveTextContent('Possible SAP match');
    expect(items[3]).toHaveTextContent('SAP equipment 900000001');
  });

  it('says the update is pending when the apply failed, and that the approval stands', async () => {
    await show(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null, applyOutcome: 'ERROR' }) }));
    openTab('Audit & routing');
    expect(within(panel()).getByText('Golden record update pending. The approval stands.')).toBeInTheDocument();
  });
});

describe('the decision panel on the page', () => {
  it('shows disabled buttons with the reason for a person who may not decide', async () => {
    const reason = 'You are not an active member of the group for this stage (SYN-RESPONSIBLE-GROUP).';
    await show(requestView({ viewer: viewer({ canDecide: false, decideBlockedReason: reason, canApprove: false, approveBlockedReason: reason }) }));
    for (const name of ['Approve', 'Reject', 'Return for correction']) expect(screen.getByRole('button', { name })).toBeDisabled();
    expect(screen.getByText(reason)).toBeInTheDocument();
  });

  it('records an approval, shows the result banner and reads the request again without blanking the page', async () => {
    const after = requestView({
      request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }),
      viewer: viewer({ canDecide: false, decideBlockedReason: 'You are not an active member of the group for this stage (SYN-ACCOUNTABLE-GROUP).', canApprove: false, approveBlockedReason: 'You are not an active member of the group for this stage (SYN-ACCOUNTABLE-GROUP).' }),
      events: [eventRow(1), eventRow(2, { eventType: 'RESPONSIBLE_APPROVED', approvalStage: 'RESPONSIBLE', actor: 't3.responsible@example.test', statusFrom: 'PENDING_RESPONSIBLE', statusTo: 'PENDING_ACCOUNTABLE' })],
    });
    fetchRequest.mockResolvedValueOnce(requestView()).mockResolvedValueOnce(after);
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'PENDING_ACCOUNTABLE', needsApply: false, apply: null });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });

    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Approve' }));

    const banner = await screen.findByRole('status');
    expect(banner).toHaveTextContent('CR-000012: Approved at the responsible stage. It now waits for the accountable stage.');
    await waitFor(() => expect(fetchRequest).toHaveBeenCalledTimes(2));
    expect(fetchRequest).toHaveBeenLastCalledWith(12);
    // the new status is on the page, and the person can no longer decide at that stage
    await waitFor(() => expect(currentStep()).toHaveTextContent('Accountable (second stage)'));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Approve' })).toBeDisabled());
    // the banner is still there after the reload
    expect(screen.getByRole('status')).toHaveTextContent('Approved at the responsible stage');
    fireEvent.click(screen.getByRole('button', { name: 'Dismiss this message' }));
    expect(screen.queryByRole('status')).toBeNull();
  });

  it('warns that the golden record update is pending when the final approval could not be merged; the approval stands', async () => {
    fetchRequest.mockResolvedValue(requestView({ request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }), viewer: viewer({ stage: 'ACCOUNTABLE' }) }));
    decide.mockResolvedValue({
      requestRef: 'CR-000012',
      newStatus: 'APPROVED',
      needsApply: true,
      apply: { outcome: 'ERROR', message: 'merge not yet implemented', recorded: 'COMMENTED', error: null },
    });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Approve' }));
    const banner = await screen.findByRole('status');
    expect(banner).toHaveTextContent('Approved by both stages.');
    expect(banner).toHaveTextContent(/pending: merge not yet implemented/);
    expect(banner).toHaveTextContent(/approval stands/);
  });

  it('after the final approval with no build connected, says so in a green banner, not as a problem (D-95)', async () => {
    fetchRequest
      .mockResolvedValueOnce(requestView({ request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }), viewer: viewer({ stage: 'ACCOUNTABLE' }) }))
      .mockResolvedValueOnce(requestView({ request: detailRow({ requestStatus: 'APPROVED', approvalStage: null }), viewer: viewer({ canDecide: false, canApprove: false }) }));
    decide.mockResolvedValue({
      requestRef: 'CR-000012',
      newStatus: 'APPROVED',
      needsApply: true,
      apply: { outcome: 'WAITING', message: 'Waiting for gold.', recorded: null, error: null },
    });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Approve' }));
    const banner = await screen.findByRole('status');
    expect(banner).toHaveTextContent('CR-000012: Approved by both stages.');
    expect(banner).toHaveTextContent("It is applied when the data engineer's build is connected.");
    expect(banner).toHaveClass('bg-success');
    expect(banner).not.toHaveTextContent(/pending|stands/);
    await waitFor(() => expect(fetchRequest).toHaveBeenCalledTimes(2));
    // the "i" beside the buttons appears with the reloaded request and stays, whether or not the banner is showing
    expect(await screen.findByRole('button', { name: 'More information' })).toBeInTheDocument();
    expect(screen.queryByRole('note')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Dismiss this message' }));
    expect(screen.queryByRole('status')).toBeNull();
    expect(screen.getByRole('button', { name: 'More information' })).toBeInTheDocument();
  });

  it('refuses to reject without a comment and shows the server\'s refusal inside the dialog', async () => {
    fetchRequest.mockResolvedValue(requestView());
    decide.mockRejectedValue(new Error('The request is now RETURNED, not PENDING_RESPONSIBLE: reload it and decide again.'));
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    const dialog = screen.getByRole('dialog');
    expect(within(dialog).getByRole('button', { name: 'Reject' })).toBeDisabled();
    fireEvent.change(within(dialog).getByLabelText('Comment (required)'), { target: { value: 'wrong maker' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Reject' }));
    expect(await within(dialog).findByRole('alert')).toHaveTextContent(/reload it and decide again/);
    expect(screen.getByRole('dialog')).toBeInTheDocument();
    expect(fetchRequest).toHaveBeenCalledTimes(1);
  });

  it('withdraws a request for the requester and reads it again', async () => {
    fetchRequest
      .mockResolvedValueOnce(requestView({ viewer: viewer({ canDecide: false, decideBlockedReason: 'not yours', canApprove: false, approveBlockedReason: 'not yours', canCancel: true }) }))
      .mockResolvedValueOnce(requestView({ request: detailRow({ requestStatus: 'CANCELLED', approvalStage: null }), viewer: viewer({ canDecide: false, canApprove: false, decideBlockedReason: 'closed', approveBlockedReason: 'closed' }) }));
    withdraw.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'CANCELLED' });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Withdraw request' }));
    fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Withdraw request' }));
    expect(await screen.findByRole('status')).toHaveTextContent('CR-000012 was withdrawn');
    expect(withdraw).toHaveBeenCalledWith(12, '');
    // A withdrawn request has no steps left to draw, so the progress card goes away.
    await waitFor(() => expect(progress()).toBeNull());
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Withdraw request' })).toBeNull());
  });

  it('keeps the result banner and offers a retry when the refresh after a decision fails', async () => {
    fetchRequest.mockResolvedValueOnce(requestView()).mockRejectedValueOnce(new Error('connection dropped'));
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'REJECTED', needsApply: false, apply: null });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    const dialog = screen.getByRole('dialog');
    fireEvent.change(within(dialog).getByLabelText('Comment (required)'), { target: { value: 'wrong maker' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Reject' }));
    expect(await screen.findByText('The request could not be refreshed')).toBeInTheDocument();
    expect(screen.getByText('connection dropped')).toBeInTheDocument();
    expect(screen.getByRole('status')).toHaveTextContent('Rejected. The request is closed.');
    // the page is still there under the message
    expect(screen.getByRole('heading', { level: 1 })).toBeInTheDocument();
  });

  it('says there is no such request when it vanishes while the page is open', async () => {
    fetchRequest.mockResolvedValueOnce(requestView()).mockResolvedValueOnce(null);
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'REJECTED', needsApply: false, apply: null });
    render(<RequestDetail idText="12" />);
    await screen.findByRole('heading', { level: 1 });
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    const dialog = screen.getByRole('dialog');
    fireEvent.change(within(dialog).getByLabelText('Comment (required)'), { target: { value: 'wrong maker' } });
    fireEvent.click(within(dialog).getByRole('button', { name: 'Reject' }));
    expect(await screen.findByText('No such request')).toBeInTheDocument();
  });
});

describe('loading, errors and a request that is not there', () => {
  it('shows a loading state first', () => {
    fetchRequest.mockReturnValue(new Promise(() => undefined));
    render(<RequestDetail idText="12" />);
    expect(screen.getByRole('status', { name: 'Loading the request' })).toBeInTheDocument();
  });

  it('says there is no such request for an unknown number, with a way back', async () => {
    fetchRequest.mockResolvedValue(null);
    render(<RequestDetail idText="999999" />);
    expect(await screen.findByText('No such request')).toBeInTheDocument();
    expect(fetchRequest).toHaveBeenCalledWith(999999);
    expect(screen.getByRole('link', { name: 'Back to the approvals' })).toHaveAttribute('href', '#/approvals');
  });

  it('does not ask the server for a number that is not a request number', async () => {
    for (const bad of ['abc', '0', '1.5', '-3', '']) {
      const { unmount } = render(<RequestDetail idText={bad} />);
      expect(await screen.findByText('No such request')).toBeInTheDocument();
      unmount();
    }
    expect(fetchRequest).not.toHaveBeenCalled();
  });

  it('shows a failure with a way to try again, and shows the request after a retry', async () => {
    fetchRequest.mockRejectedValueOnce(new Error('Could not read the request (229): permission denied.')).mockResolvedValueOnce(requestView());
    render(<RequestDetail idText="12" />);
    expect(await screen.findByRole('alert')).toHaveTextContent('permission denied');
    fireEvent.click(screen.getByRole('button', { name: 'Try again' }));
    expect(await screen.findByRole('heading', { level: 1, name: 'Manufacturer on SYN-TAG-0007' })).toBeInTheDocument();
  });
});
