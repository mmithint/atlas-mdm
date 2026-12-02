/**
 * PROTOTYPE. The right-rail card on the Verify step: "Read nameplate" opens the modal; after Apply it says
 * "Read just now · 5 applied" with View result and Read again, and a toast offers Undo.
 */
import { ScanText, Sparkles, Undo2, X } from 'lucide-react';
import { useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';

import { button, card } from '@/components/ui';
import type { SampleHeater } from '@/features/field-verify/config';

import { NameplateAiModal } from './nameplate-ai-modal';
import type { Applied, Scenario, Suggestion } from './read-model';

export interface NameplateAiCardProps {
  heater: SampleHeater;
  siteLabel: string;
  hasNameplatePhoto: boolean;
  /** Applies the suggestions to the Verify list; returns the undo. */
  onApply: (suggestions: Suggestion[]) => () => void;
}

const ago = (at: number, now: number) => {
  const min = Math.floor((now - at) / 60_000);
  return min < 1 ? 'just now' : min === 1 ? '1 min ago' : `${min} min ago`;
};

export function NameplateAiCard({ heater, siteLabel, hasNameplatePhoto, onApply }: NameplateAiCardProps) {
  const [open, setOpen] = useState<'read' | 'view' | null>(null);
  // The scripted SYN-EQ-0004 walkthrough (4 match, 1 differs, 1 can't be read) is the Glare plate.
  const [scenario, setScenario] = useState<Scenario>('glare');
  const [applied, setApplied] = useState<Applied | null>(null);
  const [toast, setToast] = useState<{ count: number; undo: () => void } | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const opener = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!applied) return;
    const t = window.setInterval(() => setNow(Date.now()), 30_000);
    return () => window.clearInterval(t);
  }, [applied]);

  useEffect(() => {
    if (!toast) return;
    const t = window.setTimeout(() => setToast(null), 8000);
    return () => window.clearTimeout(t);
  }, [toast]);

  const close = () => {
    setOpen(null);
    opener.current?.focus();
  };

  return (
    <section className={`${card} space-y-300 p-500`} aria-labelledby="npai-card-h">
      <div className="flex items-center gap-200">
        <span className="flex h-[28px] w-[28px] items-center justify-center rounded-lg bg-primary-subtle-bg text-primary">
          <ScanText aria-hidden="true" className="icon-size-200" />
        </span>
        <h3 id="npai-card-h" className="text-400 font-semibold">
          Read nameplate with AI
        </h3>
      </div>
      {applied ? (
        <>
          <p className="flex items-center gap-200 text-300">
            <Sparkles aria-hidden="true" className="icon-size-200 text-primary" />
            <span>
              Read {ago(applied.at, now)} · <span className="font-semibold">{applied.count} applied</span>
            </span>
          </p>
          <div className="flex gap-200">
            <button ref={opener} type="button" className={`${button.secondary} flex-1`} onClick={() => setOpen('view')}>
              View result
            </button>
            <button type="button" className={`${button.secondary} flex-1`} onClick={() => setOpen('read')}>
              Read again
            </button>
          </div>
        </>
      ) : (
        <>
          <p className="text-300 text-muted-foreground">Reads the nameplate photo and suggests values. Nothing changes until you apply.</p>
          <button ref={opener} type="button" className={`${button.primary} w-full`} onClick={() => setOpen('read')}>
            <ScanText aria-hidden="true" className="icon-size-200" />
            Read nameplate
          </button>
        </>
      )}

      {open
        ? createPortal(
            <NameplateAiModal
              heater={heater}
              siteLabel={siteLabel}
              hasNameplatePhoto={hasNameplatePhoto}
              scenario={scenario}
              onScenario={setScenario}
              view={open === 'view' ? applied : null}
              onApply={(suggestions, result) => {
                const undo = onApply(suggestions);
                const before = applied;
                setApplied(result);
                setNow(Date.now());
                setOpen(null);
                setToast({
                  count: suggestions.length,
                  undo: () => {
                    undo();
                    setApplied(before);
                    setToast(null);
                  },
                });
              }}
              onClose={close}
            />,
            document.body
          )
        : null}

      {toast
        ? createPortal(
            <div role="status" className="npai-toast fixed bottom-600 left-1/2 z-[70] flex -translate-x-1/2 items-center gap-400 rounded-xl bg-foreground py-300 pl-400 pr-200 text-300 text-card shadow-2xl">
              <Sparkles aria-hidden="true" className="icon-size-200" />
              <span>
                {toast.count} {toast.count === 1 ? 'field' : 'fields'} updated from the nameplate.
              </span>
              <button type="button" className="inline-flex items-center gap-100 rounded-md px-200 py-100 font-semibold underline-offset-2 hover:underline focus-visible:outline-2 focus-visible:outline-card" onClick={toast.undo}>
                <Undo2 aria-hidden="true" className="icon-size-100" />
                Undo
              </button>
              <button type="button" aria-label="Dismiss" className="inline-flex h-[28px] w-[28px] items-center justify-center rounded-md opacity-70 hover:opacity-100" onClick={() => setToast(null)}>
                <X aria-hidden="true" className="icon-size-100" />
              </button>
            </div>,
            document.body
          )
        : null}
    </section>
  );
}
