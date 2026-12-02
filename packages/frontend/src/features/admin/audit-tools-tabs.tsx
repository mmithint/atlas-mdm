import { ChevronLeft, ChevronRight, History, RefreshCw, Workflow } from 'lucide-react';
import { useCallback, useState } from 'react';

import { FloatingInput } from '@/components/floating-field.component';
import { badge, button, input } from '@/components/ui';
import { errorText } from '@/lib/act-answer';

import { loadAudit, loadGoldStatus, refreshGoldStatus, type RefreshGoldStatus } from './admin-api';
import { FilterSelect, Loaded, Metric, Notice, Panel, SaveError, SectionHeader, Table, cellClass, rowClass } from './admin-ui';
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
const areaLabel = (value: string) => AREAS.find((a) => a.value === value)?.label ?? value;

const PAGE_SIZE = 50;

/** One before / after value: compact, full text in the tooltip. */
function Json({ value }: { value: string | null }) {
  if (!value) return <span className="text-muted-foreground">—</span>;
  return (
    <code title={value} className="block max-w-xs truncate rounded-sm bg-muted px-100 font-monospace text-200">
      {value}
    </code>
  );
}

/** ADM-12: every Admin change, newest first; the log is append-only (nobody edits or deletes it). */
export function AuditTab() {
  const [filters, setFilters] = useState({ area: '', changedBy: '', from: '', to: '' });
  const [page, setPage] = useState(1);
  const load = useCallback(
    () =>
      loadAudit({
        area: filters.area,
        changedBy: filters.changedBy,
        fromUtc: filters.from ? new Date(`${filters.from}T00:00:00Z`).toISOString() : '',
        toUtc: filters.to ? new Date(new Date(`${filters.to}T00:00:00Z`).getTime() + 86_400_000).toISOString() : '',
        page,
        pageSize: PAGE_SIZE,
      }),
    [filters, page]
  );
  const data = useLoad(load);
  const set = (next: Partial<typeof filters>) => {
    setPage(1);
    setFilters({ ...filters, ...next });
  };
  const filtered = filters.area !== '' || filters.changedBy !== '' || filters.from !== '' || filters.to !== '';

  return (
    <>
      <SectionHeader title="Audit log" /* renamed label, was "Admin log" */ description="Every change made in Admin: who, when, what, and the value before and after." info="The log is append-only: it cannot be changed or deleted." />
      <Panel
        title="Changes"
        icon={<History aria-hidden="true" className="icon-size-200" />}
        count={data.state.status === 'ready' ? data.state.data.totalCount : undefined}
        toolbar={
          <>
            <FilterSelect label="Area" value={filters.area} onChange={(area) => set({ area })} options={AREAS} />
            <FloatingInput label="Admin e-mail contains" value={filters.changedBy} onChange={(changedBy) => set({ changedBy })} clearable className="w-full sm:w-60" />
            <label className="inline-flex items-center gap-200 text-200 text-muted-foreground">
              From
              <input type="date" className={input} value={filters.from} onChange={(e) => set({ from: e.target.value })} />
            </label>
            <label className="inline-flex items-center gap-200 text-200 text-muted-foreground">
              To
              <input type="date" className={input} value={filters.to} onChange={(e) => set({ to: e.target.value })} />
            </label>
            {filtered ? (
              <button type="button" className={button.ghost} onClick={() => set({ area: '', changedBy: '', from: '', to: '' })}>
                Clear filters
              </button>
            ) : null}
          </>
        }
      >
        <Loaded state={data.state} onRetry={data.reload}>
          {(d) => {
            const pages = Math.max(1, Math.ceil(d.totalCount / PAGE_SIZE));
            return (
              <>
                <Table head={['When (UTC)', 'Admin', 'Area', 'Action', 'Object', 'Before', 'After']} empty={d.rows.length === 0 ? 'Nothing logged for these filters.' : null}>
                  {d.rows.map((r) => (
                    <tr key={r.auditId} className={rowClass}>
                      <td className={`${cellClass} whitespace-nowrap text-muted-foreground`}>{when(r.changedAtUtc)}</td>
                      <td className={cellClass}>{r.changedBy}</td>
                      <td className={cellClass}>
                        <span className={badge.neutral}>{areaLabel(r.area)}</span>
                      </td>
                      <td className={`${cellClass} font-medium`}>{r.action}</td>
                      <td className={cellClass}>{r.objectKey}</td>
                      <td className={cellClass}>
                        <Json value={r.oldValueJson} />
                      </td>
                      <td className={cellClass}>
                        <Json value={r.newValueJson} />
                      </td>
                    </tr>
                  ))}
                </Table>
                <div className="flex flex-wrap items-center justify-between gap-300 border-t border-divider px-500 py-300 text-300">
                  <span className="text-muted-foreground">
                    {d.totalCount} {d.totalCount === 1 ? 'change' : 'changes'} · page {page} of {pages}
                  </span>
                  <span className="flex gap-200">
                    <button type="button" className={button.small} disabled={page <= 1} onClick={() => setPage(page - 1)}>
                      <ChevronLeft aria-hidden="true" className="icon-size-200" />
                      Previous
                    </button>
                    <button type="button" className={button.small} disabled={page >= pages} onClick={() => setPage(page + 1)}>
                      Next
                      <ChevronRight aria-hidden="true" className="icon-size-200" />
                    </button>
                  </span>
                </div>
              </>
            );
          }}
        </Loaded>
      </Panel>
    </>
  );
}

