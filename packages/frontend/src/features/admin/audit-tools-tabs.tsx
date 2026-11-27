import { useCallback, useState, type FormEvent } from 'react';

import { button, input } from '@/components/ui';
import { errorText } from '@/lib/act-answer';

import { loadAudit, loadGoldStatus, refreshGoldStatus, type RefreshGoldStatus } from './admin-api';
import { Loaded, Panel, SaveError, Table, cellClass, rowClass } from './admin-ui';
import { useLoad, when } from './use-load';

const AREAS: readonly { value: string; label: string }[] = [
  { value: '', label: 'Every area' },
  { value: 'PERSON', label: 'People' },
  { value: 'ACCESS_REQUEST', label: 'Access requests' },
  { value: 'MEMBERSHIP', label: 'Group membership' },
  { value: 'ROLE_ASSIGNMENT', label: 'Role assignments' },
  { value: 'ROLE', label: 'Roles' },
  { value: 'ROUTE', label: 'Routes' },
  { value: 'SEARCH_COLUMNS', label: 'Search columns' },
  { value: 'PURGE', label: 'Purge' },
];

const PAGE_SIZE = 50;

/** ADM-12: every Admin change, newest first; the log is append-only (nobody edits or deletes it). */
export function AuditTab() {
  const [filters, setFilters] = useState({ area: '', changedBy: '', from: '', to: '' });
  const [applied, setApplied] = useState(filters);
  const [page, setPage] = useState(1);
  const load = useCallback(
    () =>
      loadAudit({
        area: applied.area,
        changedBy: applied.changedBy,
        fromUtc: applied.from ? new Date(`${applied.from}T00:00:00Z`).toISOString() : '',
        toUtc: applied.to ? new Date(new Date(`${applied.to}T00:00:00Z`).getTime() + 86_400_000).toISOString() : '',
        page,
        pageSize: PAGE_SIZE,
      }),
    [applied, page]
  );
  const data = useLoad(load);
  const submit = (e: FormEvent) => {
    e.preventDefault();
    setPage(1);
    setApplied(filters);
  };

  return (
    <Panel title="Admin log" hint="Every change made in Admin: who, when, what, and the row before and after. It cannot be changed or deleted.">
      <form onSubmit={submit} className="flex flex-wrap items-end gap-300 border-b border-border p-300">
        <label className="text-300">
          Area
          <select className={`${input} mt-100 block`} value={filters.area} onChange={(e) => setFilters({ ...filters, area: e.target.value })}>
            {AREAS.map((a) => (
              <option key={a.value} value={a.value}>
                {a.label}
              </option>
            ))}
          </select>
        </label>
        <label className="text-300">
          Admin (e-mail contains)
          <input className={`${input} mt-100 block`} maxLength={256} value={filters.changedBy} onChange={(e) => setFilters({ ...filters, changedBy: e.target.value })} />
        </label>
        <label className="text-300">
          From (UTC)
          <input type="date" className={`${input} mt-100 block`} value={filters.from} onChange={(e) => setFilters({ ...filters, from: e.target.value })} />
        </label>
        <label className="text-300">
          To (UTC)
          <input type="date" className={`${input} mt-100 block`} value={filters.to} onChange={(e) => setFilters({ ...filters, to: e.target.value })} />
        </label>
        <button type="submit" className={button.secondary}>
          Show
        </button>
      </form>
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const pages = Math.max(1, Math.ceil(d.totalCount / PAGE_SIZE));
          return (
            <>
              <Table head={['When', 'Admin', 'Area', 'Action', 'Object', 'Before', 'After']} empty={d.rows.length === 0 ? 'Nothing logged for these filters.' : null}>
                {d.rows.map((r) => (
                  <tr key={r.auditId} className={rowClass}>
                    <td className={`${cellClass} whitespace-nowrap`}>{when(r.changedAtUtc)}</td>
                    <td className={cellClass}>{r.changedBy}</td>
                    <td className={cellClass}>{r.area}</td>
                    <td className={cellClass}>{r.action}</td>
                    <td className={cellClass}>{r.objectKey}</td>
                    <td className={`${cellClass} max-w-xs break-words font-mono text-200`}>{r.oldValueJson}</td>
                    <td className={`${cellClass} max-w-xs break-words font-mono text-200`}>{r.newValueJson}</td>
                  </tr>
                ))}
              </Table>
              <div className="flex items-center justify-between border-t border-border px-300 py-200 text-300">
                <span>
                  {d.totalCount} changes, page {page} of {pages}
                </span>
                <span className="flex gap-200">
                  <button type="button" className={button.small} disabled={page <= 1} onClick={() => setPage(page - 1)}>
                    Previous
                  </button>
                  <button type="button" className={button.small} disabled={page >= pages} onClick={() => setPage(page + 1)}>
                    Next
                  </button>
                </span>
              </div>
            </>
          );
        }}
      </Loaded>
    </Panel>
  );
}

