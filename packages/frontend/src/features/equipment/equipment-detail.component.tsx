import { Pencil } from 'lucide-react';
import { useMemo, useState, type ReactNode } from 'react';

import { useProfile } from '@/app/profile.context';
import { hrefFor } from '@/app/router';
import { EmptyState, ErrorState, LoadingState } from '@/components/states';
import { Tabs } from '@/components/tabs.component';
import { badge, button, card } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { BLANK, formatUtc, orBlank } from '@/lib/format';

import { PhotoGallery } from '@/features/field/photo-gallery';
import { VerificationCard } from '@/features/field/verification-card';

import { fetchFormOptions, type EntityRef } from './change-request-api';
import { characteristicLines, fieldLines, type CharacteristicLine } from './detail-model';
import { fetchEquipment, type EquipmentDetail as Detail } from './equipment-api';
import { EquipmentRequests } from './equipment-requests.component';
import { RequestDialog } from './request-dialog.component';
import { RuleBadges } from './rule-badges.component';
import type { FixStart } from './rule-badges-model';
import { buildTargetChoices, submitBlockReason, type AccessInput, type TargetChoice } from './request-dialog-model';

/**
 * S-5 Equipment detail (POC-APP-06; MIG-3 on the version-2 contract): the golden record of one equipment by its ATLAS id,
 * its classes and characteristics with their SAP definitions, the FLOC it is installed at, who answers for every field,
 * the change requests on it with their SAP status, the business rules' verdicts (APP-5) with "Fix", and honest
 * placeholders for what later phases add. Reading changes nothing; "Request change" and "Fix" open a dialog over the
 * targets the server offers for this equipment.
 */
export function EquipmentDetail({ idText }: { idText: string }) {
  const valid = /^-?\d+$/.test(idText);
  const atlasEquipmentId = valid ? Number(idText) : 0;
  const state = useLoad(`equipment:${idText}`, () => (valid ? fetchEquipment(atlasEquipmentId) : Promise.resolve(null)));

  return (
    <div className="space-y-400">
      {state.status === 'loading' ? <LoadingState rows={6} label="Loading the equipment" /> : null}
      {state.status === 'error' ? <ErrorState title="The equipment could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' && state.data === null ? (
        <EmptyState
          title="No such equipment"
          hint={`There is no equipment with the id "${idText}". It may have been removed, or the link is wrong.`}
          action={
            <a className={button.secondary} href={hrefFor('/equipment')}>
              Search for equipment
            </a>
          }
        />
      ) : null}
      {state.status === 'ready' && state.data !== null ? <Equipment detail={state.data} /> : null}
    </div>
  );
}

