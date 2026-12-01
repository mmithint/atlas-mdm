import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { decide, withdraw, retryApply, resubmit, fetchValueRules } = vi.hoisted(() => ({
  decide: vi.fn(),
  withdraw: vi.fn(),
  retryApply: vi.fn(),
  resubmit: vi.fn(),
  fetchValueRules: vi.fn(),
}));
vi.mock('./request-api', () => ({ decide, withdraw, retryApply, resubmit, fetchValueRules }));

import { DecisionPanel, type DecisionPanelProps } from './decision-panel.component';
import { buildTargetChoices } from '../equipment/request-dialog-model';
import { FIRED_TARGET, FIRED_VALUES, formOptions } from '../equipment/test-fixtures';

import { checkRows, detailRow, returnCandidates, viewer } from './request-fixtures';

const onDone = vi.fn();

function renderPanel(over: Partial<DecisionPanelProps> = {}) {
  return render(<DecisionPanel request={detailRow()} viewer={viewer()} checks={checkRows()} onDone={onDone} {...over} />);
}

const dialog = () => screen.getByRole('dialog');
const approved = { requestRef: 'CR-000012', newStatus: 'PENDING_ACCOUNTABLE', needsApply: false, apply: null };

beforeEach(() => {
  decide.mockReset();
  withdraw.mockReset();
  retryApply.mockReset();
  resubmit.mockReset();
  fetchValueRules.mockReset();
  fetchValueRules.mockResolvedValue({ target: null, values: [], problem: null });
  onDone.mockReset();
});

