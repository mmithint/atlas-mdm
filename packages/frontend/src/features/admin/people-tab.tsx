import { useState, type FormEvent } from 'react';

import { button, input } from '@/components/ui';

import { decideAccessRequest, loadGroups, loadPeople, savePerson, type AccessRequestRow, type AdminPerson } from './admin-api';
import { Loaded, Panel, SaveError, StatusBadge, Table, cellClass, rowClass } from './admin-ui';
import { useLoad, useSave, when } from './use-load';

/**
 * ADM-01 People: the access requests to confirm, the invite form (groups only, D-106), and every person known to the
 * app. "Give a direct role" opens Role assignments with the person selected (D-106).
 */
export function PeopleTab({ onGiveRole }: { onGiveRole: (email: string) => void }) {
  const people = useLoad(loadPeople);
  const groups = useLoad(loadGroups);

  return (
    <div className="space-y-600">
      <Loaded state={people.state} onRetry={people.reload}>
        {(data) => (
          <>
            <AccessRequests rows={data.accessRequests} people={data.people} onChanged={people.reload} />
            <InviteForm
              groupKeys={groups.state.status === 'ready' ? groups.state.data.groups.filter((g) => g.isActive).map((g) => g.groupKey) : []}
              onInvited={people.reload}
              onGiveRole={onGiveRole}
            />
            <PeopleList people={data.people} onChanged={people.reload} onGiveRole={onGiveRole} />
          </>
        )}
      </Loaded>
    </div>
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
      title={`Access requests (${pending.length} open)`}
      hint="A person who signed in but is not linked yet. The e-mail is what their browser reports: confirm only when it is the person you invited."
    >
      <div className="space-y-200 p-100">
        <SaveError message={save.error} />
      </div>
      <Table head={['Requested', 'Reported e-mail and name', 'Sign-in user id', 'Matches', 'Decision']} empty={pending.length === 0 ? 'No open access requests.' : null}>
        {pending.map((r) => (
          <tr key={r.accessRequestId} className={rowClass}>
            <td className={cellClass}>{when(r.requestedAtUtc)}</td>
            <td className={cellClass}>
              {r.reportedEmail}
              {r.reportedName ? <span className="block text-muted-foreground">{r.reportedName}</span> : null}
            </td>
            <td className={cellClass}>
              <span className="id-plate">{r.userId}</span>
            </td>
            <td className={cellClass}>
              {r.matchedEmail ? (
                <>Invited person {r.matchedEmail}</>
              ) : (
                <label className="block">
                  <span className="text-muted-foreground">Matches nobody. Link to:</span>
                  <select
                    className={`${input} mt-100 block`}
                    value={pick[r.accessRequestId] ?? 0}
                    onChange={(e) => setPick((p) => ({ ...p, [r.accessRequestId]: Number(e.target.value) }))}
                  >
                    <option value={0}>Pick an invited person</option>
                    {invited.map((p) => (
                      <option key={p.identityId} value={p.identityId}>
                        {p.email}
                      </option>
                    ))}
                  </select>
                </label>
              )}
            </td>
            <td className={`${cellClass} whitespace-nowrap`}>
              <button
                type="button"
                className={button.small}
                disabled={save.busy || (!r.matchedEmail && !pick[r.accessRequestId])}
                onClick={() => void decide(r, 'CONFIRM')}
              >
                Confirm
              </button>{' '}
              <button type="button" className={button.dangerOutline} disabled={save.busy} onClick={() => void decide(r, 'REJECT')}>
                Reject
              </button>
            </td>
          </tr>
        ))}
      </Table>
    </Panel>
  );
}

function InviteForm({ groupKeys, onInvited, onGiveRole }: { groupKeys: readonly string[]; onInvited: () => void; onGiveRole: (email: string) => void }) {
  const save = useSave();
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [chosen, setChosen] = useState<readonly string[]>([]);
  const [invited, setInvited] = useState<string | null>(null);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const mail = email.trim().toLowerCase();
    if (await save.run(() => savePerson('INVITE', mail, name, chosen))) {
      setInvited(mail);
      setEmail('');
      setName('');
      setChosen([]);
      onInvited();
    }
  };

  return (
    <Panel title="Invite a person" hint="Enter the person's sign-in e-mail and pick their groups. They then open ATLAS and press Request access; you confirm it above.">
      <form onSubmit={(e) => void submit(e)} className="space-y-300 p-400">
        <div className="grid gap-300 md:grid-cols-2">
          <label className="block text-300">
            E-mail
            <input className={`${input} mt-100 block w-full`} type="email" required maxLength={256} value={email} onChange={(e) => setEmail(e.target.value)} />
          </label>
          <label className="block text-300">
            Name
            <input className={`${input} mt-100 block w-full`} maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
          </label>
        </div>
        <fieldset>
          <legend className="text-300">Groups</legend>
          <div className="mt-100 flex flex-wrap gap-x-400 gap-y-100">
            {groupKeys.map((g) => (
              <label key={g} className="inline-flex items-center gap-100 text-300">
                <input
                  type="checkbox"
                  checked={chosen.includes(g)}
                  onChange={(e) => setChosen((c) => (e.target.checked ? [...c, g] : c.filter((x) => x !== g)))}
                />
                {g}
              </label>
            ))}
          </div>
        </fieldset>
        <SaveError message={save.error} />
        <div className="flex flex-wrap items-center gap-300">
          <button type="submit" className={button.primary} disabled={save.busy || email.trim() === ''}>
            Invite
          </button>
          {invited ? (
            <p role="status" className="text-300">
              {invited} is invited.{' '}
              <button type="button" className={button.small} onClick={() => onGiveRole(invited)}>
                Give a direct role
              </button>
            </p>
          ) : null}
        </div>
      </form>
    </Panel>
  );
}

function PeopleList({ people, onChanged, onGiveRole }: { people: readonly AdminPerson[]; onChanged: () => void; onGiveRole: (email: string) => void }) {
  const save = useSave();
  const toggle = async (p: AdminPerson) => {
    if (await save.run(() => savePerson(p.status === 'INACTIVE' ? 'REACTIVATE' : 'DEACTIVATE', p.email))) onChanged();
  };
  return (
    <Panel title={`People (${people.length})`} hint="Deactivating keeps a person's groups and roles; reactivating restores them. The last active admin cannot be switched off.">
      <div className="p-100">
        <SaveError message={save.error} />
      </div>
      <Table scrollable head={['E-mail', 'Name', 'Status', 'Groups', 'Direct roles', '']} empty={people.length === 0 ? 'Nobody yet.' : null}>
        {people.map((p) => (
          <tr key={p.identityId} className={rowClass}>
            <td className={cellClass}>
              {p.email}
              {p.isAdmin ? <span className="ml-200 text-200 text-muted-foreground">admin</span> : null}
            </td>
            <td className={cellClass}>{p.displayName}</td>
            <td className={cellClass}>
              <StatusBadge status={p.status} />
            </td>
            <td className={cellClass}>{p.groupKeys.join(', ')}</td>
            <td className={cellClass}>{p.directRoles.join(', ')}</td>
            <td className={`${cellClass} whitespace-nowrap`}>
              <button type="button" className={button.small} onClick={() => onGiveRole(p.email)}>
                Give a direct role
              </button>{' '}
              <button type="button" className={p.status === 'INACTIVE' ? button.small : button.dangerOutline} disabled={save.busy} onClick={() => void toggle(p)}>
                {p.status === 'INACTIVE' ? 'Reactivate' : 'Deactivate'}
              </button>
            </td>
          </tr>
        ))}
      </Table>
    </Panel>
  );
}
