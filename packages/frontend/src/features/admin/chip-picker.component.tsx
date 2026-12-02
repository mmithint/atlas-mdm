import clsx from 'clsx';
import { ChevronDown, Search } from 'lucide-react';
import { useEffect, useId, useRef, useState } from 'react';
import { createPortal } from 'react-dom';

import { Modal } from '@/components/modal.component';
import { badge, button, input } from '@/components/ui';

import { saveAssignment, setMembership, type AdminAssignment, type AssignmentInput } from './admin-api';
import { SaveError, matches } from './admin-ui';
import { useSave } from './use-load';

export interface PickerOption {
  value: string;
  label: string;
  description?: string | null;
}

/** What the person changed in the dropdown, once they closed it. */
export interface PickerChange {
  add: string[];
  remove: string[];
  /** The whole list as it would be after the change. */
  next: string[];
}

const PANEL_WIDTH = 288;
const PANEL_HEIGHT = 360;

/** A chip never cuts its text: it keeps to one line and the cell grows (or the chips wrap) instead. */
const CHIP = `${badge.neutral} whitespace-nowrap`;

/**
 * A table cell that holds a list (a person's groups, direct roles or profit centres): the values as chips on a
 * select-like button. It opens a searchable checklist. Ticking only changes a draft; when the dropdown is closed
 * (Esc, a click outside, or the button again) and something changed, a pop-up lists what will be added and removed and
 * asks "Save changes?". Cancel throws the draft away. The panel is drawn on the page (not inside the scrolling table),
 * so the table cannot clip it. A refused save is shown in the pop-up.
 */
