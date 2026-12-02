import clsx from 'clsx';
import { ChevronDown } from 'lucide-react';
import { useState, type ReactNode } from 'react';

import { card } from '@/components/ui';

export interface SideNavGroup<T extends string> {
  id: string;
  label: string;
  icon: ReactNode;
  items: readonly { id: T; label: string }[];
}

/**
 * A settings-style side panel: groups with an icon and a chevron that folds them, and their sections listed under a
 * thin guide line. The open section is tinted. The group holding the open section can never be folded away from view:
 * opening a section unfolds its group. Sticky on a wide screen; on a narrow one it sits above the content.
 */
export function SideNav<T extends string>({ groups, active, onChange, label }: { groups: readonly SideNavGroup<T>[]; active: T; onChange: (id: T) => void; label: string }) {
  const [folded, setFolded] = useState<ReadonlySet<string>>(new Set());
  const toggle = (id: string) =>
    setFolded((f) => {
      const next = new Set(f);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });

  return (
    <nav aria-label={label} className={`${card} p-200 lg:sticky lg:top-0 lg:max-h-[calc(100dvh-8rem)] lg:overflow-y-auto`}>
      <ul className="space-y-100">
        {groups.map((g) => {
          const holdsActive = g.items.some((i) => i.id === active);
          const open = holdsActive || !folded.has(g.id);
          const listId = `side-nav-${g.id}`;
          return (
            <li key={g.id}>
              <button
                type="button"
                aria-expanded={open}
                aria-controls={listId}
                disabled={holdsActive}
                onClick={() => toggle(g.id)}
                className="flex w-full items-center gap-200 rounded-md px-300 py-200 text-left text-300 font-medium text-foreground transition-colors hover:bg-hover focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:cursor-default disabled:hover:bg-transparent"
              >
                <span className="text-muted-foreground">{g.icon}</span>
                <span className="flex-1">{g.label}</span>
                <ChevronDown aria-hidden="true" className={clsx('icon-size-200 text-muted-foreground transition-transform motion-reduce:transition-none', !open && '-rotate-90')} />
              </button>
              {open ? (
                <ul id={listId} className="mb-200 ml-500 space-y-100 border-l border-border pl-200">
                  {g.items.map((i) => {
                    const selected = i.id === active;
                    return (
                      <li key={i.id}>
                        <button
                          type="button"
                          aria-current={selected ? 'page' : undefined}
                          onClick={() => onChange(i.id)}
                          className={clsx(
                            'block w-full rounded-md px-300 py-200 text-left text-300 transition-colors focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring',
                            selected ? 'bg-info font-medium text-info-foreground' : 'text-muted-foreground hover:bg-hover hover:text-foreground'
                          )}
                        >
                          {i.label}
                        </button>
                      </li>
                    );
                  })}
                </ul>
              ) : null}
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