/** ADM-11: the two tools an admin needs to run the app (D-78, D-105). The spikes page keeps the rest, at #/spikes. */
export function ToolsTab() {
  const status = useLoad(loadGoldStatus);
  const [refresh, setRefresh] = useState<{ busy: boolean; result: RefreshGoldStatus | null; error: string | null }>({ busy: false, result: null, error: null });

  const runRefresh = async () => {
    setRefresh({ busy: true, result: null, error: null });
    try {
      const result = await refreshGoldStatus();
      setRefresh({ busy: false, result, error: null });
      status.reload();
    } catch (e) {
      setRefresh({ busy: false, result: null, error: errorText(e) });
    }
  };

  return (
    <div className="space-y-600">
      <Panel title="Gold status" hint="Where approved changes go, which rules engine runs, and how far the app has read the gold events.">
        <Loaded state={status.state} onRetry={status.reload}>
          {(s) => (
            <dl className="grid gap-300 p-400 text-300 md:grid-cols-3">
              <div>
                <dt className="text-muted-foreground">Build (where approvals are applied)</dt>
                <dd className="font-medium">{s.buildSource === 'DE' ? "The data engineer's build" : 'None yet: approvals wait for gold'}</dd>
              </div>
              <div>
                <dt className="text-muted-foreground">Rules engine</dt>
                <dd className="font-medium">{s.rulesSource === 'RULES' ? "The data engineer's engine" : s.rulesSource === 'DEV' ? "The app's stand-in" : (s.rulesSource ?? '')}</dd>
              </div>
              <div>
                <dt className="text-muted-foreground">Gold events not read yet</dt>
                <dd className="font-medium">{s.pendingEvents}</dd>
              </div>
              <div>
                <dt className="text-muted-foreground">Approved, not in gold yet</dt>
                <dd className="font-medium">{s.approvedNotApplied}</dd>
              </div>
              <div>
                <dt className="text-muted-foreground">Last read</dt>
                <dd className="font-medium">{when(s.lastIngestAtUtc)}</dd>
              </div>
              <div>
                <dt className="text-muted-foreground">Event watermarks</dt>
                <dd className="font-medium">{s.watermarks.map((w) => `${w.sourceKey} ${w.lastEventId ?? 0}`).join(', ') || 'none'}</dd>
              </div>
            </dl>
          )}
        </Loaded>
      </Panel>
      <Panel title="Refresh SAP status" hint="Reads gold's events now and updates the requests they name. The nightly pipeline does the same.">
        <div className="space-y-300 p-400">
          <button type="button" className={button.primary} disabled={refresh.busy} onClick={() => void runRefresh()}>
            {refresh.busy ? 'Reading…' : 'Refresh SAP status'}
          </button>
          <SaveError message={refresh.error} />
          {refresh.result ? (
            <p role="status" className="text-300">
              {refresh.result.eventsRead} events read, {refresh.result.statusChanges} request statuses changed, {refresh.result.duplicates} already read,{' '}
              {refresh.result.unknownRequests} for unknown requests.
            </p>
          ) : null}
        </div>
      </Panel>
    </div>
  );
}