describe('which buttons are on', () => {
  it('switches Approve, Reject and Return on for a person who may decide and approve, with nothing to explain', () => {
    renderPanel();
    for (const name of ['Approve', 'Reject', 'Return for correction']) expect(screen.getByRole('button', { name })).toBeEnabled();
    expect(screen.queryByRole('button', { name: 'Withdraw request' })).toBeNull();
    expect(screen.queryByText(/are off|is off/)).toBeNull();
  });

  it('switches all three off and says why, once, for a person who may not decide', () => {
    const reason = 'You are not an active member of the group for this stage (SYN-RESPONSIBLE-GROUP).';
    renderPanel({ viewer: viewer({ canDecide: false, decideBlockedReason: reason, canApprove: false, approveBlockedReason: reason }) });
    for (const name of ['Approve', 'Reject', 'Return for correction']) expect(screen.getByRole('button', { name })).toBeDisabled();
    expect(screen.getAllByText(reason)).toHaveLength(1);
    expect(screen.getByRole('button', { name: 'Approve' })).toHaveAccessibleDescription(/not an active member/);
    expect(screen.getByRole('button', { name: 'Reject' })).toHaveAccessibleDescription(/not an active member/);
  });

  it('keeps Reject and Return on when only Approve is stopped by the server, and says so next to Approve', () => {
    const segregation = 'A sentence the server gives for Approve only.';
    renderPanel({ viewer: viewer({ canApprove: false, approveBlockedReason: segregation }) });
    expect(screen.getByRole('button', { name: 'Approve' })).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Reject' })).toBeEnabled();
    expect(screen.getByRole('button', { name: 'Return for correction' })).toBeEnabled();
    expect(screen.getByText(segregation)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Approve' })).toHaveAccessibleDescription(`Approve is off: ${segregation}`);
    expect(screen.queryByText(/Reject and Return are off/)).toBeNull();
  });

  it('shows two different reasons separately when both differ', () => {
    renderPanel({
      viewer: viewer({ canDecide: false, decideBlockedReason: 'The request is APPROVED; only a request that waits for a decision can be decided.', canApprove: false, approveBlockedReason: 'A different sentence.' }),
    });
    expect(screen.getByText('A different sentence.')).toBeInTheDocument();
    expect(screen.getByText(/The request is APPROVED/)).toBeInTheDocument();
  });

  it('falls back to the decide reason, then to a plain sentence, when the server gave no approve reason', () => {
    renderPanel({ viewer: viewer({ canDecide: false, decideBlockedReason: 'Closed.', canApprove: false, approveBlockedReason: null }) });
    expect(screen.getAllByText('Closed.')).toHaveLength(1);
  });

  it('switches Approve off with the failed checks named, and keeps Reject and Return on', () => {
    renderPanel({ checks: checkRows({ OLD_VALUE_CURRENT: { checkStatus: 'FAIL' }, VALUE_ALLOWED: { checkStatus: 'FAIL' } }) });
    expect(screen.getByRole('button', { name: 'Approve' })).toBeDisabled();
    expect(screen.getByText('A failed approval check blocks approval: OLD_VALUE_CURRENT, VALUE_ALLOWED.')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Reject' })).toBeEnabled();
    expect(screen.getByRole('button', { name: 'Return for correction' })).toBeEnabled();
  });

  it('lets the server\'s reason win over the failed-check explanation', () => {
    renderPanel({
      viewer: viewer({ canApprove: false, approveBlockedReason: 'A sentence the server gives for Approve only.' }),
      checks: checkRows({ OLD_VALUE_CURRENT: { checkStatus: 'FAIL' } }),
    });
    expect(screen.getByText('A sentence the server gives for Approve only.')).toBeInTheDocument();
    expect(screen.queryByText(/failed approval check/)).toBeNull();
  });

  it('says so when the person decides as an admin, naming the group they are not in', () => {
    renderPanel({ viewer: viewer({ decidedAs: 'ADMIN' }) });
    expect(screen.getByText(/as an admin: you are not a member of\s+SYN-RESPONSIBLE-GROUP/)).toBeInTheDocument();
  });

  it('says nothing about admins to a group member', () => {
    renderPanel();
    expect(screen.queryByText(/as an admin/)).toBeNull();
  });

  it('shows Withdraw only to a person who may withdraw', () => {
    renderPanel({ viewer: viewer({ canCancel: true }) });
    expect(screen.getByRole('button', { name: 'Withdraw request' })).toBeEnabled();
  });
});

describe('the "i" before the buttons', () => {
  const NOTE = 'Approved, sent to SAP governance. Nothing further is tracked in the app.';

  it('is the first thing in the decision group, ahead of every button, and says the note in its popover', () => {
    renderPanel({ infoNote: NOTE, viewer: viewer({ canCancel: true }) });
    const group = screen.getByRole('group', { name: 'Your decision' });
    const [first, ...rest] = within(group).getAllByRole('button');
    expect(first).toHaveAccessibleName('More information');
    expect(first).toHaveAccessibleDescription(NOTE);
    expect(rest.map((b) => b.textContent)).toEqual(['Withdraw request', 'Reject', 'Return for correction', 'Approve']);
    fireEvent.mouseEnter(first);
    expect(screen.getByRole('tooltip')).toHaveTextContent(NOTE);
  });

  it('is not there without a note, a reason or an error', () => {
    renderPanel();
    expect(screen.queryByRole('button', { name: 'More information' })).toBeNull();
    renderPanel({ infoNote: null });
    expect(screen.queryByRole('button', { name: 'More information' })).toBeNull();
  });

  it('holds the reason a button is off, in the same paragraph and classes as before, and is tinted while it does', () => {
    const reason = 'You are not an active member of the group for this stage (SYN-RESPONSIBLE-GROUP).';
    renderPanel({ viewer: viewer({ canDecide: false, decideBlockedReason: reason, canApprove: false, approveBlockedReason: reason }) });
    const icon = screen.getByRole('button', { name: 'More information' });
    expect(icon).toHaveClass('bg-warning', 'text-warning-foreground');
    fireEvent.mouseEnter(icon);
    const paragraph = within(screen.getByRole('tooltip')).getByText(reason).closest('p') as HTMLElement;
    expect(paragraph).toHaveClass('text-300', 'text-muted-foreground');
    expect(within(paragraph).getByText('Approve, Reject and Return are off:')).toHaveClass('font-medium', 'text-foreground');
    // the buttons still point at the paragraph, now inside the popover
    expect(screen.getByRole('button', { name: 'Approve' })).toHaveAccessibleDescription(`Approve, Reject and Return are off: ${reason}`);
  });

  it('says the approved note first, then the paragraphs of the panel', () => {
    renderPanel({
      infoNote: 'The approved note.',
      viewer: viewer({ canApprove: false, approveBlockedReason: 'Only Approve is stopped.', decidedAs: 'ADMIN' }),
    });
    fireEvent.mouseEnter(screen.getByRole('button', { name: 'More information' }));
    const paragraphs = within(screen.getByRole('tooltip')).getAllByText(/./, { selector: 'p' }).map((p) => p.textContent);
    expect(paragraphs).toEqual([
      'The approved note.',
      expect.stringMatching(/^You may decide this stage as an admin: you are not a member of\s+SYN-RESPONSIBLE-GROUP/),
      'Approve is off: Only Approve is stopped.',
    ]);
  });

  it('stays grey when it only informs: the approved note, or the admin note', () => {
    renderPanel({ infoNote: 'The approved note.', viewer: viewer({ decidedAs: 'ADMIN' }) });
    const icon = screen.getByRole('button', { name: 'More information' });
    expect(icon).toHaveClass('text-muted-foreground');
    expect(icon).not.toHaveClass('bg-warning');
  });

  it('shows the admin note on its own, for a person who decides as an admin', () => {
    renderPanel({ viewer: viewer({ decidedAs: 'ADMIN' }) });
    fireEvent.mouseEnter(screen.getByRole('button', { name: 'More information' }));
    expect(screen.getByRole('tooltip')).toHaveTextContent(/as an admin: you are not a member of\s+SYN-RESPONSIBLE-GROUP/);
  });

  it('opens by itself with the error, and tints the icon, when an action that has no dialog is refused', async () => {
    retryApply.mockRejectedValue(new Error('Only an admin may retry the apply of an approved change.'));
    renderPanel({ request: detailRow({ requestStatus: 'APPROVED' }), viewer: viewer({ canRetryApply: true }) });
    expect(screen.queryByRole('button', { name: 'More information' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Retry apply in gold' }));
    const alert = await screen.findByRole('alert');
    expect(alert).toHaveTextContent('The change was not applied: Only an admin may retry the apply of an approved change.');
    expect(alert).toHaveClass('text-300', 'text-destructive');
    expect(screen.getByRole('tooltip')).toBeVisible();
    expect(screen.getByRole('button', { name: 'More information' })).toHaveClass('bg-warning');
  });
});

describe('Approve', () => {
  it('says the request goes to the accountable group at the responsible stage, and the comment is optional', async () => {
    decide.mockResolvedValue(approved);
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    expect(within(dialog()).getByText(/goes to SYN-ACCOUNTABLE-GROUP for the second approval/)).toBeInTheDocument();
    expect(within(dialog()).getByLabelText('Comment (optional)')).toBeInTheDocument();

    fireEvent.click(within(dialog()).getByRole('button', { name: 'Approve' }));
    await waitFor(() => expect(onDone).toHaveBeenCalledTimes(1));
    // the status the screen showed goes with the call, so a stale page cannot decide a moved request
    expect(decide).toHaveBeenCalledWith(12, 'APPROVE', '', 'PENDING_RESPONSIBLE', '');
    expect(onDone.mock.calls[0]?.[0]).toMatchObject({ tone: 'success', title: expect.stringContaining('CR-000012: Approved at the responsible stage') });
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
  });

  it('says it is the final approval at the accountable stage', () => {
    renderPanel({ request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }), viewer: viewer({ stage: 'ACCOUNTABLE' }) });
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    expect(within(dialog()).getByText(/final approval.*while the data engineer's build is not connected, it waits for it/)).toBeInTheDocument();
  });

  it('sends the comment when there is one, trimmed', async () => {
    decide.mockResolvedValue(approved);
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.change(within(dialog()).getByLabelText('Comment (optional)'), { target: { value: '  checked the nameplate  ' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Approve' }));
    await waitFor(() => expect(decide).toHaveBeenCalledWith(12, 'APPROVE', 'checked the nameplate', 'PENDING_RESPONSIBLE', ''));
  });

  it('turns the banner into a warning when the golden record update is pending; the approval stands', async () => {
    decide.mockResolvedValue({
      requestRef: 'CR-000012',
      newStatus: 'APPROVED',
      needsApply: true,
      apply: { outcome: 'ERROR', message: 'merge not yet implemented', recorded: 'COMMENTED', error: null },
    });
    renderPanel({ request: detailRow({ requestStatus: 'PENDING_ACCOUNTABLE', approvalStage: 'ACCOUNTABLE' }), viewer: viewer({ stage: 'ACCOUNTABLE' }) });
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Approve' }));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    const banner = onDone.mock.calls[0]?.[0];
    expect(banner.tone).toBe('warning');
    expect(banner.detail).toMatch(/pending: merge not yet implemented/);
    expect(banner.detail).toMatch(/approval stands/);
  });
});

describe('Reject and Return', () => {
  it('needs a comment to reject: the button stays off for empty and for blank text', async () => {
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'REJECTED', needsApply: false, apply: null });
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    const confirm = within(dialog()).getByRole('button', { name: 'Reject' });
    expect(within(dialog()).getByText(/closes the request/)).toBeInTheDocument();
    expect(within(dialog()).getByLabelText('Comment (required)')).toBeInTheDocument();
    expect(confirm).toBeDisabled();

    fireEvent.change(within(dialog()).getByLabelText('Comment (required)'), { target: { value: '   ' } });
    expect(confirm).toBeDisabled();
    expect(decide).not.toHaveBeenCalled();

    fireEvent.change(within(dialog()).getByLabelText('Comment (required)'), { target: { value: 'wrong maker' } });
    expect(confirm).toBeEnabled();
    fireEvent.click(confirm);
    await waitFor(() => expect(decide).toHaveBeenCalledWith(12, 'REJECT', 'wrong maker', 'PENDING_RESPONSIBLE', ''));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(onDone.mock.calls[0]?.[0].title).toBe('CR-000012: Rejected. The request is closed.');
  });

  it('needs a comment to return; with no candidates it names the default recipient and offers no picker', async () => {
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'RETURNED', needsApply: false, apply: null });
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    expect(within(dialog()).getByText(/returned to T3 requester \(person\)/)).toBeInTheDocument();
    expect(within(dialog()).queryByRole('combobox')).toBeNull();
    const confirm = within(dialog()).getByRole('button', { name: 'Return for correction' });
    expect(confirm).toBeDisabled();

    fireEvent.change(within(dialog()).getByLabelText('Comment (required)'), { target: { value: 'please re-check the serial' } });
    fireEvent.click(confirm);
    await waitFor(() => expect(decide).toHaveBeenCalledWith(12, 'RETURN', 'please re-check the serial', 'PENDING_RESPONSIBLE', ''));
  });

  it("offers the server's candidates, default first, and sends the person picked (yourself included)", async () => {
    decide.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'RETURNED', needsApply: false, apply: null });
    renderPanel({ returnCandidates: returnCandidates() });
    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    const picker = within(dialog()).getByLabelText('Return to');
    const options = within(picker).getAllByRole('option').map((o) => o.textContent);
    expect(options).toEqual([
      'T3 requester (person) (default)',
      'T3 requester (raised it)',
      'T3 responsible (responsible group, you)',
      'T3 accountable (accountable group)',
    ]);
    expect(picker).toHaveValue('');

    fireEvent.change(picker, { target: { value: 't3.accountable@example.test' } });
    expect(within(dialog()).getByText(/returned to T3 accountable \(accountable group\)/)).toBeInTheDocument();
    fireEvent.change(within(dialog()).getByLabelText('Comment (required)'), { target: { value: 'please check the nameplate' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Return for correction' }));
    await waitFor(() =>
      expect(decide).toHaveBeenCalledWith(12, 'RETURN', 'please check the nameplate', 'PENDING_RESPONSIBLE', 't3.accountable@example.test')
    );
  });

  it('does not show the picker for Reject, and forgets the pick when a dialog is opened again', () => {
    renderPanel({ returnCandidates: returnCandidates() });
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    expect(within(dialog()).queryByLabelText('Return to')).toBeNull();
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Cancel' }));

    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    fireEvent.change(within(dialog()).getByLabelText('Return to'), { target: { value: 't3.responsible@example.test' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Cancel' }));
    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    expect(within(dialog()).getByLabelText('Return to')).toHaveValue('');
  });

  it('says a group when the return goes to a group, and a plain phrase when the server named nobody', () => {
    const { unmount } = renderPanel({ viewer: viewer({ returnToType: 'GROUP', returnTo: 'SYN-EDITORS', returnToLabel: null }) });
    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    expect(within(dialog()).getByText(/returned to SYN-EDITORS \(group\)/)).toBeInTheDocument();
    unmount();

    renderPanel({ viewer: viewer({ returnToType: null, returnTo: null, returnToLabel: null }) });
    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    expect(within(dialog()).getByText(/returned to the person or group that raised it/)).toBeInTheDocument();
  });
});

describe('when the server says no', () => {
  it('shows a refusal in the dialog, keeps it open and does not report success', async () => {
    decide.mockRejectedValue(new Error('The request is now PENDING_ACCOUNTABLE, not PENDING_RESPONSIBLE: reload it and decide again.'));
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Approve' }));
    expect(await within(dialog()).findByRole('alert')).toHaveTextContent(/reload it and decide again/);
    expect(onDone).not.toHaveBeenCalled();
    // the buttons are usable again, so the person can close the dialog or try once more
    expect(within(dialog()).getByRole('button', { name: 'Approve' })).toBeEnabled();
  });

  it('closes with Cancel and with Escape without asking the server anything', () => {
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Cancel' }));
    expect(screen.queryByRole('dialog')).toBeNull();

    fireEvent.click(screen.getByRole('button', { name: 'Approve' }));
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(decide).not.toHaveBeenCalled();
  });

  it('starts every dialog with an empty comment and no leftover error', async () => {
    decide.mockRejectedValue(new Error('no'));
    renderPanel();
    fireEvent.click(screen.getByRole('button', { name: 'Reject' }));
    fireEvent.change(within(dialog()).getByLabelText('Comment (required)'), { target: { value: 'because' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Reject' }));
    await within(dialog()).findByRole('alert');
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Cancel' }));

    fireEvent.click(screen.getByRole('button', { name: 'Return for correction' }));
    expect(within(dialog()).getByLabelText('Comment (required)')).toHaveValue('');
    expect(within(dialog()).queryByRole('alert')).toBeNull();
  });
});

describe('Withdraw', () => {
  it('asks for confirmation, sends the optional comment and reports it', async () => {
    withdraw.mockResolvedValue({ requestRef: 'CR-000012', newStatus: 'CANCELLED' });
    renderPanel({ viewer: viewer({ canCancel: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Withdraw request' }));
    expect(within(dialog()).getByText(/closes the request.*stays in the history/)).toBeInTheDocument();
    fireEvent.change(within(dialog()).getByLabelText('Comment (optional)'), { target: { value: 'raised by mistake' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Withdraw request' }));
    await waitFor(() => expect(withdraw).toHaveBeenCalledWith(12, 'raised by mistake'));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(onDone.mock.calls[0]?.[0].title).toMatch(/CR-000012 was withdrawn/);
    expect(decide).not.toHaveBeenCalled();
  });

  it('shows a refused withdrawal in the dialog', async () => {
    withdraw.mockRejectedValue(new Error('Only the person who raised the request, or an admin, may withdraw it.'));
    renderPanel({ viewer: viewer({ canCancel: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Withdraw request' }));
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Withdraw request' }));
    expect(await within(dialog()).findByRole('alert')).toHaveTextContent(/Only the person who raised/);
    expect(onDone).not.toHaveBeenCalled();
  });
});

describe('retry apply (MIG-4, admins)', () => {
  it('is shown only when the server allows it', () => {
    renderPanel();
    expect(screen.queryByRole('button', { name: 'Retry apply in gold' })).toBeNull();
  });

  it("is greyed out with the server's reason while no build is connected (D-95), and calls nothing", () => {
    const reason = "Applied when the data engineer's build is connected.";
    renderPanel({ request: detailRow({ requestStatus: 'APPROVED' }), viewer: viewer({ canRetryApply: false, retryApplyBlockedReason: reason }) });
    const button = screen.getByRole('button', { name: 'Retry apply in gold' });
    expect(button).toBeDisabled();
    expect(button).toHaveAccessibleDescription(`Retry apply is off: ${reason}`);
    fireEvent.click(button);
    expect(retryApply).not.toHaveBeenCalled();
  });

  it('applies again and reports the new status', async () => {
    retryApply.mockResolvedValue({ outcome: 'APPLIED', newStatus: 'APPLIED', message: 'Applied in gold; waiting for SAP (PendingSAP).' });
    renderPanel({ request: detailRow({ requestStatus: 'APPROVED' }), viewer: viewer({ canRetryApply: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Retry apply in gold' }));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(retryApply).toHaveBeenCalledWith(detailRow().requestId);
    expect(onDone.mock.calls[0]?.[0]).toMatchObject({ tone: 'success', title: expect.stringMatching(/now APPLIED/) });
  });

  it('says so when it is still approved after the retry', async () => {
    retryApply.mockResolvedValue({ outcome: 'NOT_ELIGIBLE', newStatus: 'APPROVED', message: 'The object is not in SAP.' });
    renderPanel({ request: detailRow({ requestStatus: 'APPROVED' }), viewer: viewer({ canRetryApply: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Retry apply in gold' }));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(onDone.mock.calls[0]?.[0]).toMatchObject({ tone: 'warning', title: expect.stringMatching(/NOT_ELIGIBLE/) });
  });

  it('shows the refusal under the buttons', async () => {
    retryApply.mockRejectedValue(new Error('Only an admin may retry the apply of an approved change.'));
    renderPanel({ request: detailRow({ requestStatus: 'APPROVED' }), viewer: viewer({ canRetryApply: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Retry apply in gold' }));
    expect(await screen.findByRole('alert')).toHaveTextContent(/Only an admin/);
    expect(onDone).not.toHaveBeenCalled();
  });
});

describe('resubmit and provide value (REQ-07, D-76)', () => {
  const returned = () => detailRow({ requestStatus: 'RETURNED', approvalStage: null });
  const needsValue = () =>
    detailRow({ requestStatus: 'NEEDS_VALUE', approvalStage: null, fieldCode: null, className: 'SYN_HEATER_CLASS', characteristicName: 'FIRED_UNFIRED', oldValue: 'FIRED', newValue: null });
  const sent = (over: Record<string, unknown> = {}) => ({ requestId: 12, requestRef: 'CR-000012', newStatus: 'PENDING_RESPONSIBLE', newValue: 'SYNTHETIC MFR C', ...over });

  it('offers neither when the server allows neither', () => {
    renderPanel();
    expect(screen.queryByRole('button', { name: 'Resubmit' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Provide value' })).toBeNull();
  });

  it('offers Resubmit for a returned request the person holds, and Provide value (only) for a request that needs a value', () => {
    const { unmount } = renderPanel({ request: returned(), viewer: viewer({ canResubmit: true }) });
    expect(screen.getByRole('button', { name: 'Resubmit' })).toBeEnabled();
    expect(screen.queryByRole('button', { name: 'Provide value' })).toBeNull();
    unmount();
    renderPanel({ request: needsValue(), viewer: viewer({ canResubmit: true, canProvideValue: true }) });
    expect(screen.getByRole('button', { name: 'Provide value' })).toBeEnabled();
    expect(screen.queryByRole('button', { name: 'Resubmit' })).toBeNull();
  });

  it('resubmits a corrected value with a comment after the confirm step, and reports where it went', async () => {
    resubmit.mockResolvedValue(sent());
    renderPanel({ request: returned(), viewer: viewer({ canResubmit: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Resubmit' }));
    expect(within(dialog()).getByRole('heading', { name: 'Resubmit CR-000012' })).toBeInTheDocument();
    expect(within(dialog()).getByText(/sends the request back to/)).toHaveTextContent('SYN-RESPONSIBLE-GROUP');
    const value = await within(dialog()).findByLabelText('Corrected value (optional)');
    expect(fetchValueRules).toHaveBeenCalledWith(expect.objectContaining({ requestId: 12 }));
    fireEvent.change(value, { target: { value: ' SYNTHETIC MFR C ' } });
    fireEvent.change(within(dialog()).getByLabelText('Comment (optional, kept in the history)'), { target: { value: 'checked the nameplate' } });
    const reason = within(dialog()).getByLabelText('Reason for the change');
    expect(reason).toHaveValue('Nameplate photo shows a different maker');
    fireEvent.change(reason, { target: { value: ' Nameplate photo shows maker C ' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Resubmit' }));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(resubmit).toHaveBeenCalledWith(12, 'SYNTHETIC MFR C', 'checked the nameplate', 'Nameplate photo shows maker C');
    expect(onDone.mock.calls[0]?.[0]).toMatchObject({ tone: 'success', title: expect.stringMatching(/resubmitted.*SYN-RESPONSIBLE-GROUP/) });
  });

  it('keeps the proposed value when the box is left empty', async () => {
    resubmit.mockResolvedValue(sent({ newValue: 'SYNTHETIC MFR B' }));
    renderPanel({ request: returned(), viewer: viewer({ canResubmit: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Resubmit' }));
    await within(dialog()).findByLabelText('Corrected value (optional)');
    expect(within(dialog()).getByText(/Leave it empty to keep SYNTHETIC MFR B/)).toBeInTheDocument();
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Resubmit' }));
    // the reason was left as it is: nothing is sent for it, so the request keeps its reason
    await waitFor(() => expect(resubmit).toHaveBeenCalledWith(12, '', '', ''));
  });

  it('checks a typed value by the field rules of the request dialog before sending', async () => {
    const duty = buildTargetChoices(formOptions().targets, []).find((c) => c.targetCode === 'F:HEAT_DUTY') ?? null;
    fetchValueRules.mockResolvedValue({ target: duty, values: [], problem: null });
    renderPanel({ request: returned(), viewer: viewer({ canResubmit: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Resubmit' }));
    const value = await within(dialog()).findByLabelText('Corrected value (optional)');
    fireEvent.change(value, { target: { value: 'abc' } });
    expect(within(dialog()).getByText(/Enter a number/)).toBeInTheDocument();
    expect(within(dialog()).getByRole('button', { name: 'Resubmit' })).toBeDisabled();
    fireEvent.change(value, { target: { value: '3.25' } });
    expect(within(dialog()).getByRole('button', { name: 'Resubmit' })).toBeEnabled();
  });

  it('provides a value from the list of a list field; Send stays off until one is chosen', async () => {
    const [fired] = buildTargetChoices([FIRED_TARGET()], []);
    fetchValueRules.mockResolvedValue({ target: fired, values: FIRED_VALUES(), problem: null });
    resubmit.mockResolvedValue(sent({ newValue: 'UNFIRED' }));
    renderPanel({ request: needsValue(), viewer: viewer({ canResubmit: true, canProvideValue: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Provide value' }));
    expect(within(dialog()).getByRole('heading', { name: 'Provide the value for CR-000012' })).toBeInTheDocument();
    const value = await within(dialog()).findByLabelText('Value (required)');
    expect(value.tagName).toBe('SELECT');
    expect(within(value).getAllByRole('option').map((o) => o.textContent)).toEqual(['Choose a value', 'FIRED (Fired)', 'UNFIRED (Unfired)']);
    expect(within(dialog()).getByRole('button', { name: 'Send the value' })).toBeDisabled();
    fireEvent.change(value, { target: { value: 'UNFIRED' } });
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Send the value' }));
    await waitFor(() => expect(onDone).toHaveBeenCalled());
    expect(resubmit).toHaveBeenCalledWith(12, 'UNFIRED', '', '');
    expect(onDone.mock.calls[0]?.[0]).toMatchObject({ title: expect.stringMatching(/The value was provided/), detail: 'Proposed value: UNFIRED.' });
  });

  it('falls back to free text when the field rules cannot be read, and says the server checks the value', async () => {
    fetchValueRules.mockResolvedValue({ target: null, values: [], problem: 'permission denied' });
    renderPanel({ request: needsValue(), viewer: viewer({ canResubmit: true, canProvideValue: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Provide value' }));
    const value = await within(dialog()).findByLabelText('Value (required)');
    expect(value.tagName).toBe('INPUT');
    expect(within(dialog()).getByText(/could not be read \(permission denied\); the server checks the value/)).toBeInTheDocument();
  });

  it("shows the server's refusal inside the dialog and keeps it open", async () => {
    resubmit.mockRejectedValue(new Error('Another open request proposes a different value for the same target.'));
    renderPanel({ request: returned(), viewer: viewer({ canResubmit: true }) });
    fireEvent.click(screen.getByRole('button', { name: 'Resubmit' }));
    await within(dialog()).findByLabelText('Corrected value (optional)');
    fireEvent.click(within(dialog()).getByRole('button', { name: 'Resubmit' }));
    expect(await within(dialog()).findByRole('alert')).toHaveTextContent(/It was not sent.*different value/);
    expect(onDone).not.toHaveBeenCalled();
  });
});
