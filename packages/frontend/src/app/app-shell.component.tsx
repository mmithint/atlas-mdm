import { Menu, X } from 'lucide-react';
import clsx from 'clsx';
import { useEffect, useState } from 'react';

import oxyLogo from '@/assets/oxy-logo.png';
import { NotificationBell } from '@/features/notifications/notification-bell.component';
import { useAuth } from '@/hooks/auth.context';
import { useHashRoute } from '@/hooks/use-hash-route';

import { Nav } from './nav.component';
import { ProfileNotice } from './profile-notice.component';
import { useProfile } from './profile.context';
import { Screen } from './screens';

const MAX_ROLES_SHOWN = 3;

/**
 * The frame around every screen: the navigation rail (white, with the Oxy logo), a header
 * with the signed-in person and their roles, a notice when the profile needs attention,
 * and the current screen. The window never scrolls; the page area does. On a phone the
 * rail slides in from the left. Look of the mock-up kit, light only (UI-1, D-104).
 */
export function AppShell() {
  const route = useHashRoute();
  const { state } = useProfile();
  const { session } = useAuth();
  const [menuOpen, setMenuOpen] = useState(false);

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

  const name = profile?.displayName || profile?.email || session?.user?.email || 'Signed in';
  const roles = profile?.roles ?? [];
  const shownRoles = roles.slice(0, MAX_ROLES_SHOWN).join(', ');
  const moreRoles = roles.length > MAX_ROLES_SHOWN ? ` +${roles.length - MAX_ROLES_SHOWN}` : '';

  let roleLine: string;
  if (state.status === 'loading') roleLine = 'Loading roles…';
  else if (state.status === 'error') roleLine = 'Roles unavailable';
  else if (state.profile.status === 'NOT_REGISTERED') roleLine = 'Not registered yet';
  else if (roles.length === 0) roleLine = 'No roles';
  else roleLine = `${shownRoles}${moreRoles}`;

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
          'fixed inset-y-0 left-0 z-30 flex w-sidebar flex-col border-r border-sidebar-border bg-sidebar text-sidebar-foreground transition-transform duration-200 motion-reduce:transition-none md:relative md:h-full md:shrink-0 md:translate-x-0',
          menuOpen ? 'translate-x-0' : '-translate-x-full'
        )}
      >
        <div className="flex h-header shrink-0 items-center gap-300 border-b border-sidebar-border px-400">
          <img src={oxyLogo} alt="Oxy" className="icon-size-600 shrink-0 rounded-full bg-sidebar-logo object-contain" />
          <div className="min-w-0 flex-1">
            <p className="text-400 font-bold leading-400 tracking-wide">ATLAS</p>
            <p className="text-200 leading-200 text-sidebar-muted">Heater master data</p>
          </div>
          <button
            type="button"
            aria-label="Close the menu"
            className="rounded-md p-100 text-sidebar-muted hover:bg-sidebar-accent md:hidden"
            onClick={() => setMenuOpen(false)}
          >
            <X aria-hidden="true" className="icon-size-300" />
          </button>
        </div>
        <Nav current={current?.id ?? null} canManageAdmin={canManageAdmin} onNavigate={() => setMenuOpen(false)} />
        <p className="shrink-0 border-t border-sidebar-border px-400 py-300 text-200 text-sidebar-muted">Proof of value build</p>
      </aside>

      <div className="flex min-h-0 min-w-0 flex-1 flex-col">
        <header className="flex h-header shrink-0 items-center gap-300 border-b border-border bg-card px-400 md:px-600">
          <button
            type="button"
            aria-label="Open the menu"
            aria-expanded={menuOpen}
            className="rounded-md p-200 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring md:hidden"
            onClick={() => setMenuOpen(true)}
          >
            <Menu aria-hidden="true" className="icon-size-300" />
          </button>
          <p className="min-w-0 flex-1 truncate text-400 font-semibold text-foreground">
            {/* {current?.screen ? <span className="id-plate mr-200 align-middle">{current.screen}</span> : null} */}
            {title}
          </p>
          <div className="min-w-0 text-right">
            <p className="truncate text-300 font-medium" aria-label="Signed in as">
              {name}
            </p>
            {/* <p className="truncate text-200 text-muted-foreground" aria-label="Your roles">
              {roleLine}
            </p> */}
          </div>
          {profile ? <NotificationBell refreshKey={route.path} /> : null}
        </header>

        <ProfileNotice />

        {/* The page area scrolls, not the window, so the header and the menu stay in view. */}
        <main className="min-h-0 flex-1 overflow-y-auto">
          <div className="mx-auto w-full max-w-7xl p-400 md:p-600">
            <Screen route={route} canManageAdmin={canManageAdmin} />
          </div>
        </main>
      </div>
    </div>
  );
}
