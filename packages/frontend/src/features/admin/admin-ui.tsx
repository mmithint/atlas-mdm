import clsx from 'clsx';
import { ChevronLeft, ChevronRight, Info, Search, X } from 'lucide-react';
import { useId, useState, type ReactNode } from 'react';

import { FloatingInput, FloatingSelect } from '@/components/floating-field.component';
import { ErrorState, LoadingState } from '@/components/states';
import { Modal } from '@/components/modal.component';
import { badge, button, card, input } from '@/components/ui';

import type { LoadState } from './use-load';

/**
 * The Admin screen's building blocks. Every visual decision for Admin lives in this file (plain containers, the table
 * look, section headers, the pop-up form, icon actions), so the tabs only arrange content. It uses nothing outside
 * `@/components/ui`, `@/components/states` and `@/components/modal.component`, which exist on every branch.
 */

/** Shows loading / error for one read, and the content when it is ready. */
export function Loaded<T>({ state, onRetry, children }: { state: LoadState<T>; onRetry: () => void; children: (data: T) => ReactNode }) {
  if (state.status === 'loading') return <LoadingState rows={4} />;
  if (state.status === 'error') return <ErrorState message={state.message} onRetry={onRetry} />;
  return <>{children(state.data)}</>;
}

/** A small info icon: the help text shows as a tooltip, so the screen stays clean. */
export function InfoTip({ text }: { text: string }) {
  return (
    <span
      tabIndex={0}
      role="img"
      aria-label={text}
      title={text}
      className="inline-flex shrink-0 cursor-help rounded-full text-muted-foreground opacity-80 hover:opacity-100 focus-visible:opacity-100 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring"
    >
      <Info aria-hidden="true" className="icon-size-200" />
    </span>
  );
}

/** The top of one Admin section: its name, one line on what it is for, and the section's main action. */
export function SectionHeader({ title, description, info, tag, actions }: { title: string; description: string; info?: string; tag?: ReactNode; actions?: ReactNode }) {
  return (
    <header className="flex flex-wrap items-start justify-between gap-300">
      <div className="min-w-0">
        <div className="flex flex-wrap items-center gap-200">
          <h2 className="text-500 font-semibold leading-500">{title}</h2>
          {info ? <InfoTip text={info} /> : null}
          {tag}
        </div>
        <p className="mt-100 max-w-3xl text-300 text-muted-foreground">{description}</p>
      </div>
      {actions ? <div className="flex flex-wrap items-center gap-200">{actions}</div> : null}
    </header>
  );
}

/** "Read-only" tag for sections whose data is owned by someone else. */
export function ReadOnlyTag({ owner }: { owner: string }) {
  return <span className={badge.neutral}>Read-only · {owner}</span>;
}

/**
 * A plain container (the Equipment information card look): white card, a title row with an optional icon badge, a
 * count and actions, then the content. No grey header band. A table inside runs edge to edge under a divider.
 */
export function Panel({
  title,
  icon,
  count,
  info,
  actions,
  toolbar,
  children,
}: {
  title: string;
  icon?: ReactNode;
  count?: ReactNode;
  info?: string;
  actions?: ReactNode;
  /** Search and filters, shown at the right of the title row (floating-label fields), before the actions. */
  toolbar?: ReactNode;
  children: ReactNode;
}) {
  const id = useId();
  return (
    <section aria-labelledby={id} className={`${card} overflow-hidden`}>
      <div className="flex flex-wrap items-center gap-300 px-500 pt-400 pb-300">
        {icon ? <span className="flex h-700 w-700 shrink-0 items-center justify-center rounded-lg bg-info text-info-foreground">{icon}</span> : null}
        <div className="flex min-w-0 flex-1 flex-wrap items-center gap-200">
          <h3 id={id} className="text-400 font-semibold leading-400">
            {title}
          </h3>
          {count !== undefined ? <span className={badge.neutral}>{count}</span> : null}
          {info ? <InfoTip text={info} /> : null}
        </div>
        {toolbar || actions ? (
          <div className="flex w-full flex-wrap items-center gap-200 pt-100 sm:w-auto">
            {toolbar}
            {actions}
          </div>
        ) : null}
      </div>
      <div className="overflow-x-auto">{children}</div>
    </section>
  );
}

