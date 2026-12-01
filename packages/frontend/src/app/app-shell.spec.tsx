import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const { signOut } = vi.hoisted(() => ({ signOut: vi.fn() }));
vi.mock('@/lib/rayfin-client', () => ({ getRayfinClient: async () => ({ auth: { signOut } }) }));
// The bell in the menu reads the person's notifications; the shell tests do not need real ones.
vi.mock('@/features/notifications/notifications-api', () => ({
  fetchNotifications: async () => ({ unreadCount: 0, items: [] }),
}));
// The shell is tested on the Rules page with the catalogue stubbed, so no screen's own reads run.
vi.mock('@/features/rules/rules-catalog.component', () => ({ RulesCatalog: () => <h1>Rules</h1> }));

import { AuthContext, type AuthContextValue } from '@/hooks/auth.context';

import { AppShell } from './app-shell.component';
import type { MyProfile } from './profile.context';
import { ProfileProvider } from './profile.provider';

const NO_SCOPE = { allOrcm: false, profitCenters: [] };
const PROFILE: MyProfile = {
  status: 'OK',
  userId: '11111111-2222-3333-4444-555555555555',
  email: 'tester.one@example.test',
  displayName: 'Tester One',
  roles: ['GeneralViewer', 'Operations-IOC'],
  groups: ['Operations-IOC-Midland'],
  canView: true,
  canSubmitRequests: true,
  canEditRules: false,
  canPublishRules: false,
  canResponsibleApprove: true,
  canAccountableApprove: false,
  canManageAdmin: false,
  responsibleScope: { allOrcm: false, profitCenters: ['OP RES MB'] },
  accountableScope: NO_SCOPE,
};

const auth = { session: { user: { id: 'u', email: 'session.person@example.test' }, isAuthenticated: true, isAnonymous: false } } as unknown as AuthContextValue;

function renderShell(load: () => Promise<MyProfile>) {
  return render(
    <AuthContext.Provider value={auth}>
      <ProfileProvider load={load}>
        <AppShell />
      </ProfileProvider>
    </AuthContext.Provider>
  );
}

const menu = () => screen.getByRole('navigation', { name: 'Main' });
/** The navigation rail: it holds the menu, the bell and the signed-in person. */
const rail = () => screen.getByRole('complementary');

