import { Menu, PanelLeftClose, PanelLeftOpen, X } from 'lucide-react';
import clsx from 'clsx';
import { useEffect, useState } from 'react';

import oxyLogo from '@/assets/oxy-logo.png';
import { NotificationBell } from '@/features/notifications/notification-bell.component';
import { useAuth } from '@/hooks/auth.context';
import { useHashRoute } from '@/hooks/use-hash-route';

import { AccountMenu } from './account-menu.component';
import { Breadcrumb } from './breadcrumb.component';
import { Nav } from './nav.component';
import { ProfileNotice } from './profile-notice.component';
import { useProfile, type ProfileState } from './profile.context';
import { breadcrumbOf } from './routes';
import { Screen } from './screens';

/** The folded menu is a per-browser preference. Storage can be blocked, so a failure just means "expanded". */
const FOLD_KEY = 'atlas.menu-folded';
const readFolded = (): boolean => {
  try {
    return window.localStorage.getItem(FOLD_KEY) === '1';
  } catch {
    return false;
  }
};
const writeFolded = (folded: boolean): void => {
  try {
    window.localStorage.setItem(FOLD_KEY, folded ? '1' : '0');
  } catch {
    // Not remembered; the menu still folds for this visit.
  }
};

/** One or two letters for the avatar: the first letters of the first and last name. Null for an e-mail address. */
const initialsOf = (name: string): string | null => {
  if (name.includes('@')) return null;
  const words = name.split(/\s+/).filter((word) => /^\p{L}/u.test(word));
  const first = words[0];
  if (first === undefined) return null;
  const last = words.length > 1 ? words[words.length - 1] : undefined;
  return `${first.charAt(0)}${last?.charAt(0) ?? ''}`.toUpperCase();
};

/** What to write under the person's name. A long list is cut with an ellipsis by the menu; the full text is a tooltip. */
const rolesText = (state: ProfileState): string => {
  if (state.status === 'loading') return 'Loading roles…';
  if (state.status === 'error') return 'Roles unavailable';
  if (state.profile.status === 'NOT_REGISTERED') return 'Not registered yet';
  return state.profile.roles.length === 0 ? 'No roles' : state.profile.roles.join(', ');
};

/**
 * The frame around every screen. There is no header: the navigation rail holds the global controls (the notification
 * bell and the signed-in person with Logout at its foot), and each page starts with its breadcrumb. On a wide screen the
 * rail folds to a thin strip of icons; on a phone it slides in from the left. The window never scrolls; the page area
 * does. Look of the mock-up kit, light only (UI-1, D-104).
 */
