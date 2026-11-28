import { useState } from 'react';

import { ErrorState, LoadingState } from '@/components/states';
import { badge } from '@/components/ui';
import { formatUtc } from '@/lib/format';

import { loadVerification } from './field-api';
import { markLabel } from './field-model';
import { useKeyedLoad } from './use-keyed-load';

/**
 * DET-11, the Verification card of Equipment detail (FV-15, D-84): the share of the nine key fields that count as
 * verified, and per field its latest deciding mark from the field, with its request. The rule is the server's
 * (app.vw_verification_score): Verified Correct, or a correction whose request was accepted.
 */
export function VerificationCard({ atlasEquipmentId }: { atlasEquipmentId: number }) {
  const [attempt, setAttempt] = useState(0);
  const v = useKeyedLoad(JSON.stringify([atlasEquipmentId, attempt]), () => loadVerification(atlasEquipmentId));

  return (
    <section aria-labelledby="verification-title" className="rounded-lg border border-border bg-card">
      <header className="flex flex-wrap items-baseline gap-300 border-b border-border bg-muted px-400 py-300">
        <h2 id="verification-title" className="min-w-0 flex-1 text-400 font-semibold">
          Verification
        </h2>
        {v.status === 'ready' ? (
          <span className="text-300">
            <span className="text-500 font-semibold tabular-nums">{Math.round(v.data.verificationPct)}%</span>
            <span className="text-muted-foreground">
              {' '}
              · {v.data.keyFieldsVerified} of {v.data.keyFieldsTotal} key fields
            </span>
          </span>
        ) : null}
      </header>
      <div className="px-400 py-300">
        {v.status === 'loading' || v.status === 'idle' ? <LoadingState rows={3} label="Loading the verification" /> : null}
        {v.status === 'error' ? <ErrorState message={v.message} onRetry={() => setAttempt((n) => n + 1)} /> : null}
        {v.status === 'ready' ? (
          <>
            <div
              className="mb-300 h-200 w-full overflow-hidden rounded-md bg-muted"
              role="progressbar"
              aria-label="Key fields verified"
              aria-valuemin={0}
              aria-valuemax={100}
              aria-valuenow={Math.round(v.data.verificationPct)}
            >
              <div className="h-full bg-primary" style={{ width: `${Math.min(100, Math.max(0, v.data.verificationPct))}%` }} />
            </div>
            <p className="mb-300 text-200 text-muted-foreground">
              {v.data.visits === 0
                ? 'No field visit yet. A field counts once someone marks it Verified Correct, or a correction from the field is accepted.'
                : `${v.data.visits} field visit${v.data.visits === 1 ? '' : 's'}, the last ${formatUtc(v.data.lastVisitAtUtc)}.`}
            </p>
            <table className="w-full border-collapse text-[13px]">
              <thead>
                <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                  <th scope="col" className="px-300 py-200 font-medium">Key field</th>
                  <th scope="col" className="px-300 py-200 font-medium">Latest check</th>
                  <th scope="col" className="px-300 py-200 font-medium">When</th>
                  <th scope="col" className="px-300 py-200 font-medium">Counts</th>
                </tr>
              </thead>
              <tbody>
                {v.data.fields.map((f) => (
                  <tr key={f.fieldCode} className="border-t border-divider align-top">
                    <td className="px-300 py-200">{f.formLabel}</td>
                    <td className="px-300 py-200">
                      {f.mark ? markLabel(f.mark) : <span className="text-muted-foreground">Not checked</span>}
                      {f.requestRef ? <span className="ml-100 text-200 text-muted-foreground">({f.requestRef})</span> : null}
                    </td>
                    <td className="px-300 py-200 text-muted-foreground">{f.verifiedAtUtc ? formatUtc(f.verifiedAtUtc) : ''}</td>
                    <td className="px-300 py-200">{f.isCounted ? <span className={badge.success}>Verified</span> : <span className={badge.neutral}>No</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </>
        ) : null}
      </div>
    </section>
  );
}
