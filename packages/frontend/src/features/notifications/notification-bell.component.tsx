import clsx from 'clsx';
import { Bell } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';

import { hrefFor } from '@/app/router';
import { errorText } from '@/lib/act-answer';
import { formatUtc } from '@/lib/format';

import { fetchNotifications, type Notifications } from './notifications-api';

/** How many messages the popover lists. There is no notifications page (D-64): the bell is the only place they show. */
const LIST_LIMIT = 10;

type Settled =
  | { request: string; ok: true; data: Notifications }
  | { request: string; ok: false; message: string };

/**
 * Where the pop-up opens. In a header it drops under the bell. At the foot of the navigation rail there is no room
 * below, so it opens beside the rail, level with the bell; on a phone the rail is a drawer and the pop-up is a sheet
 * along the foot of it.
 */
const POPOVER = {
  header: 'absolute right-0 top-full mt-100 w-screen max-w-sm',
  sidebar: 'fixed inset-x-400 bottom-400 md:absolute md:inset-x-auto md:bottom-0 md:left-full md:ml-300 md:w-screen md:max-w-sm',
} as const;

/**
 * The bell (APP-4 step 4): how many in-app notifications are waiting, and the newest few. It sits at the foot of the
 * navigation rail (`placement="sidebar"`) or in a header.
 *
 * It loads when the app opens, every time the popover opens, and whenever `refreshKey` changes (the shell passes
 * the current page, so the count follows a decision made on another page). Older data stays on screen while a
 * reload runs, and a failed load is a quiet line inside the popover: the bell never blocks the page.
 *
 * There is NO "mark as read" (the notifications page that would have offered it is out of scope, D-64). So the number means "not yet
 * marked as read", it does not go down by itself, and the popover says so instead of pretending it can be cleared.
 */
export function NotificationBell({
  refreshKey,
  placement = 'header',
  showLabel = false,
}: {
  refreshKey: string;
  placement?: keyof typeof POPOVER;
  /** Write "Notifications" beside the bell (the expanded rail). Without it only the bell shows, with the count on it. */
  showLabel?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const [opened, setOpened] = useState(0);
  const [settled, setSettled] = useState<Settled | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const request = `${refreshKey}|${opened}`;

  useEffect(() => {
    let cancelled = false;
    fetchNotifications(LIST_LIMIT).then(
      (data) => {
        if (!cancelled) setSettled({ request, ok: true, data });
      },
      (error: unknown) => {
        if (!cancelled) setSettled({ request, ok: false, message: errorText(error) });
      }
    );
    return () => {
      cancelled = true;
    };
  }, [request]);

  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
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

  const data = settled?.ok ? settled.data : null;
  const refreshing = settled === null || settled.request !== request;
  const unread = data?.unreadCount ?? 0;

  return (
    <div ref={root} className="relative">
      <button
        type="button"
        aria-label={unread > 0 ? `Notifications, ${unread} unread` : 'Notifications'}
        aria-expanded={open}
        aria-haspopup="true"
        onClick={() => {
          if (!open) setOpened((n) => n + 1);
          setOpen(!open);
        }}
        className={clsx(
          'relative inline-flex items-center gap-200 rounded-md p-200 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring',
          placement === 'sidebar' ? 'hover:bg-sidebar-accent' : 'hover:bg-accent',
          showLabel && 'w-full text-300'
        )}
      >
        <Bell aria-hidden="true" className="icon-size-300 shrink-0" />
        {showLabel ? <span className="flex-1 text-left">Notifications</span> : null}
        {unread > 0 ? (
          <span
            aria-hidden="true"
            className={clsx(
              'min-w-500 rounded-full bg-sidebar-active px-100 text-center text-200 font-bold leading-none text-foreground',
              showLabel ? 'py-100' : 'absolute -right-100 -top-100'
            )}
          >
            {unread > 99 ? '99+' : unread}
          </span>
        ) : null}
      </button>

      {open ? (
        <div
          role="region"
          aria-label="Your notifications"
          className={clsx('z-50 rounded-lg border border-border bg-popover text-popover-foreground shadow-elevated', POPOVER[placement])}
        >
          <div className="border-b border-border px-300 py-200">
            <p className="text-300 font-semibold">Notifications</p>
            <p className="text-200 text-muted-foreground">
              {data === null ? 'Loading…' : `${unread} not yet marked as read`}
              {refreshing && data !== null ? ' · refreshing…' : ''}
            </p>
          </div>

          {settled !== null && !settled.ok ? (
            <p role="alert" className="border-b border-border px-300 py-200 text-200 text-destructive">
              The notifications could not be loaded: {settled.message}
            </p>
          ) : null}

          {data !== null && data.items.length === 0 ? (
            <p className="px-300 py-400 text-center text-300 text-muted-foreground">No notifications yet.</p>
          ) : null}

          {data !== null && data.items.length > 0 ? (
            <ul className="max-h-[60vh] divide-y divide-border overflow-y-auto">
              {data.items.map((n) => {
                const body = (
                  <>
                    <span className="flex items-start gap-200">
                      {!n.isRead ? (
                        <span aria-hidden="true" className="mt-100 inline-block size-200 shrink-0 rounded-full bg-sidebar-active" />
                      ) : null}
                      <span className={clsx('min-w-0 break-words text-300', !n.isRead && 'font-semibold')}>
                        {!n.isRead ? <span className="sr-only">Unread: </span> : null}
                        {n.title}
                      </span>
                    </span>
                    <span className="mt-100 line-clamp-2 block text-200 text-muted-foreground">{n.body}</span>
                    <span className="mt-100 block text-200 text-muted-foreground">{formatUtc(n.createdAtUtc)}</span>
                  </>
                );
                return (
                  <li key={n.notificationId}>
                    {n.requestId !== null ? (
                      <a
                        className="block px-300 py-200 hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                        href={hrefFor(`/requests/${n.requestId}`)}
                        onClick={() => setOpen(false)}
                      >
                        {body}
                      </a>
                    ) : (
                      <div className="px-300 py-200">{body}</div>
                    )}
                  </li>
                );
              })}
            </ul>
          ) : null}

          <p className="border-t border-border px-300 py-200 text-200 text-muted-foreground">
            Messages cannot be marked as read, so this number does not go down yet.
          </p>
        </div>
      ) : null}
    </div>
  );
}
