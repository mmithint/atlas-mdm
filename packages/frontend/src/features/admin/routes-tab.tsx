import { GitBranch, ListChecks, Pencil, Plus, Power, RotateCcw, ShieldCheck } from 'lucide-react';
import { useState } from 'react';

import { badge, button } from '@/components/ui';

import { loadRoutes, saveRoute, type AdminRoute, type RouteInput } from './admin-api';
import {
  ActiveBadge,
  AdminModal,
  Chips,
  Field,
  FilterSelect,
  IconAction,
  Loaded,
  Metric,
  Paged,
  Panel,
  SaveError,
  SearchBox,
  SectionHeader,
  Table,
  actionCellClass,
  cellClass,
  fieldInput,
  matches,
  rowClass,
  useConfirm,
} from './admin-ui';
import { useLoad, useSave } from './use-load';

const BLANK: RouteInput = {
  routeId: 0,
  entityType: 'EQUIPMENT',
  requestAction: 'UPDATE',
  fieldOrCharacteristic: '*',
  classScope: 'ANY',
  classCodes: [],
  responsibleRole: '',
  accountableRole: '',
};

const fromRoute = (r: AdminRoute): RouteInput => ({
  routeId: r.routeId,
  entityType: r.entityType,
  requestAction: r.requestAction,
  fieldOrCharacteristic: r.fieldOrCharacteristic,
  classScope: r.classScope === 'LIST' ? 'LIST' : 'ANY',
  classCodes: r.classCodes,
  responsibleRole: r.responsibleRole,
  accountableRole: r.accountableRole,
});

const words = (code: string) => code.charAt(0) + code.slice(1).toLowerCase();