export function ChipPicker({
  name,
  noun,
  empty,
  held,
  options,
  onApply,
  onChanged,
  exclusive,
  minOne,
  note,
  disabledReason,
}: {
  /** What the row is called in the labels (a person). */
  name: string;
  /** What the list is ("Direct roles", "Groups"). */
  noun: string;
  /** The button's text when nothing is held ("Add a role"). */
  empty: string;
  /** Values held now. */
  held: readonly string[];
  options: readonly PickerOption[];
  /** Saves the change: resolves when the server accepted it, rejects with the server's sentence. */
  onApply: (change: PickerChange) => Promise<unknown>;
  onChanged: () => void;
  /** An option that cannot be combined with the others ("All ORCM"): ticking it clears them, ticking another clears it. */
  exclusive?: string;
  /** The list may not end up empty (a scope needs at least one profit centre). */
  minOne?: boolean;
  /** One line in the pop-up on what saving does beyond the list itself. */
  note?: string;
  /** Why the dropdown cannot be opened (shown as the button's tooltip); the button is then off. */
  disabledReason?: string;
}) {
  const save = useSave();
  const panelId = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLDivElement>(null);
  const draftRef = useRef<string[]>([]);
  const [at, setAt] = useState<{ left: number; top?: number; bottom?: number } | null>(null);
  const [draft, setDraft] = useState<string[]>([]);
  const [query, setQuery] = useState('');
  const [asking, setAsking] = useState<PickerChange | null>(null);

  const labelOf = (value: string) => options.find((o) => o.value === value)?.label ?? value;

  const setBoth = (next: string[]) => {
    draftRef.current = next;
    setDraft(next);
  };

  /** Closes the dropdown; when the draft differs from what is held, the "Save changes?" pop-up opens. */
  const close = () => {
    const next = draftRef.current;
    const add = next.filter((v) => !held.includes(v));
    const remove = held.filter((v) => !next.includes(v));
    setAt(null);
    setQuery('');
    if (add.length > 0 || remove.length > 0) setAsking({ add, remove, next });
  };

  useEffect(() => {
    if (!at) return;
    const onDown = (e: MouseEvent) => {
      const t = e.target as Node;
      if (!panel.current?.contains(t) && !trigger.current?.contains(t)) close();
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key !== 'Escape') return;
      close();
      trigger.current?.focus();
    };
    const onScroll = (e: Event) => {
      if (!panel.current?.contains(e.target as Node)) close();
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey);
    window.addEventListener('scroll', onScroll, true);
    window.addEventListener('resize', close);
    panel.current?.querySelector<HTMLInputElement>('input[type="search"]')?.focus();
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', close);
    };
    // `close` reads the draft from a ref and `held` is the value the dropdown opened with; it is re-read on open.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [at !== null]);

  const open = () => {
    const r = trigger.current?.getBoundingClientRect();
    if (!r) return;
    setBoth([...held]);
    const left = Math.max(8, Math.min(r.left, window.innerWidth - PANEL_WIDTH - 8));
    // Under the button; above it when there is no room below.
    setAt(window.innerHeight - r.bottom < PANEL_HEIGHT && r.top > PANEL_HEIGHT ? { left, bottom: window.innerHeight - r.top + 4 } : { left, top: r.bottom + 4 });
  };

  const tick = (value: string, on: boolean) => {
    const cur = draftRef.current;
    if (!on) return setBoth(cur.filter((v) => v !== value));
    if (exclusive && value === exclusive) return setBoth([value]);
    setBoth([...cur.filter((v) => v !== exclusive), value]);
  };

  const apply = async () => {
    if (!asking) return;
    if (await save.run(() => onApply(asking))) {
      setAsking(null);
      onChanged();
    }
  };
  const cancel = () => {
    setAsking(null);
    save.clear();
  };

  const labels = held.map(labelOf);
  const shown = labels.slice(0, 2);
  const shownOptions = options.filter((o) => matches(query, o.label, o.description));
  const blocked = asking !== null && minOne === true && asking.next.length === 0;

  return (
    <>
      <button
        ref={trigger}
        type="button"
        aria-haspopup="true"
        aria-expanded={at !== null}
        aria-controls={at ? panelId : undefined}
        aria-label={`${noun} of ${name}: ${labels.length ? labels.join(', ') : 'none'}. Change`}
        title={disabledReason}
        disabled={disabledReason !== undefined}
        onClick={() => (at ? close() : open())}
        className="flex min-h-700 w-full max-w-72 items-center gap-100 rounded-md border border-input bg-card px-200 py-100 text-left transition-colors hover:border-control-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-not-allowed disabled:border-divider disabled:bg-hover-overlay aria-expanded:border-ring"
      >
        <span className="flex min-w-0 flex-1 flex-wrap items-center gap-100">
          {labels.length === 0 ? <span className="text-200 text-muted-foreground">{disabledReason !== undefined ? '—' : empty}</span> : null}
          {shown.map((l) => (
            <span key={l} className={CHIP}>
              {l}
            </span>
          ))}
          {labels.length > shown.length ? (
            <span className={CHIP} title={labels.slice(shown.length).join(', ')}>
              +{labels.length - shown.length}
            </span>
          ) : null}
        </span>
        <ChevronDown aria-hidden="true" className={clsx('icon-size-200 shrink-0 text-muted-foreground transition-transform motion-reduce:transition-none', at && 'rotate-180')} />
      </button>

      {at
        ? createPortal(
            <div
              ref={panel}
              id={panelId}
              role="group"
              aria-label={`${noun} for ${name}`}
              style={{ left: at.left, top: at.top, bottom: at.bottom, width: PANEL_WIDTH, maxHeight: PANEL_HEIGHT }}
              className="fixed z-50 flex flex-col rounded-lg border border-border bg-card shadow-elevated"
            >
              <div className="relative border-b border-divider p-200">
                <Search aria-hidden="true" className="pointer-events-none absolute left-500 top-1/2 icon-size-200 -translate-y-1/2 text-muted-foreground" />
                <input
                  type="search"
                  aria-label={`Search ${noun.toLowerCase()}`}
                  placeholder={`Search ${noun.toLowerCase()}`}
                  className={`${input} w-full pl-800`}
                  value={query}
                  onChange={(e) => setQuery(e.target.value)}
                />
              </div>
              <ul className="min-h-0 flex-1 overflow-y-auto p-100">
                {shownOptions.length === 0 ? <li className="px-300 py-400 text-center text-300 text-muted-foreground">Nothing matches.</li> : null}
                {shownOptions.map((o) => (
                  <li key={o.value}>
                    <label className="flex cursor-pointer items-start gap-200 rounded-md px-200 py-200 hover:bg-hover">
                      <input
                        type="checkbox"
                        className="mt-100 size-4 shrink-0 cursor-pointer accent-[var(--color-brand)]"
                        checked={draft.includes(o.value)}
                        onChange={(e) => tick(o.value, e.target.checked)}
                      />
                      <span className="min-w-0">
                        <span className="block text-300 font-medium">{o.label}</span>
                        {o.description ? (
                          <span className="block truncate text-200 text-muted-foreground" title={o.description}>
                            {o.description}
                          </span>
                        ) : null}
                      </span>
                    </label>
                  </li>
                ))}
              </ul>
            </div>,
            document.body,
          )
        : null}

      {asking ? (
        <Modal
          title={`Save changes to ${noun.toLowerCase()}?`}
          onClose={cancel}
          busy={save.busy}
          footer={
            <>
              <button type="button" className={button.secondary} disabled={save.busy} onClick={cancel}>
                Cancel
              </button>
              <button type="button" data-autofocus className={button.primary} disabled={save.busy || blocked} onClick={() => void apply()}>
                {save.busy ? 'Saving…' : 'Save changes'}
              </button>
            </>
          }
        >
          <div className="space-y-300 text-300">
            <p className="text-muted-foreground">
              For <span className="font-medium text-foreground">{name}</span>:
            </p>
            {asking.add.length > 0 ? <ChangeLine label="Add" tone="success" values={asking.add.map(labelOf)} /> : null}
            {asking.remove.length > 0 ? <ChangeLine label="Remove" tone="danger" values={asking.remove.map(labelOf)} /> : null}
            {blocked ? (
              <p role="alert" className="rounded-md border border-warning-border bg-warning px-300 py-200 text-warning-foreground">
                Pick at least one. Cancel, then tick what applies.
              </p>
            ) : null}
            {note ? <p className="text-muted-foreground">{note}</p> : null}
            <SaveError message={save.error} />
          </div>
        </Modal>
      ) : null}
    </>
  );
}

