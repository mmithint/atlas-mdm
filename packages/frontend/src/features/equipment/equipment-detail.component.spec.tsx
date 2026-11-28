import { act, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { ProfileContext, type MyProfile, type ProfileState } from '@/app/profile.context';

const { fetchEquipment, fetchFormOptions, fetchEquipmentRequests, submitChangeRequest } = vi.hoisted(() => ({
  fetchEquipment: vi.fn(),
  fetchFormOptions: vi.fn(),
  fetchEquipmentRequests: vi.fn(),
  submitChangeRequest: vi.fn(),
}));
vi.mock('./equipment-api', () => ({ fetchEquipment }));
vi.mock('./change-request-api', () => ({ fetchFormOptions, fetchEquipmentRequests, submitChangeRequest, checkAgainstRules: vi.fn().mockResolvedValue([]) }));
// APP-7a: the Verification and Evidence cards read through the Field view's calls
const { loadVerification, loadPhotos } = vi.hoisted(() => ({ loadVerification: vi.fn(), loadPhotos: vi.fn() }));
vi.mock('@/features/field/field-api', () => ({ loadVerification, loadPhotos, loadPhotoUrl: vi.fn().mockResolvedValue('data:image/jpeg;base64,') }));

import { EquipmentDetail } from './equipment-detail.component';
import { equipmentDetail, formOptions, requestRow, target } from './test-fixtures';

const NO_SCOPE = { allOrcm: false, profitCenters: [] };
const PROFILE: MyProfile = {
  status: 'OK',
  userId: '11111111-2222-3333-4444-555555555555',
  email: 'tester.one@example.test',
  displayName: 'Tester One',
  roles: ['GeneralViewer'],
  groups: [],
  canView: true,
  canSubmitRequests: true,
  canEditRules: false,
  canPublishRules: false,
  canResponsibleApprove: false,
  canAccountableApprove: false,
  canManageAdmin: false,
  responsibleScope: NO_SCOPE,
  accountableScope: NO_SCOPE,
};
const READY: ProfileState = { status: 'ready', profile: PROFILE };
const ENTITY = { entityType: 'EQUIPMENT', atlasEntityId: -1 };

function renderDetail(idText = '-1', profile: ProfileState = READY) {
  return render(
    <ProfileContext.Provider value={{ state: profile, reload: vi.fn() }}>
      <EquipmentDetail idText={idText} />
    </ProfileContext.Provider>
  );
}

describe('S-5 Equipment detail', () => {
  beforeEach(() => {
    loadVerification.mockReset().mockResolvedValue({ keyFieldsTotal: 9, keyFieldsVerified: 0, verificationPct: 0, lastVerifiedAtUtc: null, visits: 0, lastVisitAtUtc: null, fields: [] });
    loadPhotos.mockReset().mockResolvedValue([]);
    fetchEquipment.mockReset();
    fetchFormOptions.mockReset();
    fetchEquipmentRequests.mockReset();
    submitChangeRequest.mockReset();
    fetchFormOptions.mockResolvedValue(formOptions());
    fetchEquipmentRequests.mockResolvedValue({ totalCount: 0, rows: [] });
    fetchEquipment.mockResolvedValue(equipmentDetail());
  });

  it('shows the equipment with the Tech ID as title, asking by ATLAS id', async () => {
    renderDetail();
    expect(await screen.findByRole('heading', { level: 1, name: 'SYN-TAG-0001' })).toBeInTheDocument();
    expect(fetchEquipment).toHaveBeenCalledWith(-1);
    await waitFor(() => expect(fetchFormOptions).toHaveBeenCalledWith(ENTITY));
    expect(screen.getAllByText('SYN-EQ-0001').length).toBeGreaterThan(0);
  });

  it('lists the field targets, key fields first, with the unit', async () => {
    renderDetail();
    const table = await screen.findByRole('table', { name: 'The fields of this equipment' });
    expect(within(table).getByText('Key fields')).toBeInTheDocument();
    const duty = within(table).getByRole('row', { name: /Heat duty/ });
    expect(within(duty).getByText('2.5 MMBTU/hr')).toBeInTheDocument();
    const manufacturer = within(table).getByRole('row', { name: /Manufacturer/ });
    expect(within(manufacturer).getByText(/Operations-IOC/)).toBeInTheDocument();
    expect(within(duty).getByText('route set when the request is made')).toBeInTheDocument();
  });

  it('lists the characteristics with their class and value', async () => {
    renderDetail();
    const table = await screen.findByRole('table', { name: 'The characteristics of this equipment' });
    const row = within(table).getByRole('row', { name: /Fired or unfired/ });
    expect(within(row).getByText('SYN_HEATER_CLASS')).toBeInTheDocument();
    expect(within(row).getByText('FIRED')).toBeInTheDocument();
  });

  it('links the facility to the drill-down', async () => {
    renderDetail();
    await screen.findByRole('heading', { level: 1 });
    expect(screen.getByRole('link', { name: 'SYN-FL-AREA-01' })).toHaveAttribute('href', '#/equipment?facility=SYN-FL-AREA-01');
  });

  it('shows the Verification card (DET-11) and the Evidence card (FV-16), in plain words', async () => {
    loadVerification.mockResolvedValue({
      keyFieldsTotal: 9, keyFieldsVerified: 2, verificationPct: 22.22, lastVerifiedAtUtc: null, visits: 1, lastVisitAtUtc: '2026-11-27T10:00:00.000Z',
      fields: [{ fieldCode: 'MANUFACTURER', formLabel: 'Equipment Manufacturer', mark: 'VERIFIED_CORRECT', verifiedAtUtc: '2026-11-27T10:00:00.000Z', verifiedBy: 'x@example.test', requestRef: null, requestStatus: null, isCounted: true }],
    });
    loadPhotos.mockResolvedValue([]);
    renderDetail();
    await screen.findByRole('heading', { level: 1 });
    const verification = screen.getByRole('region', { name: 'Verification' });
    expect(await within(verification).findByText('22%')).toBeInTheDocument();
    expect(within(verification).getByText(/2 of 9 key fields/)).toBeInTheDocument();
    const evidence = screen.getByRole('region', { name: 'Evidence' });
    expect(await within(evidence).findByText('No photo of this heater has been taken in the field yet.')).toBeInTheDocument();
    expect(screen.queryByText('Coming later')).toBeNull();
    // plain words, never our internal phase codes (D-76)
    expect(screen.queryByText(/APP-\d/)).toBeNull();
  });

  it('says there is no such equipment, and does not ask the server for a broken id', async () => {
    renderDetail('abc');
    expect(await screen.findByText('No such equipment')).toBeInTheDocument();
    expect(fetchEquipment).not.toHaveBeenCalled();
  });

  it('says there is no such equipment for an unknown id', async () => {
    fetchEquipment.mockResolvedValue(null);
    renderDetail('-999999');
    expect(await screen.findByText('No such equipment')).toBeInTheDocument();
  });

  it('shows a failure with a way to try again', async () => {
    fetchEquipment.mockRejectedValueOnce(new Error('function said no'));
    renderDetail();
    expect(await screen.findByRole('alert')).toHaveTextContent('function said no');
    expect(screen.getByRole('button', { name: 'Try again' })).toBeInTheDocument();
  });

  describe('Request change', () => {
    const header = () => screen.getByRole('button', { name: 'Request change' });
    const rowButton = (label: string) => screen.getByRole('button', { name: `Request a change to ${label}` });

    it('opens the dialog from the header with nothing chosen', async () => {
      renderDetail();
      await waitFor(() => expect(header()).toBeEnabled());
      fireEvent.click(header());
      expect(screen.getByRole('dialog', { name: 'Request a change to SYN-TAG-0001' })).toBeInTheDocument();
      expect(screen.getByLabelText('What to change')).toHaveValue('');
    });

    it("opens the dialog from a row's pencil with that target chosen", async () => {
      renderDetail();
      await waitFor(() => expect(rowButton('Heat duty')).toBeEnabled());
      fireEvent.click(rowButton('Heat duty'));
      expect(within(screen.getByRole('dialog')).getByLabelText('What to change')).toHaveValue('F:HEAT_DUTY');
    });

    it('opens the dialog from a characteristic', async () => {
      renderDetail();
      await waitFor(() => expect(rowButton('Fired or unfired')).toBeEnabled());
      fireEvent.click(rowButton('Fired or unfired'));
      expect(within(screen.getByRole('dialog')).getByLabelText('What to change')).toHaveValue('C:SYN_HEATER_CLASS:FIRED_UNFIRED');
    });

    it("keeps a blocked target's button off with the server's reason", async () => {
      fetchFormOptions.mockResolvedValue(
        formOptions({ targets: [target(), target({ targetCode: 'F:HEAT_DUTY', fieldCode: 'HEAT_DUTY', label: 'Heat duty', isBlocked: true, blockedReason: 'Admins only.' })] })
      );
      renderDetail();
      await waitFor(() => expect(rowButton('Manufacturer')).toBeEnabled());
      expect(rowButton('Heat duty')).toBeDisabled();
      expect(rowButton('Heat duty')).toHaveAttribute('title', 'Admins only.');
    });

    it('switches everything off, saying why, for a person who may not submit', async () => {
      fetchFormOptions.mockResolvedValue(formOptions({ canSubmit: false }));
      renderDetail();
      await waitFor(() => expect(header()).toHaveAttribute('title', 'You are not allowed to submit change requests.'));
      expect(header()).toBeDisabled();
      for (const b of screen.getAllByRole('button', { name: /Request a change to/ })) expect(b).toBeDisabled();
    });

    it('switches everything off for a sign-in that is not linked to a person yet', async () => {
      renderDetail('-1', { status: 'ready', profile: { ...PROFILE, status: 'NOT_REGISTERED' } });
      await screen.findByRole('heading', { level: 1 });
      expect(header()).toBeDisabled();
      expect(header()).toHaveAttribute('title', expect.stringMatching(/not linked to a person/));
    });

    it('never breaks the page when the form options fail', async () => {
      fetchFormOptions.mockRejectedValue(new Error('options said no'));
      renderDetail();
      expect(await screen.findByRole('heading', { level: 1, name: 'SYN-TAG-0001' })).toBeInTheDocument();
      await waitFor(() => expect(header()).toHaveAttribute('title', expect.stringMatching(/options said no/)));
      expect(header()).toBeDisabled();
    });
  });

  describe('Requests on this equipment', () => {
    it('shows the requests and asks by entity', async () => {
      fetchEquipmentRequests.mockResolvedValue({ totalCount: 1, rows: [requestRow(5)] });
      renderDetail();
      expect(await screen.findByRole('link', { name: 'CR-000005' })).toHaveAttribute('href', '#/requests/5');
      expect(fetchEquipmentRequests).toHaveBeenCalledWith(ENTITY);
    });

    it('reloads the list after a request was created from the dialog', async () => {
      fetchEquipmentRequests.mockResolvedValueOnce({ totalCount: 0, rows: [] });
      renderDetail();
      await screen.findByText('No requests yet');
      await waitFor(() => expect(screen.getByRole('button', { name: 'Request change' })).toBeEnabled());

      submitChangeRequest.mockResolvedValue({
        ok: true,
        status: 'OK',
        error: null,
        errorCode: null,
        requestId: 8,
        requestRef: 'CR-000008',
        outcome: 'CREATED',
        responsibleGroup: 'SYN-GROUP-R',
        accountableGroup: 'SYN-GROUP-A',
      });
      fetchEquipmentRequests.mockResolvedValueOnce({ totalCount: 1, rows: [requestRow(8)] });

      fireEvent.click(screen.getByRole('button', { name: 'Request a change to Manufacturer' }));
      fireEvent.change(screen.getByLabelText('New value'), { target: { value: 'SYNTHETIC MFR B' } });
      fireEvent.change(screen.getByLabelText('Reason for the change'), { target: { value: 'nameplate' } });
      await act(async () => {
        fireEvent.click(screen.getByRole('button', { name: 'Submit request' }));
      });

      expect(submitChangeRequest).toHaveBeenCalledWith(
        expect.objectContaining({ atlasEntityId: -1, targetCode: 'F:MANUFACTURER', newValue: 'SYNTHETIC MFR B' })
      );
      await waitFor(() => expect(fetchEquipmentRequests).toHaveBeenCalledTimes(2));
      expect((await screen.findAllByRole('link', { name: 'CR-000008' })).length).toBeGreaterThan(1);
    });
  });

  describe('Rule checks (APP-5)', () => {
    const badge = (over: Record<string, unknown>) => ({
      ruleId: 'SYN_RULE_A', ruleVersion: 1, ruleName: 'SYN rule A', severity: 'WARN', requestMode: 'REPORT_ONLY', ruleStatus: 'VALID',
      runId: '-1', checkedAtUtc: '2026-11-22T02:11:00.000Z', resultCount: 0, resultId: null, violationDescription: null, note: null,
      currentValue: null, proposedValue: null, fixTargetCode: null, fixTargetLabel: null, fixValue: null, requestId: null,
      requestRef: null, requestStatus: null, requestOutcome: null, ...over,
    });
    const invalid = badge({
      ruleId: 'SYN_RULE_B', ruleName: 'SYN rule B', ruleStatus: 'INVALID', resultCount: 1, resultId: '-7',
      violationDescription: 'SYN manufacturer looks wrong', currentValue: 'SYNTHETIC MFR A', proposedValue: 'SYNTHETIC MFR B',
      fixTargetCode: 'F:MANUFACTURER', fixTargetLabel: 'Manufacturer', fixValue: 'SYNTHETIC MFR B',
    });
    const turned = badge({
      ruleId: 'SYN_RULE_C', ruleName: 'SYN rule C', ruleStatus: 'INVALID', requestMode: 'CREATE_REQUEST', severity: 'ERROR',
      resultCount: 1, violationDescription: 'SYN fired', fixTargetCode: 'F:MANUFACTURER', requestId: 9, requestRef: 'CR-000009',
      requestStatus: 'PENDING_RESPONSIBLE', requestOutcome: 'CREATED',
    });

    it('shows one card per rule with its verdict and a summary line', async () => {
      fetchEquipment.mockResolvedValue(equipmentDetail({ ruleStatus: [invalid, turned, badge({}), badge({ ruleId: 'SYN_RULE_D', ruleName: 'SYN rule D', ruleStatus: 'NOT_RUN' })] as never }));
      renderDetail();
      expect(await screen.findByRole('heading', { name: 'Rule checks' })).toBeInTheDocument();
      expect(screen.getByText('2 of 4 rules flag this equipment.', { exact: false })).toBeInTheDocument();
      expect(screen.getByRole('article', { name: 'SYN rule A: Valid' })).toBeInTheDocument();
      expect(screen.getByRole('article', { name: 'SYN rule D: Not run yet' })).toHaveTextContent('The rule has not run yet.');
      const c = screen.getByRole('article', { name: 'SYN rule C: Invalid' });
      expect(within(c).getByRole('link', { name: /CR-000009/ })).toHaveAttribute('href', '#/requests/9');
      expect(within(c).queryByRole('button', { name: 'Fix' })).toBeNull();
      expect(within(c).getByText('Auto-route')).toBeInTheDocument();
    });

    it('"Fix" opens the request dialog on the target of the rule, with its value and a reason', async () => {
      fetchEquipment.mockResolvedValue(equipmentDetail({ ruleStatus: [invalid] as never }));
      renderDetail();
      const card = await screen.findByRole('article', { name: 'SYN rule B: Invalid' });
      const fix = within(card).getByRole('button', { name: 'Fix' });
      await waitFor(() => expect(fix).toBeEnabled());
      fireEvent.click(fix);
      const dialog = screen.getByRole('dialog');
      expect(within(dialog).getByLabelText('What to change')).toHaveValue('F:MANUFACTURER');
      expect(within(dialog).getByLabelText('New value')).toHaveValue('SYNTHETIC MFR B');
      expect(within(dialog).getByLabelText('Reason for the change')).toHaveValue('Rule SYN_RULE_B: SYN manufacturer looks wrong');
    });

    it('keeps "Fix" off when the person may not request that target', async () => {
      fetchFormOptions.mockResolvedValue(formOptions({ targets: [target({ isBlocked: true, blockedReason: 'Only an admin may ask to change this by hand.' })] }));
      fetchEquipment.mockResolvedValue(equipmentDetail({ ruleStatus: [invalid] as never }));
      renderDetail();
      const card = await screen.findByRole('article', { name: 'SYN rule B: Invalid' });
      await waitFor(() => expect(within(card).getByRole('button', { name: 'Fix' })).toHaveAttribute('title', 'You may not request a change to this field.'));
      expect(within(card).getByRole('button', { name: 'Fix' })).toBeDisabled();
    });

    it('says so when no rule applies', async () => {
      renderDetail();
      expect(await screen.findByText('No rule in force applies to this equipment.', { exact: false })).toBeInTheDocument();
    });
  });
});
