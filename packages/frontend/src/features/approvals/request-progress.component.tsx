import { card } from '@/components/ui';

import type { DetailRow, EventRow } from './request-api';
import { progressSteps, type ProgressStep, type StepState } from './request-progress-model';

const SR_SUFFIX: Readonly<Record<StepState, string>> = {
  done: ', done',
  current: ', current step',
  upcoming: ', not reached yet',
};

/** The dot of one step: filled when done, ringed (and pulsing) when it is the one waiting, hollow when not reached. */
function Dot({ state }: { state: StepState }) {
  if (state === 'done') return <span aria-hidden="true" className="relative block size-300 shrink-0 rounded-full bg-primary" />;
  if (state === 'current') {
    return (
      <span aria-hidden="true" className="relative block size-300 shrink-0 rounded-full border-2 border-primary bg-card">
        <span className="absolute -inset-[2px] animate-ping rounded-full bg-primary/40 motion-reduce:hidden" />
      </span>
    );
  }
  return <span aria-hidden="true" className="relative block size-300 shrink-0 rounded-full border border-input bg-card" />;
}

const wide = (state: StepState): string =>
  state === 'done' ? 'text-foreground' : state === 'current' ? 'text-link' : 'text-muted-foreground';

function Narrow({ steps }: { steps: readonly ProgressStep[] }) {
  return (
    <ol className="space-y-300 min-[980px]:hidden">
      {steps.map((step, index) => (
        <li key={step.key} aria-current={step.state === 'current' ? 'step' : undefined} className="flex items-center gap-300">
          <Dot state={step.state} />
          <span className="min-w-0">
            <span className={`block truncate text-300 font-medium${step.state === 'upcoming' ? ' text-muted-foreground' : ''}`}>
              {index + 1}. {step.label}
            </span>
            {step.detail !== null ? (
              <span className="block truncate text-200 text-muted-foreground" title={step.detail}>
                {step.detail}
              </span>
            ) : null}
            <span className="sr-only">{SR_SUFFIX[step.state]}</span>
          </span>
        </li>
      ))}
    </ol>
  );
}

/**
 * From a 980px window up, whether the side menu is open or folded: the labels on top, a track with a dot under each,
 * the last step pinned to the right edge. The switch is on the window, not the card, so the steps are always in a row
 * on a desktop. With the menu open the card is then only about 640px wide, so until it is 62.5rem wide (the room
 * "3. Accountable (second stage)" needs) each label is its short form ("3. Accountable"). Both are in the page and
 * the card's width picks one, as the two layouts are.
 */
function Wide({ steps, reached }: { steps: readonly ProgressStep[]; reached: number }) {
  const last = steps.length - 1;
  const fraction = last > 0 ? reached / last : 1;
  return (
    <div className="relative hidden min-[980px]:block">
      <span aria-hidden="true" className="absolute bottom-[calc(0.375rem-0.5px)] left-[0.375rem] right-[0.375rem] h-px bg-border" />
      <span
        aria-hidden="true"
        className="absolute bottom-[calc(0.375rem-1px)] left-[0.375rem] h-[2px] bg-primary transition-[width] duration-200 motion-reduce:transition-none"
        style={{ width: `calc((100% - 0.75rem) * ${fraction})` }}
      />
      <ol className="relative grid w-[calc(100%-0.75rem)]" style={{ gridTemplateColumns: `repeat(${last}, minmax(0, 1fr)) 0` }}>
        {steps.map((step, index) => {
          const isLast = index === last;
          return (
            <li
              key={step.key}
              aria-current={step.state === 'current' ? 'step' : undefined}
              className={isLast ? 'w-max max-w-[12rem] translate-x-[calc(-100%+0.75rem)] text-right' : 'min-w-0 pr-300 text-left'}
            >
              <span className={`block truncate text-300 font-medium ${wide(step.state)}`}>
                <span className="@min-[62.5rem]:hidden">
                  {index + 1}. {step.shortLabel}
                </span>
                <span className="hidden @min-[62.5rem]:inline">
                  {index + 1}. {step.label}
                </span>
              </span>
              {step.detail !== null ? (
                <span className="block truncate text-200 text-muted-foreground" title={step.detail}>
                  {step.detail}
                </span>
              ) : null}
              <span className="sr-only">{SR_SUFFIX[step.state]}</span>
              <span className={isLast ? 'mt-200 block ml-auto w-max' : 'mt-200 block'}>
                <Dot state={step.state} />
              </span>
            </li>
          );
        })}
      </ol>
    </div>
  );
}

export interface RequestProgressProps {
  request: DetailRow;
  events: readonly EventRow[];
}

/**
 * S-3's request progress: Submitted, the two approval stages, then the SAP export, with the step that is waiting
 * marked. Shown only for a request that is on its way through them (pending, or approved); a returned, rejected,
 * withdrawn or draft request has no steps to draw. Everything on it is already on the page (see request-progress-model).
 */
export function RequestProgress({ request, events }: RequestProgressProps) {
  const progress = progressSteps(request, events);
  if (progress === null) return null;
  return (
    <nav aria-label="Request progress" className={`${card} @container px-500 p-300`}>
      <Narrow steps={progress.steps} />
      <Wide steps={progress.steps} reached={progress.reached} />
    </nav>
  );
}
