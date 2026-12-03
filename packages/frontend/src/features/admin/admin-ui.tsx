import type { ReactNode } from 'react';

import { badge, card } from '@/components/ui';
import { ErrorState, LoadingState } from '@/components/states';

import type { LoadState } from './use-load';

/** Shows loading / error for one read, and the content when it is ready. */
export function Loaded<T>({ state, onRetry, children }: { state: LoadState<T>; onRetry: () => void; children: (data: T) => ReactNode }) {
  if (state.status === 'loading') return <LoadingState rows={4} />;
  if (state.status === 'error') return <ErrorState message={state.message} onRetry={onRetry} />;
  return <>{children(state.data)}</>;
}

/** A titled card holding one table or form. */
export function Panel({ title, hint, actions, children }: { title: string; hint?: ReactNode; actions?: ReactNode; children: ReactNode }) {
  return (
    <section className={`${card} overflow-hidden`}>
      <header className="flex flex-wrap items-start gap-300 border-b border-border bg-muted px-400 py-300">
        <div className="min-w-0 flex-1">
          <h2 className="text-400 font-semibold">{title}</h2>
          {hint ? <p className="mt-100 text-200 text-muted-foreground">{hint}</p> : null}
        </div>
        {actions ? <div className="flex flex-wrap gap-200">{actions}</div> : null}
      </header>
      <div className="overflow-x-auto">{children}</div>
    </section>
  );
}

/**
 * A plain data table in the kit's look (13 px text, grey header, faint row lines, blue hover). With `scrollable` the
 * table stops growing at a fixed height: longer lists scroll inside it and the header row stays in view.
 */
export function Table({ head, children, empty, scrollable = false }: { head: readonly string[]; children: ReactNode; empty?: string | null; scrollable?: boolean }) {
  const table = (
    <table className="w-full border-collapse text-[13px]">
      <thead>
        <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
          {head.map((h) => (
            <th key={h} scope="col" className={`whitespace-nowrap px-300 py-200 font-medium${scrollable ? ' sticky top-0 z-10 bg-muted' : ''}`}>
              {h}
            </th>
          ))}
        </tr>
      </thead>
      <tbody>
        {empty ? (
          <tr>
            <td colSpan={head.length} className="px-300 py-400 text-center text-muted-foreground">
              {empty}
            </td>
          </tr>
        ) : (
          children
        )}
      </tbody>
    </table>
  );
  return scrollable ? <div className="max-h-[420px] overflow-auto">{table}</div> : table;
}

export const rowClass = 'border-t border-divider align-top transition-colors hover:bg-row-hover';
export const cellClass = 'px-300 py-200';

/** A save that did not work, next to its form. */
export function SaveError({ message }: { message: string | null }) {
  if (!message) return null;
  return (
    <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
      {message}
    </p>
  );
}

const STATUS_BADGE: Record<string, string> = {
  ACTIVE: badge.success,
  CONFIRMED: badge.success,
  INVITED: badge.info,
  REQUESTED: badge.warning,
  PENDING: badge.warning,
  INACTIVE: badge.neutral,
  REJECTED: badge.danger,
  UNKNOWN: badge.danger,
};

const STATUS_TEXT: Record<string, string> = {
  ACTIVE: 'Active',
  CONFIRMED: 'Confirmed',
  INVITED: 'Invited',
  REQUESTED: 'Access requested',
  PENDING: 'Pending',
  INACTIVE: 'Inactive',
  REJECTED: 'Rejected',
  UNKNOWN: 'Not a known person',
};

export function StatusBadge({ status }: { status: string }) {
  return <span className={STATUS_BADGE[status] ?? badge.neutral}>{STATUS_TEXT[status] ?? status}</span>;
}

export function ActiveBadge({ active }: { active: boolean }) {
  return active ? <span className={badge.success}>Active</span> : <span className={badge.neutral}>Inactive</span>;
}
