import { act, fireEvent, render, screen, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { submitChangeRequest, checkAgainstRules } = vi.hoisted(() => ({ submitChangeRequest: vi.fn(), checkAgainstRules: vi.fn() }));
vi.mock('./change-request-api', () => ({ submitChangeRequest, checkAgainstRules }));

import { RequestDialog, type RequestDialogProps } from './request-dialog.component';
import { buildTargetChoices } from './request-dialog-model';
import { FIRED_VALUES, REPLACE_TARGET, REPLACE_VALUES, formOptions, target } from './test-fixtures';

const OWNERSHIP = [
  { fieldCode: 'MANUFACTURER', responsibleRole: 'Operations-IOC', accountableRole: 'SAPBusinessSupport' },
  { fieldCode: 'HEAT_DUTY', responsibleRole: 'Operations-IOC', accountableRole: 'SAPBusinessSupport' },
];

const CHOICES = buildTargetChoices(
  [
    ...formOptions().targets.map((t) => (t.targetCode === 'F:HEAT_DUTY' ? { ...t, currentValue: '2.5000' } : t)),
    target({ targetCode: 'F:EQUIP_CLASS', fieldCode: 'EQUIP_CLASS', label: 'Equipment class', isBlocked: true, blockedReason: 'Only an admin may change this field.' }),
    target({ targetCode: 'F:TAG', fieldCode: 'TAG', label: 'Tag', isKeyField: false }),
  ],
  OWNERSHIP
);

const ALLOWED = [...FIRED_VALUES()].reverse();
const created = (over: Record<string, unknown> = {}) => ({
  ok: true,
  status: 'OK',
  error: null,
  errorCode: null,
  requestId: 42,
  requestRef: 'CR-000042',
  outcome: 'CREATED',
  responsibleGroup: 'Operations-IOC-Carlsbad',
  accountableGroup: 'SAPBusinessSupport',
  ...over,
});

function open(over: Partial<RequestDialogProps> = {}) {
  const onClose = vi.fn();
  const onCreated = vi.fn();
  render(
    <RequestDialog
      entity={{ entityType: 'EQUIPMENT', atlasEntityId: -7 }}
      title="SYN-TAG-0007"
      choices={CHOICES}
      values={ALLOWED}
      initialTargetCode={null}
      onClose={onClose}
      onCreated={onCreated}
      {...over}
    />
  );
  return { onClose, onCreated };
}

const submitButton = () => screen.getByRole('button', { name: 'Submit request' });
const pick = (label: string) => fireEvent.change(screen.getByLabelText('What to change'), { target: { value: label } });
const type = (label: string, value: string) => fireEvent.change(screen.getByLabelText(label), { target: { value } });

describe('Request dialog', () => {
  beforeEach(() => {
    submitChangeRequest.mockReset();
    checkAgainstRules.mockReset();
    checkAgainstRules.mockResolvedValue([]);
  });

  it('opens on the chosen field with its current value read-only and who approves', () => {
    open({ initialTargetCode: 'F:HEAT_DUTY' });
    expect(screen.getByRole('dialog', { name: 'Request a change to SYN-TAG-0007' })).toBeInTheDocument();
    expect(screen.getByLabelText('What to change')).toHaveValue('F:HEAT_DUTY');
    const dialog = screen.getByRole('dialog');
    expect(within(dialog).getByText('2.5000 MMBTU/hr')).toBeInTheDocument();
    expect(within(dialog).getByText(/Operations-IOC/)).toBeInTheDocument();
    expect(within(dialog).getByText(/SAPBusinessSupport/)).toBeInTheDocument();
  });

  it('starts with no field when none was chosen, and offers only the fields the person may request', () => {
    open();
    expect(screen.getByLabelText('What to change')).toHaveValue('');
    const names = within(screen.getByLabelText('What to change')).getAllByRole('option').map((o) => o.textContent);
    expect(names).toEqual(['Choose a field, characteristic or class', 'Manufacturer', 'Heat duty', 'Tag', 'Fired or unfired']);
    expect(screen.queryByLabelText('New value')).toBeNull();
    expect(submitButton()).toBeDisabled();
  });

  it('ignores a starting field that the person may not request', () => {
    open({ initialTargetCode: 'F:EQUIP_CLASS' });
    expect(screen.getByLabelText('What to change')).toHaveValue('');
  });

  it('says so when a field has no approval route', () => {
    open({ initialTargetCode: 'F:TAG' });
    expect(screen.getByText('no route')).toBeInTheDocument();
  });

  it('keeps Submit disabled until the value differs and a reason is given', () => {
    open({ initialTargetCode: 'F:MANUFACTURER' });
    expect(submitButton()).toBeDisabled();

    type('New value', 'SYNTHETIC MFR A');
    type('Reason for the change', 'nameplate');
    expect(submitButton()).toBeDisabled();
    expect(screen.getByText(/already has: type a different one/)).toBeInTheDocument();

    type('New value', 'SYNTHETIC MFR B');
    expect(submitButton()).toBeEnabled();

    type('Reason for the change', '   ');
    expect(submitButton()).toBeDisabled();
  });

  it('compares a number field as numbers: 2.50 is the value 2.5000 already there', () => {
    open({ initialTargetCode: 'F:HEAT_DUTY' });
    type('Reason for the change', 'nameplate');
    type('New value', '2.50');
    expect(submitButton()).toBeDisabled();
    type('New value', '3');
    expect(submitButton()).toBeEnabled();
    type('New value', '3.123456');
    expect(submitButton()).toBeDisabled();
    expect(screen.getByText(/At most 4 decimals/)).toBeInTheDocument();
    expect(screen.getByLabelText('New value')).toHaveAttribute('inputmode', 'decimal');
  });

  it('shows a drop-down of the allowed values, in order, for a list field', () => {
    open({ initialTargetCode: 'C:SYN_HEATER_CLASS:FIRED_UNFIRED' });
    const value = screen.getByLabelText('New value');
    expect(value.tagName).toBe('SELECT');
    expect(within(value).getAllByRole('option').map((o) => o.textContent)).toEqual(['Choose a value', 'FIRED (Fired)', 'UNFIRED (Unfired)']);
    type('Reason for the change', 'it is not fired');
    expect(submitButton()).toBeDisabled();
    fireEvent.change(value, { target: { value: 'FIRED' } });
    expect(submitButton()).toBeDisabled(); // the value it already has
    fireEvent.change(value, { target: { value: 'UNFIRED' } });
    expect(submitButton()).toBeEnabled();
  });

  it('clears the typed value when another field is chosen', () => {
    open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    pick('F:HEAT_DUTY');
    expect(screen.getByLabelText('New value')).toHaveValue('');
  });

  it('counts the reason against its 400 character limit', () => {
    open({ initialTargetCode: 'F:MANUFACTURER' });
    type('Reason for the change', 'abc');
    expect(screen.getByText('3 / 400')).toBeInTheDocument();
    expect(screen.getByLabelText('Reason for the change')).toHaveAttribute('maxlength', '400');
  });

  it('sends a manual request for the heater and shows the new request with a link', async () => {
    submitChangeRequest.mockResolvedValue(created());
    const { onCreated } = open({ initialTargetCode: 'F:HEAT_DUTY' });
    type('New value', '3.5');
    type('Reason for the change', ' bigger burner ');
    await act(async () => {
      fireEvent.click(submitButton());
    });

    expect(submitChangeRequest).toHaveBeenCalledWith({
      source: 'MANUAL',
      entityType: 'EQUIPMENT',
      atlasEntityId: -7,
      targetCode: 'F:HEAT_DUTY',
      oldValue: '2.5000',
      newValue: '3.5',
      reason: 'bigger burner',
      comment: '',
      evidenceJson: '',
    });
    expect(screen.getByRole('status')).toHaveTextContent('Request created');
    expect(screen.getByRole('status')).toHaveTextContent('Operations-IOC-Carlsbad');
    expect(screen.getByRole('link', { name: 'CR-000042' })).toHaveAttribute('href', '#/requests/42');
    expect(onCreated).toHaveBeenCalledTimes(1);
  });

  it('shows what the published rules say before the first submit, and "Submit anyway" sends it (MIG-7, D-38)', async () => {
    submitChangeRequest.mockResolvedValue(created());
    checkAgainstRules.mockResolvedValue([
      { ruleId: 'SYN_DUTY', ruleVersion: 1, ruleName: 'SYN heat duty range', severity: 'WARN', entityType: 'EQUIPMENT', atlasEntityId: -7,
        targetTable: 'equipment_characteristic', columnName: null, characteristicName: 'HEAT_DUTY', currentValue: '3.5', proposedValue: null,
        violationDescription: 'Heat duty looks high' },
    ]);
    open({ initialTargetCode: 'F:HEAT_DUTY' });
    type('New value', '3.5');
    type('Reason for the change', 'bigger burner');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(checkAgainstRules).toHaveBeenCalledTimes(1);
    expect(JSON.parse(String(checkAgainstRules.mock.calls[0]?.[0]))[0]).toMatchObject({ entity_type: 'EQUIPMENT', atlas_entity_id: -7, new_value: '3.5' });
    expect(submitChangeRequest).not.toHaveBeenCalled();
    expect(screen.getByRole('region', { name: 'What the rules say' })).toHaveTextContent('Heat duty looks high');
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Submit anyway' }));
    });
    expect(submitChangeRequest).toHaveBeenCalledTimes(1);
    expect(checkAgainstRules).toHaveBeenCalledTimes(1);
  });

  it('submits when the rule check itself fails (advisory only)', async () => {
    submitChangeRequest.mockResolvedValue(created());
    checkAgainstRules.mockRejectedValue(new Error('rules engine down'));
    open({ initialTargetCode: 'F:HEAT_DUTY' });
    type('New value', '3.5');
    type('Reason for the change', 'bigger burner');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(submitChangeRequest).toHaveBeenCalledTimes(1);
  });

  it('closes from the success state', async () => {
    submitChangeRequest.mockResolvedValue(created());
    const { onClose } = open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    // the dialog's own X and the footer button share the name "Close"; the footer one is the last
    fireEvent.click(screen.getAllByRole('button', { name: 'Close' }).at(-1)!);
    expect(onClose).toHaveBeenCalled();
  });

  it('says an open request already proposes this change, and does not reload the list', async () => {
    submitChangeRequest.mockResolvedValue(created({ outcome: 'DUPLICATE_SUPPRESSED', requestId: 9, requestRef: 'CR-000009' }));
    const { onCreated } = open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(screen.getByRole('status')).toHaveTextContent('An open request already proposes this change');
    expect(screen.getByRole('link', { name: 'CR-000009' })).toHaveAttribute('href', '#/requests/9');
    expect(onCreated).not.toHaveBeenCalled();
  });

  it('says another open request proposes a different value for the field', async () => {
    submitChangeRequest.mockResolvedValue(created({ outcome: 'BLOCKED_INCOMPATIBLE', requestId: 11, requestRef: 'CR-000011' }));
    const { onCreated } = open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(screen.getByRole('status')).toHaveTextContent('Another open request proposes a different value for this target');
    expect(screen.getByRole('link', { name: 'CR-000011' })).toBeInTheDocument();
    expect(onCreated).not.toHaveBeenCalled();
  });

  it('keeps the dialog open and shows the refusal text when the server says no', async () => {
    submitChangeRequest.mockRejectedValue(new Error('Your sign-in is not linked to a person yet. Send the id shown on the screen to an admin.'));
    const { onCreated } = open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(screen.getByRole('alert')).toHaveTextContent('not linked to a person yet');
    expect(screen.getByRole('dialog', { name: /Request a change to/ })).toBeInTheDocument();
    expect(submitButton()).toBeEnabled(); // the person can correct the form and try again
    expect(onCreated).not.toHaveBeenCalled();
  });

  it('is busy while the request runs: no second submit, and it cannot be dismissed', async () => {
    let finish: (value: unknown) => void = () => undefined;
    submitChangeRequest.mockReturnValue(new Promise((resolve) => (finish = resolve)));
    const { onClose } = open({ initialTargetCode: 'F:MANUFACTURER' });
    type('New value', 'SYNTHETIC MFR B');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(screen.getByRole('button', { name: 'Submitting…' })).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Cancel' })).toBeDisabled();
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(onClose).not.toHaveBeenCalled();
    expect(submitChangeRequest).toHaveBeenCalledTimes(1);
    await act(async () => finish(created()));
    expect(screen.getByRole('status')).toHaveTextContent('Request created');
  });

  it('raises a request on a functional location by its ATLAS id', async () => {
    submitChangeRequest.mockResolvedValue(created());
    open({
      entity: { entityType: 'FLOC', atlasEntityId: -1007 },
      choices: buildTargetChoices([target({ targetCode: 'F:FLOC_DESCRIPTION', fieldCode: 'FLOC_DESCRIPTION', label: 'FLOC description', currentValue: 'SYN SLOT' })], []),
      initialTargetCode: 'F:FLOC_DESCRIPTION',
    });
    type('New value', 'SYN SLOT 2');
    type('Reason for the change', 'why');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(submitChangeRequest).toHaveBeenCalledWith(expect.objectContaining({ entityType: 'FLOC', atlasEntityId: -1007, targetCode: 'F:FLOC_DESCRIPTION' }));
  });
  it('offers "Replace class" in the Classes group and sends the class replaced and the new class (D-75)', async () => {
    submitChangeRequest.mockResolvedValue(created());
    checkAgainstRules.mockResolvedValue([]);
    open({ choices: buildTargetChoices([...formOptions().targets, REPLACE_TARGET()], OWNERSHIP), values: [...ALLOWED, ...REPLACE_VALUES()] });
    const classes = screen.getByRole('group', { name: 'Classes' });
    expect(within(classes).getByRole('option', { name: 'Replace class SYN_HEATER_CLASS' })).toBeInTheDocument();
    pick('R:SYN_HEATER_CLASS');
    const value = screen.getByLabelText('New value');
    expect(within(value).getAllByRole('option').map((o) => o.textContent)).toEqual(['Choose a value', 'SYN_OTHER_CLASS (Synthetic other class)']);
    expect(screen.getByText('Choose the class that replaces SYN_HEATER_CLASS.')).toBeInTheDocument();
    fireEvent.change(value, { target: { value: 'SYN_OTHER_CLASS' } });
    type('Reason for the change', 'wrong class');
    await act(async () => {
      fireEvent.click(submitButton());
    });
    expect(submitChangeRequest).toHaveBeenCalledWith(
      expect.objectContaining({ targetCode: 'R:SYN_HEATER_CLASS', oldValue: 'SYN_HEATER_CLASS', newValue: 'SYN_OTHER_CLASS', reason: 'wrong class' })
    );
  });

  it('Fix on a "replace class" finding starts on that target with the proposed class filled in (DET-03)', () => {
    open({
      choices: buildTargetChoices([REPLACE_TARGET()], []),
      values: REPLACE_VALUES(),
      initialTargetCode: 'R:SYN_HEATER_CLASS',
      initialValue: 'SYN_OTHER_CLASS',
      initialReason: 'Rule SYN_CLASS_RULE: wrong class',
    });
    expect(screen.getByLabelText('What to change')).toHaveValue('R:SYN_HEATER_CLASS');
    expect(screen.getByLabelText('New value')).toHaveValue('SYN_OTHER_CLASS');
    expect(submitButton()).toBeEnabled();
  });

  it('explains an empty picker', () => {
    open({ choices: buildTargetChoices([target({ isBlocked: true })], []) });
    expect(screen.getByText('Nothing on this object can be requested by you.')).toBeInTheDocument();
  });

  it('closes with Escape and with Cancel when idle', () => {
    const { onClose } = open();
    fireEvent.keyDown(document, { key: 'Escape' });
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(onClose).toHaveBeenCalledTimes(2);
  });
});