/** A route's stage roles: responsible, then accountable. */
function Stages({ responsible, accountable }: { responsible: string | null; accountable: string | null }) {
  return (
    <span className="inline-flex flex-wrap items-center gap-100">
      <span className={badge.neutral} title="Responsible (stage 1)">
        1 · {responsible ?? '—'}
      </span>
      <span aria-hidden="true" className="text-muted-foreground">
        →
      </span>
      <span className={badge.neutral} title="Accountable (stage 2)">
        2 · {accountable ?? '—'}
      </span>
    </span>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-06 Approval routes
// ---------------------------------------------------------------------------------------------------------------------

/** Approval routes (add, change, deactivate). A changed route applies to new requests only (PLAN_3.0/11 section 5.4). */
export function RoutesTab() {
  const data = useLoad(loadRoutes);
  const save = useSave();
  const confirm = useConfirm();
  const [query, setQuery] = useState('');
  const [entity, setEntity] = useState('');
  const [form, setForm] = useState<RouteInput | null>(null);
  const [classText, setClassText] = useState('');

  const open = (r: RouteInput) => {
    setForm(r);
    setClassText(r.classCodes.join(', '));
  };
  const toggle = async (r: AdminRoute) => {
    if (
      await save.run(() =>
        saveRoute(r.isActive ? 'DEACTIVATE' : 'REACTIVATE', {
          ...BLANK,
          routeId: r.routeId,
        }),
      )
    )
      data.reload();
  };
  const submit = async () => {
    if (!form) return;
    const classCodes =
      form.classScope === 'LIST'
        ? classText
            .split(',')
            .map((s) => s.trim())
            .filter(Boolean)
        : [];
    if (
      await save.run(() =>
        saveRoute(form.routeId === 0 ? 'CREATE' : 'UPDATE', {
          ...form,
          classCodes,
        }),
      )
    ) {
      setForm(null);
      data.reload();
    }
  };

  return (
    <>
      {confirm.dialog}
      <SectionHeader
        title="Approval routes"
        description="Who approves what: each route names the role for stage 1 (responsible) and stage 2 (accountable)."
        info="A field-specific route wins over a class-specific one, which wins over a wildcard. A change applies to requests created from now on."
        actions={
          <button type="button" className={button.primary} onClick={() => open({ ...BLANK })}>
            <Plus aria-hidden="true" className="icon-size-200" />
            New route
          </button>
        }
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const stageNames = d.stageRoles.filter((n) => n.isActive);
          const shown = d.routes.filter((r) => (entity === '' || r.entityType === entity) && matches(query, r.fieldOrCharacteristic, r.responsibleRole, r.accountableRole, ...r.classCodes));
          const roleOptions = stageNames.map((n) => (
            <option key={n.name} value={n.name}>
              {n.kind === 'ALIAS' ? `${n.name} (alias of ${n.roleName})` : n.name}
            </option>
          ));
          return (
            <>
              <Panel
                title="Routes"
                icon={<GitBranch aria-hidden="true" className="icon-size-200" />}
                count={shown.length === d.routes.length ? d.routes.length : `${shown.length} of ${d.routes.length}`}
                toolbar={
                  <>
                    <SearchBox value={query} onChange={setQuery} placeholder="Search field, class or role" />
                    <FilterSelect
                      label="Object"
                      value={entity}
                      onChange={setEntity}
                      options={[
                        { value: '', label: 'Equipment and FLOC' },
                        { value: 'EQUIPMENT', label: 'Equipment' },
                        { value: 'FLOC', label: 'FLOC' },
                      ]}
                    />
                  </>
                }
              >
                {save.error && !form ? (
                  <div className="px-500 pb-300">
                    <SaveError message={save.error} />
                  </div>
                ) : null}
                <Paged rows={shown} resetKey={`${query}|${entity}`}>
                  {(pageRows, pager) => (
                    <>
                      <Table head={['#', 'Applies to', 'Classes', 'Approvers', 'Status', '']} empty={d.routes.length === 0 ? 'No routes.' : shown.length === 0 ? 'No route matches.' : null}>
                        {pageRows.map((r) => (
                          <tr key={r.routeId} className={rowClass}>
                            <td className={`${cellClass} tabular-nums text-muted-foreground`}>{r.routeId}</td>
                            <td className={cellClass}>
                              <span className="block font-medium">
                                {words(r.entityType)} · {words(r.requestAction)}
                              </span>
                              <span className="mt-100 block text-200 text-muted-foreground">{r.fieldOrCharacteristic === '*' ? 'Any field' : r.fieldOrCharacteristic}</span>
                            </td>
                            <td className={cellClass}>{r.classScope === 'ANY' ? <span className="text-muted-foreground">Any class</span> : <Chips items={r.classCodes} max={2} />}</td>
                            <td className={cellClass}>
                              <Stages responsible={r.responsibleRole} accountable={r.accountableRole} />
                            </td>
                            <td className={cellClass}>
                              <ActiveBadge active={r.isActive} />
                            </td>
                            <td className={actionCellClass}>
                              <IconAction label={`Change route ${r.routeId}`} icon={<Pencil aria-hidden="true" className="icon-size-200" />} onClick={() => open(fromRoute(r))} />
                              {r.isActive ? (
                                <IconAction
                                  label={`Deactivate route ${r.routeId}`}
                                  danger
                                  icon={<Power aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: r.isActive ? `Deactivate route ${r.routeId}?` : `Reactivate route ${r.routeId}?`,
                                      body: r.isActive ? 'New requests stop using this route. Requests already routed keep their approvers.' : 'New requests use this route again.',
                                      confirmLabel: r.isActive ? 'Deactivate route' : 'Reactivate route',
                                      danger: r.isActive,
                                      onConfirm: () => toggle(r),
                                    })
                                  }
                                />
                              ) : (
                                <IconAction
                                  label={`Reactivate route ${r.routeId}`}
                                  icon={<RotateCcw aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: r.isActive ? `Deactivate route ${r.routeId}?` : `Reactivate route ${r.routeId}?`,
                                      body: r.isActive ? 'New requests stop using this route. Requests already routed keep their approvers.' : 'New requests use this route again.',
                                      confirmLabel: r.isActive ? 'Deactivate route' : 'Reactivate route',
                                      danger: r.isActive,
                                      onConfirm: () => toggle(r),
                                    })
                                  }
                                />
                              )}
                            </td>
                          </tr>
                        ))}
                      </Table>
                      {pager}
                    </>
                  )}
                </Paged>
              </Panel>
              {form ? (
                <AdminModal
                  title={form.routeId === 0 ? 'New route' : `Change route ${form.routeId}`}
                  submitLabel={form.routeId === 0 ? 'Create route' : 'Save route'}
                  onSubmit={() => void submit()}
                  onClose={() => {
                    setForm(null);
                    save.clear();
                  }}
                  busy={save.busy}
                  canSubmit={form.responsibleRole !== '' && form.accountableRole !== ''}
                  error={save.error}
                  size="lg"
                >
                  <p className="text-300 text-muted-foreground">Applies to requests created from now on.</p>
                  <div className="grid gap-400 sm:grid-cols-3">
                    <Field label="Object">
                      <select className={fieldInput} value={form.entityType} onChange={(e) => setForm({ ...form, entityType: e.target.value })}>
                        <option value="EQUIPMENT">Equipment</option>
                        <option value="FLOC">FLOC</option>
                      </select>
                    </Field>
                    <Field label="Action">
                      <select className={fieldInput} value={form.requestAction} onChange={(e) => setForm({ ...form, requestAction: e.target.value })}>
                        <option value="UPDATE">Update</option>
                        <option value="CREATE">Create</option>
                      </select>
                    </Field>
                    <Field label="Field or characteristic" hint="* means any field">
                      <input
                        className={fieldInput}
                        maxLength={64}
                        value={form.fieldOrCharacteristic}
                        onChange={(e) =>
                          setForm({
                            ...form,
                            fieldOrCharacteristic: e.target.value,
                          })
                        }
                      />
                    </Field>
                  </div>
                  <div className="grid gap-400 sm:grid-cols-3">
                    <Field label="Classes">
                      <select
                        className={fieldInput}
                        value={form.classScope}
                        onChange={(e) =>
                          setForm({
                            ...form,
                            classScope: e.target.value === 'LIST' ? 'LIST' : 'ANY',
                          })
                        }
                      >
                        <option value="ANY">Any class</option>
                        <option value="LIST">These classes</option>
                      </select>
                    </Field>
                    {form.classScope === 'LIST' ? (
                      <Field label="Class codes" hint="Separate with commas" className="sm:col-span-2">
                        <input className={fieldInput} value={classText} onChange={(e) => setClassText(e.target.value)} />
                      </Field>
                    ) : null}
                  </div>
                  <div className="grid gap-400 sm:grid-cols-2">
                    <Field label="Responsible (stage 1)">
                      <select className={fieldInput} value={form.responsibleRole} onChange={(e) => setForm({ ...form, responsibleRole: e.target.value })}>
                        <option value="">Pick a role</option>
                        {roleOptions}
                      </select>
                    </Field>
                    <Field label="Accountable (stage 2)">
                      <select className={fieldInput} value={form.accountableRole} onChange={(e) => setForm({ ...form, accountableRole: e.target.value })}>
                        <option value="">Pick a role</option>
                        {roleOptions}
                      </select>
                    </Field>
                  </div>
                </AdminModal>
              ) : null}
            </>
          );
        }}
      </Loaded>
    </>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-07 Route check
