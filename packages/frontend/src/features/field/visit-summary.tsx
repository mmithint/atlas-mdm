import { CheckCircle2, RotateCcw } from 'lucide-react';
import clsx from 'clsx';

import { badge, button, card } from '@/components/ui';
import { formatUtc } from '@/lib/format';

import type { FieldVisitAnswer } from './field-api';
import { markLabel, outcomeText, PHOTO_SLOTS } from './field-model';
import type { PendingPhoto } from './pending-photo';

const MARK_BADGE: Record<string, string> = {
  VERIFIED_CORRECT: badge.success,
  CORRECTION_REQUIRED: badge.danger,
  DID_NOT_VERIFY: badge.warning,
  VALUE_ENTERED: badge.info,
};

const slotLabel = (slot: string) => PHOTO_SLOTS.find((s) => s.slot === slot)?.label ?? slot;

/** The read-only Summary of a sent visit (FV-14, B17), with the photos' upload state and a retry (D-110). */
export function VisitSummary({
  answer,
  photos,
  onRetryPhotos,
  onNewVisit,
}: {
  answer: FieldVisitAnswer;
  photos: readonly PendingPhoto[];
  onRetryPhotos: () => void;
  onNewVisit: () => void;
}) {
  const v = answer.visit;
  const failed = photos.filter((p) => p.status === 'failed').length;
  const uploading = photos.some((p) => p.status === 'uploading' || p.status === 'ready');
  return (
    <div className="flex flex-col gap-400">
      <section className={clsx(card, 'flex flex-col gap-200 p-400')} aria-live="polite">
        <div className="flex items-center gap-200">
          <CheckCircle2 className="icon-size-400 text-success-foreground" aria-hidden />
          <h2 className="text-500 font-semibold">Visit sent</h2>
        </div>
        {v ? (
          <dl className="grid grid-cols-1 gap-x-400 gap-y-100 text-300 sm:grid-cols-2">
            <Item label="Equipment" value={[v.equipmentTagNumber, v.equipmentNumber, v.equipmentDescription].filter(Boolean).join(' · ')} />
            <Item label="Final Parent Location" value={v.finalParentLocation} />
            <Item label="On site" value={v.onSite === 'YES' ? 'Exists on site' : 'Does not exist on site'} />
            <Item label="Sent" value={v.submittedAtUtc ? formatUtc(v.submittedAtUtc) : ''} />
            <Item label="Checks" value={`${v.markedVerified} verified, ${v.markedCorrection} to correct, ${v.markedNotVerified} not verified`} />
            <Item label="Requests" value={`${v.requestsCreated} created, ${v.requestsLinked} linked to an open one`} />
          </dl>
        ) : null}
      </section>

      {answer.rows.length > 0 ? (
        <section className={clsx(card, 'overflow-hidden')} aria-label="What was sent">
          <table className="w-full border-collapse text-[13px]">
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-300 py-200 font-medium">Field</th>
                <th scope="col" className="px-300 py-200 font-medium">Mark</th>
                <th scope="col" className="px-300 py-200 font-medium">Value</th>
                <th scope="col" className="px-300 py-200 font-medium">Request</th>
              </tr>
            </thead>
            <tbody>
              {answer.rows.map((r) => (
                <tr key={r.fieldCode} className="border-t border-divider align-top">
                  <td className="px-300 py-200">{r.formLabel ?? r.fieldCode}</td>
                  <td className="px-300 py-200">
                    <span className={MARK_BADGE[r.mark] ?? badge.neutral}>{markLabel(r.mark)}</span>
                  </td>
                  <td className="px-300 py-200">
                    {r.observedValue ? (
                      <>
                        <span className="text-muted-foreground line-through">{r.valueShown ?? '(blank)'}</span> → <span className="font-medium">{r.observedValue}</span>
                      </>
                    ) : (
                      <span>{r.valueShown ?? ''}</span>
                    )}
                  </td>
                  <td className="px-300 py-200">
                    {r.requestId && r.requestRef ? (
                      <a className="id-plate" href={`#/requests/${r.requestId}`}>
                        {r.requestRef}
                      </a>
                    ) : null}
                    {r.requestOutcome ? <span className="ml-100 text-200 text-muted-foreground">{outcomeText(r.requestOutcome)}</span> : null}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </section>
      ) : null}

      {photos.length > 0 ? (
        <section className={clsx(card, 'flex flex-col gap-200 p-400')} aria-label="Photos">
          <h3 className="text-300 font-semibold">Photos</h3>
          <ul className="flex flex-col gap-100 text-300">
            {photos.map((p) => (
              <li key={p.key} className="flex flex-wrap items-center gap-200">
                <span className="min-w-0 flex-1 truncate">
                  {slotLabel(p.slot)} · {p.fileName}
                </span>
                {p.status === 'done' ? <span className={badge.success}>Saved</span> : null}
                {p.status === 'uploading' || p.status === 'ready' ? <span className={badge.info}>Sending…</span> : null}
                {p.status === 'failed' ? (
                  <span className={badge.danger} title={p.error ?? undefined}>
                    Not saved
                  </span>
                ) : null}
              </li>
            ))}
          </ul>
          {failed > 0 && !uploading ? (
            <div className="flex flex-wrap items-center gap-200">
              <p className="text-300 text-danger-text">{failed === 1 ? 'One photo was not saved.' : `${failed} photos were not saved.`} The visit itself is saved.</p>
              <button type="button" className={button.secondary} onClick={onRetryPhotos}>
                <RotateCcw className="icon-size-300" aria-hidden />
                Try again
              </button>
            </div>
          ) : null}
        </section>
      ) : null}

      <div className="flex justify-end">
        <button type="button" className={button.primary} onClick={onNewVisit} disabled={uploading}>
          New visit
        </button>
      </div>
    </div>
  );
}

function Item({ label, value }: { label: string; value: string | null }) {
  return (
    <div className="flex gap-200">
      <dt className="text-muted-foreground">{label}:</dt>
      <dd className="min-w-0 break-words">{value || '—'}</dd>
    </div>
  );
}
