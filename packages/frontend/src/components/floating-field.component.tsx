import clsx from 'clsx';
import { X } from 'lucide-react';
import { useId, type ReactNode } from 'react';

import { input } from './ui';

/**
 * Floating-label variants of the app's input and select (same 32px height, border, hover and focus as `input`).
 * The label sits inside the empty field like a placeholder and moves up onto the top border when the field has focus
 * or a value. A select always has a value, so its label always sits on the border. The label is a real `<label>`,
 * so screen readers name the control by it.
 */

const FLOAT_LABEL = 'pointer-events-none absolute z-10 truncate bg-card px-100 text-muted-foreground transition-all duration-150 motion-reduce:transition-none';
/** Where a floated label sits: on the top border, small. */
const FLOATED = 'max-w-[calc(100%-1rem)] left-200 -top-200 text-200 leading-200 font-medium';

export function FloatingInput({
  label,
  value,
  onChange,
  icon,
  type = 'text',
  clearable = false,
  className,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  /** A 16px icon at the start of the field (e.g. Search). */
  icon?: ReactNode;
  type?: 'text' | 'search' | 'email';
  /** Shows an × that empties the field. */
  clearable?: boolean;
  className?: string;
}) {
  const id = useId();
  return (
    <div className={clsx('relative', className)}>
      {icon ? <span className="pointer-events-none absolute left-300 top-1/2 flex -translate-y-1/2 text-muted-foreground">{icon}</span> : null}
      {/* placeholder=" " lets the label tell an empty field (label inside) from a filled one (label on the border). */}
      <input
        id={id}
        type={type}
        placeholder=" "
        className={clsx(input, 'peer [&::-webkit-search-cancel-button]:appearance-none [&::-webkit-search-cancel-button]:hidden', icon ? 'pl-800' : null, clearable && value ? 'pr-800' : null)}
        value={value}
        onChange={(e) => onChange(e.target.value)}
      />
      <label
        htmlFor={id}
        className={clsx(
          FLOAT_LABEL,
          'top-1/2 -translate-y-1/2 text-300',
          // Inside the empty field the label must end before the right edge: after an icon it starts 28px in.
          icon ? 'left-700 max-w-[calc(100%-2.5rem)]' : 'left-200 max-w-[calc(100%-1.5rem)]',
          'peer-focus:max-w-[calc(100%-1rem)] peer-focus:left-200 peer-focus:-top-200 peer-focus:translate-y-0 peer-focus:text-200 peer-focus:leading-200 peer-focus:font-medium peer-focus:text-brand-foreground',
          'peer-[:not(:placeholder-shown)]:max-w-[calc(100%-1rem)] peer-[:not(:placeholder-shown)]:left-200 peer-[:not(:placeholder-shown)]:-top-200 peer-[:not(:placeholder-shown)]:translate-y-0 peer-[:not(:placeholder-shown)]:text-200 peer-[:not(:placeholder-shown)]:leading-200 peer-[:not(:placeholder-shown)]:font-medium'
        )}
      >
        {label}
      </label>
      {clearable && value ? (
        <button
          type="button"
          aria-label={`Clear ${label.toLowerCase()}`}
          onClick={() => onChange('')}
          className="absolute right-200 top-1/2 -translate-y-1/2 rounded-md p-100 text-muted-foreground hover:text-foreground focus-visible:outline-2 focus-visible:outline-ring"
        >
          <X aria-hidden="true" className="icon-size-200" />
        </button>
      ) : null}
    </div>
  );
}

export function FloatingSelect({
  label,
  value,
  onChange,
  options,
  className,
}: {
  label: string;
  value: string;
  onChange: (value: string) => void;
  options: readonly { value: string; label: string }[];
  className?: string;
}) {
  const id = useId();
  return (
    <div className={clsx('relative', className)}>
      <select id={id} className={clsx(input, 'peer w-full')} value={value} onChange={(e) => onChange(e.target.value)}>
        {options.map((o) => (
          <option key={o.value} value={o.value}>
            {o.label}
          </option>
        ))}
      </select>
      <label htmlFor={id} className={clsx(FLOAT_LABEL, FLOATED, 'peer-focus:text-brand-foreground')}>
        {label}
      </label>
    </div>
  );
}
