import {
  Bell,
  BookOpenCheck,
  ClipboardCheck,
  FilePlus2,
  FileSpreadsheet,
  Flame,
  Gauge,
  House,
  Settings,
  Wrench,
  type LucideIcon,
} from 'lucide-react';
import clsx from 'clsx';

import { hrefFor } from './router';
import { isBuilt, menuRoutes, menuScreenOf, type ScreenId } from './routes';

const ICONS: Partial<Record<ScreenId, LucideIcon>> = {
  home: House,
  approvals: ClipboardCheck,
  equipment: Flame,
  field: Wrench,
  'new-field': FilePlus2,
  rules: BookOpenCheck,
  measures: Gauge,
  export: FileSpreadsheet,
  notifications: Bell,
  admin: Settings,
};

/**
 * The menu. Admin entries appear only for people with the admin right (a convenience:
 * the server checks the right again on every admin action). Screens that a later phase
 * builds are shown dimmed with a note, so nobody wonders why they are empty.
 *
 * `collapsed` is the thin strip: icons only. The titles stay for screen readers and show as a tooltip.
 */
export function Nav({
  current,
  canManageAdmin,
  onNavigate,
  collapsed = false,
}: {
  current: ScreenId | null;
  canManageAdmin: boolean;
  onNavigate?: () => void;
  collapsed?: boolean;
}) {
  // A page reached from a menu entry highlights that entry.
  const active = current ? menuScreenOf(current) : null;
  return (
    <nav aria-label="Main" className={clsx('flex-1 overflow-y-auto py-300', collapsed ? 'px-200' : 'px-300')}>
      <ul className="space-y-100">
        {menuRoutes(canManageAdmin).map((route) => {
          const Icon = ICONS[route.id];
          const isCurrent = route.id === active;
          const built = isBuilt(route);
          let tooltip: string | undefined;
          if (collapsed) tooltip = built ? route.title : `${route.title} · coming later`;
          else if (!built) tooltip = 'Coming later';
          return (
            <li key={route.id}>
              <a
                href={hrefFor(route.pattern)}
                onClick={onNavigate}
                aria-current={isCurrent ? 'page' : undefined}
                title={tooltip}
                className={clsx(
                  'flex items-center rounded-md text-300 transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring',
                  collapsed ? 'justify-center px-200 py-200' : 'gap-300 border-l-4 px-300 py-200',
                  isCurrent
                    ? 'border-sidebar-active bg-sidebar-selected font-medium text-sidebar-selected-foreground'
                    : 'border-transparent text-sidebar-foreground hover:bg-sidebar-accent',
                  built ? '' : 'opacity-70'
                )}
              >
                {Icon ? <Icon aria-hidden="true" className="icon-size-300 shrink-0" /> : null}
                <span className={collapsed ? 'sr-only' : 'min-w-0 flex-1 truncate'}>{route.title}</span>
                {built || collapsed ? null : <span className="text-200 uppercase tracking-wide text-sidebar-muted">soon</span>}
              </a>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