describe('App shell', () => {
  beforeEach(() => {
    window.location.hash = '#/rules';
    signOut.mockReset();
  });
  afterEach(() => {
    window.location.hash = '';
    window.localStorage.clear();
  });

  it('shows the person with their roles at the foot of the menu, and a menu with every screen except the admin-only ones', async () => {
    renderShell(async () => PROFILE);
    const name = await within(rail()).findByLabelText('Signed in as');
    expect(name).toHaveTextContent('Tester One');
    // A role list that does not fit ends in an ellipsis; the full list is the tooltip.
    const roles = within(rail()).getByLabelText('Your roles');
    expect(roles).toHaveTextContent('GeneralViewer, Operations-IOC');
    expect(roles).toHaveClass('truncate');
    expect(within(rail()).getByRole('button', { name: /^Account:/ })).toHaveAttribute('title', 'Tester One · GeneralViewer, Operations-IOC');

    const names = within(menu()).getAllByRole('link').map((a) => a.textContent?.replace(/soon$/, '').trim());
    // D-64: no Verification scorecard and no Notifications page in the menu (the bell stays, below the links).
    expect(names).toEqual(['Home', 'Approvals', 'Equipment', 'Field view', 'Rules']);
    expect(within(menu()).queryByRole('link', { name: /Admin/ })).toBeNull();
    expect(within(menu()).queryByRole('link', { name: /EVOLVE export/ })).toBeNull();
  });

  it('shows the admin entry to a person with the admin right', async () => {
    renderShell(async () => ({ ...PROFILE, roles: ['Admin'], canManageAdmin: true }));
    expect(await within(menu()).findByRole('link', { name: /Admin/ })).toBeInTheDocument();
    // D-140: EVOLVE export is an admin-only entry, built (no "Coming later")
    expect(within(menu()).getByRole('link', { name: /EVOLVE export/ })).not.toHaveAttribute('title');
  });

  it('keeps a person without the admin right out of EVOLVE export (D-137)', async () => {
    window.location.hash = '#/export';
    renderShell(async () => PROFILE);
    expect(await screen.findByText('You do not have access to this screen.')).toBeInTheDocument();
  });

  it('marks the current page, and every menu screen is built (no "Coming later")', async () => {
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    expect(within(menu()).getByRole('link', { name: /Rules/ })).toHaveAttribute('aria-current', 'page');
    for (const link of within(menu()).getAllByRole('link')) expect(link).not.toHaveAttribute('title');
  });

  it('has no page for the removed screens (D-64)', async () => {
    window.location.hash = '#/measures';
    const first = renderShell(async () => PROFILE);
    expect(await screen.findByRole('heading', { name: 'Page not found' })).toBeInTheDocument();
    first.unmount();
    window.location.hash = '#/notifications';
    renderShell(async () => PROFILE);
    expect(await screen.findByRole('heading', { name: 'Page not found' })).toBeInTheDocument();
  });

  it('keeps a person without the admin right out of the admin screen', async () => {
    window.location.hash = '#/admin';
    renderShell(async () => PROFILE);
    expect(await screen.findByText('You do not have access to this screen.')).toBeInTheDocument();
  });

  it('opens the admin screen for an admin', async () => {
    window.location.hash = '#/admin';
    renderShell(async () => ({ ...PROFILE, roles: ['Admin'], canManageAdmin: true }));
    expect(await screen.findByRole('tablist', { name: 'Admin sections' })).toBeInTheDocument();
    expect(screen.queryByText('You do not have access to this screen.')).toBeNull();
  });

  it('shows the notification bell to a registered person, and not to one who is not registered yet', async () => {
    const first = renderShell(async () => PROFILE);
    expect(await screen.findByRole('button', { name: /Notifications/ })).toBeInTheDocument();
    first.unmount();
    renderShell(async () => ({ ...PROFILE, status: 'NOT_REGISTERED', email: null, displayName: null, roles: [] }));
    await screen.findByRole('status'); // the "not registered yet" notice: the profile has arrived
    expect(screen.queryByRole('button', { name: /Notifications/ })).toBeNull();
  });

  it('says so for an address that is no screen', async () => {
    window.location.hash = '#/nothing-here';
    renderShell(async () => PROFILE);
    expect(await screen.findByRole('heading', { name: 'Page not found' })).toBeInTheDocument();
  });

  it('tells a signed-in but unregistered person what to do, with their id to copy', async () => {
    renderShell(async () => ({ ...PROFILE, status: 'NOT_REGISTERED', email: null, displayName: null, roles: [], canView: false, canSubmitRequests: false, canResponsibleApprove: false }));
    const notice = await screen.findByRole('status');
    expect(notice).toHaveTextContent("You're not registered yet.");
    expect(notice).toHaveTextContent('11111111-2222-3333-4444-555555555555');
    expect(screen.getByLabelText('Signed in as')).toHaveTextContent('session.person@example.test');
    expect(within(menu()).queryByRole('link', { name: /Admin/ })).toBeNull();
  });

  it('checks the profile again on request', async () => {
    const load = vi
      .fn<() => Promise<MyProfile>>()
      .mockResolvedValueOnce({ ...PROFILE, status: 'NOT_REGISTERED', email: null, displayName: null, roles: [] })
      .mockResolvedValueOnce(PROFILE);
    renderShell(load);
    fireEvent.click(await screen.findByRole('button', { name: 'I was added: check again' }));
    expect(await screen.findByLabelText('Signed in as')).toHaveTextContent('Tester One');
    expect(load).toHaveBeenCalledTimes(2);
  });

  it('keeps working when the profile cannot be loaded, and offers to try again', async () => {
    const load = vi.fn<() => Promise<MyProfile>>().mockRejectedValueOnce(new Error('function failed')).mockResolvedValueOnce(PROFILE);
    renderShell(load);
    const alert = await screen.findByRole('alert');
    expect(alert).toHaveTextContent('function failed');
    expect(menu()).toBeInTheDocument();

    fireEvent.click(within(alert).getByRole('button', { name: 'Try again' }));
    expect(await screen.findByLabelText('Signed in as')).toHaveTextContent('Tester One');
  });

  it('opens the menu on a small screen and closes it with Escape', async () => {
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    fireEvent.click(screen.getByRole('button', { name: 'Open the menu' }));
    expect(screen.getByRole('button', { name: 'Open the menu' })).toHaveAttribute('aria-expanded', 'true');
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.getByRole('button', { name: 'Open the menu' })).toHaveAttribute('aria-expanded', 'false');
  });

  it('puts the screen name in the page title', async () => {
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    expect(document.title).toBe('Rules · ATLAS');
  });

  it('has no header bar: the page starts with its breadcrumb, then the screen', async () => {
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    const main = screen.getByRole('main');
    // The only <header> elements left are screens' own headings inside the page area; the frame has no bar of its own.
    expect(Array.from(document.querySelectorAll('header')).filter((h) => !h.closest('main'))).toHaveLength(0);
    // The person and the bell live in the rail, not above the page.
    expect(within(main).queryByLabelText('Signed in as')).toBeNull();
    const crumbs = within(main).getByRole('navigation', { name: 'Breadcrumb' });
    expect(within(crumbs).getByRole('link', { name: 'Home' })).toHaveAttribute('href', '#/');
    expect(within(crumbs).getByText('Rules')).toHaveAttribute('aria-current', 'page');
    // The breadcrumb comes before the screen's own heading.
    const heading = within(main).getByRole('heading', { level: 1, name: 'Rules' });
    expect(crumbs.compareDocumentPosition(heading) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it('puts the notification bell and the person at the foot of the menu', async () => {
    renderShell(async () => PROFILE);
    const bell = await within(rail()).findByRole('button', { name: /Notifications/ });
    const account = within(rail()).getByRole('button', { name: /^Account:/ });
    expect(bell).toHaveTextContent('Notifications'); // labelled while the menu is expanded
    expect(bell.compareDocumentPosition(account) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy(); // bell, then the person
    expect(menu().compareDocumentPosition(bell) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy(); // both below the links
    expect(screen.queryByText('Proof of value build')).toBeNull();
  });

  it('folds the menu to a thin strip of icons and remembers it after a reload', async () => {
    const first = renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    expect(screen.getByRole('button', { name: 'Collapse the menu' })).toHaveAttribute('aria-expanded', 'true');

    fireEvent.click(screen.getByRole('button', { name: 'Collapse the menu' }));
    expect(screen.getByRole('button', { name: 'Expand the menu' })).toHaveAttribute('aria-expanded', 'false');
    expect(screen.queryByLabelText('Signed in as')).toBeNull(); // only the avatar is left of the person
    expect(within(rail()).getByRole('button', { name: /^Account:/ })).toBeInTheDocument();
    // The links keep their names for screen readers and as tooltips.
    expect(within(menu()).getByRole('link', { name: /Home/ })).toHaveAttribute('title', 'Home');
    expect(within(menu()).getByRole('link', { name: /Rules/ })).toHaveAttribute('title', 'Rules');
    expect(within(rail()).getByRole('button', { name: /Notifications/ })).not.toHaveTextContent('Notifications');
    expect(window.localStorage.getItem('atlas.menu-folded')).toBe('1');

    first.unmount();
    renderShell(async () => PROFILE);
    fireEvent.click(await screen.findByRole('button', { name: 'Expand the menu' }));
    expect(await screen.findByLabelText('Signed in as')).toHaveTextContent('Tester One');
    expect(window.localStorage.getItem('atlas.menu-folded')).toBe('0');
  });

  it('starts expanded when the browser will not store the preference', async () => {
    const getItem = vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new Error('storage blocked');
    });
    const setItem = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('storage blocked');
    });
    try {
      renderShell(async () => PROFILE);
      await screen.findByLabelText('Signed in as');
      fireEvent.click(screen.getByRole('button', { name: 'Collapse the menu' })); // still folds for this visit
      expect(screen.getByRole('button', { name: 'Expand the menu' })).toBeInTheDocument();
    } finally {
      getItem.mockRestore();
      setItem.mockRestore();
    }
  });

  it('offers Logout when the person is clicked, and signs out', async () => {
    signOut.mockResolvedValue(undefined);
    renderShell(async () => PROFILE);
    fireEvent.click(await within(rail()).findByRole('button', { name: /^Account:/ }));
    const items = screen.getAllByRole('menuitem');
    expect(items).toHaveLength(1); // Logout is the only action for now
    expect(items[0]).toHaveTextContent('Logout');

    fireEvent.click(items[0] as HTMLElement);
    await waitFor(() => expect(signOut).toHaveBeenCalledTimes(1));
  });

  it('keeps a readable maximum width on a text page, and lets a list page use the whole width', async () => {
    const first = renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    const column = () => screen.getByRole('main').firstElementChild as HTMLElement;
    expect(column()).toHaveClass('max-w-7xl'); // #/rules keeps a readable width
    first.unmount();

    window.location.hash = '#/field';
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    expect(column()).not.toHaveClass('max-w-7xl');
  });

  it('keeps the menu button for a phone in the breadcrumb row, now that there is no header', async () => {
    renderShell(async () => PROFILE);
    await screen.findByLabelText('Signed in as');
    expect(within(screen.getByRole('main')).getByRole('button', { name: 'Open the menu' })).toBeInTheDocument();
  });
});