/** ADM-11: the two tools an admin needs to run the app (D-78, D-105): the gold status and "Refresh SAP status". */
export function IntegrationTab() {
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
    <>
      <SectionHeader
        title="SAP integration" /* renamed label, was "Integration status" */
        description="Where approved changes go, which rules engine runs, and how far the app has read SAP's events."
        info="Refresh SAP status reads gold's events now and updates the requests they name. The nightly pipeline does the same."
        actions={
          <button type="button" className={button.primary} disabled={refresh.busy} onClick={() => void runRefresh()}>
            <RefreshCw aria-hidden="true" className={`icon-size-200 ${refresh.busy ? 'animate-spin motion-reduce:animate-none' : ''}`} />
            {refresh.busy ? 'Reading…' : 'Refresh SAP status'}
          </button>
        }
      />
      <SaveError message={refresh.error} />
      {refresh.result ? (
        <Notice onDismiss={() => setRefresh({ ...refresh, result: null })}>
          {refresh.result.eventsRead} events read · {refresh.result.statusChanges} request statuses changed · {refresh.result.duplicates} already read · {refresh.result.unknownRequests} for unknown requests
        </Notice>
      ) : null}
      <Loaded state={status.state} onRetry={status.reload}>
        {(s) => (
          <>
            <div className="grid gap-300 sm:grid-cols-2 xl:grid-cols-4">
              <Metric label="Gold events not read yet" value={s.pendingEvents} tone={s.pendingEvents > 0 ? 'warning' : 'success'} />
              <Metric label="Approved, not in gold yet" value={s.approvedNotApplied} tone={s.approvedNotApplied > 0 ? 'warning' : 'success'} />
              <Metric label="Last read" value={<span className="text-400">{when(s.lastIngestAtUtc) || 'Never'}</span>} />
              <Metric label="Event watermark" value={<span className="text-400">{s.watermarks.map((w) => `${w.sourceKey} ${w.lastEventId ?? 0}`).join(', ') || 'None'}</span>} />
            </div>
            <Panel title="Pipeline" icon={<Workflow aria-hidden="true" className="icon-size-200" />}>
              <dl className="grid gap-x-600 gap-y-400 px-500 pb-500 sm:grid-cols-2 lg:grid-cols-4">
                <div>
                  <dt className="text-200 font-semibold text-muted-foreground">Build (where approvals are applied)</dt>
                  <dd className="mt-200 text-300">{s.buildSource === 'DE' ? "The data engineer's build" : s.buildSource ? s.buildSource : 'None yet: approvals wait for gold'}</dd>
                </div>
                <div>
                  <dt className="text-200 font-semibold text-muted-foreground">Rules engine</dt>
                  <dd className="mt-200 text-300">{s.rulesSource === 'RULES' ? "The data engineer's engine" : s.rulesSource === 'DEV' ? "The app's stand-in" : (s.rulesSource ?? '—')}</dd>
                </div>
                <div>
                  <dt className="text-200 font-semibold text-muted-foreground">Gold source</dt>
                  <dd className="mt-200 text-300">{s.goldSource ?? '—'}</dd>
                </div>
                <div>
                  <dt className="text-200 font-semibold text-muted-foreground">Views on gold / mirror</dt>
                  <dd className="mt-200 text-300 tabular-nums">
                    {s.l1OnGold} / {s.l1OnMirror}
                  </dd>
                </div>
              </dl>
            </Panel>
          </>
        )}
      </Loaded>
    </>
  );
}