function Equipment({ detail }: { detail: Detail }) {
  const { equipment: e, floc } = detail;
  const entity: EntityRef = { entityType: 'EQUIPMENT', atlasEntityId: e.atlasEquipmentId };
  const title = e.equipmentTagNumber || e.equipmentNumberText || `Equipment ${e.atlasEquipmentId}`;
  const facility = e.parentFunctionalLocation;

  // What this person may request on THIS equipment: the person (profile) and the server's targets, loaded beside the
  // page. A failure here only switches the buttons off with the reason; it never breaks the page.
  const { state: profileState } = useProfile();
  const options = useLoad(`request-form-options:EQUIPMENT:${e.atlasEquipmentId}`, () => fetchFormOptions(entity));
  const choices = useMemo(
    () => (options.status === 'ready' ? buildTargetChoices(options.data.targets, detail.ownership) : []),
    [options, detail.ownership]
  );
  const fields = useMemo(() => fieldLines(choices), [choices]);
  const characteristics = useMemo(() => characteristicLines(detail.characteristics, choices), [detail.characteristics, choices]);
  const access: AccessInput = {
    person:
      profileState.status === 'loading'
        ? 'loading'
        : profileState.status === 'error'
          ? 'unavailable'
          : profileState.profile.status === 'OK'
            ? 'registered'
            : 'not-registered',
    options:
      options.status === 'ready'
        ? { status: 'ready', canSubmit: options.data.canSubmit }
        : options.status === 'error'
          ? { status: 'error', message: options.message }
          : { status: 'loading' },
  };
  const blockReason = submitBlockReason(access);
  const choiceByCode = new Map(choices.map((c) => [c.targetCode, c]));
  const requestBlock = (code: string | null) =>
    code === null ? 'Nothing on this line can be requested.' : (blockReason ?? choiceByCode.get(code)?.unavailableReason ?? null);
  const [dialog, setDialog] = useState<{ targetCode: string | null; value?: string; reason?: string } | null>(null);
  const offered = (code: string) => choiceByCode.has(code) && choiceByCode.get(code)?.unavailableReason === null;
  const [requestsReload, setRequestsReload] = useState(0);

  return (
    <>
      {/* Look of the mock-up kit (UI-1, D-104): the header is a card, the summary cards have a grey title bar. */}
      <header className={`${card} flex flex-col gap-300 p-400 sm:px-600 lg:flex-row lg:items-start lg:justify-between`}>
        <div className="min-w-0">
          <h1 className="break-words text-600 font-semibold leading-600">{title}</h1>
          <p className="mt-100 text-300 text-muted-foreground">{orBlank(e.equipmentDescription)}</p>
          <p className="mt-200 flex flex-wrap items-center gap-200">
            {e.equipmentNumberText ? <span className="id-plate">{e.equipmentNumberText}</span> : null}
            {e.functionalLocation ? <span className="id-plate">{e.functionalLocation}</span> : null}
            {e.inHeaterPopulation ? <span className={badge.info}>heater{e.populationSubgroup ? `: ${e.populationSubgroup.replace(/_/g, ' ')}` : ''}</span> : null}
            {e.sapSyncStatus ? <span className={e.sapSyncStatus === 'InSync' ? badge.neutral : badge.warning}>SAP: {e.sapSyncStatus}</span> : null}
          </p>
        </div>
        <button
          type="button"
          className={`${button.primary} w-full shrink-0 lg:w-auto`}
          disabled={blockReason !== null}
          title={blockReason ?? 'Propose a change to this equipment'}
          onClick={() => setDialog({ targetCode: null })}
        >
          <Pencil aria-hidden="true" className="icon-size-200" />
          Request change
        </button>
      </header>

      <div className="grid gap-300 md:grid-cols-2 xl:grid-cols-4">
        <SummaryCard title="Identity">
          <Item label="Equipment number" plate={e.equipmentNumberText} />
          <Item label="Tech ID" plate={e.equipmentTagNumber} />
          <Item label="Serial number" plate={e.manufacturerSerialNumber} />
          <Item label="Description" value={e.equipmentDescription} />
        </SummaryCard>

        <SummaryCard title="Installed at">
          <Item label="Functional location (FLOC)" plate={floc?.functionalLocation ?? e.functionalLocation} />
          <Item label="FLOC description" value={floc?.flocDescription ?? e.flocDescription} />
          <Item label="Facility (parent FLOC)">
            {facility ? (
              <a className="id-plate underline-offset-2 hover:underline" href={hrefFor('/equipment', { facility })} title="List everything at this facility">
                {facility}
              </a>
            ) : (
              BLANK
            )}
          </Item>
          <Item label="FLOC class" value={floc?.primaryFlocClass ?? e.primaryFlocClass} />
          <Item label="FLOC status" value={floc?.userStatusPrimary ?? null} />
        </SummaryCard>

        <SummaryCard title="Classification">
          <Item label={detail.classes.length === 1 ? 'Class' : `Classes (${detail.classes.length})`}>
            {detail.classes.length === 0 ? (
              BLANK
            ) : (
              <span className="flex flex-wrap gap-100">
                {detail.classes.map((c) => (
                  <span key={c.classSeq} className={c.isPrimary ? badge.info : badge.neutral} title={c.classDescription ?? c.className}>
                    {c.className}
                    {c.isPrimary ? ' (primary)' : ''}
                    {c.sapSyncStatus && c.sapSyncStatus !== 'InSync' ? ` · ${c.sapSyncStatus}` : ''}
                  </span>
                ))}
              </span>
            )}
          </Item>
          <Item label="Class type" value={e.classType} />
          <Item label="Object type" value={e.objectType} />
          <Item label="Criticality" value={e.criticality} />
        </SummaryCard>

        <SummaryCard title="Business">
          <Item label="Profit centre" value={e.profitCenterName} />
          <Item label="Planner group" value={e.plannerGroup} />
          <Item label="Planning plant" value={e.planningPlant} />
          <Item label="User status" value={e.equipmentUserStatus} />
        </SummaryCard>
      </div>

      {/* One tab per section, named as the section's own heading. Every panel stays mounted (hidden when not selected), so
          each section loads and behaves exactly as it did when they were stacked on the page. */}
      <Tabs
        label="Equipment sections"
        tabs={[
          {
            id: 'rule-checks',
            label: 'Rule checks',
            panel: (
              <RuleBadges
                rows={detail.ruleStatus}
                requestBlock={requestBlock}
                offered={offered}
                onFix={(start: FixStart) => setDialog({ targetCode: start.targetCode, value: start.value, reason: start.reason })}
              />
            ),
          },
          {
            id: 'fields',
            label: 'Fields',
            panel: (
              <>
                {options.status === 'loading' ? <LoadingState rows={4} label="Loading what can be changed" /> : null}
                {options.status === 'error' ? (
                  <ErrorState title="What can be changed could not be loaded" message={options.message} onRetry={options.retry} />
                ) : null}
                {options.status === 'ready' ? (
                  <FieldsTable key_={fields.key} additional={fields.additional} requestBlock={requestBlock} onRequest={(code) => setDialog({ targetCode: code })} />
                ) : null}
              </>
            ),
          },
          {
            id: 'characteristics',
            label: 'Characteristics',
            panel: <CharacteristicsTable lines={characteristics} requestBlock={requestBlock} onRequest={(code) => setDialog({ targetCode: code })} />,
          },
          {
            // APP-7a: DET-11 (POC-APP-20)
            id: 'verification',
            label: 'Verification',
            panel: <VerificationCard atlasEquipmentId={e.atlasEquipmentId} />,
          },
          {
            // APP-7a: FV-16 (POC-APP-20)
            id: 'evidence',
            label: 'Evidence',
            panel: (
              <section aria-labelledby="evidence-title" className="rounded-lg border border-border bg-card">
                <h2 id="evidence-title" className="border-b border-border bg-muted px-400 py-300 text-400 font-semibold">
                  Evidence
                </h2>
                <div className="px-400 py-300">
                  <PhotoGallery atlasEquipmentId={e.atlasEquipmentId} emptyText="No photo of this heater has been taken in the field yet." />
                </div>
              </section>
            ),
          },
          {
            id: 'change-requests',
            label: 'Change requests',
            panel: <EquipmentRequests entity={entity} reloadKey={requestsReload} />,
          },
        ]}
      />

      <p className="text-200 text-muted-foreground">Golden record rebuilt {formatUtc(e.rebuiltAtUtc)}.</p>

      {dialog !== null && options.status === 'ready' ? (
        <RequestDialog
          entity={entity}
          title={title}
          choices={choices}
          values={options.data.values}
          initialTargetCode={dialog.targetCode}
          initialValue={dialog.value}
          initialReason={dialog.reason}
          onClose={() => setDialog(null)}
          onCreated={() => setRequestsReload((n) => n + 1)}
        />
      ) : null}
    </>
  );
}

