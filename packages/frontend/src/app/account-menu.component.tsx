import clsx from 'clsx';
import { LogOut, UserRound } from 'lucide-react';
import { useEffect, useId, useRef, useState } from 'react';

import { errorText } from '@/lib/act-answer';

import { signOutOfApp } from './sign-out';

/**
 * The signed-in person at the foot of the navigation rail: an avatar with their name and roles. A name or a role list
 * that does not fit ends in an ellipsis (the full text is the tooltip and is written out in the menu). Clicking it opens
 * a small menu with Logout, the only action for now. The menu opens beside the rail (on a phone, along the foot of the
 * drawer), closes on Escape or a click outside, and gives focus back to the button.
 *
 * `onSignOut` is a parameter so a test can stand in for the real sign-out.
 */
export function AccountMenu({
  name,
  roleLine,
  initials,
  collapsed,
  onSignOut = signOutOfApp,
}: {
  name: string;
  roleLine: string;
  /** Up to two letters, or null to show a person icon. */
  initials: string | null;
  /** The rail is folded to icons: only the avatar shows. */
  collapsed: boolean;
  onSignOut?: () => Promise<void>;
}) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const logout = useRef<HTMLButtonElement>(null);
  const menuId = useId();

  useEffect(() => {
    if (!open) return;
    logout.current?.focus();
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape') return;
      setOpen(false);
      trigger.current?.focus();
    };
    const onPointer = (event: MouseEvent) => {
      if (root.current !== null && event.target instanceof Node && !root.current.contains(event.target)) setOpen(false);
    };
    document.addEventListener('keydown', onKey);
    document.addEventListener('mousedown', onPointer);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('mousedown', onPointer);
    };
  }, [open]);

  const signOut = async () => {
    setBusy(true);
    setFailure(null);
    try {
      await onSignOut();
    } catch (error) {
      // The sign-out normally replaces the whole app with the sign-in page; reaching this line means it did not.
      setFailure(errorText(error));
    } finally {
      setBusy(false);
    }
  };

  const avatar = (
    <span aria-hidden="true" className="flex icon-size-600 shrink-0 items-center justify-center rounded-full bg-primary text-200 font-semibold text-primary-foreground">
      {initials ?? <UserRound className="icon-size-200" />}
    </span>
  );

  return (
    <div ref={root} className="relative">
      <button
        ref={trigger}
        type="button"
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? menuId : undefined}
        aria-label={`Account: ${name}, ${roleLine}`}
        title={`${name} · ${roleLine}`}
        onClick={() => setOpen((was) => !was)}
        className={clsx(
          'flex w-full min-w-0 items-center gap-200 rounded-md p-100 text-left hover:bg-sidebar-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring',
          collapsed && 'justify-center'
        )}
      >
        {avatar}
        {collapsed ? null : (
          <span className="min-w-0 flex-1">
            <span className="block truncate text-300 font-medium" aria-label="Signed in as">
              {name}
            </span>
            <span className="block truncate text-200 text-sidebar-muted" aria-label="Your roles">
              {roleLine}
            </span>
          </span>
        )}
      </button>

      {open ? (
        <div
          id={menuId}
          role="menu"
          aria-label="Account"
          className="fixed inset-x-400 bottom-400 z-50 rounded-lg border border-border bg-popover text-popover-foreground shadow-elevated md:absolute md:inset-x-auto md:bottom-0 md:left-full md:ml-300 md:w-64"
        >
          <div className="flex items-center gap-200 border-b border-border p-300">
            {avatar}
            <div className="min-w-0">
              <p className="break-words text-300 font-medium">{name}</p>
              <p className="break-words text-200 text-muted-foreground">{roleLine}</p>
            </div>
          </div>
          <div className="p-100">
            <button
              ref={logout}
              type="button"
              role="menuitem"
              disabled={busy}
              onClick={() => void signOut()}
              className="flex w-full items-center gap-200 rounded-md px-200 py-200 text-left text-300 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring disabled:cursor-not-allowed disabled:opacity-60"
            >
              <LogOut aria-hidden="true" className="icon-size-300 shrink-0" />
              {busy ? 'Logging out…' : 'Logout'}
            </button>
            {failure !== null ? (
              <p role="alert" className="px-200 py-100 text-200 text-destructive">
                You could not be logged out: {failure}
              </p>
            ) : null}
          </div>
        </div>
      ) : null}
    </div>
  );
}
