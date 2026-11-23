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
vi.mock('./change-request-api', () => ({ fetchFormOptions, fetchEquipmentRequests, submitChangeRequest }));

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
    expect(fetchFormOptions).toHaveBeenCalledWith(ENTITY);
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

  it('says what is still to come', async () => {
    renderDetail();
    await screen.findByRole('heading', { level: 1 });
    for (const name of ['Rule results', 'Verification', 'Evidence']) {
      expect(screen.getByRole('region', { name: `${name}, not built yet` })).toBeInTheDocument();
    }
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
});