function ChangeLine({ label, tone, values }: { label: string; tone: 'success' | 'danger'; values: readonly string[] }) {
  return (
    <div className="flex items-start gap-300">
      <span className="w-16 shrink-0 pt-100 text-200 font-semibold uppercase tracking-wide text-muted-foreground">{label}</span>
      <span className="flex flex-wrap gap-100">
        {values.map((v) => (
          <span key={v} className={`${badge[tone]} whitespace-nowrap`}>
            {v}
          </span>
        ))}
      </span>
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// The three dropdowns of the Users list
// ---------------------------------------------------------------------------------------------------------------------

const BLANK: AssignmentInput = { assignmentId: 0, principalType: 'USER', principalKey: '', roleName: '', scopeType: 'ALL_ORCM', profitCenters: [], plannerGroup: '' };
const mineOf = (assignments: readonly AdminAssignment[], email: string) => assignments.filter((a) => a.principalType === 'USER' && a.principalKey === email);

/** Runs the steps one after the other, so a refusal stops the rest and its sentence reaches the pop-up. */
async function inOrder(steps: readonly (() => Promise<unknown>)[]) {
  for (const step of steps) await step();
}

/**
 * A person's direct roles. Saving adds a role assignment for the person (scope: All ORCM), the same record the Role
 * assignments section lists, so the change shows there too. Removing deactivates it; adding a role that was removed
 * before reactivates the old one instead of adding a duplicate.
 */
export function DirectRolesPicker({
  email,
  name,
  held,
  roles,
  assignments,
  onChanged,
}: {
  email: string;
  name: string;
  held: readonly string[];
  roles: readonly { roleName: string; description: string | null }[];
  /** Every assignment: the picker finds this person's by e-mail. */
  assignments: readonly AdminAssignment[];
  onChanged: () => void;
}) {
  const apply = ({ add, remove }: PickerChange) => {
    const mine = mineOf(assignments, email);
    return inOrder([
      ...add.map((roleName) => () => {
        const idle = mine.find((a) => a.roleName === roleName && !a.isActive);
        return idle ? saveAssignment('REACTIVATE', { ...BLANK, assignmentId: idle.assignmentId }) : saveAssignment('CREATE', { ...BLANK, principalKey: email, roleName });
      }),
      ...remove.map((roleName) => () => {
        const active = mine.find((a) => a.roleName === roleName && a.isActive);
        return active ? saveAssignment('DEACTIVATE', { ...BLANK, assignmentId: active.assignmentId }) : Promise.resolve();
      }),
    ]);
  };
  return (
    <ChipPicker
      name={name}
      noun="Direct roles"
      empty="Add a role"
      held={held}
      options={roles.map((r) => ({ value: r.roleName, label: r.roleName, description: r.description }))}
      onApply={apply}
      onChanged={onChanged}
      note="A new role starts with the scope All ORCM. Narrow it under Profit centres."
    />
  );
}

/** A person's groups. Saving adds them to or removes them from each group (the same call the Groups members pop-up makes). */
export function GroupsPicker({
  email,
  name,
  held,
  groups,
  onChanged,
}: {
  email: string;
  name: string;
  held: readonly string[];
  /** Each group's key, its name, and the roles it carries (shown as the description). */
  groups: readonly { groupKey: string; displayName: string; roles: string }[];
  onChanged: () => void;
}) {
  const apply = ({ add, remove }: PickerChange) => inOrder([...add.map((g) => () => setMembership(g, email, true)), ...remove.map((g) => () => setMembership(g, email, false))]);
  return (
    <ChipPicker
      name={name}
      noun="Groups"
      empty="Add a group"
      held={held}
      options={groups.map((g) => ({ value: g.groupKey, label: g.displayName, description: g.roles || null }))}
      onApply={apply}
      onChanged={onChanged}
    />
  );
}

/** The value that stands for "every profit centre" (scope All ORCM). */
export const ALL_ORCM = '*ALL';

/**
 * A person's profit centres: where their direct roles apply. A profit centre scope belongs to a role assignment, so
 * this shows the union of the scopes of the person's active direct roles (All ORCM if any of them has it), and saving
 * sets the chosen scope on each of those assignments. A person with no direct role has none to scope, so it is off.
 */
export function ProfitCentresPicker({
  email,
  name,
  assignments,
  profitCenters,
  onChanged,
}: {
  email: string;
  name: string;
  assignments: readonly AdminAssignment[];
  profitCenters: readonly string[];
  onChanged: () => void;
}) {
  const active = mineOf(assignments, email).filter((a) => a.isActive);
  const held = active.length === 0 ? [] : active.some((a) => a.scopeType === 'ALL_ORCM') ? [ALL_ORCM] : [...new Set(active.flatMap((a) => a.profitCenters))].sort();

  const apply = ({ next }: PickerChange) =>
    inOrder(
      active.map((a) => () => {
        const all = next.includes(ALL_ORCM);
        return saveAssignment('UPDATE', {
          assignmentId: a.assignmentId,
          principalType: 'USER',
          principalKey: email,
          roleName: a.roleName,
          scopeType: all ? 'ALL_ORCM' : 'PROFIT_CENTER_LIST',
          profitCenters: all ? [] : next,
          plannerGroup: a.plannerGroupDescription ?? '',
        });
      }),
    );

  return (
    <ChipPicker
      name={name}
      noun="Profit centres"
      empty="Add a profit centre"
      held={held}
      options={[{ value: ALL_ORCM, label: 'All ORCM', description: 'Every profit centre' }, ...profitCenters.map((pc) => ({ value: pc, label: pc }))]}
      exclusive={ALL_ORCM}
      minOne
      onApply={apply}
      onChanged={onChanged}
      note={`Applies to their direct roles: ${active.map((a) => a.roleName).join(', ')}.`}
      disabledReason={active.length === 0 ? 'Give this person a direct role first: the profit centres are part of a role.' : undefined}
    />
  );
}
