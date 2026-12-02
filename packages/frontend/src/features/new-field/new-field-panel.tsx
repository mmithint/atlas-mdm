import clsx from 'clsx';

import { ErrorState, LoadingState } from '@/components/states';
import { badge, card } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';

import { loadNewField } from './new-field-api';
import { DATA_TYPE_LABEL, INPUT_LABEL, OBJECT_LABEL, REQUIREMENT_LABEL } from './new-field-model';

/**
 * NFR-05 on the request page (S-3): a new field request shows its proposed definition instead of "current → proposed".
 * There is nothing to edit here: an approver who wants a change returns the request, and the submitter corrects it on the
 * form (D-125). The approval checks on the object show NOT CHECKED, because there is no object yet.
 */
export function NewFieldPanel({ requestId, version }: { requestId: number; version: string }) {
  const state = useLoad(`new-field-panel:${requestId}:${version}`, () => loadNewField(requestId));
  if (state.status === 'loading') return <LoadingState rows={4} label="Loading the proposed field" />;
  if (state.status === 'error') return <ErrorState title="The proposed field could not be loaded" message={state.message} onRetry={state.retry} />;
  const h = state.data.header;
  if (!h) return null;
  const rows: [string, string][] = [
    ['For', OBJECT_LABEL[h.objectType] ?? h.objectType],
    ['Field kind', 'Characteristic'],
    ['Data type', DATA_TYPE_LABEL[h.dataType] ?? h.dataType],
    ['Input type', INPUT_LABEL[h.inputType] ?? h.inputType],
    ['Unit of measure', h.unit ?? '—'],
    ['Requirement', REQUIREMENT_LABEL[h.requirement] ?? h.requirement],
  ];
  return (
    <section aria-label="Proposed field" className={clsx(card, 'flex flex-col gap-400 p-400')}>
      <header className="flex flex-wrap items-center gap-200">
        <h2 className="text-400 font-semibold">Proposed field</h2>
        <span className="id-plate">{h.proposedName}</span>
      </header>
      <p className="text-300">{h.description}</p>
      <dl className="grid grid-cols-1 gap-x-400 gap-y-200 text-300 sm:grid-cols-2">
        {rows.map(([k, v]) => (
          <div key={k} className="flex gap-200">
            <dt className="w-36 shrink-0 text-muted-foreground">{k}</dt>
            <dd>{v}</dd>
          </div>
        ))}
      </dl>
      <div className="flex flex-col gap-100">
        <h3 className="text-300 font-semibold">Classes</h3>
        <p className="flex flex-wrap gap-100">
          {state.data.classes.map((c) => (
            <span key={c.classCode} className={c.inList ? 'id-plate' : badge.warning} title={c.inList ? (c.classDescription ?? undefined) : 'No longer in SAP’s class list'}>
              {c.classCode}
            </span>
          ))}
        </p>
      </div>
      {h.inputType === 'DROPDOWN' ? (
        <div className="flex flex-col gap-100">
          <h3 className="text-300 font-semibold">Allowed values</h3>
          <ol className="list-decimal pl-500 text-300">
            {state.data.values.map((v) => (
              <li key={v}>{v}</li>
            ))}
          </ol>
        </div>
      ) : null}
      <div className="flex flex-col gap-100">
        <h3 className="text-300 font-semibold">Justification</h3>
        <p className="whitespace-pre-wrap text-300">{h.justification}</p>
      </div>
      {h.notes ? (
        <div className="flex flex-col gap-100">
          <h3 className="text-300 font-semibold">Notes</h3>
          <p className="whitespace-pre-wrap text-300">{h.notes}</p>
        </div>
      ) : null}
      {h.sampleData ? (
        <div className="flex flex-col gap-100">
          <h3 className="text-300 font-semibold">Sample data</h3>
          <p className="text-300">{h.sampleData}</p>
        </div>
      ) : null}
    </section>
  );
}