// ---------------------------------------------------------------------------------------------------------------------

const CHECK_FILTER = [
  { value: '', label: 'Every result' },
  { value: 'unrouted', label: 'Unrouted' },
  { value: 'thin', label: 'Fewer than two' },
  { value: 'ok', label: 'OK' },
];

/** Every active route for every profit centre: the groups it reaches and how many of their members can sign in. */
export function RouteCheckTab() {
  const data = useLoad(loadRoutes);
  const [query, setQuery] = useState('');
  const [result, setResult] = useState('');

  return (
    <>
      <SectionHeader
        title="Coverage check" /* renamed label, was "Route check" */
        description="Whether every route reaches a group with people in it, for every profit centre."
        info="A stage needs at least two members who can sign in, so work does not stop when someone is away."
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const unresolved = d.routeCheck.filter((c) => !c.isResolved).length;
          const thin = d.routeCheck.filter((c) => c.isResolved && !c.hasTwoMembers).length;
          const ok = d.routeCheck.length - unresolved - thin;
          const kind = (c: (typeof d.routeCheck)[number]) => (!c.isResolved ? 'unrouted' : c.hasTwoMembers ? 'ok' : 'thin');
          const shown = d.routeCheck.filter((c) => (result === '' || kind(c) === result) && matches(query, c.profitCenterName, c.responsibleGroup, c.accountableGroup, c.fieldOrCharacteristic));
          return (
            <>
              <div className="grid gap-300 sm:grid-cols-3">
                <Metric label="Unrouted" value={unresolved} tone={unresolved > 0 ? 'danger' : 'neutral'} info="No group holds the role in this profit centre, or the group is empty." />
                <Metric label="Fewer than two members" value={thin} tone={thin > 0 ? 'warning' : 'neutral'} />
                <Metric label="OK" value={ok} tone="success" />
              </div>
              <Panel
                title="Checks"
                icon={<ListChecks aria-hidden="true" className="icon-size-200" />}
                count={shown.length === d.routeCheck.length ? d.routeCheck.length : `${shown.length} of ${d.routeCheck.length}`}
                toolbar={
                  <>
                    <SearchBox value={query} onChange={setQuery} placeholder="Search profit centre or group" />
                    <FilterSelect label="Result" value={result} onChange={setResult} options={CHECK_FILTER} />
                  </>
                }
              >
                <Paged rows={shown} resetKey={`${query}|${result}`}>
                  {(pageRows, pager) => (
                    <>
                      <Table
                        head={['Route', 'Profit centre', 'Responsible group', 'Accountable group', 'Result']}
                        empty={d.routeCheck.length === 0 ? 'No profit centre is named in a role assignment yet.' : shown.length === 0 ? 'Nothing matches.' : null}
                      >
                        {pageRows.map((c) => (
                          <tr key={c.routeCheckKey} className={rowClass}>
                            <td className={cellClass}>
                              <span className="block font-medium">
                                #{c.routeId} · {words(c.entityType)} {words(c.requestAction)}
                              </span>
                              <span className="mt-100 block text-200 text-muted-foreground">{c.fieldOrCharacteristic === '*' ? 'Any field' : c.fieldOrCharacteristic}</span>
                            </td>
                            <td className={cellClass}>{c.profitCenterName}</td>
                            <td className={cellClass}>
                              <GroupCount group={c.responsibleGroup} count={c.responsibleMemberCount} />
                            </td>
                            <td className={cellClass}>
                              <GroupCount group={c.accountableGroup} count={c.accountableMemberCount} />
                            </td>
                            <td className={cellClass}>
                              {!c.isResolved ? (
                                <span className={badge.danger}>Unrouted</span>
                              ) : c.hasTwoMembers ? (
                                <span className={badge.success}>OK</span>
                              ) : (
                                <span className={badge.warning}>Fewer than two</span>
                              )}
                            </td>
                          </tr>
                        ))}
                      </Table>
                      {pager}
                    </>
                  )}
                </Paged>
              </Panel>
            </>
          );
        }}
      </Loaded>
    </>
  );
}

