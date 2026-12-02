/**
 * PROTOTYPE. The "Read nameplate with AI" modal: upload → fake read (~2.5 s) → result in two panes (photo with
 * numbered boxes, table of suggestions) → Apply. Also the presenter's demo states: No plate found, Error, Glare.
 */
import clsx from 'clsx';
import { Camera, Check, CircleAlert, Eye, EyeOff, ImageUp, Minus, Plus, RotateCcw, ScanText, Sparkles, SunMedium, Upload, X } from 'lucide-react';
import { useEffect, useId, useRef, useState, type DragEvent, type KeyboardEvent } from 'react';

import { button } from '@/components/ui';
import type { SampleHeater } from '@/features/field-verify/config';

import { PLATE_IMAGES } from './plate-images';
import { NAMEPLATE_AI_PROTOTYPE, READABLE, SCENARIOS, notOnPlate, readPlate, type Applied, type Scenario, type Suggestion, type Verdict } from './read-model';
import './nameplate-ai.css';

type Phase = 'start' | 'reading' | 'result' | 'noPlate' | 'error';

const STEPS = ['Finding the plate…', 'Reading text…', 'Matching to SAP fields…'];

const LOOK: Record<Verdict, { box: string; badge: string; bar: string; label: string }> = {
  match: { box: 'border-2 border-solid border-[var(--color-success-solid)]', badge: 'bg-[var(--color-success-solid)]', bar: 'bg-[var(--color-success-solid)]', label: 'Matches SAP' },
  differs: { box: 'border-2 border-solid border-[var(--color-warning-solid)]', badge: 'bg-[var(--color-warning-solid)] text-[#3b2a00]', bar: 'bg-[var(--color-warning-solid)]', label: 'Differs from SAP' },
  unreadable: { box: 'border-2 border-dashed border-[var(--color-danger-solid)]', badge: 'bg-[var(--color-danger-solid)]', bar: 'bg-[var(--color-danger-solid)]', label: `Under ${READABLE}%: check by eye` },
};

export interface NameplateAiModalProps {
  heater: SampleHeater;
  siteLabel: string;
  hasNameplatePhoto: boolean;
  scenario: Scenario;
  onScenario: (s: Scenario) => void;
  /** Read-only: reopen what was applied. */
  view: Applied | null;
  onApply: (suggestions: Suggestion[], applied: Applied) => void;
  onClose: () => void;
}

