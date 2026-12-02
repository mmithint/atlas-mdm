import { ArrowDown, ArrowUp, Columns3, FileSpreadsheet, Layers, ListTree, Rows3 } from 'lucide-react';
import { useCallback, useState } from 'react';

import { badge, button } from '@/components/ui';
import { COLUMNS, DEFAULT_COLUMNS } from '@/features/equipment/columns';
import { viewColumn } from '@/features/equipment/role-columns';
import { errorText } from '@/lib/act-answer';

import { loadReference, loadRoleSearchColumns, loadRoles, saveRoleSearchColumns, type AdminReference } from './admin-api';
import { CheckList, FilterSelect, IconAction, Loaded, Paged, Panel, ReadOnlyTag, SaveError, SearchBox, SectionHeader, Table, cellClass, matches, panelBody, rowClass } from './admin-ui';
import { useLoad, useSave, when } from './use-load';

type Cell = string | number | boolean | null | undefined;
const cell = (v: Cell): string => (v === null || v === undefined ? '' : typeof v === 'boolean' ? (v ? 'Yes' : 'No') : String(v));

/** A yes/no flag as a small tick or a muted dash, so a column of flags scans quickly. */
function Flag({ value }: { value: Cell }) {
  return value === true || value === 1 ? <span className={badge.success}>Yes</span> : <span className="text-muted-foreground">No</span>;
}

const DATA_ENGINEER = 'managed by the data engineer';

// ---------------------------------------------------------------------------------------------------------------------
// ADM-08 Drop-down values (read-only: the data engineer's lists)
// ---------------------------------------------------------------------------------------------------------------------