function GroupCount({ group, count }: { group: string; count: number }) {
  if (!group) return <span className="text-muted-foreground">No group</span>;
  return (
    <>
      <span className="block">{group}</span>
      <span className="mt-100 block text-200 text-muted-foreground">
        {count} {count === 1 ? 'member' : 'members'}
      </span>
    </>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// Field ownership (field governance)
// ---------------------------------------------------------------------------------------------------------------------

/** Who approves each field, worked out from the routes (the same view Equipment detail uses). */
export function FieldOwnershipTab() {
  const data = useLoad(loadRoutes);
  const [query, setQuery] = useState('');

  return (
    <>
      <SectionHeader
        title="Data ownership"
        /* renamed label, was "Field ownership" */ description="Who approves a change to each field, worked out from the approval routes."
        info="The same view Equipment detail uses. Change it on Approval routes."
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const shown = d.ownership.filter((o) => matches(query, o.label, o.fieldCode, o.responsibleRole, o.accountableRole));
          return (
            <Panel
              title="Fields"
              icon={<ShieldCheck aria-hidden="true" className="icon-size-200" />}
              count={shown.length === d.ownership.length ? d.ownership.length : `${shown.length} of ${d.ownership.length}`}
              toolbar={<SearchBox value={query} onChange={setQuery} placeholder="Search field or role" />}
            >
              <Paged rows={shown} resetKey={query}>
                {(pageRows, pager) => (
                  <>
                    <Table head={['Field', 'Object', 'Approvers', 'Route']} empty={d.ownership.length === 0 ? 'No fields.' : shown.length === 0 ? 'No field matches.' : null}>
                      {pageRows.map((o) => (
                        <tr key={o.fieldOwnershipKey} className={rowClass}>
                          <td className={cellClass}>
                            <span className="block font-medium">{o.label ?? o.fieldCode}</span>
                            {o.label && o.fieldCode ? <span className="mt-100 block text-200 text-muted-foreground">{o.fieldCode}</span> : null}
                          </td>
                          <td className={cellClass}>{o.entityType ? words(o.entityType) : ''}</td>
                          <td className={cellClass}>
                            <Stages responsible={o.responsibleRole} accountable={o.accountableRole} />
                          </td>
                          <td className={`${cellClass} tabular-nums text-muted-foreground`}>{o.routeId !== null ? `#${o.routeId}` : '—'}</td>
                        </tr>
                      ))}
                    </Table>
                    {pager}
                  </>
                )}
              </Paged>
            </Panel>
          );
        }}
      </Loaded>
    </>
  );
}
