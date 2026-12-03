import { useCallback, useState } from 'react';

import { button, input } from '@/components/ui';
import { COLUMNS, DEFAULT_COLUMNS } from '@/features/equipment/columns';
import { viewColumn } from '@/features/equipment/role-columns';
import { errorText } from '@/lib/act-answer';

import {
  loadReference,
  loadRoleSearchColumns,
  loadRoles,
  saveRoleSearchColumns,
  type AdminReference,
} from './admin-api';
import { Loaded, Panel, SaveError, Table, cellClass, rowClass } from './admin-ui';
import { useLoad, useSave, when } from './use-load';

const cell = (v: string | number | boolean | null | undefined): string => (v === null || v === undefined ? '' : typeof v === 'boolean' ? (v ? 'Yes' : 'No') : String(v));

// ---------------------------------------------------------------------------------------------------------------------
// ADM-08 Drop-down values (read-only: the data engineer's lists)
// ---------------------------------------------------------------------------------------------------------------------

export function DropDownsTab() {
  const [domain, setDomain] = useState('');
  const [className, setClassName] = useState('');
  const domains = useLoad(useCallback(() => loadReference('DOMAINS', domain), [domain]));
  const classes = useLoad(useCallback(() => loadReference('CLASSES'), []));
  const [values, setValues] = useState<{ status: 'idle' | 'loading' | 'ready' | 'error'; data?: AdminReference; message?: string }>({ status: 'idle' });

  const showClass = async (c: string) => {
    setClassName(c);
    setValues({ status: 'loading' });
    try {
      setValues({ status: 'ready', data: await loadReference('CLASS_VALUES', '', c) });
    } catch (e) {
      setValues({ status: 'error', message: errorText(e) });
    }
  };

  return (
    <div className="space-y-600">
      <Loaded state={domains.state} onRetry={domains.reload}>
        {(d) => {
          const lists = [...new Set(d.rows.map((r) => cell(r['domain'])))].filter(Boolean).sort();
          return (
            <>
              <Panel title="Which field uses which list" hint="The data engineer's lists (ref.domain_value, cfg.column_domain). Read-only: only he changes them.">
                <Table scrollable head={['Table', 'Field', 'List', 'Depends on']} empty={d.rows.length === 0 ? 'No field is linked to a list yet.' : null}>
                  {d.rows.map((r) => (
                    <tr key={`${cell(r['target_table'])}|${cell(r['column_name'])}`} className={rowClass}>
                      <td className={cellClass}>{cell(r['target_table'])}</td>
                      <td className={cellClass}>{cell(r['column_name'])}</td>
                      <td className={cellClass}>
                        <button type="button" className="text-link underline-offset-2 hover:underline" onClick={() => setDomain(cell(r['domain']))}>
                          {cell(r['domain'])}
                        </button>
                      </td>
                      <td className={cellClass}>{cell(r['parent_column'])}</td>
                    </tr>
                  ))}
                </Table>
              </Panel>
              <Panel
                title={domain ? `Values of ${domain}` : 'List values'}
                hint={d.truncated ? `Showing the first 2,000 of ${d.rowCount}. Pick a list to narrow it.` : `${d.rowCount} values.`}
                actions={
                  <select className={input} value={domain} onChange={(e) => setDomain(e.target.value)} aria-label="List">
                    <option value="">Every list</option>
                    {lists.map((l) => (
                      <option key={l} value={l}>
                        {l}
                      </option>
                    ))}
                  </select>
                }
              >
                <Table scrollable head={['List', 'Parent', 'Code', 'Description', 'In template', 'On create', 'Active']} empty={d.values.length === 0 ? 'No values.' : null}>
                  {d.values.map((v, i) => (
                    <tr key={`${cell(v['domain'])}|${cell(v['parent_code'])}|${cell(v['code'])}|${i}`} className={rowClass}>
                      <td className={cellClass}>{cell(v['domain'])}</td>
                      <td className={cellClass}>{cell(v['parent_code'])}</td>
                      <td className={cellClass}>{cell(v['code'])}</td>
                      <td className={cellClass}>{cell(v['description'])}</td>
                      <td className={cellClass}>{cell(v['allowed_in_template'])}</td>
                      <td className={cellClass}>{cell(v['allowed_on_create'])}</td>
                      <td className={cellClass}>{cell(v['is_active'])}</td>
                    </tr>
                  ))}
                </Table>
              </Panel>
            </>
          );
        }}
      </Loaded>
      <Loaded state={classes.state} onRetry={classes.reload}>
        {(c) => (
          <Panel title="Classes and their characteristic values" hint="SAP classes per class type; pick one to see its value lists.">
            <Table scrollable head={['Class type', 'Class', 'Description', 'Characteristics', '']} empty={c.rows.length === 0 ? 'No classes.' : null}>
              {c.rows.map((r) => (
                <tr key={`${cell(r['class_type'])}|${cell(r['class'])}`} className={rowClass}>
                  <td className={cellClass}>{cell(r['class_type'])}</td>
                  <td className={cellClass}>{cell(r['class'])}</td>
                  <td className={cellClass}>{cell(r['class_description'])}</td>
                  <td className={cellClass}>{cell(r['characteristic_count'])}</td>
                  <td className={cellClass}>
                    <button type="button" className={button.small} onClick={() => void showClass(cell(r['class']))}>
                      Values
                    </button>
                  </td>
                </tr>
              ))}
            </Table>
          </Panel>
        )}
      </Loaded>
      {values.status !== 'idle' ? (
        <Panel title={`Value lists of ${className}`}>
          {values.status === 'loading' ? <p className="p-400 text-muted-foreground">Loading…</p> : null}
          {values.status === 'error' ? <div className="p-300"><SaveError message={values.message ?? null} /></div> : null}
          {values.status === 'ready' && values.data ? (
            <Table head={['Characteristic', 'Value', 'Description']} empty={values.data.rows.length === 0 ? 'This class has no value lists.' : null}>
              {values.data.rows.map((v, i) => (
                <tr key={`${cell(v['characteristic'])}|${cell(v['characteristic_value'])}|${i}`} className={rowClass}>
                  <td className={cellClass}>{cell(v['characteristic'])}</td>
                  <td className={cellClass}>{cell(v['characteristic_value'])}</td>
                  <td className={cellClass}>{cell(v['characteristic_value_description'])}</td>
                </tr>
              ))}
            </Table>
          ) : null}
        </Panel>
      ) : null}
    </div>
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// ADM-09 Mandatory fields (read-only: the data engineer's field map)
// ---------------------------------------------------------------------------------------------------------------------

export function MandatoryFieldsTab() {
  const data = useLoad(useCallback(() => loadReference('FIELD_MAP'), []));
  return (
    <Loaded state={data.state} onRetry={data.reload}>
      {(d) => (
        <Panel
          title="Mandatory fields"
          hint="For each SAP upload sheet: which fields can be edited (active, not a key) and which are required when equipment is created. Read-only: the data engineer's configuration (D-78)."
        >
          {d.isConfigured === false ? (
            <p className="p-400 text-300">Not configured by the data engineer yet. Until then the app's own field catalogue decides which fields can be edited (D-88).</p>
          ) : (
            <Table scrollable head={['Sheet', 'Order', 'Column', 'Source', 'Key', 'Required on create', 'Active']} empty={d.rows.length === 0 ? 'No columns.' : null}>
              {d.rows.map((r) => (
                <tr key={`${cell(r['template_name'])}|${cell(r['sheet_name'])}|${cell(r['column_order'])}`} className={rowClass}>
                  <td className={cellClass}>
                    {cell(r['template_name'])} / {cell(r['sheet_name'])}
                  </td>
                  <td className={cellClass}>{cell(r['column_order'])}</td>
                  <td className={cellClass}>{cell(r['column_header'])}</td>
                  <td className={cellClass}>
                    {cell(r['source_table'])}.{cell(r['source_column'])}
                  </td>
                  <td className={cellClass}>{cell(r['is_key'])}</td>
                  <td className={cellClass}>{cell(r['is_required_on_create'])}</td>
                  <td className={cellClass}>{cell(r['is_active'])}</td>
                </tr>
              ))}
            </Table>
          )}
        </Panel>
      )}
    </Loaded>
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
    <Loaded state={data.state} onRetry={data.reload}>
      {(d) => {
        const allowed = COLUMNS.filter((c) => d.allowedColumns.includes(viewColumn(c.column)));
        const mapped = (r: string) => d.mappings.filter((m) => m.roleName === r).sort((a, b) => a.position - b.position).map((m) => m.columnKey);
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
          <div className="space-y-600">
            <Panel
              title="Search columns by role"
              hint="The Equipment search columns a role's people see when they open the page. A person with several roles sees all their roles' columns; a column shared by two roles takes its earlier place. With no mapping a person sees the standard columns."
              actions={
                <select className={input} value={role} onChange={(e) => pickRole(e.target.value)} aria-label="Role">
                  <option value="">Pick a role</option>
                  {roleNames.map((r) => (
                    <option key={r} value={r}>
                      {r}
                      {mappedRoles.includes(r) ? ' (mapped)' : ''}
                    </option>
                  ))}
                </select>
              }
            >
              {role === '' ? (
                <p className="p-400 text-300 text-muted-foreground">
                  Pick a role. Mapped today: {mappedRoles.length === 0 ? 'none' : mappedRoles.join(', ')}.
                </p>
              ) : (
                <div className="grid gap-400 p-400 md:grid-cols-2">
                  <fieldset>
                    <legend className="text-300 font-medium">Columns</legend>
                    <div className="mt-200 grid gap-100">
                      {allowed.map((c) => {
                        const key = viewColumn(c.column);
                        return (
                          <label key={key} className="inline-flex items-center gap-200 text-300">
                            <input
                              type="checkbox"
                              checked={current.includes(key)}
                              onChange={(e) => setChosen(e.target.checked ? [...current, key] : current.filter((k) => k !== key))}
                            />
                            {c.label}
                          </label>
                        );
                      })}
                    </div>
                  </fieldset>
                  <div>
                    <p className="text-300 font-medium">Order on the page</p>
                    {current.length === 0 ? (
                      <p className="mt-200 text-300 text-muted-foreground">
                        No columns: this role's people see the standard columns ({DEFAULT_COLUMNS.length}).
                      </p>
                    ) : (
                      <ol className="mt-200 space-y-100">
                        {current.map((k, i) => (
                          <li key={k} className="flex items-center gap-200 text-300">
                            <span className="w-600 text-right text-muted-foreground">{i + 1}.</span>
                            <span className="flex-1">{label(k)}</span>
                            <button type="button" className={button.small} disabled={i === 0} onClick={() => move(k, -1)} aria-label={`Move ${label(k)} up`}>
                              Up
                            </button>
                            <button type="button" className={button.small} disabled={i === current.length - 1} onClick={() => move(k, 1)} aria-label={`Move ${label(k)} down`}>
                              Down
                            </button>
                          </li>
                        ))}
                      </ol>
                    )}
                    <div className="mt-400 space-y-200">
                      <SaveError message={save.error} />
                      <button type="button" className={button.primary} disabled={save.busy || chosen === null} onClick={() => void submit()}>
                        Save columns for {role}
                      </button>
                    </div>
                  </div>
                </div>
              )}
            </Panel>
            <Panel title="Mappings">
              <Table head={['Role', 'Columns, in order', 'Changed']} empty={mappedRoles.length === 0 ? 'No role has its own columns yet.' : null}>
                {mappedRoles.map((r) => {
                  const rows = d.mappings.filter((m) => m.roleName === r);
                  const last = rows.map((m) => m.updatedAtUtc ?? '').sort().pop() ?? null;
                  return (
                    <tr key={r} className={rowClass}>
                      <td className={cellClass}>{r}</td>
                      <td className={cellClass}>{mapped(r).map(label).join(', ')}</td>
                      <td className={cellClass}>{when(last)}</td>
                    </tr>
                  );
                })}
              </Table>
            </Panel>
          </div>
        );
      }}
    </Loaded>
  );
}
