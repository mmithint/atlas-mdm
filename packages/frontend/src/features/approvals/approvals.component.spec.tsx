import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const { fetchQueue, bulkApproveRequests } = vi.hoisted(() => ({ fetchQueue: vi.fn(), bulkApproveRequests: vi.fn() }));
vi.mock('./queue-api', () => ({ fetchQueue, bulkApproveRequests }));

import { Approvals } from './approvals.component';
import { bulkAnswer, queuePage, queueRow } from './queue-fixtures';

/** Rows 1 and 3 can be approved by the person; row 2 cannot (outside their group, say). */
const mixedRows = () => [queueRow(1), queueRow(2, { canApprove: false }), queueRow(3)];

const checkbox = (ref: string) => screen.getByRole('checkbox', { name: `Select ${ref}` });

describe('S-2 Approvals', () => {
  beforeEach(() => {
    fetchQueue.mockReset();
    bulkApproveRequests.mockReset();
    window.location.hash = '#/approvals';
  });
  afterEach(() => {
    window.location.hash = '';
  });

  it('shows the seven tabs with their counts, and each request as a link to its page', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);

    expect(await screen.findByRole('link', { name: 'CR-000001' })).toHaveAttribute('href', '#/requests/1');
    expect(screen.getAllByRole('tab').map((t) => t.textContent)).toEqual([
      'My Responsible2',
      'My Accountable4',
      'Returned to me1',
      'In SAP flow62',
      'Closed40',
      'Rejected7',
      'My Requests52',
    ]);
    expect(screen.getByRole('tab', { name: /My Responsible/ })).toHaveAttribute('aria-selected', 'true');
    expect(screen.getByRole('tab', { name: /In SAP flow/ })).toHaveAttribute('aria-selected', 'false');
    expect(fetchQueue).toHaveBeenCalledWith(expect.objectContaining({ tab: 'RESPONSIBLE', pageSize: 25 }), 0);
  });

  it('switches tab through the address and asks for that tab', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.click(screen.getByRole('tab', { name: /My Accountable/ }));
    await waitFor(() => expect(window.location.hash).toBe('#/approvals?tab=ACCOUNTABLE'));
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ tab: 'ACCOUNTABLE' }), 0));
    expect(screen.getByRole('tab', { name: /My Accountable/ })).toHaveAttribute('aria-selected', 'true');
  });

  it('moves between tabs with the arrow keys', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.keyDown(screen.getByRole('tab', { name: /My Responsible/ }), { key: 'ArrowRight' });
    await waitFor(() => expect(window.location.hash).toBe('#/approvals?tab=ACCOUNTABLE'));
    fireEvent.keyDown(screen.getByRole('tab', { name: /My Accountable/ }), { key: 'End' });
    await waitFor(() => expect(window.location.hash).toBe('#/approvals?tab=MY_REQUESTS'));
  });

  it('keeps the counts on screen while another tab loads', async () => {
    fetchQueue.mockResolvedValueOnce(queuePage()).mockReturnValue(new Promise(() => undefined));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.click(screen.getByRole('tab', { name: /Rejected/ }));
    expect(await screen.findByRole('status', { name: 'Loading requests' })).toBeInTheDocument();
    expect(screen.getByRole('tab', { name: /Rejected/ })).toHaveTextContent('7');
  });

  it('disables the checkbox of a request the person may not approve, and says why', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });

    expect(checkbox('CR-000001')).toBeEnabled();
    expect(checkbox('CR-000002')).toBeDisabled();
    expect(checkbox('CR-000002')).toHaveAttribute('title', expect.stringContaining('may not approve'));
    expect(checkbox('CR-000003')).toBeEnabled();
  });

  it('selects only the approvable rows with "Select all on this page", and clears them with a second click', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    expect(screen.getByRole('button', { name: 'Bulk approve (0)' })).toBeDisabled();

    fireEvent.click(screen.getByRole('checkbox', { name: 'Select all on this page' }));
    expect(checkbox('CR-000001')).toBeChecked();
    expect(checkbox('CR-000002')).not.toBeChecked();
    expect(checkbox('CR-000003')).toBeChecked();
    expect(screen.getByRole('button', { name: 'Bulk approve (2)' })).toBeEnabled();

    fireEvent.click(screen.getByRole('checkbox', { name: 'Select all on this page' }));
    expect(checkbox('CR-000001')).not.toBeChecked();
    expect(screen.getByRole('button', { name: 'Bulk approve (0)' })).toBeDisabled();
  });

  it('selects one row at a time too', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    fireEvent.click(checkbox('CR-000003'));
    expect(screen.getByRole('button', { name: 'Bulk approve (1)' })).toBeEnabled();
    expect(screen.getByText('1 selected')).toBeInTheDocument();
  });

  it('offers no checkbox and no bulk button on a tab where a person does not act', async () => {
    window.location.hash = '#/approvals?tab=RETURNED';
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    expect(screen.queryByRole('checkbox', { name: /^Select/ })).toBeNull();
    expect(screen.queryByRole('button', { name: /Bulk approve/ })).toBeNull();
  });

  it('approves the selection after a confirmation, lists what was skipped and why, and reloads', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    bulkApproveRequests.mockResolvedValue(
      bulkAnswer([
        { id: 1, apply: { outcome: 'ERROR', message: 'gold build not reachable' } },
        { id: 3, reason: 'Approval is blocked by failed checks: OLD_VALUE_CURRENT.' },
      ])
    );
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    fireEvent.click(screen.getByRole('checkbox', { name: 'Select all on this page' }));
    fireEvent.click(screen.getByRole('button', { name: 'Bulk approve (2)' }));

    const confirm = screen.getByRole('dialog', { name: 'Approve 2 requests?' });
    expect(within(confirm).getByText(/checked on its own/)).toBeInTheDocument();
    fireEvent.change(within(confirm).getByLabelText(/Comment/), { target: { value: 'looks fine' } });
    fireEvent.click(within(confirm).getByRole('button', { name: 'Approve 2 requests' }));

    expect(await screen.findByRole('dialog', { name: 'Bulk approval finished' })).toBeInTheDocument();
    expect(bulkApproveRequests).toHaveBeenCalledWith([1, 3], 'looks fine');
    const result = within(screen.getByRole('dialog'));
    expect(result.getByRole('status')).toHaveTextContent('1 approved, 1 skipped');
    expect(result.getByText('CR-000003')).toBeInTheDocument();
    expect(result.getByText('Approval is blocked by failed checks: OLD_VALUE_CURRENT.')).toBeInTheDocument();
    expect(result.getByText(/approved; not yet in gold: gold build not reachable/)).toBeInTheDocument();

    fetchQueue.mockClear();
    fireEvent.click(result.getByRole('button', { name: 'Done' }));
    await waitFor(() => expect(fetchQueue).toHaveBeenCalledTimes(1));
    await screen.findByRole('link', { name: 'CR-000001' });
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(checkbox('CR-000001')).not.toBeChecked(); // the selection starts again after the reload
    expect(screen.getByRole('button', { name: 'Bulk approve (0)' })).toBeDisabled();
  });

  it('keeps the confirmation open and shows the message when the whole call fails', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    bulkApproveRequests.mockRejectedValue(new Error('Your sign-in is not linked to a person yet.'));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    fireEvent.click(checkbox('CR-000001'));
    fireEvent.click(screen.getByRole('button', { name: 'Bulk approve (1)' }));

    const confirm = screen.getByRole('dialog', { name: 'Approve 1 request?' });
    fireEvent.click(within(confirm).getByRole('button', { name: 'Approve 1 request' }));

    expect(await within(confirm).findByRole('alert')).toHaveTextContent('Your sign-in is not linked to a person yet.');
    expect(screen.getByRole('dialog', { name: 'Approve 1 request?' })).toBeInTheDocument();
    expect(within(confirm).getByRole('button', { name: 'Approve 1 request' })).toBeEnabled();
    expect(fetchQueue).toHaveBeenCalledTimes(1); // nothing reloaded: nothing changed

    fireEvent.click(within(confirm).getByRole('button', { name: 'Cancel' }));
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(checkbox('CR-000001')).toBeChecked(); // the selection survives a cancelled confirmation
  });

  it('cannot be dismissed while the approval is running', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    bulkApproveRequests.mockReturnValue(new Promise(() => undefined));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    fireEvent.click(checkbox('CR-000001'));
    fireEvent.click(screen.getByRole('button', { name: 'Bulk approve (1)' }));
    const confirm = screen.getByRole('dialog');
    fireEvent.click(within(confirm).getByRole('button', { name: 'Approve 1 request' }));

    expect(await within(confirm).findByRole('button', { name: 'Approving…' })).toBeDisabled();
    expect(within(confirm).getByRole('button', { name: 'Cancel' })).toBeDisabled();
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(screen.getByRole('dialog')).toBeInTheDocument();
  });

  it('shows a failure with a way to try again', async () => {
    fetchQueue.mockRejectedValueOnce(new Error('the function said no')).mockResolvedValueOnce(queuePage());
    render(<Approvals />);
    expect(await screen.findByRole('alert')).toHaveTextContent('the function said no');

    fireEvent.click(screen.getByRole('button', { name: 'Try again' }));
    expect(await screen.findByRole('link', { name: 'CR-000001' })).toBeInTheDocument();
  });

  it('explains an empty tab in its own words', async () => {
    fetchQueue.mockResolvedValue(queuePage([]));
    render(<Approvals />);
    expect(await screen.findByText('Nothing waiting for your first approval')).toBeInTheDocument();
    expect(screen.getByText(/No requests match this tab for the logged-in user\./)).toBeInTheDocument();
  });

  it('says when the filters, not the tab, hide every request, and offers to clear them', async () => {
    window.location.hash = '#/approvals?target=F:HEAT_DUTY';
    fetchQueue.mockResolvedValue(queuePage([]));
    render(<Approvals />);
    expect(await screen.findByText('No requests match these filters')).toBeInTheDocument();

    // The Filters dropdown starts closed, so the empty state's button is the only one; opened, the dropdown has its own.
    expect(screen.getAllByRole('button', { name: 'Clear filters' })).toHaveLength(1);
    fireEvent.click(screen.getByRole('button', { name: 'Filters, 1 applied' }));
    const clear = screen.getAllByRole('button', { name: 'Clear filters' });
    expect(clear).toHaveLength(2); // the dropdown's (in the header, first) and the empty state's (in the list)
    fireEvent.click(clear[1]!);
    await waitFor(() => expect(window.location.hash).toBe('#/approvals'));
  });

  it('opens the filters from a button in the header, shows how many are applied, and closes them again', async () => {
    window.location.hash = '#/approvals?pc=SYN+PROFIT+CENTRE&heaters=1';
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    expect(screen.queryByLabelText('Profit centre')).toBeNull(); // closed until asked for
    const open = screen.getByRole('button', { name: 'Filters, 2 applied' });
    expect(open).toHaveAttribute('aria-expanded', 'false');

    fireEvent.click(open);
    expect(open).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getByLabelText('Profit centre')).toBeInTheDocument();

    fireEvent.click(open); // the same button shuts it again
    expect(open).toHaveAttribute('aria-expanded', 'false');
    expect(screen.queryByLabelText('Profit centre')).toBeNull();
  });

  it('puts the title, the Filters button and Bulk approve in one header row', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    const header = screen.getByRole('banner');
    expect(within(header).getByRole('heading', { level: 1, name: 'Approvals' })).toBeInTheDocument();
    expect(within(header).getByRole('button', { name: 'Filters' })).toBeInTheDocument();
    expect(within(header).getByRole('button', { name: 'Bulk approve (0)' })).toBeInTheDocument();
  });

  it('shows the filters in a dropdown under the button, not in a side panel, with a width the theme honours (never max-w-none: this theme turns it into max-width: 0)', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    const open = screen.getByRole('button', { name: 'Filters' });
    fireEvent.click(open);

    expect(screen.queryByRole('complementary')).toBeNull();
    const dropdown = document.getElementById(open.getAttribute('aria-controls') ?? '');
    expect(dropdown).not.toBeNull();
    expect(dropdown!.className).toContain('absolute');
    expect(dropdown!.className).toContain('w-96');
    expect(dropdown!.className).not.toMatch(/max-w-none/);
  });

  it('closes the filters with Escape and puts focus back on the Filters button', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    const open = screen.getByRole('button', { name: 'Filters' });
    fireEvent.click(open);
    fireEvent.keyDown(screen.getByLabelText('Profit centre'), { key: 'Escape' });
    expect(screen.queryByLabelText('Profit centre')).toBeNull();
    expect(open).toHaveFocus();
  });

  it('closes the filters with a click outside them, but not with a click inside', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.click(screen.getByRole('button', { name: 'Filters' }));
    fireEvent.mouseDown(screen.getByLabelText('Profit centre'));
    expect(screen.getByLabelText('Profit centre')).toBeInTheDocument();

    fireEvent.mouseDown(screen.getByRole('heading', { level: 1, name: 'Approvals' }));
    expect(screen.queryByLabelText('Profit centre')).toBeNull();
  });

  it('puts every filter in the address and sends it with the next read', async () => {
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    expect(screen.queryByRole('button', { name: 'Clear filters' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Filters' }));

    fireEvent.change(screen.getByLabelText('Profit centre'), { target: { value: 'SYN PROFIT CENTRE' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ profitCenter: 'SYN PROFIT CENTRE' }), 0));

    fireEvent.change(screen.getByLabelText('Target'), { target: { value: 'F:MANUFACTURER' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ target: 'F:MANUFACTURER' }), 0));

    fireEvent.change(screen.getByLabelText('SAP status'), { target: { value: 'PendingSAP' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ sapStatus: 'PendingSAP' }), 0));

    fireEvent.click(screen.getByLabelText('Heaters only'));
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ heatersOnly: true }), 0));

    fireEvent.change(screen.getByLabelText('Rule'), { target: { value: 'SYN_RULE_1' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ ruleId: 'SYN_RULE_1' }), 0));

    fireEvent.change(screen.getByLabelText('Age'), { target: { value: '72' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ minAgeHours: 72 }), 0));

    fireEvent.click(screen.getByLabelText('Has a note (TBD)'));
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ noteOnly: true }), 0));

    const query = new URLSearchParams(window.location.hash.split('?')[1]);
    expect(Object.fromEntries(query)).toEqual({ pc: 'SYN PROFIT CENTRE', target: 'F:MANUFACTURER', sap: 'PendingSAP', heaters: '1', rule: 'SYN_RULE_1', age: '72', note: '1' });

    fireEvent.click(await screen.findByRole('button', { name: 'Clear filters' }));
    await waitFor(() => expect(window.location.hash).toBe('#/approvals'));
    await waitFor(() =>
      expect(fetchQueue).toHaveBeenLastCalledWith(
        expect.objectContaining({ profitCenter: '', target: '', ruleId: '', sapStatus: '', heatersOnly: false, minAgeHours: 0, noteOnly: false }),
        0
      )
    );
  });

  it('starts another tab with no filter', async () => {
    window.location.hash = '#/approvals?pc=SYN+PROFIT+CENTRE&age=24';
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.click(screen.getByRole('tab', { name: /Returned to me/ }));
    await waitFor(() => expect(window.location.hash).toBe('#/approvals?tab=RETURNED'));
  });

  it('disables the age filter on the SAP-flow tab and never sends an age there', async () => {
    window.location.hash = '#/approvals?tab=IN_SAP_FLOW&age=72';
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });

    fireEvent.click(screen.getByRole('button', { name: /^Filters/ }));
    const age = screen.getByLabelText('Age');
    expect(age).toBeDisabled();
    expect(age).toHaveAttribute('title', expect.stringContaining('wait for people'));
    expect(fetchQueue).toHaveBeenCalledWith(expect.objectContaining({ tab: 'IN_SAP_FLOW', minAgeHours: 0 }), 0);
    expect(screen.queryByRole('checkbox', { name: /^Select/ })).toBeNull(); // nothing to approve on a closed tab
  });

  it('enables the age filter where requests are open', async () => {
    window.location.hash = '#/approvals?tab=RETURNED';
    fetchQueue.mockResolvedValue(queuePage());
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    fireEvent.click(screen.getByRole('button', { name: /^Filters/ }));
    expect(screen.getByLabelText('Age')).toBeEnabled();
  });

  it('changes the page size and starts again at the first page', async () => {
    fetchQueue.mockResolvedValue(queuePage([queueRow(1)], { totalMatches: 90, hasMore: true }));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    // The page-size control sits in the footer bar, next to Next (the Filters dropdown is closed, so it is the only select).
    fireEvent.change(within(screen.getByRole('navigation', { name: 'Pages' })).getByRole('combobox'), { target: { value: '50' } });
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.objectContaining({ pageSize: 50 }), 0));
    await waitFor(() => expect(window.location.hash).toBe('#/approvals?size=50'));
  });

  it('pages forward and back with the row offset, which is not in the address', async () => {
    fetchQueue.mockResolvedValue(queuePage([queueRow(1)], { totalMatches: 60, hasMore: true }));
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    expect(screen.getByRole('button', { name: 'Previous' })).toBeDisabled();
    expect(screen.getByText('Page 1')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.anything(), 25));
    await screen.findByText('Page 2');
    expect(window.location.hash).toBe('#/approvals');

    fireEvent.click(await screen.findByRole('button', { name: 'Previous' }));
    await waitFor(() => expect(fetchQueue).toHaveBeenLastCalledWith(expect.anything(), 0));
  });

  it('shows the request in the client\'s terms: blanks as dashes, TBD as a badge, rule requests with the time they were detected', async () => {
    fetchQueue.mockResolvedValue(
      queuePage([
        queueRow(1, { oldValue: null, note: 'TBD', photoCount: 2, ageHours: 79, sapStatus: 'Mismatch' }),
        queueRow(2, {
          sourceType: 'BUSINESS_RULE',
          sourceLabel: 'Rule HEATER_CLASS_FIRED v1',
          requestedBy: 'system:rule-run',
          detectedAtUtc: '2026-11-16T08:00:00.000Z',
          note: 'check with site',
          targetLabel: '',
          fieldCode: null,
          sapStatus: 'Mismatch',
          equipmentNumber: null,
          equipmentTagNumber: null,
          entityType: 'FLOC',
        }),
      ])
    );
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000001' });
    const [, first, second] = screen.getAllByRole('row');

    const a = within(first!);
    expect(a.getByText('TBD')).toBeInTheDocument();
    expect(a.getByText('SYNTHETIC MFR B')).toBeInTheDocument();
    expect(a.getAllByText('—').length).toBeGreaterThanOrEqual(1); // the blank old value
    expect(a.getByText(/SAP differs/)).toBeInTheDocument();
    expect(a.getByText('by someone@example.test')).toBeInTheDocument();
    expect(a.getByText('open 3 d')).toBeInTheDocument();
    expect(a.getByText(/photo\(s\) attached/)).toBeInTheDocument();
    expect(a.queryByText('Awaiting responsible')).toBeNull(); // the status label is not on the row

    const b = within(second!);
    expect(b.getByText('Rule HEATER_CLASS_FIRED v1')).toBeInTheDocument();
    expect(b.queryByText(/^by /)).toBeNull();
    expect(b.getByText('Detected')).toBeInTheDocument();
    expect(b.getByText('Note: check with site')).toBeInTheDocument();
    expect(b.getByText('Location request')).toBeInTheDocument();
  });
});

