import { useState, type FormEvent } from 'react';

import { badge, button, input } from '@/components/ui';

import { loadRoutes, saveRoute, type AdminRoute, type RouteInput } from './admin-api';
import { ActiveBadge, Loaded, Panel, SaveError, Table, cellClass, rowClass } from './admin-ui';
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

/**
 * ADM-06 approval routes (add, change, deactivate) with field governance, and ADM-07 the route check. A changed route
 * applies to new requests only: a request keeps the groups it was routed to (PLAN_3.0/11 section 5.4).
 */
export function RoutesTab() {
  const data = useLoad(loadRoutes);
  const save = useSave();
  const [form, setForm] = useState<RouteInput | null>(null);
  const [classText, setClassText] = useState('');

  const open = (r: RouteInput) => {
    setForm(r);
    setClassText(r.classCodes.join(', '));
  };
  const toggle = async (r: AdminRoute) => {
    if (await save.run(() => saveRoute(r.isActive ? 'DEACTIVATE' : 'REACTIVATE', { ...BLANK, routeId: r.routeId }))) data.reload();
  };
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!form) return;
    const classCodes = form.classScope === 'LIST' ? classText.split(',').map((s) => s.trim()).filter(Boolean) : [];
    if (await save.run(() => saveRoute(form.routeId === 0 ? 'CREATE' : 'UPDATE', { ...form, classCodes }))) {
      setForm(null);
      data.reload();
    }
  };

  return (
    <Loaded state={data.state} onRetry={data.reload}>
      {(d) => {
        const stageNames = d.stageRoles.filter((n) => n.isActive);
        const unresolved = d.routeCheck.filter((c) => !c.isResolved).length;
        const thin = d.routeCheck.filter((c) => c.isResolved && !c.hasTwoMembers).length;
        return (
          <div className="space-y-600">
            {form ? (
              <Panel title={form.routeId === 0 ? 'New route' : `Change route ${form.routeId}`} hint="Applies to requests created from now on.">
                <form onSubmit={(e) => void submit(e)} className="space-y-300 p-400">
                  <div className="grid gap-300 md:grid-cols-3">
                    <label className="block text-300">
                      Object
                      <select className={`${input} mt-100 block w-full`} value={form.entityType} onChange={(e) => setForm({ ...form, entityType: e.target.value })}>
                        <option value="EQUIPMENT">Equipment</option>
                        <option value="FLOC">FLOC</option>
                      </select>
                    </label>
                    <label className="block text-300">
                      Action
                      <select className={`${input} mt-100 block w-full`} value={form.requestAction} onChange={(e) => setForm({ ...form, requestAction: e.target.value })}>
                        <option value="UPDATE">Update</option>
                        <option value="CREATE">Create</option>
                      </select>
                    </label>
                    <label className="block text-300">
                      Field or characteristic (* = any)
                      <input
                        className={`${input} mt-100 block w-full`}
                        maxLength={64}
                        value={form.fieldOrCharacteristic}
                        onChange={(e) => setForm({ ...form, fieldOrCharacteristic: e.target.value })}
                      />
                    </label>
                    <label className="block text-300">
                      Classes
                      <select
                        className={`${input} mt-100 block w-full`}
                        value={form.classScope}
                        onChange={(e) => setForm({ ...form, classScope: e.target.value === 'LIST' ? 'LIST' : 'ANY' })}
                      >
                        <option value="ANY">Any class</option>
                        <option value="LIST">These classes</option>
                      </select>
                    </label>
                    {form.classScope === 'LIST' ? (
                      <label className="block text-300 md:col-span-2">
                        Class codes (comma separated)
                        <input className={`${input} mt-100 block w-full`} value={classText} onChange={(e) => setClassText(e.target.value)} />
                      </label>
                    ) : null}
                    <label className="block text-300">
                      Responsible (stage 1)
                      <select className={`${input} mt-100 block w-full`} value={form.responsibleRole} onChange={(e) => setForm({ ...form, responsibleRole: e.target.value })}>
                        <option value="">Pick a role</option>
                        {stageNames.map((n) => (
                          <option key={n.name} value={n.name}>
                            {n.kind === 'ALIAS' ? `${n.name} (alias of ${n.roleName})` : n.name}
                          </option>
                        ))}
                      </select>
                    </label>
                    <label className="block text-300">
                      Accountable (stage 2)
                      <select className={`${input} mt-100 block w-full`} value={form.accountableRole} onChange={(e) => setForm({ ...form, accountableRole: e.target.value })}>
                        <option value="">Pick a role</option>
                        {stageNames.map((n) => (
                          <option key={n.name} value={n.name}>
                            {n.kind === 'ALIAS' ? `${n.name} (alias of ${n.roleName})` : n.name}
                          </option>
                        ))}
                      </select>
                    </label>
                  </div>
                  <SaveError message={save.error} />
                  <div className="flex gap-200">
                    <button type="submit" className={button.primary} disabled={save.busy || form.responsibleRole === '' || form.accountableRole === ''}>
                      Save
                    </button>
                    <button type="button" className={button.secondary} onClick={() => setForm(null)}>
                      Cancel
                    </button>
                  </div>
                </form>
              </Panel>
            ) : null}

            <Panel
              title={`Approval routes (${d.routes.length})`}
              hint="Who approves what. A field-specific route wins over a class-specific one, which wins over a wildcard."
              actions={
                <button type="button" className={button.small} onClick={() => open({ ...BLANK })}>
                  New route
                </button>
              }
            >
              {form ? null : (
                <div className="p-100">
                  <SaveError message={save.error} />
                </div>
              )}
              <Table scrollable head={['#', 'Object', 'Action', 'Field', 'Classes', 'Responsible', 'Accountable', 'Status', '']} empty={d.routes.length === 0 ? 'No routes.' : null}>
                {d.routes.map((r) => (
                  <tr key={r.routeId} className={rowClass}>
                    <td className={cellClass}>{r.routeId}</td>
                    <td className={cellClass}>{r.entityType}</td>
                    <td className={cellClass}>{r.requestAction}</td>
                    <td className={cellClass}>{r.fieldOrCharacteristic}</td>
                    <td className={cellClass}>{r.classScope === 'ANY' ? 'Any' : r.classCodes.join(', ')}</td>
                    <td className={cellClass}>{r.responsibleRole}</td>
                    <td className={cellClass}>{r.accountableRole}</td>
                    <td className={cellClass}>
                      <ActiveBadge active={r.isActive} />
                    </td>
                    <td className={`${cellClass} whitespace-nowrap`}>
                      <button type="button" className={button.small} onClick={() => open(fromRoute(r))}>
                        Change
                      </button>{' '}
                      <button type="button" className={r.isActive ? button.dangerOutline : button.small} disabled={save.busy} onClick={() => void toggle(r)}>
                        {r.isActive ? 'Deactivate' : 'Reactivate'}
                      </button>
                    </td>
                  </tr>
                ))}
              </Table>
            </Panel>

            <Panel
              title="Route check"
              hint={`Every active route for every profit centre: the groups it reaches and how many of their members can sign in. A stage needs at least two, so work does not stop when someone is away. ${unresolved} unrouted, ${thin} with fewer than two.`}
            >
              <Table scrollable
                head={['Route', 'Profit centre', 'Responsible group', 'Members', 'Accountable group', 'Members', 'Check']}
                empty={d.routeCheck.length === 0 ? 'No profit centre is named in a role assignment yet.' : null}
              >
                {d.routeCheck.map((c) => (
                  <tr key={c.routeCheckKey} className={rowClass}>
                    <td className={cellClass}>
                      {c.routeId} · {c.entityType} {c.requestAction} {c.fieldOrCharacteristic}
                    </td>
                    <td className={cellClass}>{c.profitCenterName}</td>
                    <td className={cellClass}>{c.responsibleGroup}</td>
                    <td className={cellClass}>{c.responsibleMemberCount}</td>
                    <td className={cellClass}>{c.accountableGroup}</td>
                    <td className={cellClass}>{c.accountableMemberCount}</td>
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
            </Panel>

            <Panel title="Field governance" hint="Who approves each field, worked out from the routes (the same view Equipment detail uses).">
              <Table head={['Object', 'Field', 'Responsible', 'Accountable', 'Route']} empty={d.ownership.length === 0 ? 'No fields.' : null}>
                {d.ownership.map((o) => (
                  <tr key={o.fieldOwnershipKey} className={rowClass}>
                    <td className={cellClass}>{o.entityType}</td>
                    <td className={cellClass}>{o.label ?? o.fieldCode}</td>
                    <td className={cellClass}>{o.responsibleRole}</td>
                    <td className={cellClass}>{o.accountableRole}</td>
                    <td className={cellClass}>{o.routeId ?? ''}</td>
                  </tr>
                ))}
              </Table>
            </Panel>
          </div>
        );
      }}
    </Loaded>
  );
}
