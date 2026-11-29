import { ChevronLeft, ChevronRight, Send } from 'lucide-react';
import { useMemo, useState, type ReactNode } from 'react';
import clsx from 'clsx';

import { ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { errorText } from '@/lib/act-answer';

import { NewHeaterForm } from '../new-heater/new-heater-form';

import { ChecksSection } from './checks-section';
import {
  loadEquipmentAt,
  loadForm,
  loadFormLists,
  submitVisit,
  uploadPhoto,
  type FieldEquipment,
  type FieldForm,
  type FieldListValue,
  type FieldVisitAnswer,
} from './field-api';
import { applySample, formProblems, initialState, markCounts, marksJson, newVisitId, PRESENCE, valuesJson, type FormState, type OnSite } from './field-model';
import { LocationStep, type LocationPick } from './location-step';
import type { PendingPhoto } from './pending-photo';
import { PhotosStep } from './photos-step';
import { useKeyedLoad, type Load } from './use-keyed-load';
import { VisitSummary } from './visit-summary';

type Step = 'location' | 'photos' | 'summary';

/**
 * S-6 Field view (APP-7a; PLAN_3.0/11 section 8): the client's TrueContext heater form rebuilt, two steps with next and
 * back (B01, B14), then the Summary (B17). Every rule is on the server; this screen only collects the visit and shows
 * what the server answered.
 */
export function FieldView() {
  const [step, setStep] = useState<Step>('location');
  const [visitId, setVisitId] = useState(newVisitId);
  const [pick, setPick] = useState<LocationPick | null>(null);
  const [presence, setPresence] = useState<OnSite | null>(null);
  const [showAllEquipment, setShowAllEquipment] = useState(false);
  const [equipmentId, setEquipmentId] = useState<number | null>(null);
  const [edits, setEdits] = useState<{ key: string; state: FormState; sampleUsed: string[] } | null>(null);
  const [photos, setPhotos] = useState<PendingPhoto[]>([]);
  const [sending, setSending] = useState(false);
  const [sendError, setSendError] = useState<string | null>(null);
  const [answer, setAnswer] = useState<FieldVisitAnswer | null>(null);
  const [attempt, setAttempt] = useState(0);

  // the equipment under the Final Parent Location (FV-06)
  const equipmentKey = pick && (presence === 'YES' || presence === 'NO') ? JSON.stringify([pick.atlasFlocId, showAllEquipment, attempt]) : null;
  const equipment: Load<FieldEquipment[]> = useKeyedLoad(equipmentKey, () => (pick ? loadEquipmentAt(pick.atlasFlocId, showAllEquipment) : Promise.resolve([])));

  // the form of the chosen equipment and the correction lists (FV-07 to FV-11)
  const formKey = equipmentId !== null ? JSON.stringify([equipmentId, attempt]) : null;
  const form: Load<{ form: FieldForm; lists: FieldListValue[] }> = useKeyedLoad(formKey, async () => {
    const [f, l] = await Promise.all([loadForm(equipmentId ?? 0), loadFormLists()]);
    return { form: f, lists: l };
  });
  const fields = useMemo(() => (form.status === 'ready' ? form.data.form.fields : []), [form]);
  const lists = form.status === 'ready' ? form.data.lists : [];
  // the person's marks and values belong to this equipment; another equipment starts afresh (B13)
  const mine = edits !== null && edits.key === formKey;
  const state: FormState = mine ? edits.state : initialState(fields);
  const sampleUsed = mine ? edits.sampleUsed : [];
  const setState = (next: FormState | ((s: FormState) => FormState)) =>
    setEdits({ key: formKey ?? '', state: typeof next === 'function' ? next(state) : next, sampleUsed });
  const chooseEquipment = (id: number | null) => {
    setEquipmentId(id);
    setEdits(null);
  };

  const problems = useMemo(() => formProblems(fields, state), [fields, state]);
  const counts = markCounts(state);
  const formEquipment = form.status === 'ready' ? form.data.form.equipment : null;
  const ready = formEquipment !== null;
  const canSubmit = formEquipment?.canSubmit ?? false;
  const onSite = presence === 'YES';
  const recordOnly = presence === 'NO';

  const canNext = pick !== null && equipmentId !== null && ready && (recordOnly || Object.keys(problems).length === 0);

  const startOver = () => {
    setStep('location');
    setVisitId(newVisitId());
    setPick(null);
    setPresence(null);
    chooseEquipment(null);
    setPhotos([]);
    setAnswer(null);
    setSendError(null);
  };

  const uploadAll = async (id: string, list: PendingPhoto[]) => {
    let next = [...list];
    for (const p of list) {
      if (p.status === 'done') continue;
      next = next.map((x) => (x.key === p.key ? { ...x, status: 'uploading', error: null } : x));
      setPhotos(next);
      try {
        const r = await uploadPhoto({
          submissionId: id,
          photoSlot: p.slot,
          fileName: p.fileName,
          contentType: p.shrunk.contentType,
          dataBase64: p.shrunk.dataBase64,
          capturedAtUtc: p.capturedAtUtc,
        });
        next = next.map((x) => (x.key === p.key ? { ...x, status: 'done', fileId: r.fileId } : x));
      } catch (e) {
        next = next.map((x) => (x.key === p.key ? { ...x, status: 'failed', error: errorText(e) } : x));
      }
      setPhotos(next);
    }
  };

  const send = async () => {
    if (!pick || equipmentId === null || presence === null || presence === 'NEW') return;
    setSending(true);
    setSendError(null);
    try {
      const a = await submitVisit({
        submissionId: visitId,
        atlasEquipmentId: equipmentId,
        onSite: presence,
        searchMode: pick.mode,
        businessUnit: pick.businessUnit,
        subAsset: pick.subAsset,
        facility: pick.mode.endsWith('FACILITY') ? pick.placeCode : '',
        well: pick.mode.endsWith('WELL') ? pick.placeCode : '',
        finalParentAtlasFlocId: pick.atlasFlocId,
        latitude: pick.latitude === null ? '' : String(pick.latitude),
        longitude: pick.longitude === null ? '' : String(pick.longitude),
        deviceEntryUtc: new Date().toISOString(),
        marksJson: onSite ? marksJson(fields, state) : '[]',
        valuesJson: onSite ? valuesJson(fields, state) : '[]',
      });
      setAnswer(a);
      setStep('summary');
      // photos follow the visit one by one (D-110); a failed one is retried from the Summary
      if (photos.length > 0) await uploadAll(visitId, photos);
    } catch (e) {
      setSendError(errorText(e));
    } finally {
      setSending(false);
    }
  };

  if (step === 'summary' && answer) {
    return (
      <Page>
        <VisitSummary answer={answer} photos={photos} onRetryPhotos={() => void uploadAll(visitId, photos)} onNewVisit={startOver} />
      </Page>
    );
  }

  return (
    <Page>
      <ol className="flex gap-200 text-200" aria-label="Steps">
        {(['location', 'photos'] as const).map((s, i) => (
          <li key={s} className={clsx(step === s ? badge.info : badge.neutral)} aria-current={step === s ? 'step' : undefined}>
            {i + 1}. {s === 'location' ? 'Location Verification' : 'Picture Collection'}
          </li>
        ))}
      </ol>

      {step === 'location' ? (
        <div className="flex flex-col gap-500">
          <section className={clsx(card, 'p-400')}>
            <h2 className="mb-300 text-400 font-semibold">Location and Equipment Selection</h2>
            <LocationStep
              pick={pick}
              onPick={(p) => {
                setPick(p);
                setPresence(null);
                chooseEquipment(null);
              }}
            />
          </section>

          {pick ? (
            <section className={clsx(card, 'flex flex-col gap-300 p-400')}>
              <fieldset className="flex flex-col gap-200">
                <legend className="mb-100 text-300 font-semibold">Select an Option</legend>
                {PRESENCE.map((o) => (
                  <label key={o.value} className="flex items-start gap-200 text-300">
                    <input type="radio" name="fv-presence" className="mt-100" checked={presence === o.value} onChange={() => {
                        setPresence(o.value);
                        chooseEquipment(null);
                      }} />
                    {o.label}
                  </label>
                ))}
              </fieldset>


              {presence === 'YES' || presence === 'NO' ? (
                <div className="flex flex-col gap-200">
                  <label htmlFor="fv-equipment" className="text-200 font-medium text-muted-foreground">
                    Select Existing Equipment
                  </label>
                  <label className="flex items-center gap-200 text-200 text-muted-foreground">
                    <input type="checkbox" checked={showAllEquipment} onChange={(e) => {
                        setShowAllEquipment(e.target.checked);
                        chooseEquipment(null);
                      }} />
                    Show all equipment here (not only heaters)
                  </label>
                  {equipment.status === 'loading' ? <LoadingState rows={1} /> : null}
                  {equipment.status === 'error' ? <ErrorState message={equipment.message} onRetry={() => setAttempt((n) => n + 1)} /> : null}
                  {equipment.status === 'ready' ? (
                    equipment.data.length === 0 ? (
                      <p className="text-300 text-muted-foreground">No heater is recorded at or below this location. Try "Show all equipment here".</p>
                    ) : (
                      <select id="fv-equipment" className={input} value={equipmentId ?? ''} onChange={(e) => chooseEquipment(e.target.value === '' ? null : Number(e.target.value))}>
                        <option value="">Choose…</option>
                        {equipment.data.map((e) => (
                          <option key={e.atlasEquipmentId} value={e.atlasEquipmentId}>
                            {[e.equipmentTagNumber, e.equipmentNumber, e.equipmentDescription, e.primaryEquipClass].filter(Boolean).join(' · ')}
                            {e.verificationPct !== null ? ` · ${Math.round(e.verificationPct)}% verified` : ''}
                          </option>
                        ))}
                      </select>
                    )
                  ) : null}
                </div>
              ) : null}
            </section>
          ) : null}

          {/* FV-05, NEW-01 (APP-7b): not found in the search -> the new heater request, parent locked to the picked location */}
          {pick && presence === 'NEW' ? (
            <NewHeaterForm
              key={`${pick.atlasFlocId}`}
              lockedParent={{ atlasFlocId: pick.atlasFlocId, functionalLocation: pick.placeCode, description: pick.placeLabel === pick.placeCode ? null : pick.placeLabel }}
              facts={{
                searchMode: pick.mode,
                businessUnit: pick.businessUnit,
                subAsset: pick.subAsset,
                facility: pick.mode.endsWith('FACILITY') ? pick.placeCode : '',
                well: pick.mode.endsWith('WELL') ? pick.placeCode : '',
                latitude: pick.latitude === null ? '' : String(pick.latitude),
                longitude: pick.longitude === null ? '' : String(pick.longitude),
              }}
              onStartOver={startOver}
            />
          ) : null}

          {equipmentId !== null && form.status === 'loading' ? <LoadingState rows={6} /> : null}
          {form.status === 'error' ? <ErrorState message={form.message} onRetry={() => setAttempt((n) => n + 1)} /> : null}
          {formEquipment ? (
            <>
              <section className={clsx(card, 'grid grid-cols-1 gap-300 p-400 sm:grid-cols-2')} aria-label="Equipment identity">
                <Locked label="Equipment Number" value={formEquipment.equipmentNumber} />
                <Locked label="Equipment Functional Location" value={formEquipment.functionalLocation} />
              </section>
              {!canSubmit ? (
                <p role="alert" className="rounded-md border border-warning-border bg-warning px-300 py-200 text-300 text-warning-foreground">
                  {formEquipment.blockedReason ?? 'You may not send this visit.'}
                </p>
              ) : null}
              {recordOnly ? (
                <p className="rounded-md border border-info-border bg-info px-300 py-200 text-300 text-info-foreground">
                  The visit records that this equipment is not on site. No checks, values or requests are sent.
                </p>
              ) : (
                <>
                  <p className="text-200 text-muted-foreground" aria-live="polite">
                    {counts.VERIFIED_CORRECT} verified · {counts.CORRECTION_REQUIRED} to correct · {counts.DID_NOT_VERIFY} not verified
                  </p>
                  <ChecksSection fields={fields} lists={lists} state={state} problems={problems} onChange={setState} />
                </>
              )}
            </>
          ) : null}

          {presence !== 'NEW' ? (
          <div className="flex justify-end">
            <button type="button" className={button.primary} disabled={!canNext || !canSubmit} onClick={() => setStep('photos')}>
              Next
              <ChevronRight className="icon-size-300" aria-hidden />
            </button>
          </div>
          ) : null}
        </div>
      ) : (
        <div className="flex flex-col gap-400">
          <PhotosStep
            photos={photos}
            onChange={setPhotos}
            sampleUsed={sampleUsed}
            onUseSample={(code, value) => {
              setEdits({ key: formKey ?? '', state: applySample(fields, state, code, value), sampleUsed: [...sampleUsed, code] });
            }}
          />
          {sendError ? (
            <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
              {sendError}
            </p>
          ) : null}
          <div className="flex flex-wrap justify-between gap-200">
            <button type="button" className={button.secondary} onClick={() => setStep('location')} disabled={sending}>
              <ChevronLeft className="icon-size-300" aria-hidden />
              Back
            </button>
            <button type="button" className={button.primary} onClick={() => void send()} disabled={sending || !canSubmit}>
              <Send className="icon-size-300" aria-hidden />
              {sending ? 'Sending…' : 'Send'}
            </button>
          </div>
        </div>
      )}
    </Page>
  );
}

function Page({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-400 p-400">
      <header>
        <h1 className="text-600 font-semibold">ORCM Heater Verification Form</h1>
        <p className="text-300 text-muted-foreground">Find the heater on site, check its values, add photos, and send.</p>
      </header>
      {children}
    </div>
  );
}

function Locked({ label, value }: { label: string; value: string | null }) {
  return (
    <div className="flex flex-col gap-100">
      <span className="text-200 font-medium text-muted-foreground">{label}</span>
      <span className="flex min-h-800 items-center rounded-md border border-divider bg-muted px-300 text-300">{value ?? '(blank)'}</span>
    </div>
  );
}