/** Padding for non-table content inside a Panel. */
export const panelBody = 'px-500 pb-500';

/**
 * A data table in a plain container: quiet header with a divider, 13 px rows, blue hover. A long table (25+ rows per
 * page) scrolls inside its own box, capped at 60% of the window, with the header kept in view; the pager under it
 * stays put, so the page itself does not have to scroll.
 */
export function Table({
  head,
  children,
  empty,
  align,
  widths,
}: {
  head: readonly string[];
  children: ReactNode;
  empty?: string | null;
  align?: readonly ('left' | 'right')[];
  /** A width per column (e.g. '18rem'); leave one out (or '') to let that column take the rest of the width. */
  widths?: readonly (string | undefined)[];
}) {
  return (
    // Focusable so the box scrolls with the keyboard too.
    <div tabIndex={0} role="region" aria-label="Table, scrolls" className="max-h-[60vh] overflow-auto focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ring">
      <table className="w-full border-collapse text-250 leading-250">
        {widths ? (
          <colgroup>
            {head.map((h, i) => (
              <col key={`${h}-${i}`} style={widths[i] ? { width: widths[i], minWidth: widths[i] } : undefined} />
            ))}
          </colgroup>
        ) : null}
        <thead>
          <tr className="border-y border-divider text-left text-200 uppercase tracking-wide text-muted-foreground">
            {head.map((h, i) => (
              <th
                key={`${h}-${i}`}
                scope="col"
                className={clsx(
                  'sticky top-0 z-10 whitespace-nowrap bg-muted px-300 py-200 font-medium shadow-[inset_0_-1px_0_var(--color-divider)] first:pl-500 last:pr-500',
                  (align?.[i] === 'right' || h === '') && 'text-right',
                )}
              >
                {h === '' ? 'Actions' : h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {empty ? (
            <tr>
              <td colSpan={head.length} className="px-500 py-700 text-center text-300 text-muted-foreground">
                {empty}
              </td>
            </tr>
          ) : (
            children
          )}
        </tbody>
      </table>
    </div>
  );
}

export const rowClass = 'border-b border-divider last:border-b-0 align-top transition-colors hover:bg-row-hover';
export const cellClass = 'px-300 py-300 first:pl-500 last:pr-500';
/** The last cell of a row with icon actions, kept to the right. */
export const actionCellClass = `${cellClass} w-px whitespace-nowrap text-right [&>*+*]:ml-100`; // 4px between the icon buttons

/** The main line of a cell with a muted second line under it (name over e-mail, role over description). */
export function TwoLine({ main, sub }: { main: ReactNode; sub?: ReactNode }) {
  return (
    <>
      <span className="block font-medium text-foreground">{main}</span>
      {sub ? <span className="mt-100 block text-200 text-muted-foreground">{sub}</span> : null}
    </>
  );
}

/** A list of short values as chips: the first `max`, then "+N" with the rest in the tooltip. */
export function Chips({ items, max = 2, empty = '—' }: { items: readonly string[]; max?: number; empty?: string }) {
  if (items.length === 0) return <span className="text-muted-foreground">{empty}</span>;
  const shown = items.slice(0, max);
  const rest = items.slice(max);
  return (
    <span className="flex flex-wrap gap-100">
      {shown.map((c) => (
        <span key={c} className={`${badge.neutral} whitespace-nowrap`}>
          {c}
        </span>
      ))}
      {rest.length > 0 ? (
        <span className={`${badge.neutral} whitespace-nowrap`} title={rest.join(', ')}>
          +{rest.length}
        </span>
      ) : null}
    </span>
  );
}

const ICON_ACTION =
  'inline-flex h-700 w-700 items-center justify-center rounded-md text-muted-foreground transition-colors hover:bg-hover hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-not-allowed disabled:opacity-40';

/** A 16 px icon button for a table row, named by its tooltip. `danger` turns red on hover. */
export function IconAction({ label, icon, onClick, disabled, danger }: { label: string; icon: ReactNode; onClick: () => void; disabled?: boolean; danger?: boolean }) {
  return (
    <button type="button" aria-label={label} title={label} disabled={disabled} onClick={onClick} className={clsx(ICON_ACTION, danger && 'hover:bg-danger-bg hover:text-danger-text')}>
      {icon}
    </button>
  );
}

/** The search box for a Panel's toolbar: the floating-label input with a search icon and a clear button. */
export function SearchBox({ value, onChange, placeholder }: { value: string; onChange: (v: string) => void; placeholder: string }) {
  return <FloatingInput label={placeholder} type="search" value={value} onChange={onChange} clearable icon={<Search aria-hidden="true" className="icon-size-200" />} className="w-full sm:w-72" />;
}

/** A filter for a Panel's toolbar: the floating-label select, its label on the border. */
export function FilterSelect({ label, value, onChange, options }: { label: string; value: string; onChange: (v: string) => void; options: readonly { value: string; label: string }[] }) {
  return <FloatingSelect label={label} value={value} onChange={onChange} options={options} className="w-full sm:w-44" />;
}

/** True when any of the texts contains the query (case-insensitive); an empty query matches everything. */
export const matches = (query: string, ...texts: readonly (string | null | undefined)[]): boolean => {
  const q = query.trim().toLowerCase();
  return q === '' || texts.some((t) => (t ?? '').toLowerCase().includes(q));
};

/** A labelled form control for the pop-up forms. */
export function Field({ label, hint, children, className }: { label: string; hint?: string; children: ReactNode; className?: string }) {
  return (
    <label className={clsx('block space-y-100 text-300', className)}>
      <span className="block font-medium">{label}</span>
      {children}
      {hint ? <span className="block text-200 text-muted-foreground">{hint}</span> : null}
    </label>
  );
}

export const fieldInput = `${input} block w-full`;

/** A checkbox list (groups, permissions, profit centres) laid out in columns. */
export function CheckList({ legend, items, chosen, onChange }: { legend: string; items: readonly { value: string; label: string }[]; chosen: readonly string[]; onChange: (next: string[]) => void }) {
  return (
    <fieldset className="space-y-200">
      <legend className="text-300 font-medium">{legend}</legend>
      <div className="grid max-h-60 gap-x-400 gap-y-200 overflow-y-auto rounded-md border border-border p-300 sm:grid-cols-2">
        {items.map((i) => (
          <label key={i.value} className="inline-flex cursor-pointer items-center gap-200 text-300">
            <input
              type="checkbox"
              className="size-4 cursor-pointer accent-[var(--color-brand)]"
              checked={chosen.includes(i.value)}
              onChange={(e) => onChange(e.target.checked ? [...chosen, i.value] : chosen.filter((x) => x !== i.value))}
            />
            {i.label}
          </label>
        ))}
      </div>
    </fieldset>
  );
}

/**
 * A pop-up form on the shared Modal: the fields, the save error, then Cancel and the main action. The buttons sit in
 * the Modal footer and submit the form by its id, so Enter in a field saves too.
 */
export function AdminModal({
  title,
  submitLabel,
  onSubmit,
  onClose,
  busy,
  canSubmit = true,
  error,
  size = 'md',
  children,
}: {
  title: string;
  submitLabel: string;
  onSubmit: () => void;
  onClose: () => void;
  busy: boolean;
  canSubmit?: boolean;
  error: string | null;
  size?: 'md' | 'lg';
  children: ReactNode;
}) {
  const formId = useId();
  return (
    <Modal
      title={title}
      onClose={onClose}
      busy={busy}
      size={size}
      footer={
        <>
          <button type="button" className={button.secondary} disabled={busy} onClick={onClose}>
            Cancel
          </button>
          <button type="submit" form={formId} className={button.primary} disabled={busy || !canSubmit}>
            {busy ? 'Saving…' : submitLabel}
          </button>
        </>
      }
    >
      <form
        id={formId}
        className="space-y-400"
        onSubmit={(e) => {
          e.preventDefault();
          if (canSubmit && !busy) onSubmit();
        }}
      >
        {children}
        <SaveError message={error} />
      </form>
    </Modal>
  );
}

/** A small figure for a summary row (Route check, Integration status). */
export function Metric({ label, value, tone = 'neutral', info }: { label: string; value: ReactNode; tone?: 'neutral' | 'success' | 'warning' | 'danger'; info?: string }) {
  const dot = { neutral: 'bg-muted-foreground', success: 'bg-success-foreground', warning: 'bg-warning-foreground', danger: 'bg-danger-text' }[tone];
  return (
    <div className={`${card} min-w-0 px-500 py-400`}>
      <p className="flex items-center gap-200 text-200 font-medium text-muted-foreground">
        <span aria-hidden="true" className={`size-2 shrink-0 rounded-full ${dot}`} />
        {label}
        {info ? <InfoTip text={info} /> : null}
      </p>
      <p className="mt-200 break-words text-500 font-semibold leading-500">{value}</p>
    </div>
  );
}

/** A save that did not work, next to its form. */
export function SaveError({ message }: { message: string | null }) {
  if (!message) return null;
  return (
    <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
      {message}
    </p>
  );
}

/** A line confirming a save, with an optional follow-up action. */
export function Notice({ children, onDismiss }: { children: ReactNode; onDismiss: () => void }) {
  return (
    <div role="status" className="flex flex-wrap items-center gap-300 rounded-lg border border-success-border bg-success px-400 py-300 text-300 text-success-foreground">
      <div className="min-w-0 flex-1">{children}</div>
      <button type="button" aria-label="Dismiss" onClick={onDismiss} className="rounded-md p-100 hover:bg-hover-overlay">
        <X aria-hidden="true" className="icon-size-200" />
      </button>
    </div>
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

export const statusText = (status: string): string => STATUS_TEXT[status] ?? status;

export function StatusBadge({ status }: { status: string }) {
  return <span className={STATUS_BADGE[status] ?? badge.neutral}>{statusText(status)}</span>;
}

export function ActiveBadge({ active }: { active: boolean }) {
  return active ? <span className={badge.success}>Active</span> : <span className={badge.neutral}>Inactive</span>;
}

// ---------------------------------------------------------------------------------------------------------------------
// Pagination for the lists (client-side over the loaded rows, the same look as the Equipment pager)
// ---------------------------------------------------------------------------------------------------------------------

export const ADMIN_PAGE_SIZES: readonly number[] = [10, 25, 50, 100];

/**
 * One page of `rows`. `resetKey` is whatever narrows the list (search text, filters): when it changes the list goes
 * back to page 1. A page past the end (after a delete or a smaller page size) snaps to the last page.
 */
export function usePaged<T>(rows: readonly T[], resetKey = ''): { pageRows: readonly T[]; pager: ReactNode } {
  const [size, setSize] = useState(ADMIN_PAGE_SIZES[0] ?? 10);
  const [at, setAt] = useState({ key: resetKey, page: 1 });
  const pageCount = Math.max(1, Math.ceil(rows.length / size));
  const page = Math.min(at.key === resetKey ? at.page : 1, pageCount);
  const go = (p: number) => setAt({ key: resetKey, page: p });
  const start = (page - 1) * size;
  return {
    pageRows: rows.slice(start, start + size),
    pager:
      rows.length > (ADMIN_PAGE_SIZES[0] ?? 10) ? (
        <Pager
          page={page}
          pageCount={pageCount}
          from={start + 1}
          to={Math.min(start + size, rows.length)}
          total={rows.length}
          size={size}
          onSize={(n) => {
            setSize(n);
            go(1);
          }}
          onPage={go}
        />
      ) : null,
  };
}

/** Rows per page on the left; the range and Previous / Next on the right. */
export function Pager({
  page,
  pageCount,
  from,
  to,
  total,
  size,
  onSize,
  onPage,
}: {
  page: number;
  pageCount: number;
  from: number;
  to: number;
  total: number;
  size: number;
  onSize: (n: number) => void;
  onPage: (p: number) => void;
}) {
  return (
    <nav aria-label="Pages" className="flex flex-wrap items-center justify-between gap-300 border-t border-divider px-500 py-300">
      <label className="flex items-center gap-200 whitespace-nowrap text-200 text-muted-foreground">
        Rows per page
        <select className={`${input} w-auto py-100`} value={size} onChange={(e) => onSize(Number(e.target.value))}>
          {ADMIN_PAGE_SIZES.map((n) => (
            <option key={n} value={n}>
              {n}
            </option>
          ))}
        </select>
      </label>
      <div className="flex items-center gap-300">
        <span className="text-300 tabular-nums text-muted-foreground">
          {from}–{to} of {total}
        </span>
        <button type="button" className={button.secondary} aria-label="Previous page" disabled={page <= 1} onClick={() => onPage(page - 1)}>
          <ChevronLeft aria-hidden="true" className="icon-size-200" />
          Previous
        </button>
        <button type="button" className={button.secondary} aria-label="Next page" disabled={page >= pageCount} onClick={() => onPage(page + 1)}>
          Next
          <ChevronRight aria-hidden="true" className="icon-size-200" />
        </button>
      </div>
    </nav>
  );
}

/** `usePaged` for content inside a render callback (where a hook cannot be called): `children(pageRows, pager)`. */
export function Paged<T>({ rows, resetKey = '', children }: { rows: readonly T[]; resetKey?: string; children: (pageRows: readonly T[], pager: ReactNode) => ReactNode }) {
  const { pageRows, pager } = usePaged(rows, resetKey);
  return <>{children(pageRows, pager)}</>;
}

// ---------------------------------------------------------------------------------------------------------------------
// "Are you sure?" before an action that switches something off (or back on)
// ---------------------------------------------------------------------------------------------------------------------

export interface ConfirmRequest {
  title: string;
  body: ReactNode;
  /** The button that does it, named by its verb ("Deactivate user"). */
  confirmLabel: string;
  /** Red button for an action that takes something away. */
  danger?: boolean;
  onConfirm: () => Promise<unknown> | void;
}

/** `ask(...)` opens the confirmation; render `dialog` once in the component. It closes when the action has run. */
export function useConfirm(): { ask: (request: ConfirmRequest) => void; dialog: ReactNode } {
  const [request, setRequest] = useState<ConfirmRequest | null>(null);
  const [busy, setBusy] = useState(false);
  const run = async () => {
    if (!request) return;
    setBusy(true);
    try {
      await request.onConfirm();
    } finally {
      setBusy(false);
      setRequest(null);
    }
  };
  const dialog = request ? (
    <Modal
      title={request.title}
      onClose={() => setRequest(null)}
      busy={busy}
      footer={
        <>
          <button type="button" className={button.secondary} disabled={busy} onClick={() => setRequest(null)}>
            Cancel
          </button>
          <button type="button" data-autofocus className={request.danger ? button.danger : button.primary} disabled={busy} onClick={() => void run()}>
            {busy ? 'Working…' : request.confirmLabel}
          </button>
        </>
      }
    >
      <div className="text-300 text-muted-foreground">{request.body}</div>
    </Modal>
  ) : null;
  return { ask: setRequest, dialog };
}
