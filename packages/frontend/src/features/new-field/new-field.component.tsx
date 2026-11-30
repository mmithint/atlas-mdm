import { ArrowLeft, CircleCheck, Send } from 'lucide-react';
import { useEffect, useMemo, useState } from 'react';
import clsx from 'clsx';

import { hrefFor } from '@/app/router';
import { ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';

import { useKeyedLoad } from '../field/use-keyed-load';
import { checkName, loadClassList, loadNewField, submitNewField, type NewFieldMatch, type SubmitNewFieldAnswer } from './new-field-api';
import {
  CLASS_MAX,
  DATA_TYPE_LABEL,
  draftFromRequest,
  draftProblems,
  EMPTY_DRAFT,
  INPUT_LABEL,
  matchLine,
  NAME_MAX,
  nameProblem,
  normalName,
  OBJECT_LABEL,
  REQUIREMENT_LABEL,
  SOURCE_LABEL,
  toSubmitInput,
  type Draft,
} from './new-field-model';

/**
 * S-8 New field request (`#/new-field`, from the button on Equipment search; NFR-01 to NFR-03). A person asks for a field
 * (characteristic) SAP does not have yet. Admins approve it in two stages (D-81, D-126); at the end it is "sent to SAP
 * governance", and nothing reaches gold. With `?request=<id>` it opens a returned request to correct and send again (D-125).
 */
export function NewFieldPage({ resendText }: { resendText: string | null }) {
  const resendId = resendText !== null && /^\d+$/.test(resendText) ? Number(resendText) : null;
  const state = useLoad(`new-field:${resendId ?? 0}`, () => (resendId !== null ? loadNewField(resendId) : Promise.resolve(null)));

  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-400 p-400">
      <nav aria-label="Breadcrumb">
        <a className="inline-flex items-center gap-100 text-300 font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/equipment')}>
          <ArrowLeft aria-hidden="true" className="icon-size-200" />
          Equipment search
        </a>
      </nav>
      <header>
        <h1 className="text-600 font-semibold">{resendId !== null ? 'Correct and send again' : 'New field request'}</h1>
        <p className="text-300 text-muted-foreground">
          Ask for a field (characteristic) that SAP does not have yet. Admins approve it in two stages; it is then sent to SAP governance. Nothing changes in the
          records.
        </p>
      </header>
      {resendId === null ? <NewFieldForm initial={EMPTY_DRAFT} requestId={null} /> : null}
      {resendId !== null && state.status === 'loading' ? <LoadingState rows={6} label="Loading the request" /> : null}
      {resendId !== null && state.status === 'error' ? <ErrorState message={state.message} onRetry={state.retry} /> : null}
      {resendId !== null && state.status === 'ready' ? (
        state.data?.header ? (
          state.data.header.canResend ? (
            <NewFieldForm initial={draftFromRequest(state.data.header, state.data.classes, state.data.values)} requestId={resendId} />
          ) : (
            <p className="text-300 text-muted-foreground">
              Request {state.data.header.requestRef} is not returned to you for correction, so it cannot be sent again from here.{' '}
              <a className="font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${resendId}`)}>
                Open the request
              </a>
            </p>
          )
        ) : (
          <p className="text-300 text-muted-foreground">There is no new field request with that number.</p>
        )
      ) : null}
    </div>
  );
}

/** The typed name, settled for a moment, so the "already exists?" check runs once typing pauses. */
function useSettled(value: string, ms: number): string {
  const [settled, setSettled] = useState(value);
  useEffect(() => {
    const t = setTimeout(() => setSettled(value), ms);
    return () => clearTimeout(t);
  }, [value, ms]);
  return settled;
}

