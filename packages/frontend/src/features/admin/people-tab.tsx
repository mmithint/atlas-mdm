import { Inbox, UserCheck, UserPlus, UserX, Users } from 'lucide-react';
import { useState } from 'react';

import { button, input } from '@/components/ui';

import { decideAccessRequest, loadAssignments, loadGroups, loadPeople, loadRoles, savePerson, type AccessRequestRow, type AdminAssignment, type AdminPerson } from './admin-api';
import { DirectRolesPicker, GroupsPicker, ProfitCentresPicker } from './chip-picker.component';
import {
  AdminModal,
  CheckList,
  Chips,
  Field,
  FilterSelect,
  IconAction,
  Loaded,
  Notice,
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
import { useLoad, useSave, when } from './use-load';

/**
 * ADM-01 People: the section header with "Invite person" (the form opens in a pop-up, groups only, D-106), the access
 * requests to confirm, then every person known to the app. A person's direct roles are changed in their row (a
 * checklist that saves as role assignments for that person, so Role assignments shows them too; D-106).
 */
export function PeopleTab({ onGiveRole }: { onGiveRole: (email: string) => void }) {
  const people = useLoad(loadPeople);
  const groups = useLoad(loadGroups);
  const assignments = useLoad(loadAssignments);
  const roles = useLoad(loadRoles);
  const [inviting, setInviting] = useState(false);
  const [invited, setInvited] = useState<string | null>(null);
  const groupKeys = groups.state.status === 'ready' ? groups.state.data.groups.filter((g) => g.isActive).map((g) => g.groupKey) : [];

  return (
    <>
      <SectionHeader
        title="User management" /* renamed label, was "People" */
        description="Who can use ATLAS. Invite a person, confirm their access request, and manage their groups."
        info="A person is invited by e-mail with their groups. They then open ATLAS and press Request access; you confirm it here."
        actions={
          <button type="button" className={button.primary} onClick={() => setInviting(true)}>
            <UserPlus aria-hidden="true" className="icon-size-200" />
            Invite person
          </button>
        }
      />
      {invited ? (
        <Notice onDismiss={() => setInvited(null)}>
          <span className="font-medium">{invited}</span> is invited.{' '}
          <button type="button" className="font-medium underline underline-offset-2" onClick={() => onGiveRole(invited)}>
            Give a direct role
          </button>
        </Notice>
      ) : null}
      <Loaded state={people.state} onRetry={people.reload}>
        {(data) => (
          <>
            <AccessRequests rows={data.accessRequests} people={data.people} onChanged={people.reload} />
            <PeopleList
              people={data.people}
              onChanged={people.reload}
              picker={
                assignments.state.status === 'ready' && roles.state.status === 'ready' && groups.state.status === 'ready'
                  ? {
                      profitCenters: assignments.state.data.profitCenters,
                      groups: groups.state.data.groups.filter((g) => g.isActive).map((g) => ({ groupKey: g.groupKey, displayName: g.displayName, roles: g.roles })),
                      roles: roles.state.data.roles.filter((r) => r.isActive).map((r) => ({ roleName: r.roleName, description: r.description })),
                      assignments: assignments.state.data.assignments,
                      reload: () => {
                        people.reload();
                        assignments.reload();
                      },
                    }
                  : null
              }
            />
          </>
        )}
      </Loaded>
      {inviting ? (
        <InviteDialog
          groupKeys={groupKeys}
          onClose={() => setInviting(false)}
          onInvited={(mail) => {
            setInviting(false);
            setInvited(mail);
            people.reload();
          }}
        />
      ) : null}
    </>
  );
}

function AccessRequests({ rows, people, onChanged }: { rows: readonly AccessRequestRow[]; people: readonly AdminPerson[]; onChanged: () => void }) {
  const save = useSave();
  const pending = rows.filter((r) => r.status === 'PENDING');
  const invited = people.filter((p) => !p.isLinked && p.status !== 'INACTIVE');
  const [pick, setPick] = useState<Record<number, number>>({});

  const decide = async (row: AccessRequestRow, decision: 'CONFIRM' | 'REJECT') => {
    const identityId = decision === 'CONFIRM' ? (pick[row.accessRequestId] ?? row.matchedIdentityId ?? 0) : 0;
    if (await save.run(() => decideAccessRequest(row.accessRequestId, decision, identityId))) onChanged();
  };

  return (
    <Panel
      title="Access requests"
      icon={<Inbox aria-hidden="true" className="icon-size-200" />}
      count={`${pending.length} open`}
      info="A person who signed in but is not linked yet. The e-mail is what their browser reports: confirm only when it is the person you invited."
    >
      {save.error ? (
        <div className="px-500 pb-300">
          <SaveError message={save.error} />
        </div>
      ) : null}
      <Table head={['Person', 'Requested', 'Sign-in user id', 'Matches', '']} empty={pending.length === 0 ? 'No open access requests.' : null}>
        {pending.map((r) => (
          <tr key={r.accessRequestId} className={rowClass}>
            <td className={cellClass}>
              <TwoLine main={r.reportedName ?? r.reportedEmail} sub={r.reportedName ? r.reportedEmail : null} />
            </td>
            <td className={`${cellClass} whitespace-nowrap text-muted-foreground`}>{when(r.requestedAtUtc)}</td>
            <td className={cellClass}>
              <span className="id-plate">{r.userId}</span>
            </td>
            <td className={cellClass}>
              {r.matchedEmail ? (
                <span>
                  Invited as <span className="font-medium">{r.matchedEmail}</span>
                </span>
              ) : (
                <select
                  aria-label={`Link ${r.reportedEmail} to an invited person`}
                  className={input}
                  value={pick[r.accessRequestId] ?? 0}
                  onChange={(e) =>
                    setPick((p) => ({
                      ...p,
                      [r.accessRequestId]: Number(e.target.value),
                    }))
                  }
                >
                  <option value={0}>Matches nobody: link to…</option>
                  {invited.map((p) => (
                    <option key={p.identityId} value={p.identityId}>
                      {p.email}
                    </option>
                  ))}
                </select>
              )}
            </td>
            <td className={`${cellClass} whitespace-nowrap text-right`}>
              <span className="inline-flex gap-200">
                <button type="button" className={button.dangerOutline} disabled={save.busy} onClick={() => void decide(r, 'REJECT')}>
                  Reject
                </button>
                <button
                  type="button"
                  className={button.primary}
                  disabled={save.busy || (!r.matchedEmail && !pick[r.accessRequestId])}
                  title={!r.matchedEmail && !pick[r.accessRequestId] ? 'Pick the invited person this request belongs to first.' : undefined}
                  onClick={() => void decide(r, 'CONFIRM')}
                >
                  Confirm
                </button>
              </span>
            </td>
          </tr>
        ))}
      </Table>
    </Panel>
  );
}

const STATUS_FILTER = [
  { value: '', label: 'All' },
  { value: 'ACTIVE', label: 'Active' },
  { value: 'INVITED', label: 'Invited' },
  { value: 'INACTIVE', label: 'Inactive' },
];

function PeopleList({
  people,
  onChanged,
  picker,
}: {
  people: readonly AdminPerson[];
  onChanged: () => void;
  /** What the Groups and Direct roles dropdowns need; null until they have loaded (the chips show meanwhile). */
  picker: {
    profitCenters: readonly string[];
    groups: readonly { groupKey: string; displayName: string; roles: string }[];
    roles: readonly { roleName: string; description: string | null }[];
    assignments: readonly AdminAssignment[];
    reload: () => void;
  } | null;
}) {
  const save = useSave();
  const confirm = useConfirm();
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState('');
  const shown = people.filter((p) => (status === '' || p.status === status) && matches(query, p.email, p.displayName, ...p.groupKeys));

  const toggle = async (p: AdminPerson) => {
    if (await save.run(() => savePerson(p.status === 'INACTIVE' ? 'REACTIVATE' : 'DEACTIVATE', p.email))) onChanged();
  };

  // Deactivating or reactivating someone asks first.
  const askToggle = (p: AdminPerson) => {
    const off = p.status !== 'INACTIVE';
    const who = p.displayName ?? p.email;
    confirm.ask({
      title: off ? `Deactivate ${who}?` : `Reactivate ${who}?`,
      body: off
        ? `${who} will no longer be able to sign in to ATLAS. Their groups and roles are kept, so reactivating restores their access.`
        : `${who} will be able to sign in again, with the groups and roles they had.`,
      confirmLabel: off ? 'Deactivate user' : 'Reactivate user',
      danger: off,
      onConfirm: () => toggle(p),
    });
  };

  return (
    <>
      {confirm.dialog}
      <Panel
        title="Users" /* renamed label, was "People" */
        icon={<Users aria-hidden="true" className="icon-size-200" />}
        count={shown.length === people.length ? people.length : `${shown.length} of ${people.length}`}
        info="Deactivating keeps a person's groups and roles; reactivating restores them. The last active admin cannot be switched off."
        toolbar={
          <>
            <SearchBox value={query} onChange={setQuery} placeholder="Search name, e-mail or group" />
            <FilterSelect label="Status" value={status} onChange={setStatus} options={STATUS_FILTER} />
          </>
        }
      >
        {save.error ? (
          <div className="px-500 pb-300">
            <SaveError message={save.error} />
          </div>
        ) : null}
        <Paged rows={shown} resetKey={`${query}|${status}`}>
          {(pageRows, pager) => (
            <>
              <Table
                head={['Person', 'Status', 'Groups', 'Direct roles', 'Profit centres', '']}
                widths={['', '7rem', '19rem', '19rem', '17rem', '7rem']}
                empty={people.length === 0 ? 'Nobody yet.' : shown.length === 0 ? 'Nobody matches the search.' : null}
              >
                {pageRows.map((p) => (
                  <tr key={p.identityId} className={rowClass}>
                    <td className={cellClass}>
                      <TwoLine
                        main={
                          <span className="inline-flex flex-wrap items-center gap-200">
                            {p.displayName ?? p.email}
                            {p.isAdmin ? <span className="rounded-sm bg-info px-100 text-100 font-semibold uppercase tracking-wide text-info-foreground">Admin</span> : null}
                          </span>
                        }
                        sub={p.displayName ? p.email : null}
                      />
                    </td>
                    <td className={cellClass}>
                      <StatusBadge status={p.status} />
                    </td>
                    <td className={cellClass}>
                      {picker ? <GroupsPicker email={p.email} name={p.displayName ?? p.email} held={p.groupKeys} groups={picker.groups} onChanged={picker.reload} /> : <Chips items={p.groupKeys} />}
                    </td>
                    <td className={cellClass}>
                      {picker ? (
                        <DirectRolesPicker email={p.email} name={p.displayName ?? p.email} held={p.directRoles} roles={picker.roles} assignments={picker.assignments} onChanged={picker.reload} />
                      ) : (
                        <Chips items={p.directRoles} />
                      )}
                    </td>
                    <td className={cellClass}>
                      {picker ? (
                        <ProfitCentresPicker email={p.email} name={p.displayName ?? p.email} assignments={picker.assignments} profitCenters={picker.profitCenters} onChanged={picker.reload} />
                      ) : (
                        <span className="text-muted-foreground">—</span>
                      )}
                    </td>
                    <td className={actionCellClass}>
                      {p.status === 'INACTIVE' ? (
                        <IconAction label="Reactivate user" icon={<UserCheck aria-hidden="true" className="icon-size-200" />} disabled={save.busy} onClick={() => askToggle(p)} />
                      ) : (
                        <IconAction label="Deactivate user" danger icon={<UserX aria-hidden="true" className="icon-size-200" />} disabled={save.busy} onClick={() => askToggle(p)} />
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
}

function InviteDialog({ groupKeys, onClose, onInvited }: { groupKeys: readonly string[]; onClose: () => void; onInvited: (email: string) => void }) {
  const save = useSave();
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [chosen, setChosen] = useState<string[]>([]);

  const submit = async () => {
    const mail = email.trim().toLowerCase();
    if (await save.run(() => savePerson('INVITE', mail, name, chosen))) onInvited(mail);
  };

  return (
    <AdminModal title="Invite a person" submitLabel="Invite" onSubmit={() => void submit()} onClose={onClose} busy={save.busy} canSubmit={email.trim() !== ''} error={save.error} size="lg">
      <p className="text-300 text-muted-foreground">They open ATLAS and press Request access; you then confirm it under Access requests.</p>
      <div className="grid gap-400 sm:grid-cols-2">
        <Field label="Sign-in e-mail">
          <input data-autofocus className={fieldInput} type="email" required maxLength={256} value={email} onChange={(e) => setEmail(e.target.value)} />
        </Field>
        <Field label="Name">
          <input className={fieldInput} maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
        </Field>
      </div>
      <CheckList legend={`Groups${chosen.length ? ` (${chosen.length})` : ''}`} items={groupKeys.map((g) => ({ value: g, label: g }))} chosen={chosen} onChange={setChosen} />
    </AdminModal>
  );
}