export function NameplateAiModal({ heater, siteLabel, hasNameplatePhoto, scenario, onScenario, view, onApply, onClose }: NameplateAiModalProps) {
  const titleId = useId();
  const dialog = useRef<HTMLDivElement>(null);
  const [phase, setPhase] = useState<Phase>(view ? 'result' : hasNameplatePhoto ? 'reading' : 'start');
  const [step, setStep] = useState(0);
  const [run, setRun] = useState(0);
  const [readAs, setReadAs] = useState<Scenario>(view?.scenario ?? scenario);

  // The fake read: three steps, then the scenario's outcome. Cancel or a new run clears the timers.
  useEffect(() => {
    if (phase !== 'reading') return;
    const timers = [window.setTimeout(() => setStep(1), 800), window.setTimeout(() => setStep(2), 1600), window.setTimeout(() => setPhase(readAs === 'noPlate' ? 'noPlate' : readAs === 'error' ? 'error' : 'result'), 2500)];
    return () => timers.forEach((t) => window.clearTimeout(t));
  }, [phase, run, readAs]);

  const startRead = (as: Scenario = scenario) => {
    setReadAs(as);
    setStep(0);
    setRun((n) => n + 1);
    setPhase('reading');
  };

  const changeScenario = (s: Scenario) => {
    onScenario(s);
    if (phase !== 'start' && !view) startRead(s);
  };

  useEffect(() => {
    dialog.current?.focus();
  }, []);

  // Esc closes; Tab stays inside the modal.
  const onKeyDown = (e: KeyboardEvent<HTMLDivElement>) => {
    if (e.key === 'Escape') {
      e.stopPropagation();
      onClose();
      return;
    }
    if (e.key !== 'Tab' || !dialog.current) return;
    const items = [...dialog.current.querySelectorAll<HTMLElement>('button:not([disabled]), input:not([disabled]), select, [tabindex="0"]')];
    const first = items[0];
    const last = items[items.length - 1];
    if (e.shiftKey && document.activeElement === first) {
      e.preventDefault();
      last?.focus();
    } else if (!e.shiftKey && document.activeElement === last) {
      e.preventDefault();
      first?.focus();
    }
  };

  const photo = readAs === 'glare' ? PLATE_IMAGES.glare : readAs === 'noPlate' ? PLATE_IMAGES.noPlate : PLATE_IMAGES.clean;
  const shownScenario = (view?.scenario ?? (readAs === 'glare' ? 'glare' : 'clean')) as 'clean' | 'glare';

  return (
    <div className="npai-backdrop fixed inset-0 z-[60] flex items-center justify-center bg-[rgb(15_23_42/0.5)] lg:p-600" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div
        ref={dialog}
        role="dialog"
        aria-modal="true"
        aria-labelledby={titleId}
        tabIndex={-1}
        onKeyDown={onKeyDown}
        className="npai-dialog flex h-full w-full flex-col overflow-hidden bg-card text-foreground shadow-2xl outline-none lg:h-[min(760px,94vh)] lg:w-[min(1200px,96vw)] lg:rounded-2xl"
      >
        {/* Header */}
        <header className="flex flex-wrap items-center gap-x-400 gap-y-200 border-b border-border px-500 py-300">
          <span className="flex h-[32px] w-[32px] items-center justify-center rounded-lg bg-primary-subtle-bg text-primary">
            <ScanText aria-hidden="true" className="icon-size-200" />
          </span>
          <h2 id={titleId} className="text-400 font-semibold">
            Read nameplate with AI
          </h2>
          <ul className="flex flex-wrap items-center gap-100" aria-label="Unit">
            {[heater.equipmentNo, heater.tag, siteLabel].map((c, i) => (
              <li key={c} className={i < 2 ? 'id-plate' : 'rounded-md bg-muted px-200 py-[2px] text-200 text-muted-foreground'}>
                {c}
              </li>
            ))}
          </ul>
          <div className="ml-auto flex items-center gap-200">
            {NAMEPLATE_AI_PROTOTYPE && !view ? (
              <label className="flex items-center gap-200 rounded-md border border-dashed border-warning-border bg-warning px-200 py-100 text-200 text-warning-foreground">
                Demo scenario
                <select className="rounded-sm border border-warning-border bg-card px-100 py-[1px] text-200 text-foreground" value={scenario} onChange={(e) => changeScenario(e.target.value as Scenario)}>
                  {SCENARIOS.map((s) => (
                    <option key={s.value} value={s.value}>
                      {s.label}
                    </option>
                  ))}
                </select>
              </label>
            ) : null}
            <button type="button" aria-label="Close" title="Close (Esc)" onClick={onClose} className="inline-flex h-[32px] w-[32px] items-center justify-center rounded-md text-muted-foreground transition-colors duration-150 hover:bg-hover-overlay hover:text-foreground focus-visible:outline-2 focus-visible:outline-ring">
              <X aria-hidden="true" className="icon-size-200" />
            </button>
          </div>
        </header>

        {/* Body */}
        <div className="min-h-0 flex-1">
          {phase === 'start' ? <StartState onFile={() => startRead()} onSample={() => startRead()} /> : null}
          {phase === 'reading' ? <ReadingState key={run} photo={photo} step={step} onCancel={() => (hasNameplatePhoto ? onClose() : setPhase('start'))} /> : null}
          {phase === 'noPlate' ? <NoPlateState photo={photo} onRetake={() => startRead()} /> : null}
          {phase === 'error' ? <ErrorState onRetry={() => startRead()} /> : null}
          {phase === 'result' ? (
            <ResultState key={`${run}-${shownScenario}`} heater={heater} scenario={shownScenario} photo={PLATE_IMAGES[shownScenario]} view={view} onRetake={() => startRead()} onApply={onApply} onClose={onClose} />
          ) : null}
        </div>
      </div>
    </div>
  );
}

