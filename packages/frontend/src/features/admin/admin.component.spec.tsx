import { fireEvent, render, screen, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const fns = vi.hoisted(() => ({
  getAdminPeople: vi.fn(),
  getAdminGroups: vi.fn(),
  getAdminAssignments: vi.fn(),
  getAdminRoles: vi.fn(),
  saveAdminPerson: vi.fn(),
  decideAccessRequest: vi.fn(),
  saveRole: vi.fn(),
}));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { Admin } from './admin.component';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };
const REFUSED = (errorCode: number, error: string) => ({ ...OK, ok: false, status: 'REFUSED', error, errorCode });

const PERSON = {
  identityId: 1,
  email: 'invited.person@example.test',
  displayName: 'Invited Person',
  status: 'INVITED',
  isLinked: false,
  isAdmin: false,
  invitedBy: null,
  invitedAtUtc: null,
  boundBy: null,
  boundAtUtc: null,
  groupKeys: ['G-ONE'],
  directRoles: [],
};
const REQUEST = {
  accessRequestId: 7,
  userId: '11111111-2222-3333-4444-555555555555',
  reportedEmail: 'invited.person@example.test',
  reportedName: null,
  requestedAtUtc: '2026-11-27T10:00:00.000Z',
  status: 'PENDING',
  matchedIdentityId: 1,
  matchedEmail: 'invited.person@example.test',
  decidedBy: null,
  decidedAtUtc: null,
  decisionNote: null,
};
const GROUPS = { ...OK, groups: [{ groupKey: 'G-ONE', displayName: 'Group one', groupSource: null, isActive: true, roles: '', activeMemberCount: 1, registeredMemberCount: 0 }], memberships: [] };

beforeEach(() => {
  Object.values(fns).forEach((f) => f.mockReset());
  fns.getAdminPeople.mockResolvedValue({ ...OK, people: [PERSON], accessRequests: [REQUEST] });
  fns.getAdminGroups.mockResolvedValue(GROUPS);
});

describe('Admin', () => {
  it('opens on People with the open access requests, the invite form and the people', async () => {
    render(<Admin />);
    expect(await screen.findByText('Access requests (1 open)')).toBeInTheDocument();
    expect(screen.getByRole('tab', { name: 'People' })).toHaveAttribute('aria-selected', 'true');
    expect(screen.getByText('Invite a person')).toBeInTheDocument();
    expect(screen.getByText('People (1)')).toBeInTheDocument();
    expect(screen.getAllByText('Invited').length).toBeGreaterThan(0);
  });

  it('confirms an access request for the invited person it matches, then reloads', async () => {
    fns.decideAccessRequest.mockResolvedValue({ ...OK, key: 'CONFIRMED', isActive: null });
    render(<Admin />);
    fireEvent.click(await screen.findByRole('button', { name: 'Confirm' }));
    await vi.waitFor(() => expect(fns.decideAccessRequest).toHaveBeenCalledWith({ accessRequestId: 7, decision: 'CONFIRM', identityId: 1, note: '' }));
    await vi.waitFor(() => expect(fns.getAdminPeople).toHaveBeenCalledTimes(2));
  });

  it('invites with groups only, then offers "Give a direct role", which opens Role assignments for that person (D-106)', async () => {
    fns.saveAdminPerson.mockResolvedValue({ ...OK, key: 'new.person@example.test', isActive: true });
    fns.getAdminAssignments.mockResolvedValue({ ...OK, assignments: [], profitCenters: [] });
    fns.getAdminRoles.mockResolvedValue({ ...OK, roles: [], aliases: [] });
    render(<Admin />);
    await screen.findByText('Invite a person');
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'New.Person@example.test' } });
    fireEvent.click(await screen.findByRole('checkbox', { name: 'G-ONE' }));
    fireEvent.click(screen.getByRole('button', { name: 'Invite' }));
    await vi.waitFor(() =>
      expect(fns.saveAdminPerson).toHaveBeenCalledWith({ mode: 'INVITE', email: 'new.person@example.test', displayName: '', groupKeys: 'G-ONE' })
    );
    const status = await screen.findByRole('status');
    fireEvent.click(within(status).getByRole('button', { name: 'Give a direct role' }));
    expect(await screen.findByText('New role assignment')).toBeInTheDocument();
    expect(screen.getByRole('tab', { name: 'Role assignments' })).toHaveAttribute('aria-selected', 'true');
  });

  it("shows the server's refusal next to the form (the lock-out guard)", async () => {
    fns.saveAdminPerson.mockResolvedValue(REFUSED(50401, 'This change would leave no active admin, so it was not made.'));
    render(<Admin />);
    fireEvent.click(await screen.findByRole('button', { name: 'Deactivate' }));
    expect(await screen.findByText('This change would leave no active admin, so it was not made.')).toBeInTheDocument();
  });

  it('never offers to deactivate GeneralViewer (D-106)', async () => {
    fns.getAdminRoles.mockResolvedValue({
      ...OK,
      roles: [
        { roleName: 'GeneralViewer', description: null, flags: ['can_view'], isActive: true, assignmentCount: 0 },
        { roleName: 'Other', description: null, flags: [], isActive: true, assignmentCount: 0 },
      ],
      aliases: [],
    });
    render(<Admin />);
    fireEvent.click(screen.getByRole('tab', { name: 'Roles' }));
    const row = (await screen.findByText('GeneralViewer')).closest('tr') as HTMLElement;
    expect(within(row).queryByRole('button', { name: 'Deactivate' })).toBeNull();
    const other = screen.getByText('Other').closest('tr') as HTMLElement;
    expect(within(other).getByRole('button', { name: 'Deactivate' })).toBeInTheDocument();
  });
});
