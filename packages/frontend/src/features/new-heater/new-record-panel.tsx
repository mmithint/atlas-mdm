import { Save } from 'lucide-react';
import { useMemo, useState } from 'react';
import clsx from 'clsx';

import { ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';

import { completeNewRecord, loadNewRecord, loadNewRecordForm, type NewRecordAnswer, type NewRecordListValue } from './new-heater-api';
import { changesJson, fieldProblem, optionsFor, SECTIONS, type FieldShape } from './new-heater-model';

/**
 * NEW-07 on the request page (S-3): the proposed record of a new heater request, and "Details for SAP", which a member of
 * the current stage's group (or an admin) completes before the final approval (D-119). The server says who may edit
 * (`canComplete`) and refuses the final approval while a required field is empty (50145); `onMissing` tells the
 * decision panel, so Approve is greyed out with the reason.
 */
export function NewRecordPanel({ requestId, version, onSaved, onMissing }: { requestId: number; version: string; onSaved: () => void; onMissing: (labels: string[]) => void }) {
  const state = useLoad(`new-record:${requestId}:${version}`, async () => {
    const r = await loadNewRecord(requestId);
    const lists = r.header?.canComplete ? (await loadNewRecordForm(r.header.parentAtlasFlocId, r.header.equipClass ?? '')).lists : [];
    onMissing(r.values.filter((v) => v.isMissing).map((v) => v.label));
    return { record: r, lists };
  });
  if (state.status === 'loading') return <LoadingState rows={4} label="Loading the proposed heater" />;
  if (state.status === 'error') return <ErrorState title="The proposed heater could not be loaded" message={state.message} onRetry={state.retry} />;
  if (!state.data.record.header) return null;
  return <Loaded record={state.data.record} lists={state.data.lists} requestId={requestId} onSaved={onSaved} />;
}

function Loaded({ record, lists, requestId, onSaved }: { record: NewRecordAnswer; lists: NewRecordListValue[]; requestId: number; onSaved: () => void }) {
  const header = record.header;
  const before = useMemo(() => Object.fromEntries(record.values.map((v) => [v.fieldCode, v.value ?? ''])), [record]);
  const [edit, setEdit] = useState<Record<string, string>>(before);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  if (!header) return null;
  const sap = record.values.filter((v) => v.section === 'SAP');
  const editable = header.canComplete;
  const shapes: FieldShape[] = record.values.map((v) => ({ ...v, maxLength: v.maxLength }));
  const problems = Object.fromEntries(shapes.filter((f) => f.section === 'SAP').map((f) => [f.fieldCode, fieldProblem(f, edit[f.fieldCode] ?? '')]).filter(([, p]) => p !== null));
  const changes = changesJson(before, edit, sap.map((v) => v.fieldCode));

  const save = async () => {
    if (changes === null) return;
    setBusy(true);
    setError(null);
    try {
      await completeNewRecord(requestId, changes, header.requestStatus);
      onSaved();
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <section aria-label="Proposed heater" className={clsx(card, 'flex flex-col gap-400 p-400')}>
      <div>
        <h2 className="text-400 font-semibold">Proposed heater</h2>
        <p className="text-300">
          At <span className="id-plate">{header.functionalLocation ?? '(unknown location)'}</span>
          {header.flocDescription ? <span className="text-muted-foreground"> · {header.flocDescription}</span> : null}
          {header.profitCenterName ? <span className="text-muted-foreground"> · profit centre {header.profitCenterName} (taken from the location)</span> : null}
        </p>
        <p className="text-200 text-muted-foreground">
          The four object checks show "not checked": there is no heater in the records yet. After both approvals the data engineer's build creates it
          (until it is connected, the request waits as "Approved, waiting for gold").
        </p>
      </div>

      {SECTIONS.filter((s) => s.id !== 'SAP').map((s) => {
        const rows = record.values.filter((v) => v.section === s.id && (v.value ?? '') !== '');
        if (rows.length === 0) return null;
        return (
          <div key={s.id}>
            <h3 className="text-300 font-semibold">{s.title}</h3>
            <dl className="mt-100 grid grid-cols-1 gap-x-400 gap-y-100 sm:grid-cols-2">
              {rows.map((v) => (
                <div key={v.fieldCode} className="flex gap-200 text-300">
                  <dt className="text-muted-foreground">{v.label}</dt>
                  <dd className="font-medium">{v.value}</dd>
                </div>
              ))}
            </dl>
          </div>
        );
      })}

      <div className="flex flex-col gap-200">
        <div className="flex flex-wrap items-center gap-200">
          <h3 className="text-300 font-semibold">Details for SAP</h3>
          {header.missingCount > 0 ? <span className={badge.warning}>{header.missingCount} still needed for the final approval</span> : <span className={badge.success}>complete</span>}
          {header.requiredSource === 'FALLBACK' ? (
            <span className="text-200 text-muted-foreground">Required list: the data engineer's working list, until his template map is loaded</span>
          ) : null}
        </div>
        <div className="grid grid-cols-1 gap-300 sm:grid-cols-2">
          {sap.map((v) => {
            const shape = shapes.find((f) => f.fieldCode === v.fieldCode) as FieldShape;
            const options = optionsFor(shape, lists, edit);
            const id = `nr-${v.fieldCode.replace(/[^A-Za-z0-9]/g, '-')}`;
            const value = edit[v.fieldCode] ?? '';
            return (
              <div key={v.fieldCode} className="flex flex-col gap-100">
                <label htmlFor={id} className="flex flex-wrap items-center gap-100 text-200 font-medium text-muted-foreground">
                  {v.label}
                  {v.isRequiredFinal ? <span className={value === '' ? badge.warning : badge.info}>needed for SAP</span> : null}
                </label>
                {!editable ? (
                  <span className="flex min-h-800 items-center rounded-md border border-divider bg-muted px-300 text-300">{value === '' ? '(blank)' : value}</span>
                ) : options.length > 0 ? (
                  <select id={id} className={input} value={value} onChange={(e) => setEdit({ ...edit, [v.fieldCode]: e.target.value })}>
                    <option value="">(blank)</option>
                    {value !== '' && !options.some((o) => o.code === value) ? <option value={value}>{value}</option> : null}
                    {options.map((o) => (
                      <option key={`${o.parentCode}|${o.code}`} value={o.code}>
                        {o.label === o.code ? o.code : `${o.code} · ${o.label}`}
                      </option>
                    ))}
                  </select>
                ) : (
                  <input
                    id={id}
                    className={input}
                    type={v.dataType === 'DATE' ? 'date' : 'text'}
                    maxLength={v.dataType === 'DATE' ? undefined : (v.maxLength ?? undefined)}
                    value={value}
                    onChange={(e) => setEdit({ ...edit, [v.fieldCode]: e.target.value })}
                  />
                )}
                {problems[v.fieldCode] ? <span className="text-200 text-destructive">{problems[v.fieldCode]}</span> : null}
              </div>
            );
          })}
        </div>
        {editable ? (
          <div className="flex flex-wrap items-center gap-200">
            <button type="button" className={button.primary} disabled={busy || changes === null || Object.keys(problems).length > 0} onClick={() => void save()}>
              <Save className="icon-size-300" aria-hidden />
              {busy ? 'Saving…' : 'Save details'}
            </button>
            <span className="text-200 text-muted-foreground">Each save is recorded in the history.</span>
          </div>
        ) : (
          <p className="text-200 text-muted-foreground">A member of the group deciding the current stage (or an admin) completes these details.</p>
        )}
        {error ? (
          <p role="alert" className="text-300 text-destructive">
            The details were not saved: {error}
          </p>
        ) : null}
      </div>
    </section>
  );
}
