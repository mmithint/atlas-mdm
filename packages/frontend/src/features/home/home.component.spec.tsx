import { render, screen } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

import { ProfileContext, type MyProfile, type ProfileState } from '@/app/profile.context';

const fns = vi.hoisted(() => ({ getHomeSummary: vi.fn() }));

vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({
    functions: Object.fromEntries(Object.entries(fns).map(([name, invoke]) => [name, { invoke }])),
  }),
}));

import { Home } from './home.component';
import { barWidth, cleanPct, runStatusLabel } from './home-model';

const OK = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };
const NO_SCOPE = { allOrcm: false, profitCenters: [] };
const PROFILE: MyProfile = {
  status: 'OK',
  userId: '11111111-2222-3333-4444-555555555555',
  email: 'tester.home@example.test',
  displayName: 'Tester Home',
  roles: ['Admin'],
  groups: [],
  canView: true,
  canSubmitRequests: true,
  canEditRules: false,
  canPublishRules: false,
  canResponsibleApprove: true,
  canAccountableApprove: true,
  canManageAdmin: true,
  responsibleScope: NO_SCOPE,
  accountableScope: NO_SCOPE,
};
const READY: ProfileState = { status: 'ready', profile: PROFILE };

const SUMMARY = {
  awaitingExport: 6,
  populationCode: 'POV_HEATER',
  heaterCount: 60,
  rulesInForce: 2,
  heatersAttention: 17,
  heatersClean: 43,
  openViolations: 18,
  openErrors: 8,
  openWarnings: 10,
  verifiedAvgPct: 50,
  heatersVisited: 9,
  lastRunStatus: 'SUCCEEDED',
  lastRunAtUtc: '2026-11-25T03:44:00.000Z',
  lastRunResultCount: 18,
  openRequests: 14,
  openResponsible: 8,
  openAccountable: 4,
  openReturned: 2,
  openOver7Days: 0,
  cycleCount: 5,
  cycleAvgDays: 3.3,
  cycleWithin7Pct: 100,
};

function renderHome(state: ProfileState = READY) {
  return render(
    <ProfileContext.Provider value={{ state, reload: vi.fn() }}>
      <Home />
    </ProfileContext.Provider>
  );
}

beforeEach(() => fns.getHomeSummary.mockReset());

describe('S-1 Home', () => {
  it('greets the person and shows My work tiles that open the Approvals tabs', async () => {
    fns.getHomeSummary.mockResolvedValue({ ...OK, myWork: { responsible: 8, accountable: 4, returned: 1, mine: 3 }, summary: SUMMARY });
    renderHome();
    expect(screen.getByRole('heading', { name: 'Welcome, Tester Home' })).toBeTruthy();
    const stage1 = await screen.findByRole('link', { name: 'Waiting for me, stage 1: 8' });
    expect(stage1.getAttribute('href')).toContain('tab=RESPONSIBLE');
    expect(screen.getByRole('link', { name: 'Returned to me: 1' }).getAttribute('href')).toContain('tab=RETURNED');
    expect(screen.getByRole('link', { name: 'My requests: 3' }).getAttribute('href')).toContain('tab=MY_REQUESTS');
  });

  it('shows the organisation-wide figures with Error / Warning severities and the cycle to final approval', async () => {
    fns.getHomeSummary.mockResolvedValue({ ...OK, myWork: { responsible: 0, accountable: 0, returned: 0, mine: 0 }, summary: SUMMARY });
    renderHome();
    expect(await screen.findByText('43 of 60 pass every rule')).toBeTruthy();
    expect(screen.getByText('Error')).toBeTruthy();
    expect(screen.getByText('Warning')).toBeTruthy();
    expect(screen.queryByText('High')).toBeNull();
    expect(screen.getByText(/visited: 9 of 60/)).toBeTruthy();
    expect(screen.getByText('Succeeded')).toBeTruthy();
    expect(screen.getByText(/to final approval, 5 requests/)).toBeTruthy();
    expect(screen.getByText('Approved, waiting for gold or the export')).toBeTruthy();
  });

  it('links Awaiting SAP export to EVOLVE export for an admin, and not for others (D-139)', async () => {
    fns.getHomeSummary.mockResolvedValue({ ...OK, myWork: { responsible: 0, accountable: 0, returned: 0, mine: 0 }, summary: SUMMARY });
    const view = renderHome();
    expect((await screen.findByRole('link', { name: 'Awaiting SAP export' })).getAttribute('href')).toContain('/export');
    view.unmount();
    renderHome({ status: 'ready', profile: { ...PROFILE, roles: ['GeneralViewer'], canManageAdmin: false } });
    expect(await screen.findByText('Approved, waiting for gold or the export')).toBeTruthy();
    expect(screen.queryByRole('link', { name: 'Awaiting SAP export' })).toBeNull();
  });

  it('shows no clean-heater figure while no rule is in force (D-133)', async () => {
    fns.getHomeSummary.mockResolvedValue({
      ...OK,
      myWork: { responsible: 0, accountable: 0, returned: 0, mine: 0 },
      summary: { ...SUMMARY, rulesInForce: 0, heatersClean: null, heatersAttention: 0, lastRunStatus: null, lastRunAtUtc: null, lastRunResultCount: null, cycleCount: 0, cycleAvgDays: null, cycleWithin7Pct: null },
    });
    renderHome();
    expect(await screen.findByText('No rules in force yet')).toBeTruthy();
    expect(screen.getByText('No rule has run yet')).toBeTruthy();
    expect(screen.getByText('No request has reached final approval yet')).toBeTruthy();
  });

  it("shows the server's sentence when the read is refused", async () => {
    fns.getHomeSummary.mockResolvedValue({ ...OK, ok: false, status: 'ERROR', error: 'Home is shown to a registered person.', errorCode: 50881, myWork: null, summary: null });
    renderHome();
    expect(await screen.findByText(/Home is shown to a registered person/)).toBeTruthy();
  });
});

describe('home-model', () => {
  it('gives no clean share without rules or heaters', () => {
    expect(cleanPct({ ...SUMMARY, rulesInForce: 0 })).toBeNull();
    expect(cleanPct({ ...SUMMARY, heaterCount: 0, heatersClean: 0 })).toBeNull();
    expect(cleanPct(SUMMARY)).toBeCloseTo(71.67, 1);
  });
  it('scales bars and labels run states', () => {
    expect(barWidth(5, 10)).toBe(50);
    expect(barWidth(0, 0)).toBe(0);
    expect(barWidth(12, 10)).toBe(100);
    expect(runStatusLabel('SUCCEEDED')).toBe('Succeeded');
    expect(runStatusLabel(null)).toBeNull();
  });
});
