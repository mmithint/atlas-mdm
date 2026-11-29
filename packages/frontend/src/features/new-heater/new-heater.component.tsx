import { ArrowLeft } from 'lucide-react';

import { hrefFor } from '@/app/router';
import { ErrorState, LoadingState } from '@/components/states';
import { useLoad } from '@/hooks/use-load';

import { loadNewRecord } from './new-heater-api';
import { NewHeaterForm } from './new-heater-form';

/**
 * S-7 New heater request, the desktop way in (`#/new-heater`, from the button on Equipment search; NEW-01). With
 * `?request=<id>` it opens a returned new heater request to correct and send again (D-118): the values come from the
 * request, and the server routes it again.
 */
export function NewHeaterPage({ resendText }: { resendText: string | null }) {
  const resendId = resendText !== null && /^\d+$/.test(resendText) ? Number(resendText) : null;
  const state = useLoad(`new-heater:${resendId ?? 0}`, () => (resendId !== null ? loadNewRecord(resendId) : Promise.resolve(null)));

  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-400 p-400">
      <nav aria-label="Breadcrumb">
        <a className="inline-flex items-center gap-100 text-300 font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor('/equipment')}>
          <ArrowLeft aria-hidden="true" className="icon-size-200" />
          Equipment search
        </a>
      </nav>
      <header>
        <h1 className="text-600 font-semibold">{resendId !== null ? 'Correct and send again' : 'New heater request'}</h1>
        <p className="text-300 text-muted-foreground">
          Ask for a heater that exists on site but is missing from SAP. It goes through the same two approvals as any change.
        </p>
      </header>
      {resendId === null ? <NewHeaterForm lockedParent={null} /> : null}
      {resendId !== null && state.status === 'loading' ? <LoadingState rows={6} label="Loading the request" /> : null}
      {resendId !== null && state.status === 'error' ? <ErrorState message={state.message} onRetry={state.retry} /> : null}
      {resendId !== null && state.status === 'ready' ? (
        state.data?.header ? (
          state.data.header.requestStatus === 'RETURNED' ? (
            <NewHeaterForm
              lockedParent={null}
              resend={{
                requestId: resendId,
                parent:
                  state.data.header.parentAtlasFlocId !== null
                    ? { atlasFlocId: state.data.header.parentAtlasFlocId, functionalLocation: state.data.header.functionalLocation ?? '', description: state.data.header.flocDescription }
                    : null,
                values: Object.fromEntries(state.data.values.filter((v) => v.value !== null && v.value !== '').map((v) => [v.fieldCode, v.value ?? ''])),
              }}
            />
          ) : (
            <p className="text-300 text-muted-foreground">
              Request {state.data.header.requestRef} is not returned for correction, so it cannot be sent again from here.{' '}
              <a className="font-medium text-brand-foreground underline-offset-2 hover:underline" href={hrefFor(`/requests/${resendId}`)}>
                Open the request
              </a>
            </p>
          )
        ) : (
          <p className="text-300 text-muted-foreground">There is no new heater request with that number.</p>
        )
      ) : null}
    </div>
  );
}
