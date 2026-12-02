import { KeyRound, Link2, Pencil, Plus, Power, RotateCcw, ShieldCheck, UserMinus, Users } from 'lucide-react';
import { useState } from 'react';

import { Modal } from '@/components/modal.component';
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
  type AdminGroups,
  type AdminRole,
  type AssignmentInput,
} from './admin-api';
import {
  ActiveBadge,
  AdminModal,
  CheckList,
  Chips,
  Field,
  FilterSelect,
  IconAction,
  Loaded,
  Paged,
  Panel,
  SaveError,
  SearchBox,
  SectionHeader,
  StatusBadge,
  Table,
  TwoLine,
  actionCellClass,
  cellClass,
  fieldInput,
  matches,
  rowClass,
  useConfirm,
} from './admin-ui';
import { useLoad, useSave } from './use-load';

const ACTIVE_FILTER = [
  { value: '', label: 'Active and inactive' },
  { value: 'active', label: 'Active' },
  { value: 'inactive', label: 'Inactive' },
];
const byActive = (filter: string, isActive: boolean) => filter === '' || (filter === 'active') === isActive;

// ---------------------------------------------------------------------------------------------------------------------
// ADM-02, ADM-03 Groups and membership
// ---------------------------------------------------------------------------------------------------------------------

/** The 19 groups (read-only, D-74) and who is in each; members are added and removed here (ADM-02). */
export function GroupsTab() {
  const groups = useLoad(loadGroups);
  const people = useLoad(loadPeople);
  const [query, setQuery] = useState('');
  const [open, setOpen] = useState<string | null>(null);

  return (
    <>
      <SectionHeader
        title="Groups"
        description="Approvers are set up here: approval needs membership of the group a request is routed to."
        info="The group list is not linked to Microsoft Entra and is not edited here (D-74). 'Can sign in' counts members who are registered."
      />
      <Loaded state={groups.state} onRetry={groups.reload}>
        {(data) => {
          const shown = data.groups.filter((g) => matches(query, g.displayName, g.groupKey, g.roles));
          const selected = data.groups.find((g) => g.groupKey === open) ?? null;
          return (
            <>
              <Panel
                title="Groups"
                icon={<Users aria-hidden="true" className="icon-size-200" />}
                count={shown.length === data.groups.length ? data.groups.length : `${shown.length} of ${data.groups.length}`}
                toolbar={<SearchBox value={query} onChange={setQuery} placeholder="Search group or role" />}
              >
                <Paged rows={shown} resetKey={query}>
                  {(pageRows, pager) => (
                    <>
                      <Table
                        head={['Group', 'Roles', 'Members', 'Can sign in', 'Status', '']}
                        align={['left', 'left', 'right', 'right', 'left', 'right']}
                        empty={data.groups.length === 0 ? 'No groups.' : shown.length === 0 ? 'No group matches the search.' : null}
                      >
                        {pageRows.map((g) => (
                          <tr key={g.groupKey} className={rowClass}>
                            <td className={cellClass}>
                              <TwoLine main={g.displayName} sub={g.displayName !== g.groupKey ? g.groupKey : null} />
                            </td>
                            <td className={cellClass}>
                              <Chips items={g.roles ? g.roles.split(',').map((s) => s.trim()) : []} />
                            </td>
                            <td className={`${cellClass} text-right tabular-nums`}>{g.activeMemberCount}</td>
                            <td className={`${cellClass} text-right tabular-nums`}>{g.registeredMemberCount}</td>
                            <td className={cellClass}>
                              <ActiveBadge active={g.isActive} />
                            </td>
                            <td className={actionCellClass}>
                              <button type="button" className={button.small} onClick={() => setOpen(g.groupKey)}>
                                Members
                              </button>
                            </td>
                          </tr>
                        ))}
                      </Table>
                      {pager}
                    </>
                  )}
                </Paged>
              </Panel>
              {selected ? (
                <MembersDialog
                  group={selected}
                  memberships={data.memberships}
                  candidates={people.state.status === 'ready' ? people.state.data.people.filter((p) => p.status !== 'INACTIVE').map((p) => p.email) : []}
                  onChanged={groups.reload}
                  onClose={() => setOpen(null)}
                />
              ) : null}
            </>
          );
        }}
      </Loaded>
    </>
  );
}

