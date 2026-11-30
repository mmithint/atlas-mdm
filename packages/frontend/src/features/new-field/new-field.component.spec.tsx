import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const fns = vi.hoisted(() => ({
  getNewFieldForm: vi.fn(),
  checkNewFieldName: vi.fn(),
  submitNewField: vi.fn(),
  getNewField: vi.fn(),
}));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { NewFieldPage } from './new-field.component';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };

beforeEach(() => {
  Object.values(fns).forEach((f) => f.mockReset());
  fns.getNewFieldForm.mockImplementation(async ({ objectType }: { objectType: string }) => ({
    ...OK,
    classes: objectType === 'FLOC' ? [{ classCode: 'SYN_FLOC_CLASS', classDescription: null }] : [{ classCode: 'SYN_CLASS', classDescription: 'Synthetic class' }],
  }));
  fns.checkNewFieldName.mockResolvedValue({ ...OK, matches: [] });
});

function fill() {
  fireEvent.change(screen.getByLabelText('Characteristic name'), { target: { value: 'syn_heat_source' } });
  fireEvent.change(screen.getByLabelText('Description'), { target: { value: 'Synthetic field' } });
  fireEvent.change(screen.getByLabelText('Allowed values'), { target: { value: 'SYN_A\nSYN_B' } });
  fireEvent.change(screen.getByLabelText('Justification'), { target: { value: 'Synthetic reason' } });
}

describe('New field request page', () => {
  it('sends a complete request with the name in upper case and the picked class', async () => {
    fns.submitNewField.mockResolvedValue({ ...OK, requestId: 12, requestRef: 'CR-12', outcome: 'CREATED' });
    render(<NewFieldPage resendText={null} />);
    fireEvent.click(await screen.findByRole('checkbox'));
    fill();
    await waitFor(() => expect(fns.checkNewFieldName).toHaveBeenCalledWith({ name: 'SYN_HEAT_SOURCE', excludeRequestId: 0 }));
    fireEvent.click(screen.getByRole('button', { name: 'Send the request' }));
    await screen.findByText(/Request sent/);
    expect(fns.submitNewField).toHaveBeenCalledWith(
      expect.objectContaining({ objectType: 'EQUIPMENT', proposedName: 'SYN_HEAT_SOURCE', classesJson: '["SYN_CLASS"]', valuesJson: '["SYN_A","SYN_B"]', requestId: 0 })
    );
  });

  it('names what is missing and sends nothing', async () => {
    render(<NewFieldPage resendText={null} />);
    await screen.findByRole('checkbox');
    fireEvent.click(screen.getByRole('button', { name: 'Send the request' }));
    expect(await screen.findByText('Pick at least one class.')).toBeTruthy();
    expect(fns.submitNewField).not.toHaveBeenCalled();
  });

  it('shows an exact match as blocking (D-127) and keeps the request from being sent', async () => {
    fns.checkNewFieldName.mockResolvedValue({
      ...OK,
      matches: [{ source: 'REQUEST', matchKind: 'EXACT', isBlocking: true, name: 'SYN_HEAT_SOURCE', description: null, className: null, classCount: null, requestId: 9, requestRef: 'CR-9', requestStatus: 'APPROVED' }],
    });
    render(<NewFieldPage resendText={null} />);
    fireEvent.click(await screen.findByRole('checkbox'));
    fill();
    expect(await screen.findByText(/already requested in CR-9/)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Send the request' }));
    expect(fns.submitNewField).not.toHaveBeenCalled();
  });

  it('switching to FLOC loads its class list and clears the picked classes', async () => {
    render(<NewFieldPage resendText={null} />);
    fireEvent.click(await screen.findByRole('checkbox'));
    fireEvent.click(screen.getByRole('radio', { name: 'Functional location (FLOC)' }));
    await waitFor(() => expect(fns.getNewFieldForm).toHaveBeenCalledWith({ objectType: 'FLOC' }));
    expect(await screen.findByText('SYN_FLOC_CLASS')).toBeTruthy();
    expect(screen.queryByLabelText('Picked classes')).toBeNull();
  });

  it('opens a returned request pre-filled and sends it again (D-125)', async () => {
    fns.getNewField.mockResolvedValue({
      ...OK,
      header: {
        requestId: 5, requestRef: 'CR-5', requestStatus: 'RETURNED', objectType: 'EQUIPMENT', fieldKind: 'CHARACTERISTIC', proposedName: 'SYN_X',
        description: 'd', dataType: 'CHAR', inputType: 'FREE', unit: null, requirement: 'OPTIONAL', justification: 'j', notes: null, sampleData: null,
        requestedBy: null, requestedAtUtc: null, canResend: true, isSentToGovernance: false,
      },
      classes: [{ classCode: 'SYN_CLASS', classDescription: null, inList: true }],
      values: [],
    });
    fns.submitNewField.mockResolvedValue({ ...OK, requestId: 5, requestRef: 'CR-5', outcome: 'RESUBMITTED' });
    render(<NewFieldPage resendText="5" />);
    expect(await screen.findByDisplayValue('SYN_X')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Send again' }));
    await screen.findByText(/Sent again/);
    expect(fns.submitNewField).toHaveBeenCalledWith(expect.objectContaining({ requestId: 5, inputType: 'FREE', valuesJson: '' }));
  });

  it('a request that is not returned to the person cannot be sent again here', async () => {
    fns.getNewField.mockResolvedValue({
      ...OK,
      header: {
        requestId: 5, requestRef: 'CR-5', requestStatus: 'PENDING_RESPONSIBLE', objectType: 'EQUIPMENT', fieldKind: 'CHARACTERISTIC', proposedName: 'SYN_X',
        description: 'd', dataType: 'CHAR', inputType: 'FREE', unit: null, requirement: 'OPTIONAL', justification: 'j', notes: null, sampleData: null,
        requestedBy: null, requestedAtUtc: null, canResend: false, isSentToGovernance: false,
      },
      classes: [],
      values: [],
    });
    render(<NewFieldPage resendText="5" />);
    expect(await screen.findByText(/not returned to you for correction/)).toBeTruthy();
  });
});