/* ---- upload ---------------------------------------------------------------------------------------------------- */

function StartState({ onFile, onSample }: { onFile: () => void; onSample: () => void }) {
  const [over, setOver] = useState(false);
  const take = useRef<HTMLInputElement>(null);
  const upload = useRef<HTMLInputElement>(null);
  // Any file is swapped for the scenario's sample photo: nothing is stored.
  const onDrop = (e: DragEvent) => {
    e.preventDefault();
    setOver(false);
    if (e.dataTransfer.files.length) onFile();
  };
  return (
    <div className="flex h-full items-center justify-center p-600">
      <div className="w-full max-w-xl text-center">
        <div
          onDragOver={(e) => {
            e.preventDefault();
            setOver(true);
          }}
          onDragLeave={() => setOver(false)}
          onDrop={onDrop}
          className={clsx('rounded-2xl border-2 border-dashed px-600 py-800 transition-colors duration-150', over ? 'border-primary bg-primary-subtle-bg' : 'border-border bg-muted/40')}
        >
          <span className="mx-auto flex h-[56px] w-[56px] items-center justify-center rounded-full bg-card text-primary shadow-sm">
            <ImageUp aria-hidden="true" className="icon-size-400" />
          </span>
          <p className="mt-400 text-500 font-semibold">Add a photo of the nameplate</p>
          <p className="mt-100 text-300 text-muted-foreground">Drop it here, or take or upload one.</p>
          <div className="mt-500 flex flex-wrap justify-center gap-200">
            <button type="button" className={button.primary} onClick={() => take.current?.click()}>
              <Camera aria-hidden="true" className="icon-size-200" />
              Take photo
            </button>
            <button type="button" className={button.secondary} onClick={() => upload.current?.click()}>
              <Upload aria-hidden="true" className="icon-size-200" />
              Upload photo
            </button>
          </div>
          <input ref={take} type="file" accept="image/*" capture="environment" className="sr-only" tabIndex={-1} onChange={(e) => e.target.files?.length && onFile()} />
          <input ref={upload} type="file" accept="image/*" className="sr-only" tabIndex={-1} onChange={(e) => e.target.files?.length && onFile()} />
        </div>
        <p className="mt-400 text-200 text-muted-foreground">Tip: fill the frame with the plate, shoot straight on, and tilt a little to avoid glare.</p>
        <button type="button" className="mt-200 text-300 font-medium text-link underline-offset-2 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring" onClick={onSample}>
          Use sample photo
        </button>
      </div>
    </div>
  );
}

/* ---- reading --------------------------------------------------------------------------------------------------- */

function ReadingState({ photo, step, onCancel }: { photo: string; step: number; onCancel: () => void }) {
  return (
    <div className="flex h-full flex-col items-center justify-center gap-500 p-600 lg:flex-row lg:gap-800">
      <div className="npai-scan relative w-full max-w-[34rem] overflow-hidden rounded-xl bg-[#1f2328] shadow-lg">
        <img src={photo} alt="Nameplate photo being read" className="block w-full" />
      </div>
      <div className="w-full max-w-xs" role="status" aria-live="polite">
        <p className="flex items-center gap-200 text-400 font-semibold">
          <Sparkles aria-hidden="true" className="icon-size-200 text-primary" />
          Reading the nameplate
        </p>
        <ol className="mt-300 space-y-200">
          {STEPS.map((s, i) => (
            <li key={s} className={clsx('npai-step flex items-center gap-200 text-300', i > step && 'invisible', i < step ? 'text-muted-foreground' : 'text-foreground')}>
              {i < step ? <Check aria-hidden="true" className="icon-size-200 text-success-solid" /> : <span className="npai-pulse ml-[5px] mr-[3px] h-[8px] w-[8px] rounded-full bg-primary" />}
              {s}
            </li>
          ))}
        </ol>
        <button type="button" className={`${button.secondary} mt-500`} onClick={onCancel}>
          Cancel
        </button>
      </div>
    </div>
  );
}