export function DropDownsTab() {
  const [domain, setDomain] = useState('');
  const [query, setQuery] = useState('');
  const domains = useLoad(useCallback(() => loadReference('DOMAINS', domain), [domain]));

  return (
    <>
      <SectionHeader
        title="Picklists" /* renamed label, was "Drop-down lists" */
        description="The lists behind the app's drop-downs and which field uses each one."
        info="The data engineer's lists (ref.domain_value, cfg.column_domain). Only the data engineer changes them."
        tag={<ReadOnlyTag owner={DATA_ENGINEER} />}
      />
      <Loaded state={domains.state} onRetry={domains.reload}>
        {(d) => {
          const lists = [...new Set(d.rows.map((r) => cell(r['domain'])))].filter(Boolean).sort();
          const values = d.values.filter((v) => matches(query, cell(v['code']), cell(v['description']), cell(v['parent_code'])));
          return (
            <>
              <Panel title="Fields and their lists" icon={<ListTree aria-hidden="true" className="icon-size-200" />} count={d.rows.length}>
                <Paged rows={d.rows} resetKey={domain}>
                  {(pageRows, pager) => (
                    <>
                      <Table head={['Field', 'Table', 'List', 'Depends on']} empty={d.rows.length === 0 ? 'No field is linked to a list yet.' : null}>
                        {pageRows.map((r) => (
                          <tr key={`${cell(r['target_table'])}|${cell(r['column_name'])}`} className={rowClass}>
                            <td className={`${cellClass} font-medium`}>{cell(r['column_name'])}</td>
                            <td className={`${cellClass} text-muted-foreground`}>{cell(r['target_table'])}</td>
                            <td className={cellClass}>
                              <button type="button" className="font-medium text-brand-foreground underline-offset-2 hover:underline" onClick={() => setDomain(cell(r['domain']))}>
                                {cell(r['domain'])}
                              </button>
                            </td>
                            <td className={`${cellClass} text-muted-foreground`}>{cell(r['parent_column']) || '—'}</td>
                          </tr>
                        ))}
                      </Table>
                      {pager}
                    </>
                  )}
                </Paged>
              </Panel>
              <Panel
                title={domain ? `Values of ${domain}` : 'List values'}
                icon={<Rows3 aria-hidden="true" className="icon-size-200" />}
                count={values.length === d.values.length ? d.rowCount : `${values.length} of ${d.rowCount}`}
                info={d.truncated ? `Showing the first 2,000 of ${d.rowCount}. Pick a list to narrow it.` : undefined}
                toolbar={
                  <>
                    <SearchBox value={query} onChange={setQuery} placeholder="Search code or description" />
                    <FilterSelect label="List" value={domain} onChange={setDomain} options={[{ value: '', label: 'Every list' }, ...lists.map((l) => ({ value: l, label: l }))]} />
                  </>
                }
              >
                <Paged rows={values} resetKey={`${query}|${domain}`}>
                  {(pageRows, pager) => (
                    <>
                      <Table
                        head={['Code', 'Description', 'List', 'Parent', 'In template', 'On create', 'Active']}
                        empty={d.values.length === 0 ? 'No values.' : values.length === 0 ? 'No value matches.' : null}
                      >
                        {pageRows.map((v, i) => (
                          <tr key={`${cell(v['domain'])}|${cell(v['parent_code'])}|${cell(v['code'])}|${i}`} className={rowClass}>
                            <td className={cellClass}>
                              <span className="id-plate">{cell(v['code'])}</span>
                            </td>
                            <td className={cellClass}>{cell(v['description'])}</td>
                            <td className={`${cellClass} text-muted-foreground`}>{cell(v['domain'])}</td>
                            <td className={`${cellClass} text-muted-foreground`}>{cell(v['parent_code']) || '—'}</td>
                            <td className={cellClass}>
                              <Flag value={v['allowed_in_template']} />
                            </td>
                            <td className={cellClass}>
                              <Flag value={v['allowed_on_create']} />
                            </td>
                            <td className={cellClass}>
                              <Flag value={v['is_active']} />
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

// ---------------------------------------------------------------------------------------------------------------------
// Classes and their characteristic values (read-only)
// ---------------------------------------------------------------------------------------------------------------------

export function ClassesTab() {
  const classes = useLoad(useCallback(() => loadReference('CLASSES'), []));
  const [query, setQuery] = useState('');
  const [className, setClassName] = useState('');
  const [values, setValues] = useState<{
    status: 'idle' | 'loading' | 'ready' | 'error';
    data?: AdminReference;
    message?: string;
  }>({ status: 'idle' });

  const showClass = async (c: string) => {
    setClassName(c);
    setValues({ status: 'loading' });
    try {
      setValues({
        status: 'ready',
        data: await loadReference('CLASS_VALUES', '', c),
      });
    } catch (e) {
      setValues({ status: 'error', message: errorText(e) });
    }
  };

  return (
    <>
      <SectionHeader
        title="Classification"
        /* renamed label, was "Classes" */ description="SAP classes per class type, and the value lists of their characteristics."
        tag={<ReadOnlyTag owner={DATA_ENGINEER} />}
      />
      <Loaded state={classes.state} onRetry={classes.reload}>
        {(c) => {
          const shown = c.rows.filter((r) => matches(query, cell(r['class']), cell(r['class_description'])));
          return (
            <div className="grid items-start gap-400 xl:grid-cols-2">
              <Panel
                title="Classes"
                icon={<Layers aria-hidden="true" className="icon-size-200" />}
                count={shown.length === c.rows.length ? c.rows.length : `${shown.length} of ${c.rows.length}`}
                toolbar={<SearchBox value={query} onChange={setQuery} placeholder="Search class" />}
              >
                <Paged rows={shown} resetKey={query}>
                  {(pageRows, pager) => (
                    <>
                      <Table head={['Class', 'Type', 'Characteristics', '']} align={['left', 'left', 'right', 'right']} empty={shown.length === 0 ? 'No classes.' : null}>
                        {pageRows.map((r) => {
                          const code = cell(r['class']);
                          const selected = code === className;
                          return (
                            <tr key={`${cell(r['class_type'])}|${code}`} className={`${rowClass} ${selected ? 'bg-row-hover' : ''}`}>
                              <td className={cellClass}>
                                <span className="block font-medium">{code}</span>
                                <span className="mt-100 block text-200 text-muted-foreground">{cell(r['class_description'])}</span>
                              </td>
                              <td className={`${cellClass} text-muted-foreground`}>{cell(r['class_type'])}</td>
                              <td className={`${cellClass} text-right tabular-nums`}>{cell(r['characteristic_count'])}</td>
                              <td className={`${cellClass} text-right`}>
                                <button type="button" className={button.small} aria-pressed={selected} onClick={() => void showClass(code)}>
                                  Values
                                </button>
                              </td>
                            </tr>
                          );
                        })}
                      </Table>
                      {pager}
                    </>
                  )}
                </Paged>
              </Panel>
              <Panel
                title={className ? `Value lists of ${className}` : 'Value lists'}
                icon={<Rows3 aria-hidden="true" className="icon-size-200" />}
                count={values.status === 'ready' && values.data ? values.data.rows.length : undefined}
              >
                {values.status === 'idle' ? <p className={`${panelBody} text-300 text-muted-foreground`}>Pick a class to see its characteristic values.</p> : null}
                {values.status === 'loading' ? <p className={`${panelBody} text-300 text-muted-foreground`}>Loading…</p> : null}
                {values.status === 'error' ? (
                  <div className={panelBody}>
                    <SaveError message={values.message ?? null} />
                  </div>
                ) : null}
                {values.status === 'ready' && values.data ? (
                  <Paged rows={values.data.rows} resetKey={className}>
                    {(pageRows, pager) => (
                      <>
                        <Table head={['Characteristic', 'Value', 'Description']} empty={values.data?.rows.length === 0 ? 'This class has no value lists.' : null}>
                          {pageRows.map((v, i) => (
                            <tr key={`${cell(v['characteristic'])}|${cell(v['characteristic_value'])}|${i}`} className={rowClass}>
                              <td className={`${cellClass} font-medium`}>{cell(v['characteristic'])}</td>
                              <td className={cellClass}>
                                <span className="id-plate">{cell(v['characteristic_value'])}</span>
                              </td>
                              <td className={cellClass}>{cell(v['characteristic_value_description'])}</td>
                            </tr>
                          ))}
                        </Table>
                        {pager}
                      </>
                    )}
                  </Paged>
                ) : null}
              </Panel>
            </div>
          );
        }}
      </Loaded>
    </>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-09 Mandatory fields (read-only: the data engineer's field map)
// ---------------------------------------------------------------------------------------------------------------------

export function MandatoryFieldsTab() {
  const data = useLoad(useCallback(() => loadReference('FIELD_MAP'), []));
  const [query, setQuery] = useState('');
  return (
    <>
      <SectionHeader
        title="Field rules" /* renamed label, was "Mandatory fields" */
        description="For each SAP upload sheet: which fields can be edited and which are required when equipment is created."
        info="A field can be edited when it is active and not a key."
        tag={<ReadOnlyTag owner={DATA_ENGINEER} />}
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) =>
          d.isConfigured === false ? (
            <Panel title="Not configured yet" icon={<FileSpreadsheet aria-hidden="true" className="icon-size-200" />}>
              <p className={`${panelBody} text-300 text-muted-foreground`}>
                The data engineer has not set up the field map yet. Until then the app's own field catalogue decides which fields can be edited (D-88).
              </p>
            </Panel>
          ) : (
            <Panel
              title="Upload sheet columns"
              icon={<FileSpreadsheet aria-hidden="true" className="icon-size-200" />}
              count={d.rows.length}
              toolbar={<SearchBox value={query} onChange={setQuery} placeholder="Search column or source" />}
            >
              <Paged rows={d.rows.filter((r) => matches(query, cell(r['column_header']), cell(r['source_column']), cell(r['sheet_name'])))} resetKey={query}>
                {(pageRows, pager) => (
                  <>
                    <Table head={['#', 'Column', 'Sheet', 'Source', 'Key', 'Required on create', 'Active']} empty={d.rows.length === 0 ? 'No columns.' : null}>
                      {pageRows.map((r) => (
                        <tr key={`${cell(r['template_name'])}|${cell(r['sheet_name'])}|${cell(r['column_order'])}`} className={rowClass}>
                          <td className={`${cellClass} tabular-nums text-muted-foreground`}>{cell(r['column_order'])}</td>
                          <td className={`${cellClass} font-medium`}>{cell(r['column_header'])}</td>
                          <td className={cellClass}>
                            <span className="block">{cell(r['sheet_name'])}</span>
                            <span className="mt-100 block text-200 text-muted-foreground">{cell(r['template_name'])}</span>
                          </td>
                          <td className={`${cellClass} font-monospace text-200 text-muted-foreground`}>
                            {cell(r['source_table'])}.{cell(r['source_column'])}
                          </td>
                          <td className={cellClass}>
                            <Flag value={r['is_key']} />
                          </td>
                          <td className={cellClass}>
                            <Flag value={r['is_required_on_create']} />
                          </td>
                          <td className={cellClass}>
                            <Flag value={r['is_active']} />
                          </td>
                        </tr>
                      ))}
                    </Table>
                    {pager}
                  </>
                )}
              </Paged>
            </Panel>
          )
        }
      </Loaded>
    </>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-10 Search columns by role
// ---------------------------------------------------------------------------------------------------------------------

export function SearchColumnsTab() {
  const data = useLoad(loadRoleSearchColumns);
  const roles = useLoad(loadRoles);
  const save = useSave();
  const [role, setRole] = useState('');
  const [chosen, setChosen] = useState<readonly string[] | null>(null);

  return (
    <>
      <SectionHeader
        title="Search layouts" /* renamed label, was "Search columns" */
        description="The Equipment search columns a role's people see when they open the page."
        info="A person with several roles sees all their roles' columns; a column shared by two roles takes its earlier place. With no mapping a person sees the standard columns."
      />
      <Loaded state={data.state} onRetry={data.reload}>
        {(d) => {
          const allowed = COLUMNS.filter((c) => d.allowedColumns.includes(viewColumn(c.column)));
          const mapped = (r: string) =>
            d.mappings
              .filter((m) => m.roleName === r)
              .sort((a, b) => a.position - b.position)
              .map((m) => m.columnKey);
          const current = chosen ?? (role ? mapped(role) : []);
          const label = (key: string) => COLUMNS.find((c) => viewColumn(c.column) === key)?.label ?? key;
          const move = (key: string, by: -1 | 1) => {
            const list = [...current];
            const i = list.indexOf(key);
            const j = i + by;
            if (i < 0 || j < 0 || j >= list.length) return;
            [list[i], list[j]] = [list[j] as string, list[i] as string];
            setChosen(list);
          };
          const pickRole = (r: string) => {
            setRole(r);
            setChosen(null);
            save.clear();
          };
          const submit = async () => {
            if (await save.run(() => saveRoleSearchColumns(role, current))) {
              setChosen(null);
              data.reload();
            }
          };
          const roleNames = roles.state.status === 'ready' ? roles.state.data.roles.filter((r) => r.isActive).map((r) => r.roleName) : [];
          const mappedRoles = [...new Set(d.mappings.map((m) => m.roleName))].sort();
          return (
            <>
              <Panel
                title="Columns for a role"
                icon={<Columns3 aria-hidden="true" className="icon-size-200" />}
                actions={
                  <FilterSelect
                    label="Role"
                    value={role}
                    onChange={pickRole}
                    options={[
                      { value: '', label: 'Pick a role' },
                      ...roleNames.map((r) => ({
                        value: r,
                        label: mappedRoles.includes(r) ? `${r} (mapped)` : r,
                      })),
                    ]}
                  />
                }
              >
                {role === '' ? (
                  <p className={`${panelBody} text-300 text-muted-foreground`}>Pick a role to choose its columns and their order.</p>
                ) : (
                  <div className={`${panelBody} grid gap-500 md:grid-cols-2`}>
                    <CheckList
                      legend="Columns"
                      items={allowed.map((c) => ({
                        value: viewColumn(c.column),
                        label: c.label,
                      }))}
                      chosen={[...current]}
                      onChange={(next) => setChosen(next)}
                    />
                    <div className="space-y-200">
                      <p className="text-300 font-medium">Order on the page</p>
                      {current.length === 0 ? (
                        <p className="rounded-md border border-dashed border-border px-300 py-500 text-center text-300 text-muted-foreground">
                          No columns: this role's people see the standard columns ({DEFAULT_COLUMNS.length}).
                        </p>
                      ) : (
                        <ol className="divide-y divide-divider overflow-hidden rounded-md border border-border">
                          {current.map((k, i) => (
                            <li key={k} className="flex items-center gap-200 px-300 py-100 text-300">
                              <span className="w-500 text-right tabular-nums text-muted-foreground">{i + 1}</span>
                              <span className="flex-1">{label(k)}</span>
                              <IconAction label={`Move ${label(k)} up`} icon={<ArrowUp aria-hidden="true" className="icon-size-200" />} disabled={i === 0} onClick={() => move(k, -1)} />
                              <IconAction
                                label={`Move ${label(k)} down`}
                                icon={<ArrowDown aria-hidden="true" className="icon-size-200" />}
                                disabled={i === current.length - 1}
                                onClick={() => move(k, 1)}
                              />
                            </li>
                          ))}
                        </ol>
                      )}
                      <SaveError message={save.error} />
                      <div className="flex flex-wrap gap-200 pt-200">
                        <button type="button" className={button.primary} disabled={save.busy || chosen === null} onClick={() => void submit()}>
                          {save.busy ? 'Saving…' : `Save columns for ${role}`}
                        </button>
                        {chosen !== null ? (
                          <button type="button" className={button.secondary} disabled={save.busy} onClick={() => setChosen(null)}>
                            Undo changes
                          </button>
                        ) : null}
                      </div>
                    </div>
                  </div>
                )}
              </Panel>
              <Panel title="Mapped roles" icon={<Rows3 aria-hidden="true" className="icon-size-200" />} count={mappedRoles.length}>
                <Table head={['Role', 'Columns, in order', 'Changed']} empty={mappedRoles.length === 0 ? 'No role has its own columns yet.' : null}>
                  {mappedRoles.map((r) => {
                    const rows = d.mappings.filter((m) => m.roleName === r);
                    const last =
                      rows
                        .map((m) => m.updatedAtUtc ?? '')
                        .sort()
                        .pop() ?? null;
                    return (
                      <tr key={r} className={rowClass}>
                        <td className={cellClass}>
                          <button type="button" className="font-medium text-brand-foreground underline-offset-2 hover:underline" onClick={() => pickRole(r)}>
                            {r}
                          </button>
                        </td>
                        <td className={cellClass}>{mapped(r).map(label).join(' · ')}</td>
                        <td className={`${cellClass} whitespace-nowrap text-muted-foreground`}>{when(last)}</td>
                      </tr>
                    );
                  })}
                </Table>
              </Panel>
            </>
          );
        }}
      </Loaded>
    </>
  );
}