export function AppShell() {
  const route = useHashRoute();
  const { state } = useProfile();
  const { session } = useAuth();
  const [menuOpen, setMenuOpen] = useState(false);
  const [folded, setFolded] = useState(readFolded);
  // The phone drawer always shows the labels, whatever the wide-screen preference is.
  const collapsed = folded && !menuOpen;

  const profile = state.status === 'ready' && state.profile.status === 'OK' ? state.profile : null;
  const canManageAdmin = profile?.canManageAdmin === true;
  const current = route.match?.route ?? null;
  const title = current?.title ?? 'Page not found';

  useEffect(() => {
    document.title = `${title} · ATLAS`;
  }, [title]);

  useEffect(() => {
    if (!menuOpen) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setMenuOpen(false);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [menuOpen]);

  const toggleFolded = () =>
    setFolded((was) => {
      writeFolded(!was);
      return !was;
    });

  const name = profile?.displayName || profile?.email || session?.user?.email || 'Signed in';
  const initials = profile?.displayName ? initialsOf(profile.displayName) : null;
  const foldLabel = folded ? 'Expand the menu' : 'Collapse the menu';

  return (
    <div className="flex h-dvh overflow-hidden bg-background text-foreground">
      {menuOpen ? (
        <button
          type="button"
          aria-label="Close the menu"
          className="fixed inset-0 z-20 bg-mask md:hidden"
          onClick={() => setMenuOpen(false)}
        />
      ) : null}

      <aside
        className={clsx(
          'fixed inset-y-0 left-0 z-30 flex w-sidebar flex-col border-r border-sidebar-border bg-sidebar text-sidebar-foreground transition-[transform,width] duration-200 motion-reduce:transition-none md:relative md:h-full md:shrink-0 md:translate-x-0',
          menuOpen ? 'translate-x-0' : '-translate-x-full',
          collapsed ? 'md:w-sidebar-rail' : 'md:w-sidebar'
        )}
      >
        <div className={clsx('flex h-header shrink-0 items-center gap-300 border-b border-sidebar-border', collapsed ? 'justify-center px-200' : 'px-400')}>
          <img src={oxyLogo} alt="Oxy" className="icon-size-600 shrink-0 rounded-full bg-sidebar-logo object-contain" />
          {collapsed ? null : (
            <div className="min-w-0 flex-1">
              <p className="text-400 font-bold leading-400 tracking-wide">ATLAS</p>
              <p className="text-200 leading-200 text-sidebar-muted">Heater master data</p>
            </div>
          )}
          <button
            type="button"
            aria-label="Close the menu"
            className="rounded-md p-100 text-sidebar-muted hover:bg-sidebar-accent md:hidden"
            onClick={() => setMenuOpen(false)}
          >
            <X aria-hidden="true" className="icon-size-300" />
          </button>
        </div>

        {/* Sits on the rail's edge, level with the line under the logo; only on a wide screen, where the rail can fold. */}
        <button
          type="button"
          onClick={toggleFolded}
          aria-label={foldLabel}
          aria-expanded={!folded}
          title={foldLabel}
          className="absolute -right-300 top-header z-10 hidden -translate-y-1/2 cursor-pointer rounded-md border border-border bg-card p-100 text-muted-foreground shadow-sm hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring md:inline-flex"
        >
          {folded ? <PanelLeftOpen aria-hidden="true" className="icon-size-200" /> : <PanelLeftClose aria-hidden="true" className="icon-size-200" />}
        </button>

        <Nav current={current?.id ?? null} canManageAdmin={canManageAdmin} onNavigate={() => setMenuOpen(false)} collapsed={collapsed} />

        {/* Notifications, then the person. Folded, each is just its icon or avatar. */}
        <div className={clsx('shrink-0 border-t border-sidebar-border', collapsed ? 'flex flex-col items-center gap-200 p-200' : 'space-y-100 p-300')}>
          {profile ? <NotificationBell refreshKey={route.path} placement="sidebar" showLabel={!collapsed} /> : null}
          <AccountMenu name={name} roleLine={rolesText(state)} initials={initials} collapsed={collapsed} />
        </div>
      </aside>

      <div className="flex min-h-0 min-w-0 flex-1 flex-col">
        <ProfileNotice />

        {/* The page area scrolls, not the window, so the menu stays in view. Each page starts with its breadcrumb.
            `relative` makes this the containing block of the absolutely positioned screen-reader-only text (`sr-only`)
            inside a page: without it that text is placed against the window, and on a long page it sits far below the
            fold and makes the window scroll too (a second scrollbar beside this one). */}
        <main className="relative min-h-0 flex-1 overflow-y-auto">
          <div className="w-full p-400 md:p-600">
            <div className="mb-400 flex min-w-0 items-center gap-200">
              <button
                type="button"
                aria-label="Open the menu"
                aria-expanded={menuOpen}
                className="shrink-0 rounded-md p-200 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring md:hidden"
                onClick={() => setMenuOpen(true)}
              >
                <Menu aria-hidden="true" className="icon-size-300" />
              </button>
              <div className="min-w-0 flex-1">{current ? <Breadcrumb trail={breadcrumbOf(current.id, route.match?.params)} /> : null}</div>
            </div>
            <Screen route={route} canManageAdmin={canManageAdmin} />
          </div>
        </main>
      </div>
    </div>
  );
}