/* ---- no plate, error ------------------------------------------------------------------------------------------- */

function NoPlateState({ photo, onRetake }: { photo: string; onRetake: () => void }) {
  return (
    <div className="flex h-full flex-col items-center justify-center gap-600 p-600 lg:flex-row">
      <div className="relative w-full max-w-[26rem] overflow-hidden rounded-xl bg-[#1f2328] opacity-80">
        <img src={photo} alt="Photo with no nameplate in it" className="block w-full" />
      </div>
      <div className="w-full max-w-sm">
        <p className="text-500 font-semibold">No nameplate in this photo</p>
        <p className="mt-200 text-300 text-muted-foreground">Take another with the whole plate in view. A good one looks like this: straight on, sharp, the plate filling most of the frame.</p>
        <figure className="mt-400 flex items-center gap-300 rounded-lg border border-border p-200">
          <img src={PLATE_IMAGES.clean} alt="Example of a good nameplate photo" className="w-[8.5rem] rounded-md" />
          <figcaption className="text-200 text-muted-foreground">Example of a good photo</figcaption>
        </figure>
        <button type="button" className={`${button.primary} mt-500`} onClick={onRetake}>
          <Camera aria-hidden="true" className="icon-size-200" />
          Retake
        </button>
      </div>
    </div>
  );
}

function ErrorState({ onRetry }: { onRetry: () => void }) {
  return (
    <div className="flex h-full items-center justify-center p-600">
      <div role="alert" className="max-w-sm text-center">
        <span className="mx-auto flex h-[56px] w-[56px] items-center justify-center rounded-full bg-danger-bg text-danger-text">
          <CircleAlert aria-hidden="true" className="icon-size-400" />
        </span>
        <p className="mt-400 text-500 font-semibold">Couldn&apos;t read the photo</p>
        <p className="mt-100 text-300 text-muted-foreground">The reader did not answer. Your photo is kept; try again.</p>
        <button type="button" className={`${button.primary} mt-500`} onClick={onRetry}>
          <RotateCcw aria-hidden="true" className="icon-size-200" />
          Retry
        </button>
      </div>
    </div>
  );
}

/* ---- result ---------------------------------------------------------------------------------------------------- */

