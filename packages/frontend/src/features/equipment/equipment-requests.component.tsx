import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { badge, card } from '@/components/ui';
import { hrefFor } from '@/app/router';
import { useLoad } from '@/hooks/use-load';
import { BLANK, formatUtc, orBlank } from '@/lib/format';
import { sapStatusText, statusBadge, targetText } from '@/lib/request-status';

import { fetchEquipmentRequests, type EntityRef, type RelatedRequestRow } from './change-request-api';

/**
 * S-5 "Requests on this equipment": every change request on the object (for an equipment, also those on the FLOC it is
 * installed at), open ones first, each with gold's SAP status and linking to its page (S-3). Everyone can read it (open
 * visibility, POC-APP-04). `reloadKey` changes when a request was just created from the dialog.
 */
export function EquipmentRequests({ entity, reloadKey }: { entity: EntityRef; reloadKey: number }) {
  const state = useLoad(`equipment-requests:${entity.entityType}:${entity.atlasEntityId}:${reloadKey}`, () => fetchEquipmentRequests(entity));
  const noun = entity.entityType === 'FLOC' ? 'location' : 'equipment';

  return (
    <section aria-labelledby="requests-title" className={`${card} overflow-hidden`}>
      <div className="border-b border-border px-400 py-300">
        <h2 id="requests-title" className="text-400 font-semibold">
          Requests on this {noun}
        </h2>
        <p className="mt-100 text-200 text-muted-foreground">
          Every change proposed to this {noun}
          {entity.entityType === 'EQUIPMENT' ? ' or to its functional location' : ''}, open requests first, with where it is in the SAP flow.
        </p>
      </div>

      <div className="p-400">
        {state.status === 'loading' ? <LoadingState rows={2} label="Loading the requests" /> : null}
        {state.status === 'error' ? <ErrorState title="The requests could not be loaded" message={state.message} onRetry={state.retry} /> : null}
        {state.status === 'ready' && state.data.rows.length === 0 ? (
          <EmptyState title="No requests yet" hint={`Nobody has proposed a change to this ${noun}.`} />
        ) : null}
        {state.status === 'ready' && state.data.rows.length > 0 ? (
          <RequestsTable rows={state.data.rows} totalCount={state.data.totalCount} entity={entity} />
        ) : null}
      </div>
    </section>
  );
}

function RequestsTable({ rows, totalCount, entity }: { rows: readonly RelatedRequestRow[]; totalCount: number; entity: EntityRef }) {
  return (
    <>
      <div className="overflow-x-auto">
        <table className="w-full min-w-max border-collapse text-250 leading-250">
          <caption className="sr-only">Change requests</caption>
          <thead>
            <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
              <th scope="col" className="px-300 py-200 font-semibold">Request</th>
              <th scope="col" className="px-300 py-200 font-semibold">Target</th>
              <th scope="col" className="px-300 py-200 font-semibold">Status</th>
              <th scope="col" className="px-300 py-200 font-semibold">SAP</th>
              <th scope="col" className="px-300 py-200 font-semibold">Source</th>
              <th scope="col" className="px-300 py-200 font-semibold">Submitted</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((r) => {
              const status = statusBadge(r.requestStatus);
              const onLocation = entity.entityType === 'EQUIPMENT' && r.entityType === 'FLOC';
              return (
                <tr key={r.requestId} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                  <th scope="row" className="px-300 py-200 text-left font-medium">
                    <a className="id-plate underline-offset-2 hover:underline" href={hrefFor(`/requests/${r.requestId}`)}>
                      {r.requestRef}
                    </a>
                  </th>
                  <td className="px-300 py-200">
                    <span className="flex flex-wrap items-center gap-200">
                      {targetText(r) || BLANK}
                      {onLocation ? (
                        <span className={badge.neutral} title="This request is about the functional location, not the equipment itself">
                          location
                        </span>
                      ) : null}
                    </span>
                  </td>
                  <td className="px-300 py-200">
                    <span className="flex flex-wrap items-center gap-200">
                      <span className={status.className}>{status.text}</span>
                      {r.otherOpenRequestsSameTarget > 0 ? (
                        <span className={badge.warning} title={`${r.otherOpenRequestsSameTarget} other open request(s) target the same field`}>
                          overlaps another open request
                        </span>
                      ) : null}
                    </span>
                  </td>
                  <td className="px-300 py-200 text-muted-foreground">{sapStatusText(r.sapStatus) ?? BLANK}</td>
                  <td className="px-300 py-200">{orBlank(r.sourceLabel)}</td>
                  <td className="px-300 py-200 text-muted-foreground">{formatUtc(r.requestedAtUtc)}</td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      {totalCount > rows.length ? (
        <p className="mt-300 text-200 text-muted-foreground">
          Showing {rows.length} of {totalCount} requests (the newest, open ones first).
        </p>
      ) : null}
    </>
  );
}
