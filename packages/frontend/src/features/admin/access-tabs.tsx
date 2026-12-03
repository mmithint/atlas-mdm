import { useState, type FormEvent } from 'react';

import { button, input } from '@/components/ui';

import {
  ROLE_FLAGS,
  loadAssignments,
  loadGroups,
  loadPeople,
  loadRoles,
  saveAssignment,
  saveRole,
  setMembership,
  type AdminAssignment,
  type AdminRole,
  type AssignmentInput,
} from './admin-api';
import { ActiveBadge, Loaded, Panel, SaveError, StatusBadge, Table, cellClass, rowClass } from './admin-ui';
import { useLoad, useSave } from './use-load';

// ---------------------------------------------------------------------------------------------------------------------
// ADM-02, ADM-03 Groups and membership
// ---------------------------------------------------------------------------------------------------------------------

/** The 19 groups (read-only, D-74) and who is in each; members are added and removed here (ADM-02). */
export function GroupsTab() {
  const groups = useLoad(loadGroups);
  const people = useLoad(loadPeople);
  const save = useSave();
  const [open, setOpen] = useState<string | null>(null);
  const [adding, setAdding] = useState('');

  const change = async (groupKey: string, email: string, isMember: boolean) => {
    if (await save.run(() => setMembership(groupKey, email, isMember))) {
      setAdding('');
      groups.reload();
    }
  };

  return (
    <Loaded state={groups.state} onRetry={groups.reload}>
      {(data) => (
        <Panel
          title={`Groups (${data.groups.length})`}
          hint="The group list is not linked to Microsoft Entra and is not edited here (D-74). Approval needs membership of the routed group, so this is where approvers are set up. 'Can sign in' counts members who are registered."
        >
          <div className="p-100">
            <SaveError message={save.error} />
          </div>
          <Table scrollable head={['Group', 'Roles', 'Members', 'Can sign in', 'Status', '']} empty={data.groups.length === 0 ? 'No groups.' : null}>
            {data.groups.map((g) => {
              const members = data.memberships.filter((m) => m.groupKey === g.groupKey && m.isActive);
              const isOpen = open === g.groupKey;
              const candidates =
                people.state.status === 'ready'
                  ? people.state.data.people.filter((p) => p.status !== 'INACTIVE' && !members.some((m) => m.email === p.email))
                  : [];
              return (
                <tr key={g.groupKey} className={rowClass}>
                  <td className={cellClass}>
                    <span className="font-medium">{g.displayName}</span>
                    <span className="block text-muted-foreground">{g.groupKey}</span>
                    {isOpen ? (
                      <div className="mt-200 space-y-100">
                        {members.length === 0 ? <p className="text-muted-foreground">No members.</p> : null}
                        {members.map((m) => (
                          <p key={m.email} className="flex flex-wrap items-center gap-200">
                            {m.email} <StatusBadge status={m.personStatus} />
                            <button type="button" className={button.small} disabled={save.busy} onClick={() => void change(g.groupKey, m.email, false)}>
                              Remove
                            </button>
                          </p>
                        ))}
                        {g.isActive ? (
                          <p className="flex flex-wrap items-center gap-200">
                            <select className={input} value={adding} onChange={(e) => setAdding(e.target.value)} aria-label={`Add a member to ${g.displayName}`}>
                              <option value="">Add a person</option>
                              {candidates.map((p) => (
                                <option key={p.email} value={p.email}>
                                  {p.email}
                                </option>
                              ))}
                            </select>
                            <button type="button" className={button.small} disabled={save.busy || adding === ''} onClick={() => void change(g.groupKey, adding, true)}>
                              Add
                            </button>
                          </p>
                        ) : null}
                      </div>
                    ) : null}
                  </td>
                  <td className={cellClass}>{g.roles}</td>
                  <td className={cellClass}>{g.activeMemberCount}</td>
                  <td className={cellClass}>{g.registeredMemberCount}</td>
                  <td className={cellClass}>
                    <ActiveBadge active={g.isActive} />
                  </td>
                  <td className={cellClass}>
                    <button type="button" className={button.small} onClick={() => setOpen(isOpen ? null : g.groupKey)} aria-expanded={isOpen}>
                      {isOpen ? 'Close' : 'Members'}
                    </button>
                  </td>
                </tr>
              );
            })}
          </Table>
        </Panel>
      )}
    </Loaded>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-04 Role assignments
// ---------------------------------------------------------------------------------------------------------------------

const BLANK_ASSIGNMENT: AssignmentInput = {
  assignmentId: 0,
  principalType: 'GROUP',
  principalKey: '',
  roleName: '',
  scopeType: 'ALL_ORCM',
  profitCenters: [],
  plannerGroup: '',
};

/** Roles given to a group or one person, with a scope (all ORCM or a list of profit centres). */
export function AssignmentsTab({ forPerson }: { forPerson: string | null }) {
  const data = useLoad(loadAssignments);
  const roles = useLoad(loadRoles);
  const groups = useLoad(loadGroups);
  const people = useLoad(loadPeople);
  const save = useSave();
  const [form, setForm] = useState<AssignmentInput | null>(
    forPerson ? { ...BLANK_ASSIGNMENT, principalType: 'USER', principalKey: forPerson } : null
  );

  const edit = (a: AdminAssignment) =>
    setForm({
      assignmentId: a.assignmentId,
      principalType: a.principalType === 'USER' ? 'USER' : 'GROUP',
      principalKey: a.principalKey,
      roleName: a.roleName,
      scopeType: a.scopeType === 'PROFIT_CENTER_LIST' ? 'PROFIT_CENTER_LIST' : 'ALL_ORCM',
      profitCenters: a.profitCenters,
      plannerGroup: a.plannerGroupDescription ?? '',
    });

  const toggle = async (a: AdminAssignment) => {
    if (await save.run(() => saveAssignment(a.isActive ? 'DEACTIVATE' : 'REACTIVATE', { ...BLANK_ASSIGNMENT, assignmentId: a.assignmentId }))) data.reload();
  };

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!form) return;
    const mode = form.assignmentId === 0 ? 'CREATE' : 'UPDATE';
    const body = form.scopeType === 'ALL_ORCM' ? { ...form, profitCenters: [] } : form;
    if (await save.run(() => saveAssignment(mode, body))) {
      setForm(null);
      data.reload();
    }
  };

  const roleNames = roles.state.status === 'ready' ? roles.state.data.roles.filter((r) => r.isActive).map((r) => r.roleName) : [];
  const groupKeys = groups.state.status === 'ready' ? groups.state.data.groups.filter((g) => g.isActive).map((g) => g.groupKey) : [];
  const emails = people.state.status === 'ready' ? people.state.data.people.map((p) => p.email) : [];

  return (
    <Loaded state={data.state} onRetry={data.reload}>
      {(d) => (
        <div className="space-y-600">
          {form ? (
            <Panel title={form.assignmentId === 0 ? 'New role assignment' : `Change assignment ${form.assignmentId}`}>
              <form onSubmit={(e) => void submit(e)} className="space-y-300 p-400">
                <div className="grid gap-300 md:grid-cols-3">
                  <label className="block text-300">
                    Given to
                    <select
                      className={`${input} mt-100 block w-full`}
                      value={form.principalType}
                      disabled={form.assignmentId !== 0}
                      onChange={(e) => setForm({ ...form, principalType: e.target.value === 'USER' ? 'USER' : 'GROUP', principalKey: '' })}
                    >
                      <option value="GROUP">A group</option>
                      <option value="USER">One person</option>
                    </select>
                  </label>
                  <label className="block text-300">
                    {form.principalType === 'USER' ? 'Person' : 'Group'}
                    <select
                      className={`${input} mt-100 block w-full`}
                      value={form.principalKey}
                      disabled={form.assignmentId !== 0}
                      onChange={(e) => setForm({ ...form, principalKey: e.target.value })}
                    >
                      <option value="">Pick one</option>
                      {(form.principalType === 'USER' ? emails : groupKeys).map((k) => (
                        <option key={k} value={k}>
                          {k}
                        </option>
                      ))}
                      {form.principalKey !== '' && !(form.principalType === 'USER' ? emails : groupKeys).includes(form.principalKey) ? (
                        <option value={form.principalKey}>{form.principalKey}</option>
                      ) : null}
                    </select>
                  </label>
                  <label className="block text-300">
                    Role
                    <select className={`${input} mt-100 block w-full`} value={form.roleName} onChange={(e) => setForm({ ...form, roleName: e.target.value })}>
                      <option value="">Pick a role</option>
                      {roleNames.map((r) => (
                        <option key={r} value={r}>
                          {r}
                        </option>
                      ))}
                    </select>
                  </label>
                </div>
                <fieldset>
                  <legend className="text-300">Scope</legend>
                  <label className="mr-400 inline-flex items-center gap-100 text-300">
                    <input type="radio" checked={form.scopeType === 'ALL_ORCM'} onChange={() => setForm({ ...form, scopeType: 'ALL_ORCM' })} /> All ORCM
                  </label>
                  <label className="inline-flex items-center gap-100 text-300">
                    <input type="radio" checked={form.scopeType === 'PROFIT_CENTER_LIST'} onChange={() => setForm({ ...form, scopeType: 'PROFIT_CENTER_LIST' })} /> These
                    profit centres
                  </label>
                  {form.scopeType === 'PROFIT_CENTER_LIST' ? (
                    <div className="mt-200 flex flex-wrap gap-x-400 gap-y-100">
                      {d.profitCenters.map((pc) => (
                        <label key={pc} className="inline-flex items-center gap-100 text-300">
                          <input
                            type="checkbox"
                            checked={form.profitCenters.includes(pc)}
                            onChange={(e) =>
                              setForm({ ...form, profitCenters: e.target.checked ? [...form.profitCenters, pc] : form.profitCenters.filter((x) => x !== pc) })
                            }
                          />
                          {pc}
                        </label>
                      ))}
                    </div>
                  ) : null}
                </fieldset>
                <SaveError message={save.error} />
                <div className="flex gap-200">
                  <button type="submit" className={button.primary} disabled={save.busy || form.principalKey === '' || form.roleName === ''}>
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
            title={`Role assignments (${d.assignments.length})`}
            hint="The 11th profit centre (OP EOR MS SOURCE FLD) is added to a scope here once gold carries it (D-52)."
            actions={
              <button type="button" className={button.small} onClick={() => setForm({ ...BLANK_ASSIGNMENT })}>
                New assignment
              </button>
            }
          >
            {form ? null : (
              <div className="p-100">
                <SaveError message={save.error} />
              </div>
            )}
            <Table scrollable head={['Role', 'Given to', 'Scope', 'Status', '']} empty={d.assignments.length === 0 ? 'No role assignments.' : null}>
              {d.assignments.map((a) => (
                <tr key={a.assignmentId} className={rowClass}>
                  <td className={cellClass}>{a.roleName}</td>
                  <td className={cellClass}>
                    {a.principalType === 'USER' ? 'Person ' : 'Group '}
                    {a.principalKey}
                  </td>
                  <td className={cellClass}>{a.scopeType === 'ALL_ORCM' ? 'All ORCM' : a.profitCenters.join(', ')}</td>
                  <td className={cellClass}>
                    <ActiveBadge active={a.isActive} />
                  </td>
                  <td className={`${cellClass} whitespace-nowrap`}>
                    <button type="button" className={button.small} onClick={() => edit(a)}>
                      Change
                    </button>{' '}
                    <button type="button" className={a.isActive ? button.dangerOutline : button.small} disabled={save.busy} onClick={() => void toggle(a)}>
                      {a.isActive ? 'Deactivate' : 'Reactivate'}
                    </button>
                  </td>
                </tr>
              ))}
            </Table>
          </Panel>
        </div>
      )}
    </Loaded>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-05 Roles
// ---------------------------------------------------------------------------------------------------------------------

interface RoleForm {
  isNew: boolean;
  roleName: string;
  description: string;
  flags: readonly string[];
}

/** The roles and their nine permissions; role aliases read-only. GeneralViewer cannot be switched off (D-106). */
export function RolesTab() {
  const data = useLoad(loadRoles);
  const save = useSave();
  const [form, setForm] = useState<RoleForm | null>(null);

  const edit = (r: AdminRole) => setForm({ isNew: false, roleName: r.roleName, description: r.description ?? '', flags: r.flags });
  const toggle = async (r: AdminRole) => {
    if (await save.run(() => saveRole(r.isActive ? 'DEACTIVATE' : 'REACTIVATE', r.roleName))) data.reload();
  };
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (!form) return;
    if (await save.run(() => saveRole(form.isNew ? 'CREATE' : 'UPDATE', form.roleName.trim(), form.description, form.flags))) {
      setForm(null);
      data.reload();
    }
  };

  return (
    <Loaded state={data.state} onRetry={data.reload}>
      {(d) => (
        <div className="space-y-600">
          {form ? (
            <Panel title={form.isNew ? 'New role' : `Change role ${form.roleName}`}>
              <form onSubmit={(e) => void submit(e)} className="space-y-300 p-400">
                <div className="grid gap-300 md:grid-cols-2">
                  <label className="block text-300">
                    Name
                    <input
                      className={`${input} mt-100 block w-full`}
                      maxLength={64}
                      required
                      disabled={!form.isNew}
                      value={form.roleName}
                      onChange={(e) => setForm({ ...form, roleName: e.target.value })}
                    />
                  </label>
                  <label className="block text-300">
                    Description
                    <input className={`${input} mt-100 block w-full`} maxLength={400} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} />
                  </label>
                </div>
                <fieldset>
                  <legend className="text-300">Permissions</legend>
                  <div className="mt-100 flex flex-wrap gap-x-400 gap-y-100">
                    {ROLE_FLAGS.map(({ flag, label }) => (
                      <label key={flag} className="inline-flex items-center gap-100 text-300">
                        <input
                          type="checkbox"
                          checked={form.flags.includes(flag)}
                          onChange={(e) => setForm({ ...form, flags: e.target.checked ? [...form.flags, flag] : form.flags.filter((f) => f !== flag) })}
                        />
                        {label}
                      </label>
                    ))}
                  </div>
                </fieldset>
                <SaveError message={save.error} />
                <div className="flex gap-200">
                  <button type="submit" className={button.primary} disabled={save.busy || form.roleName.trim() === ''}>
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
            title={`Roles (${d.roles.length})`}
            hint="A change applies at once to everyone holding the role. Removing the admin permission from the last role that gives it is refused."
            actions={
              <button type="button" className={button.small} onClick={() => setForm({ isNew: true, roleName: '', description: '', flags: ['can_view', 'can_submit_requests'] })}>
                New role
              </button>
            }
          >
            {form ? null : (
              <div className="p-100">
                <SaveError message={save.error} />
              </div>
            )}
            <Table scrollable head={['Role', 'Permissions', 'Assignments', 'Status', '']}>
              {d.roles.map((r) => (
                <tr key={r.roleName} className={rowClass}>
                  <td className={cellClass}>
                    <span className="font-medium">{r.roleName}</span>
                    {r.description ? <span className="block text-muted-foreground">{r.description}</span> : null}
                  </td>
                  <td className={cellClass}>{ROLE_FLAGS.filter((f) => r.flags.includes(f.flag)).map((f) => f.label).join(', ')}</td>
                  <td className={cellClass}>{r.assignmentCount}</td>
                  <td className={cellClass}>
                    <ActiveBadge active={r.isActive} />
                  </td>
                  <td className={`${cellClass} whitespace-nowrap`}>
                    <button type="button" className={button.small} onClick={() => edit(r)}>
                      Change
                    </button>{' '}
                    {r.roleName === 'GeneralViewer' ? null : (
                      <button type="button" className={r.isActive ? button.dangerOutline : button.small} disabled={save.busy} onClick={() => void toggle(r)}>
                        {r.isActive ? 'Deactivate' : 'Reactivate'}
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </Table>
          </Panel>
          {/* <Panel title="Role aliases" hint="Names the client's routes use that are not roles; each resolves to a role. Read-only.">
            <Table head={['Alias', 'Role', 'Note']} empty={d.aliases.length === 0 ? 'No aliases.' : null}>
              {d.aliases.map((a) => (
                <tr key={a.aliasName} className={rowClass}>
                  <td className={cellClass}>{a.aliasName}</td>
                  <td className={cellClass}>{a.roleName}</td>
                  <td className={cellClass}>
                    {a.isAssumption ? 'Assumption' : ''} {a.relatedQuestion ?? ''} {a.note ?? ''}
                  </td>
                </tr>
              ))}
            </Table>
          </Panel> */}
        </div>
      )}
    </Loaded>
  );
}