function ResultState({
  heater,
  scenario,
  photo,
  view,
  onRetake,
  onApply,
  onClose,
}: {
  heater: SampleHeater;
  scenario: 'clean' | 'glare';
  photo: string;
  view: Applied | null;
  onRetake: () => void;
  onApply: (s: Suggestion[], a: Applied) => void;
  onClose: () => void;
}) {
  const rows = view?.rows ?? readPlate(scenario, heater);
  const [used, setUsed] = useState<Record<string, boolean>>(() =>
    Object.fromEntries(rows.map((r) => [r.field.key, view ? r.field.key in view.used : r.verdict !== 'unreadable']))
  );
  const [typed, setTyped] = useState<Record<string, string>>(() => (view ? Object.fromEntries(rows.filter((r) => r.verdict === 'unreadable').map((r) => [r.field.key, view.used[r.field.key] ?? ''])) : {}));
  const [hot, setHot] = useState<number | null>(null);
  const [zoom, setZoom] = useState(1);
  const [boxes, setBoxes] = useState(true);
  const readOnly = view !== null;

  const counts = { match: 0, differs: 0, unreadable: 0 };
  for (const r of rows) counts[r.verdict] += 1;
  const ticked = rows.filter((r) => used[r.field.key] && (r.verdict !== 'unreadable' || (typed[r.field.key] ?? '').trim()));
  const missing = notOnPlate(rows);

  const apply = () => {
    const suggestions: Suggestion[] = ticked.map((r) => {
      const value = r.verdict === 'unreadable' ? (typed[r.field.key] ?? '').trim() : r.read;
      const matches = r.verdict === 'match' || (r.verdict === 'unreadable' && (r.sap ?? '').trim().toLowerCase() === value.toLowerCase());
      return { key: r.field.key, status: matches ? 'CORRECT' : 'CORRECTION', value: matches ? '' : value, confidence: r.confidence };
    });
    const usedValues = Object.fromEntries(ticked.map((r) => [r.field.key, r.verdict === 'unreadable' ? (typed[r.field.key] ?? '').trim() : r.read]));
    onApply(suggestions, { at: Date.now(), scenario, rows, used: usedValues, count: suggestions.length });
  };

  return (
    <div className="flex h-full flex-col">
      {scenario === 'glare' ? (
        <div role="status" className="flex items-center gap-200 border-b border-warning-border bg-warning px-500 py-200 text-300 text-warning-foreground">
          <SunMedium aria-hidden="true" className="icon-size-200 shrink-0" />
          Glare on the photo: some values could not be read with confidence. Check them by eye, or retake at a slight angle.
        </div>
      ) : null}

      <div className="grid min-h-0 flex-1 grid-rows-[minmax(14rem,auto)_minmax(0,1fr)] overflow-y-auto lg:grid-cols-[55fr_45fr] lg:grid-rows-1 lg:overflow-hidden">
        {/* Left: the photo with its boxes */}
        <section aria-label="Photo with what was read" className="flex min-h-0 flex-col gap-300 border-b border-border p-400 lg:border-b-0 lg:border-r">
          <div className="flex flex-wrap items-center gap-200">
            <div className="inline-flex items-center overflow-hidden rounded-md border border-border">
              <button type="button" aria-label="Zoom out" disabled={zoom <= 1} onClick={() => setZoom((z) => Math.max(1, +(z - 0.25).toFixed(2)))} className="inline-flex h-[30px] w-[30px] items-center justify-center hover:bg-hover-overlay disabled:opacity-40">
                <Minus aria-hidden="true" className="icon-size-100" />
              </button>
              <span className="w-[3.25rem] text-center text-200 tabular-nums">{Math.round(zoom * 100)}%</span>
              <button type="button" aria-label="Zoom in" disabled={zoom >= 2.5} onClick={() => setZoom((z) => Math.min(2.5, +(z + 0.25).toFixed(2)))} className="inline-flex h-[30px] w-[30px] items-center justify-center hover:bg-hover-overlay disabled:opacity-40">
                <Plus aria-hidden="true" className="icon-size-100" />
              </button>
            </div>
            <button type="button" className={button.small} aria-pressed={boxes} onClick={() => setBoxes(!boxes)}>
              {boxes ? <Eye aria-hidden="true" className="icon-size-100" /> : <EyeOff aria-hidden="true" className="icon-size-100" />}
              Boxes {boxes ? 'on' : 'off'}
            </button>
            {!readOnly ? (
              <button type="button" className={`${button.small} ml-auto`} onClick={onRetake}>
                <RotateCcw aria-hidden="true" className="icon-size-100" />
                Retake
              </button>
            ) : null}
          </div>

          <div className="min-h-0 flex-1 overflow-auto rounded-xl bg-[#1f2328]">
            <div className="relative" style={{ width: `${zoom * 100}%` }}>
              <img src={photo} alt="Nameplate photo" className="block w-full select-none" draggable={false} />
              {boxes
                ? rows.map((r, i) => {
                    const look = LOOK[r.verdict];
                    const on = hot === i;
                    return (
                      <button
                        key={r.field.key}
                        type="button"
                        aria-label={`${r.n}. ${r.field.label}: ${r.verdict === 'unreadable' ? "can't read" : r.read}, ${r.confidence}% confidence, ${look.label}`}
                        onMouseEnter={() => setHot(i)}
                        onMouseLeave={() => setHot(null)}
                        onFocus={() => setHot(i)}
                        onBlur={() => setHot(null)}
                        onClick={() => document.getElementById(`npai-row-${r.field.key}`)?.scrollIntoView?.({ block: 'nearest', behavior: 'smooth' })}
                        className={clsx(
                          'npai-box absolute rounded-[4px] outline-none',
                          look.box,
                          on && 'npai-box-on',
                          hot !== null && !on && 'opacity-45'
                        )}
                        style={{ left: `${r.box.x}%`, top: `${r.box.y}%`, width: `${r.box.w}%`, height: `${r.box.h}%` }}
                      >
                        <span aria-hidden="true" className={clsx('absolute -left-[11px] -top-[11px] flex h-[20px] w-[20px] items-center justify-center rounded-full text-[11px] font-bold text-white shadow-sm ring-2 ring-white', look.badge)}>
                          {r.n}
                        </span>
                        <span aria-hidden="true" className="absolute -right-[2px] top-full mt-[3px] whitespace-nowrap rounded-[4px] bg-[rgb(15_23_42/0.82)] px-[5px] py-[1px] text-[10.5px] font-semibold leading-[15px] text-white tabular-nums">
                          {r.confidence}%
                        </span>
                      </button>
                    );
                  })
                : null}
            </div>
          </div>

          <ul className="flex flex-wrap gap-x-400 gap-y-100 text-200 text-muted-foreground" aria-label="Legend">
            {(['match', 'differs', 'unreadable'] as const).map((v) => (
              <li key={v} className="inline-flex items-center gap-100">
                <span aria-hidden="true" className={clsx('h-[12px] w-[18px] rounded-[3px]', LOOK[v].box)} />
                {LOOK[v].label}
              </li>
            ))}
          </ul>
        </section>

        {/* Right: what was read, against SAP */}
        <section aria-label="Values read" className="flex min-h-0 flex-col p-400">
          <p className="text-300">
            <span className="font-semibold">{rows.length} values found</span>
            <span className="text-muted-foreground"> · </span>
            <span className="text-success-foreground">{counts.match} match SAP</span>
            <span className="text-muted-foreground"> · </span>
            <span className="text-warning-foreground">{counts.differs} differs</span>
            <span className="text-muted-foreground"> · </span>
            <span className="text-danger-text">{counts.unreadable} can&apos;t be read</span>
          </p>

          <div className="mt-300 min-h-0 flex-1 overflow-auto rounded-lg border border-border">
            <table className="w-full border-collapse text-300">
              <thead className="sticky top-0 bg-muted text-left text-200 text-muted-foreground">
                <tr>
                  <th className="w-[2.25rem] px-200 py-200 font-medium">#</th>
                  <th className="px-200 py-200 font-medium">Field</th>
                  <th className="px-200 py-200 font-medium">SAP value</th>
                  <th className="px-200 py-200 font-medium">Read value</th>
                  <th className="w-[6.5rem] px-200 py-200 font-medium">Confidence</th>
                  <th className="w-[3rem] px-200 py-200 text-center font-medium">Use</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r, i) => {
                  const look = LOOK[r.verdict];
                  const on = hot === i;
                  return (
                    <tr
                      key={r.field.key}
                      id={`npai-row-${r.field.key}`}
                      onMouseEnter={() => setHot(i)}
                      onMouseLeave={() => setHot(null)}
                      className={clsx(
                        'border-t border-border transition-colors duration-150',
                        r.verdict === 'differs' && 'bg-warning/60',
                        r.verdict === 'unreadable' && 'bg-danger-bg/40',
                        on && 'npai-row-on'
                      )}
                    >
                      <td className="px-200 py-200">
                        <span className={clsx('flex h-[20px] w-[20px] items-center justify-center rounded-full text-[11px] font-bold text-white', look.badge)}>{r.n}</span>
                      </td>
                      <td className="px-200 py-200 font-medium">
                        {r.field.label}
                        {r.field.unit ? <span className="font-normal text-muted-foreground"> ({r.field.unit})</span> : null}
                      </td>
                      <td className={clsx('px-200 py-200', r.verdict === 'differs' && 'text-muted-foreground line-through decoration-[1.5px]')}>{r.sap ?? <span className="text-muted-foreground">Blank</span>}</td>
                      <td className="px-200 py-200">
                        {r.verdict === 'unreadable' ? (
                          <div className="space-y-100">
                            <span className="text-200 font-medium text-danger-text">Can&apos;t read</span>
                            <input
                              aria-label={`Type the ${r.field.label} you see on the plate`}
                              placeholder="Type what you see"
                              disabled={readOnly}
                              value={typed[r.field.key] ?? ''}
                              onFocus={() => setHot(i)}
                              onChange={(e) => {
                                setTyped({ ...typed, [r.field.key]: e.target.value });
                                setUsed({ ...used, [r.field.key]: e.target.value.trim() !== '' });
                              }}
                              className="block h-[30px] w-full min-w-[6rem] rounded-md border border-border bg-card px-200 text-200 focus-visible:border-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-focus-ring"
                            />
                          </div>
                        ) : (
                          <span className={clsx(r.verdict === 'differs' ? 'font-bold' : 'font-medium')}>{r.read}</span>
                        )}
                      </td>
                      <td className="px-200 py-200">
                        <div className="flex items-center gap-200">
                          <span className="h-[6px] flex-1 overflow-hidden rounded-full bg-muted" aria-hidden="true">
                            <span className={clsx('block h-full rounded-full', look.bar)} style={{ width: `${r.confidence}%` }} />
                          </span>
                          <span className="w-[2.5rem] text-right text-200 tabular-nums">{r.confidence}%</span>
                        </div>
                      </td>
                      <td className="px-200 py-200 text-center">
                        <input
                          type="checkbox"
                          aria-label={`Use ${r.field.label}`}
                          className="icon-size-200 accent-primary"
                          checked={!!used[r.field.key]}
                          disabled={readOnly || (r.verdict === 'unreadable' && !(typed[r.field.key] ?? '').trim())}
                          onFocus={() => setHot(i)}
                          onChange={(e) => setUsed({ ...used, [r.field.key]: e.target.checked })}
                        />
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          {missing.length ? (
            <p className="mt-300 text-200 text-muted-foreground">
              Not on this plate: {missing.slice(0, 4).join(', ')}
              {missing.length > 4 ? ', …' : ''}
            </p>
          ) : null}
        </section>
      </div>

      {/* Footer */}
      <footer className="flex flex-wrap items-center gap-300 border-t border-border px-500 py-300">
        <p className="text-300 text-muted-foreground">{readOnly ? `Applied ${view.count} ${view.count === 1 ? 'suggestion' : 'suggestions'} from this read.` : 'Nothing changes until you apply.'}</p>
        <div className="ml-auto flex gap-200">
          {readOnly ? (
            <button type="button" className={button.primary} onClick={onClose}>
              Close
            </button>
          ) : (
            <>
              <button type="button" className={button.secondary} onClick={onClose}>
                Cancel
              </button>
              <button type="button" className={button.primary} disabled={ticked.length === 0} onClick={apply}>
                <Check aria-hidden="true" className="icon-size-200" />
                Apply {ticked.length} {ticked.length === 1 ? 'suggestion' : 'suggestions'}
              </button>
            </>
          )}
        </div>
      </footer>
    </div>
  );
}