function SummaryCard({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className={`${card} overflow-hidden`} aria-label={title}>
      <h2 className="border-b border-border bg-muted px-400 py-300 text-300 font-semibold">{title}</h2>
      <dl className="space-y-300 p-400">{children}</dl>
    </section>
  );
}

function Item({ label, value, plate, children }: { label: string; value?: string | null; plate?: string | null; children?: ReactNode }) {
  let body: ReactNode;
  if (children !== undefined) body = children;
  else if (plate !== undefined) body = plate ? <span className="id-plate">{plate}</span> : BLANK;
  else body = orBlank(value);
  return (
    <div>
      <dt className="text-200 font-medium text-muted-foreground">{label}</dt>
      <dd className="mt-100 break-words text-300 font-medium text-foreground">{body}</dd>
    </div>
  );
}

function RequestButton({ label, blockedBecause, onClick }: { label: string; blockedBecause: string | null; onClick: () => void }) {
  return (
    <button
      type="button"
      className={button.small}
      disabled={blockedBecause !== null}
      aria-label={`Request a change to ${label}`}
      title={blockedBecause ?? `Request a change to ${label}`}
      onClick={onClick}
    >
      <Pencil aria-hidden="true" className="icon-size-100" />
    </button>
  );
}

function FieldsTable({
  key_,
  additional,
  requestBlock,
  onRequest,
}: {
  key_: readonly TargetChoice[];
  additional: readonly TargetChoice[];
  requestBlock: (targetCode: string | null) => string | null;
  onRequest: (targetCode: string) => void;
}) {
  if (key_.length + additional.length === 0) {
    return <EmptyState title="No fields to show" hint="The server offered no field of this equipment. The field catalogue or the field map may be empty." />;
  }
  const groups = [
    { title: 'Key fields', rows: key_ },
    { title: 'Additional details', rows: additional },
  ];
  return (
    <section aria-labelledby="fields-title" className={`${card} overflow-hidden`}>
      <div className="border-b border-border px-400 py-300">
        <h2 id="fields-title" className="text-400 font-semibold">
          Fields
        </h2>
        <p className="mt-100 text-200 text-muted-foreground">The golden value of each field and who answers first and signs off second when someone proposes a change.</p>
      </div>
      <div className="overflow-x-auto">
        <table className="w-full min-w-max border-collapse text-250 leading-250">
          <caption className="sr-only">The fields of this equipment</caption>
          <thead>
            <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
              <th scope="col" className="px-400 py-200 font-semibold">Field</th>
              <th scope="col" className="px-400 py-200 font-semibold">Current value</th>
              <th scope="col" className="px-400 py-200 font-semibold">Answers first, signs off second</th>
              <th scope="col" className="px-400 py-200 font-semibold">
                <span className="sr-only">Actions</span>
              </th>
            </tr>
          </thead>
          {groups
            .filter((g) => g.rows.length > 0)
            .map((g) => (
              <tbody key={g.title}>
                <tr>
                  <th scope="rowgroup" colSpan={4} className="border-t border-border bg-muted px-400 py-200 text-left text-200 font-semibold uppercase tracking-wide text-muted-foreground">
                    {g.title}
                  </th>
                </tr>
                {g.rows.map((f) => (
                  <tr key={f.targetCode} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                    <th scope="row" className="px-400 py-300 text-left font-medium">
                      {f.label}
                      {f.isKeyField ? <span className="ml-200 text-200 font-normal text-muted-foreground">counts toward verification</span> : null}
                    </th>
                    <td className="px-400 py-300">
                      <span className={f.current ? 'id-plate' : 'text-muted-foreground'}>{f.current ? `${f.current}${f.unit ? ` ${f.unit}` : ''}` : BLANK}</span>
                    </td>
                    <td className="px-400 py-300">
                      {f.responsibleRole && f.accountableRole ? (
                        <span>
                          {f.responsibleRole} <span aria-hidden="true">→</span>
                          <span className="sr-only"> then </span> {f.accountableRole}
                        </span>
                      ) : (
                        <span className="text-muted-foreground">route set when the request is made</span>
                      )}
                    </td>
                    <td className="px-400 py-300 text-right">
                      <RequestButton label={f.label} blockedBecause={requestBlock(f.targetCode)} onClick={() => onRequest(f.targetCode)} />
                    </td>
                  </tr>
                ))}
              </tbody>
            ))}
        </table>
      </div>
    </section>
  );
}