function MembersDialog({
  group,
  memberships,
  candidates,
  onChanged,
  onClose,
}: {
  group: AdminGroups['groups'][number];
  memberships: AdminGroups['memberships'];
  candidates: readonly string[];
  onChanged: () => void;
  onClose: () => void;
}) {
  const save = useSave();
  const [adding, setAdding] = useState('');
  const members = memberships.filter((m) => m.groupKey === group.groupKey && m.isActive);
  const free = candidates.filter((email) => !members.some((m) => m.email === email));

  const change = async (email: string, isMember: boolean) => {
    if (await save.run(() => setMembership(group.groupKey, email, isMember))) {
      setAdding('');
      onChanged();
    }
  };

  return (
    <Modal
      title={`Members of ${group.displayName}`}
      onClose={onClose}
      busy={save.busy}
      size="lg"
      footer={
        <button type="button" className={button.secondary} onClick={onClose} disabled={save.busy}>
          Done
        </button>
      }
    >
      <div className="space-y-400">
        {group.isActive ? (
          <div className="flex flex-wrap items-end gap-200">
            <Field label="Add a person" className="min-w-0 flex-1">
              <select className={fieldInput} value={adding} onChange={(e) => setAdding(e.target.value)}>
                <option value="">Pick a person</option>
                {free.map((email) => (
                  <option key={email} value={email}>
                    {email}
                  </option>
                ))}
              </select>
            </Field>
            <button type="button" className={button.primary} disabled={save.busy || adding === ''} onClick={() => void change(adding, true)}>
              <Plus aria-hidden="true" className="icon-size-200" />
              Add
            </button>
          </div>
        ) : (
          <p className="text-300 text-muted-foreground">This group is inactive, so nobody can be added.</p>
        )}
        <SaveError message={save.error} />
        <div className="overflow-hidden rounded-lg border border-border">
          {members.length === 0 ? (
            <p className="px-400 py-600 text-center text-300 text-muted-foreground">No members yet.</p>
          ) : (
            <ul className="divide-y divide-divider">
              {members.map((m) => (
                <li key={m.email} className="flex items-center gap-300 px-400 py-300 text-300">
                  <div className="min-w-0 flex-1">
                    <TwoLine main={m.displayName ?? m.email} sub={m.displayName ? m.email : null} />
                  </div>
                  <StatusBadge status={m.personStatus} />
                  <IconAction label={`Remove ${m.email}`} danger icon={<UserMinus aria-hidden="true" className="icon-size-200" />} disabled={save.busy} onClick={() => void change(m.email, false)} />
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>
    </Modal>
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
  const confirm = useConfirm();
  const [query, setQuery] = useState(forPerson ?? '');
  const [status, setStatus] = useState('');
  const [form, setForm] = useState<AssignmentInput | null>(forPerson ? { ...BLANK_ASSIGNMENT, principalType: 'USER', principalKey: forPerson } : null);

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
    if (
      await save.run(() =>
        saveAssignment(a.isActive ? 'DEACTIVATE' : 'REACTIVATE', {
          ...BLANK_ASSIGNMENT,
          assignmentId: a.assignmentId,
        }),
      )
    )
      data.reload();
  };

  const submit = async () => {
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
    <>
      {confirm.dialog}
      <SectionHeader
        title="Role assignments"
        description="Which group or person holds which role, and in which profit centres."
        info="The 11th profit centre (OP EOR MS SOURCE FLD) is added to a scope here once gold carries it (D-52)."
        actions={
          <button type="button" className={button.primary} onClick={() => setForm({ ...BLANK_ASSIGNMENT })}>
            <Plus aria-hidden="true" className="icon-size-200" />
            New assignment
          </button>
        }
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const shown = d.assignments.filter((a) => byActive(status, a.isActive) && matches(query, a.roleName, a.principalKey, a.principalDisplayName, ...a.profitCenters));
          return (
            <>
              <Panel
                title="Assignments"
                icon={<Link2 aria-hidden="true" className="icon-size-200" />}
                count={shown.length === d.assignments.length ? d.assignments.length : `${shown.length} of ${d.assignments.length}`}
                toolbar={
                  <>
                    <SearchBox value={query} onChange={setQuery} placeholder="Search role, group, person or profit centre" />
                    <FilterSelect label="Status" value={status} onChange={setStatus} options={ACTIVE_FILTER} />
                  </>
                }
              >
                {save.error && !form ? (
                  <div className="px-500 pb-300">
                    <SaveError message={save.error} />
                  </div>
                ) : null}
                <Paged rows={shown} resetKey={`${query}|${status}`}>
                  {(pageRows, pager) => (
                    <>
                      <Table head={['Role', 'Given to', 'Scope', 'Status', '']} empty={d.assignments.length === 0 ? 'No role assignments.' : shown.length === 0 ? 'No assignment matches.' : null}>
                        {pageRows.map((a) => (
                          <tr key={a.assignmentId} className={rowClass}>
                            <td className={`${cellClass} font-medium`}>{a.roleName}</td>
                            <td className={cellClass}>
                              <TwoLine main={a.principalDisplayName ?? a.principalKey} sub={a.principalType === 'USER' ? 'Person' : 'Group'} />
                            </td>
                            <td className={cellClass}>{a.scopeType === 'ALL_ORCM' ? <span className="text-muted-foreground">All ORCM</span> : <Chips items={a.profitCenters} max={3} />}</td>
                            <td className={cellClass}>
                              <ActiveBadge active={a.isActive} />
                            </td>
                            <td className={actionCellClass}>
                              <IconAction label={`Change ${a.roleName} for ${a.principalKey}`} icon={<Pencil aria-hidden="true" className="icon-size-200" />} onClick={() => edit(a)} />
                              {a.isActive ? (
                                <IconAction
                                  label="Deactivate"
                                  danger
                                  icon={<Power aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: a.isActive ? 'Deactivate this assignment?' : 'Reactivate this assignment?',
                                      body: `${a.roleName} for ${a.principalDisplayName ?? a.principalKey}. ${a.isActive ? 'They lose what the role allows until it is reactivated.' : 'They get what the role allows again.'}`,
                                      confirmLabel: a.isActive ? 'Deactivate' : 'Reactivate',
                                      danger: a.isActive,
                                      onConfirm: () => toggle(a),
                                    })
                                  }
                                />
                              ) : (
                                <IconAction
                                  label="Reactivate"
                                  icon={<RotateCcw aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: a.isActive ? 'Deactivate this assignment?' : 'Reactivate this assignment?',
                                      body: `${a.roleName} for ${a.principalDisplayName ?? a.principalKey}. ${a.isActive ? 'They lose what the role allows until it is reactivated.' : 'They get what the role allows again.'}`,
                                      confirmLabel: a.isActive ? 'Deactivate' : 'Reactivate',
                                      danger: a.isActive,
                                      onConfirm: () => toggle(a),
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
                  title={form.assignmentId === 0 ? 'New role assignment' : `Change assignment ${form.assignmentId}`}
                  submitLabel="Save assignment"
                  onSubmit={() => void submit()}
                  onClose={() => {
                    setForm(null);
                    save.clear();
                  }}
                  busy={save.busy}
                  canSubmit={form.principalKey !== '' && form.roleName !== ''}
                  error={save.error}
                  size="lg"
                >
                  <div className="grid gap-400 sm:grid-cols-3">
                    <Field label="Given to">
                      <select
                        className={fieldInput}
                        value={form.principalType}
                        disabled={form.assignmentId !== 0}
                        onChange={(e) =>
                          setForm({
                            ...form,
                            principalType: e.target.value === 'USER' ? 'USER' : 'GROUP',
                            principalKey: '',
                          })
                        }
                      >
                        <option value="GROUP">A group</option>
                        <option value="USER">One person</option>
                      </select>
                    </Field>
                    <Field label={form.principalType === 'USER' ? 'Person' : 'Group'}>
                      <select className={fieldInput} value={form.principalKey} disabled={form.assignmentId !== 0} onChange={(e) => setForm({ ...form, principalKey: e.target.value })}>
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
                    </Field>
                    <Field label="Role">
                      <select className={fieldInput} value={form.roleName} onChange={(e) => setForm({ ...form, roleName: e.target.value })}>
                        <option value="">Pick a role</option>
                        {roleNames.map((r) => (
                          <option key={r} value={r}>
                            {r}
                          </option>
                        ))}
                      </select>
                    </Field>
                  </div>
                  <fieldset className="space-y-200">
                    <legend className="text-300 font-medium">Scope</legend>
                    <div className="flex flex-wrap gap-400">
                      <label className="inline-flex cursor-pointer items-center gap-200 text-300">
                        <input type="radio" className="size-4 cursor-pointer" checked={form.scopeType === 'ALL_ORCM'} onChange={() => setForm({ ...form, scopeType: 'ALL_ORCM' })} />
                        All ORCM
                      </label>
                      <label className="inline-flex cursor-pointer items-center gap-200 text-300">
                        <input
                          type="radio"
                          className="size-4 cursor-pointer"
                          checked={form.scopeType === 'PROFIT_CENTER_LIST'}
                          onChange={() =>
                            setForm({
                              ...form,
                              scopeType: 'PROFIT_CENTER_LIST',
                            })
                          }
                        />
                        These profit centres
                      </label>
                    </div>
                  </fieldset>
                  {form.scopeType === 'PROFIT_CENTER_LIST' ? (
                    <CheckList
                      legend={`Profit centres${form.profitCenters.length ? ` (${form.profitCenters.length})` : ''}`}
                      items={d.profitCenters.map((pc) => ({
                        value: pc,
                        label: pc,
                      }))}
                      chosen={form.profitCenters}
                      onChange={(next) => setForm({ ...form, profitCenters: next })}
                    />
                  ) : null}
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
// ADM-05 Roles
// ---------------------------------------------------------------------------------------------------------------------

interface RoleForm {
  isNew: boolean;
  roleName: string;
  description: string;
  flags: string[];
}

/** The roles and their nine permissions; role aliases read-only. GeneralViewer cannot be switched off (D-106). */
export function RolesTab() {
  const data = useLoad(loadRoles);
  const save = useSave();
  const confirm = useConfirm();
  const [query, setQuery] = useState('');
  const [form, setForm] = useState<RoleForm | null>(null);

  const edit = (r: AdminRole) =>
    setForm({
      isNew: false,
      roleName: r.roleName,
      description: r.description ?? '',
      flags: [...r.flags],
    });
  const toggle = async (r: AdminRole) => {
    if (await save.run(() => saveRole(r.isActive ? 'DEACTIVATE' : 'REACTIVATE', r.roleName))) data.reload();
  };
  const submit = async () => {
    if (!form) return;
    if (await save.run(() => saveRole(form.isNew ? 'CREATE' : 'UPDATE', form.roleName.trim(), form.description, form.flags))) {
      setForm(null);
      data.reload();
    }
  };
  const flagLabels = (flags: readonly string[]) => ROLE_FLAGS.filter((f) => flags.includes(f.flag)).map((f) => f.label);

  return (
    <>
      {confirm.dialog}
      <SectionHeader
        title="Roles & permissions" /* renamed label, was "Roles" */
        description="What each role may do. A change applies at once to everyone holding the role."
        info="Removing the admin permission from the last role that gives it is refused. GeneralViewer cannot be switched off."
        actions={
          <button
            type="button"
            className={button.primary}
            onClick={() =>
              setForm({
                isNew: true,
                roleName: '',
                description: '',
                flags: ['can_view', 'can_submit_requests'],
              })
            }
          >
            <Plus aria-hidden="true" className="icon-size-200" />
            New role
          </button>
        }
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const shown = d.roles.filter((r) => matches(query, r.roleName, r.description, ...flagLabels(r.flags)));
          return (
            <>
              <Panel
                title="Roles"
                icon={<ShieldCheck aria-hidden="true" className="icon-size-200" />}
                count={shown.length === d.roles.length ? d.roles.length : `${shown.length} of ${d.roles.length}`}
                toolbar={<SearchBox value={query} onChange={setQuery} placeholder="Search role or permission" />}
              >
                {save.error && !form ? (
                  <div className="px-500 pb-300">
                    <SaveError message={save.error} />
                  </div>
                ) : null}
                <Paged rows={shown} resetKey={query}>
                  {(pageRows, pager) => (
                    <>
                      <Table head={['Role', 'Permissions', 'Assignments', 'Status', '']} align={['left', 'left', 'right', 'left', 'right']} empty={shown.length === 0 ? 'No role matches.' : null}>
                        {pageRows.map((r) => (
                          <tr key={r.roleName} className={rowClass}>
                            <td className={`${cellClass} max-w-md`}>
                              <TwoLine main={r.roleName} sub={r.description} />
                            </td>
                            <td className={cellClass}>
                              <Chips items={flagLabels(r.flags)} max={3} empty="No permissions" />
                            </td>
                            <td className={`${cellClass} text-right tabular-nums`}>{r.assignmentCount}</td>
                            <td className={cellClass}>
                              <ActiveBadge active={r.isActive} />
                            </td>
                            <td className={actionCellClass}>
                              <IconAction label={`Change ${r.roleName}`} icon={<Pencil aria-hidden="true" className="icon-size-200" />} onClick={() => edit(r)} />
                              {r.roleName === 'GeneralViewer' ? (
                                <span className="inline-block w-700" />
                              ) : r.isActive ? (
                                <IconAction
                                  label={`Deactivate ${r.roleName}`}
                                  danger
                                  icon={<Power aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: r.isActive ? `Deactivate ${r.roleName}?` : `Reactivate ${r.roleName}?`,
                                      body: r.isActive
                                        ? `Everyone holding ${r.roleName} loses its permissions at once, until it is reactivated.`
                                        : `Everyone holding ${r.roleName} gets its permissions back.`,
                                      confirmLabel: r.isActive ? 'Deactivate role' : 'Reactivate role',
                                      danger: r.isActive,
                                      onConfirm: () => toggle(r),
                                    })
                                  }
                                />
                              ) : (
                                <IconAction
                                  label={`Reactivate ${r.roleName}`}
                                  icon={<RotateCcw aria-hidden="true" className="icon-size-200" />}
                                  disabled={save.busy}
                                  onClick={() =>
                                    confirm.ask({
                                      title: r.isActive ? `Deactivate ${r.roleName}?` : `Reactivate ${r.roleName}?`,
                                      body: r.isActive
                                        ? `Everyone holding ${r.roleName} loses its permissions at once, until it is reactivated.`
                                        : `Everyone holding ${r.roleName} gets its permissions back.`,
                                      confirmLabel: r.isActive ? 'Deactivate role' : 'Reactivate role',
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
              <Panel
                title="Role aliases"
                icon={<KeyRound aria-hidden="true" className="icon-size-200" />}
                count={d.aliases.length}
                info="Names the client's routes use that are not roles; each resolves to a role. Read-only."
              >
                <Table head={['Alias', 'Resolves to', 'Note']} empty={d.aliases.length === 0 ? 'No aliases.' : null}>
                  {d.aliases.map((a) => (
                    <tr key={a.aliasName} className={rowClass}>
                      <td className={`${cellClass} font-medium`}>{a.aliasName}</td>
                      <td className={cellClass}>{a.roleName}</td>
                      <td className={`${cellClass} text-muted-foreground`}>{[a.isAssumption ? 'Assumption' : null, a.relatedQuestion, a.note].filter(Boolean).join(' · ')}</td>
                    </tr>
                  ))}
                </Table>
              </Panel>
              {form ? (
                <AdminModal
                  title={form.isNew ? 'New role' : `Change role ${form.roleName}`}
                  submitLabel={form.isNew ? 'Create role' : 'Save role'}
                  onSubmit={() => void submit()}
                  onClose={() => {
                    setForm(null);
                    save.clear();
                  }}
                  busy={save.busy}
                  canSubmit={form.roleName.trim() !== ''}
                  error={save.error}
                  size="lg"
                >
                  <div className="grid gap-400 sm:grid-cols-2">
                    <Field label="Name">
                      <input className={fieldInput} maxLength={64} required disabled={!form.isNew} value={form.roleName} onChange={(e) => setForm({ ...form, roleName: e.target.value })} />
                    </Field>
                    <Field label="Description">
                      <input className={`${input} block w-full`} maxLength={400} value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} />
                    </Field>
                  </div>
                  <CheckList
                    legend="Permissions"
                    items={ROLE_FLAGS.map((f) => ({
                      value: f.flag,
                      label: f.label,
                    }))}
                    chosen={form.flags}
                    onChange={(next) => setForm({ ...form, flags: next })}
                  />
                </AdminModal>
              ) : null}
            </>
          );
        }}
      </Loaded>
    </>
  );
}