describe('MIG-9 wording on the queue', () => {
  beforeEach(() => {
    fetchQueue.mockReset();
    bulkApproveRequests.mockReset();
    window.location.hash = '#/approvals';
  });
  afterEach(() => {
    window.location.hash = '';
  });

  it('lists a final approval that waits for gold apart from apply problems, as "Waiting for gold" (D-95)', async () => {
    fetchQueue.mockResolvedValue(queuePage(mixedRows()));
    bulkApproveRequests.mockResolvedValue(
      bulkAnswer([
        { id: 1, apply: { outcome: 'WAITING', message: 'Waiting for gold.' } },
        { id: 3, apply: { outcome: 'ERROR', message: 'gold build not reachable' } },
      ])
    );
    render(<Approvals />);
    await screen.findByRole('link', { name: 'CR-000002' });
    fireEvent.click(screen.getByRole('checkbox', { name: 'Select all on this page' }));
    fireEvent.click(screen.getByRole('button', { name: 'Bulk approve (2)' }));
    fireEvent.click(within(screen.getByRole('dialog', { name: 'Approve 2 requests?' })).getByRole('button', { name: 'Approve 2 requests' }));
    const result = within(await screen.findByRole('dialog', { name: 'Bulk approval finished' }));
    const waiting = result.getByRole('region', { name: 'Approved, waiting for gold' });
    expect(within(waiting).getByText('CR-000001')).toBeInTheDocument();
    expect(within(waiting).getByText('Waiting for gold')).toBeInTheDocument();
    const pending = result.getByRole('region', { name: 'Approved, golden record not updated yet' });
    expect(within(pending).queryByText('CR-000001')).toBeNull();
    expect(within(pending).getByText(/gold build not reachable/)).toBeInTheDocument();
  });

  it('shows a class replacement in plain words, and no status label on the row (D-75)', async () => {
    fetchQueue.mockResolvedValue(
      queuePage([
        queueRow(1, { requestStatus: 'APPROVED', changeAction: 'REPLACE_CLASS', oldValue: 'SYN_CLASS_OLD', newValue: 'SYN_CLASS_NEW', targetLabel: 'Replace class SYN_CLASS_OLD' }),
      ])
    );
    render(<Approvals />);
    const row = (await screen.findByRole('link', { name: 'CR-000001' })).closest('tr') as HTMLElement;
    expect(within(row).queryByText('Approved, waiting for gold')).toBeNull();
    expect(within(row).getByText('Replace class: SYN_CLASS_OLD → SYN_CLASS_NEW')).toBeInTheDocument();
  });
});
