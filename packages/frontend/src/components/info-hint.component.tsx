import clsx from 'clsx';
import { Info } from 'lucide-react';
import { useEffect, useId, useLayoutEffect, useRef, useState, type ReactNode } from 'react';

export interface InfoHintProps {
  /** The button's name for screen readers; the popover's text is its description. */
  label: string;
  /** What the popover says: text, or paragraphs that bring their own classes. */
  children: ReactNode;
  /**
   * `warning` tints the icon like a warning badge: the popover holds something a person must act on or would
   * otherwise miss (a reason a button is off, an error). `neutral` is the plain grey icon.
   */
  tone?: 'neutral' | 'warning';
  /**
   * Opens the popover by itself each time this turns from false to true (an error that must not be missed). The
   * person closes it as usual; it does not open again until this has been false and true again.
   */
  attention?: boolean;
}

/** The gap kept between the popover and the right edge of the window, the page gutter (spacing-400). */
const EDGE = 16;

const TONE = {
  neutral: 'border-transparent text-muted-foreground hover:bg-hover-overlay hover:text-foreground',
  warning: 'border-warning-border bg-warning text-warning-foreground hover:brightness-95',
} as const;

/**
 * A small "i" button with a popover that explains something in a few sentences, so the explanation does not take
 * rows of the page. The popover opens when the pointer is over the icon or the popover, when the icon has the
 * keyboard focus, and on a tap; it closes when the pointer or the focus leaves, on a click elsewhere and on Escape.
 * The content stays in the page (hidden while closed) and is the button's accessible description, so a screen
 * reader reads it without opening anything, and other elements may point at it with `aria-describedby`. The popover
 * is the same surface as the other popovers of the app (popover tokens); it opens below the icon, starting at it,
 * and moves left when it would run off the right edge of the window.
 */
export function InfoHint({ label, children, tone = 'neutral', attention = false }: InfoHintProps) {
  const tipId = useId();
  const root = useRef<HTMLDivElement>(null);
  const tip = useRef<HTMLDivElement>(null);
  const [open, setOpen] = useState(attention);
  // "attention" is a signal, not a state: when it turns on, the popover opens (state adjusted while rendering, no effect)
  const [lastAttention, setLastAttention] = useState(attention);
  if (attention !== lastAttention) {
    setLastAttention(attention);
    if (attention) setOpen(true);
  }

  useEffect(() => {
    if (!open) return;
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false);
    };
    // A popover that opened by itself has no pointer or focus on it to leave, so a click elsewhere closes it too.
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

  // Measured from where it sits naturally (left edge on the icon); a popover that does not fit moves left, no further.
  useLayoutEffect(() => {
    const element = tip.current;
    if (element === null) return;
    element.style.translate = '';
    if (!open) return;
    const windowEnd = document.documentElement.clientWidth || window.innerWidth;
    const overflow = element.getBoundingClientRect().right - (windowEnd - EDGE);
    if (overflow > 0) element.style.translate = `-${overflow}px 0`;
  }, [open]);

  return (
    // The pointer handlers sit on the wrapper, which holds the popover too, so moving onto the text keeps it open.
    <div ref={root} className="relative inline-flex" onMouseEnter={() => setOpen(true)} onMouseLeave={() => setOpen(false)}>
      <button
        type="button"
        aria-label={label}
        aria-describedby={tipId}
        onFocus={() => setOpen(true)}
        onBlur={() => setOpen(false)}
        onClick={() => setOpen(true)}
        className={clsx(
          'inline-flex h-400 w-400 cursor-help items-center justify-center rounded-md border focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring',
          TONE[tone]
        )}
      >
        <Info aria-hidden="true" className="icon-size-300" />
      </button>
      <div
        ref={tip}
        role="tooltip"
        id={tipId}
        hidden={!open}
        className="absolute left-0 top-full z-50 mt-100 w-max max-w-xs rounded-lg border border-border bg-popover px-300 py-200 text-300 text-popover-foreground shadow-elevated sm:max-w-md"
      >
        {children}
      </div>
    </div>
  );
}