export function NewFieldForm({ initial, requestId }: { initial: Draft; requestId: number | null }) {
  const [d, setD] = useState<Draft>(initial);
  const [classFilter, setClassFilter] = useState('');
  const [touched, setTouched] = useState(false);
  const [sending, setSending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<SubmitNewFieldAnswer | null>(null);
  const set = <K extends keyof Draft>(k: K, v: Draft[K]) => setD((x) => ({ ...x, [k]: v }));

  const classes = useKeyedLoad(`classes:${d.objectType}`, () => loadClassList(d.objectType));
  const settledName = useSettled(normalName(d.name), 400);
  const nameOk = settledName.length >= 2 && nameProblem(settledName) === null;
  const matches = useKeyedLoad(nameOk ? `name:${settledName}:${requestId ?? 0}` : null, () => checkName(settledName, requestId));
  const matchRows: NewFieldMatch[] = matches.status === 'ready' && settledName === normalName(d.name) ? matches.data : [];
  const problems = draftProblems(d, matchRows);
  const canSend = Object.keys(problems).length === 0 && !sending && matches.status !== 'loading';

  const shownClasses = useMemo(() => {
    if (classes.status !== 'ready') return [];
    const f = classFilter.trim().toUpperCase();
    return classes.data.filter((c) => f === '' || c.classCode.includes(f) || (c.classDescription ?? '').toUpperCase().includes(f));
  }, [classes, classFilter]);

  const toggleClass = (code: string) => set('classes', d.classes.includes(code) ? d.classes.filter((c) => c !== code) : [...d.classes, code]);

  const send = async () => {
    setTouched(true);
    if (Object.keys(problems).length > 0) return;
    setSending(true);
    setError(null);
    try {
      setDone(await submitNewField(toSubmitInput(d, requestId)));
    } catch (e) {
      setError(errorText(e));
    } finally {
      setSending(false);
    }
  };

  if (done) {
    return (
      <section className={clsx(card, 'flex flex-col gap-300 p-400')} aria-label="Request sent">
        <p className="flex items-center gap-200 text-400 font-semibold">
          <CircleCheck aria-hidden="true" className="icon-size-300 text-success-foreground" />
          {done.outcome === 'RESUBMITTED' ? 'Sent again' : 'Request sent'}: {done.requestRef}
        </p>
        <p className="text-300 text-muted-foreground">It now waits for an admin's approval. You are told when it is decided.</p>
        <p>
          <a className={button.secondary} href={hrefFor(`/requests/${done.requestId ?? 0}`)}>
            Open the request
          </a>
        </p>
      </section>
    );
  }

  const show = (k: string) => (touched || k === 'name' ? problems[k] : undefined);

  return (
    <div className="flex flex-col gap-400">
      <section className={clsx(card, 'flex flex-col gap-300 p-400')} aria-label="The field">
        <h2 className="text-400 font-semibold">The field</h2>
        <div role="radiogroup" aria-label="For" className="flex flex-wrap gap-200">
          {Object.entries(OBJECT_LABEL).map(([code, label]) => (
            <button
              key={code}
              type="button"
              role="radio"
              aria-checked={d.objectType === code}
              className={d.objectType === code ? button.primary : button.secondary}
              onClick={() => setD((x) => ({ ...x, objectType: code, classes: [] }))}
            >
              {label}
            </button>
          ))}
        </div>
        <Field label="Characteristic name" hint={`At most ${NAME_MAX} characters: letters, digits, underscore. Stored in upper case.`} problem={show('name')}>
          <input
            className={input}
            aria-label="Characteristic name"
            maxLength={NAME_MAX + 5}
            value={d.name}
            onChange={(e) => set('name', e.target.value)}
            aria-invalid={show('name') !== undefined}
          />
        </Field>
        <Matches state={nameOk ? matches : { status: 'idle' }} rows={matchRows} />
        <Field label="Description" problem={show('description')}>
          <textarea className={clsx(input, 'py-200')} rows={2} aria-label="Description" value={d.description} onChange={(e) => set('description', e.target.value)} />
        </Field>
        <p className="text-200 text-muted-foreground">
          Field kind: <span className={badge.neutral}>Characteristic</span>
        </p>
      </section>

      <section className={clsx(card, 'flex flex-col gap-300 p-400')} aria-label="Values">
        <h2 className="text-400 font-semibold">Values</h2>
        <div className="grid grid-cols-1 gap-300 sm:grid-cols-3">
          <Field label="Data type">
            <select className={input} aria-label="Data type" value={d.dataType} onChange={(e) => set('dataType', e.target.value)}>
              {Object.entries(DATA_TYPE_LABEL).map(([c, l]) => (
                <option key={c} value={c}>
                  {l}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Input type">
            <select className={input} aria-label="Input type" value={d.inputType} onChange={(e) => set('inputType', e.target.value)}>
              {Object.entries(INPUT_LABEL).map(([c, l]) => (
                <option key={c} value={c}>
                  {l}
                </option>
              ))}
            </select>
          </Field>
          <Field label="Requirement">
            <select className={input} aria-label="Requirement" value={d.requirement} onChange={(e) => set('requirement', e.target.value)}>
              {Object.entries(REQUIREMENT_LABEL).map(([c, l]) => (
                <option key={c} value={c}>
                  {l}
                </option>
              ))}
            </select>
          </Field>
        </div>
        {d.inputType === 'DROPDOWN' ? (
          <Field label="Allowed values" hint="One per line, at most 70 characters each." problem={show('values')}>
            <textarea className={clsx(input, 'py-200')} rows={5} aria-label="Allowed values" value={d.valuesText} onChange={(e) => set('valuesText', e.target.value)} />
          </Field>
        ) : null}
        <Field label="Unit of measure (optional)" problem={show('unit')}>
          <input className={input} aria-label="Unit of measure" value={d.unit} onChange={(e) => set('unit', e.target.value)} />
        </Field>
      </section>

      <section className={clsx(card, 'flex flex-col gap-300 p-400')} aria-label="Classes">
        <h2 className="text-400 font-semibold">Classes</h2>
        <p className="text-200 text-muted-foreground">
          The classes of {d.objectType === 'FLOC' ? 'functional locations' : 'equipment'} that should carry the field. Only classes in SAP's class list can be
          picked (each at most {CLASS_MAX} characters).
        </p>
        {d.classes.length > 0 ? (
          <p className="flex flex-wrap gap-100" aria-label="Picked classes">
            {[...d.classes].sort().map((c) => (
              <button key={c} type="button" className={button.small} onClick={() => toggleClass(c)} aria-label={`Remove ${c}`}>
                {c} ×
              </button>
            ))}
          </p>
        ) : null}
        {show('classes') ? <p className="text-200 text-destructive">{show('classes')}</p> : null}
        <input className={input} aria-label="Filter the classes" placeholder="Filter by code or description" value={classFilter} onChange={(e) => setClassFilter(e.target.value)} />
        {classes.status === 'loading' ? <LoadingState rows={2} label="Loading SAP's class list" /> : null}
        {classes.status === 'error' ? <p className="text-200 text-destructive">The class list could not be loaded: {classes.message}</p> : null}
        {classes.status === 'ready' ? (
          <ul className="flex max-h-64 flex-col divide-y divide-divider overflow-y-auto rounded-md border border-border" aria-label="SAP's class list">
            {shownClasses.slice(0, 200).map((c) => (
              <li key={c.classCode}>
                <label className="flex cursor-pointer items-center gap-200 px-300 py-100 text-300 hover:bg-hover-overlay">
                  <input type="checkbox" checked={d.classes.includes(c.classCode)} onChange={() => toggleClass(c.classCode)} />
                  <span className="id-plate">{c.classCode}</span>
                  <span className="min-w-0 flex-1 truncate text-muted-foreground">{c.classDescription ?? ''}</span>
                </label>
              </li>
            ))}
            {shownClasses.length === 0 ? <li className="px-300 py-200 text-300 text-muted-foreground">No class matches.</li> : null}
          </ul>
        ) : null}
      </section>

      <section className={clsx(card, 'flex flex-col gap-300 p-400')} aria-label="Why">
        <h2 className="text-400 font-semibold">Why</h2>
        <Field label="Justification" hint="Why the business needs the field. The approver and SAP governance read it." problem={show('justification')}>
          <textarea className={clsx(input, 'py-200')} rows={4} aria-label="Justification" value={d.justification} onChange={(e) => set('justification', e.target.value)} />
        </Field>
        <Field label="Notes (optional)" problem={show('notes')}>
          <textarea className={clsx(input, 'py-200')} rows={2} aria-label="Notes" value={d.notes} onChange={(e) => set('notes', e.target.value)} />
        </Field>
        <Field label="Sample data (optional)" problem={show('sampleData')}>
          <input className={input} aria-label="Sample data" value={d.sampleData} onChange={(e) => set('sampleData', e.target.value)} />
        </Field>
      </section>

      {error ? (
        <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
          {error}
        </p>
      ) : null}
      <div className="flex justify-end">
        <button type="button" className={button.primary} disabled={!canSend && touched} onClick={() => void send()}>
          <Send className="icon-size-300" aria-hidden />
          {sending ? 'Sending…' : requestId !== null ? 'Send again' : 'Send the request'}
        </button>
      </div>
    </div>
  );
}

function Field({ label, hint, problem, children }: { label: string; hint?: string; problem?: string | undefined; children: React.ReactNode }) {
  return (
    <div className="flex flex-col gap-100">
      <span className="text-200 font-medium text-muted-foreground">{label}</span>
      {children}
      {hint && !problem ? <span className="text-200 text-muted-foreground">{hint}</span> : null}
      {problem ? <span className="text-200 text-destructive">{problem}</span> : null}
    </div>
  );
}

function Matches({ state, rows }: { state: ReturnType<typeof useKeyedLoad<NewFieldMatch[]>>; rows: NewFieldMatch[] }) {
  if (state.status === 'idle') return null;
  if (state.status === 'loading') return <p className="text-200 text-muted-foreground">Checking whether it already exists…</p>;
  if (state.status === 'error') return <p className="text-200 text-muted-foreground">Could not check whether it already exists: {state.message}</p>;
  if (rows.length === 0) return <p className="text-200 text-muted-foreground">Not found in SAP, among the ATLAS attributes or in other requests.</p>;
  return (
    <div className="flex flex-col gap-200 rounded-md border border-info-border bg-info px-300 py-300 text-info-foreground" aria-label="Does it already exist?">
      <p className="text-300 font-semibold">Does it already exist?</p>
      <ul className="flex flex-col gap-100">
        {rows.map((m, i) => (
          <li key={`${m.source}-${m.name}-${m.requestId ?? i}`} className="flex flex-wrap items-center gap-200 text-300">
            <span className={m.isBlocking ? badge.danger : badge.neutral}>{SOURCE_LABEL[m.source] ?? m.source}</span>
            <span className="text-200">{m.matchKind === 'EXACT' ? 'same name' : 'similar'}</span>
            <span className="min-w-0 flex-1">{matchLine(m)}</span>
            {m.source === 'REQUEST' && m.requestId !== null ? (
              <a className="text-300 font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${m.requestId}`)}>
                Open it
              </a>
            ) : null}
          </li>
        ))}
      </ul>
    </div>
  );
}