function CharacteristicsTable({
  lines,
  requestBlock,
  onRequest,
}: {
  lines: readonly CharacteristicLine[];
  requestBlock: (targetCode: string | null) => string | null;
  onRequest: (targetCode: string) => void;
}) {
  return (
    <section aria-labelledby="chars-title" className={`${card} overflow-hidden`}>
      <div className="border-b border-border px-400 py-300">
        <h2 id="chars-title" className="text-400 font-semibold">
          Characteristics
        </h2>
        <p className="mt-100 text-200 text-muted-foreground">
          Every characteristic the equipment&apos;s classes define, with the value gold holds (blank when none), and values that SAP does not define (ATLAS only).
        </p>
      </div>
      {lines.length === 0 ? (
        <p className="px-400 py-300 text-300 text-muted-foreground">No characteristic: the equipment has no class with characteristics.</p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full min-w-max border-collapse text-250 leading-250">
            <caption className="sr-only">The characteristics of this equipment</caption>
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-400 py-200 font-semibold">Characteristic</th>
                <th scope="col" className="px-400 py-200 font-semibold">Class</th>
                <th scope="col" className="px-400 py-200 font-semibold">Value</th>
                <th scope="col" className="px-400 py-200 font-semibold">SAP</th>
                <th scope="col" className="px-400 py-200 font-semibold">
                  <span className="sr-only">Actions</span>
                </th>
              </tr>
            </thead>
            <tbody>
              {lines.map((c) => (
                <tr key={`${c.className}|${c.characteristic}`} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                  <th scope="row" className="px-400 py-300 text-left font-medium">
                    {c.label}
                    <span className="ml-200 text-200 font-normal text-muted-foreground">{c.characteristic}</span>
                  </th>
                  <td className="px-400 py-300">{c.className}</td>
                  <td className="px-400 py-300">
                    <span className={c.value ? 'id-plate' : 'text-muted-foreground'}>{c.value ? `${c.value}${c.unit ? ` ${c.unit}` : ''}` : BLANK}</span>
                  </td>
                  <td className="px-400 py-300">
                    {!c.hasDefinition ? <span className={badge.info}>ATLAS only</span> : <span className="text-muted-foreground">{orBlank(c.sapSyncStatus)}</span>}
                  </td>
                  <td className="px-400 py-300 text-right">
                    <RequestButton
                      label={c.label}
                      blockedBecause={requestBlock(c.targetCode)}
                      onClick={() => {
                        if (c.targetCode !== null) onRequest(c.targetCode);
                      }}
                    />
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

