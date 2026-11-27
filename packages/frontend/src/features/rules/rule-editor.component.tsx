import { ArrowLeft } from 'lucide-react';
import { useId, useState, type ReactNode } from 'react';

import { hrefFor, navigate } from '@/app/router';
import { useRegisteredProfile } from '@/app/profile.context';
import { ErrorState, LoadingState } from '@/components/states';
import { badge, button, card, input } from '@/components/ui';
import { useLoad } from '@/hooks/use-load';
import { errorText } from '@/lib/act-answer';
import { BLANK } from '@/lib/format';

import { SourceNotice } from './rules-catalog.component';
import { fetchRuleDefinition, type RuleDefinition } from './rules-api';
import { previewRule, saveRuleDraft, testRule, type PreviewAnswer, type TestAnswer } from './rule-editor-api';
import {
  CONTRACT_COLUMNS,
  EMPTY_FORM,
  OPTIONAL_COLUMNS,
  QUERY_MAX,
  TOKENS,
  draftArguments,
  draftProblem,
  type DraftForm,
} from './rule-editor-model';
import { requestModeHint, requestModeLabel, ruleStatusBadge, ruleStatusLabel, targetText } from './rules-model';
import { PreviewPanel } from './rule-preview.component';

/** The screen: reads the person's groups for the owner-group suggestions, then shows the editor. */
export function RuleEditorScreen({ idText }: { idText: string | null }) {
  const profile = useRegisteredProfile();
  return <RuleEditor ruleId={idText === null ? null : decodeURIComponent(idText)} myGroups={profile?.groups ?? []} />;
}

/** Loads the version to edit: the open draft when there is one, else the version the catalogue shows. */
async function loadForEdit(ruleId: string): Promise<RuleDefinition | null> {
  const shown = await fetchRuleDefinition(ruleId, 0);
  const draft = shown?.rights.openDraftVersion ?? null;
  if (shown !== null && draft !== null && draft !== shown.version?.ruleVersion) return (await fetchRuleDefinition(ruleId, draft)) ?? shown;
  return shown;
}

function formFrom(d: RuleDefinition): DraftForm {
  const v = d.version;
  if (v === null) return { ...EMPTY_FORM };
  return {
    ruleId: v.ruleId,
    ruleName: v.ruleName ?? '',
    description: v.description ?? '',
    entityType: v.entityType ?? 'EQUIPMENT',
    severity: v.severity ?? 'WARN',
    requestMode: v.requestMode ?? 'REPORT_ONLY',
    queryText: v.queryText ?? '',
    ownerGroup: v.ownerGroup ?? '',
    resolutionGroup: v.resolutionGroup ?? '',
    classes: d.classes.map((c) => c.classCode).join(', ') || '*',
    badIds: d.fixtures.filter((f) => f.expectedOutcome === 'VIOLATES').map((f) => f.atlasEntityId).join(', '),
    goodIds: d.fixtures.filter((f) => f.expectedOutcome === 'PASSES').map((f) => f.atlasEntityId).join(', '),
    changeReason: '',
  };
}

/**
 * S-9 rule editor (POC-APP-15, POC-APP-16; MIG-7 / APP-6; V-23): write a rule as one query over the table tokens, save it
 * as a draft, test it (the SQL, the tokens, the contract columns, the checks Oxy asked for and the known-bad and
 * known-good objects), and preview which requests it would create. Publishing is on the rule's page (publishers only).
 * The rule id is fixed after the first save (AC-1). Until the data engineer's engine lands everything runs on the app's
 * stand-in engine, over his seed (MIG-9).
 */
export function RuleEditor({ ruleId, myGroups }: { ruleId: string | null; myGroups: readonly string[] }) {
  const state = useLoad(`rule-edit:${ruleId ?? '(new)'}`, () => (ruleId === null ? Promise.resolve(null) : loadForEdit(ruleId)));

  return (
    <div className="space-y-400">
      <nav aria-label="Breadcrumb">
        <a
          className="inline-flex items-center gap-100 text-300 font-medium text-brand-foreground underline-offset-2 hover:underline"
          href={hrefFor(ruleId === null ? '/rules' : `/rules/${encodeURIComponent(ruleId)}`)}
        >
          <ArrowLeft aria-hidden="true" className="icon-size-200" />
          {ruleId === null ? 'Rules' : ruleId}
        </a>
      </nav>
      {state.status === 'loading' ? <LoadingState rows={6} label="Loading the rule" /> : null}
      {state.status === 'error' ? <ErrorState title="The rule could not be loaded" message={state.message} onRetry={state.retry} /> : null}
      {state.status === 'ready' ? (
        ruleId !== null && state.data === null ? (
          <ErrorState title="No such rule" message={`There is no rule "${ruleId}".`} onRetry={() => navigate('/rules')} />
        ) : (
          <EditorForm key={state.data?.version?.ruleVersion ?? 'new'} definition={state.data} myGroups={myGroups} />
        )
      ) : null}
    </div>
  );
}

function EditorForm({ definition, myGroups }: { definition: RuleDefinition | null; myGroups: readonly string[] }) {
  const ids = useId();
  const isNew = definition === null;
  const [form, setForm] = useState<DraftForm>(() => (definition === null ? { ...EMPTY_FORM } : formFrom(definition)));
  // The draft this screen saved or tested (null = nothing saved here yet).
  const [saved, setSaved] = useState<{ version: number; status: string | null } | null>(null);
  const [busy, setBusy] = useState<'save' | 'test' | 'preview' | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [test, setTest] = useState<TestAnswer | null>(null);
  const [preview, setPreview] = useState<PreviewAnswer | null>(null);
  const [dirty, setDirty] = useState(false);

  const mayEdit = isNew || definition.rights.mayEdit || definition.rights.isAdmin;
  const v = definition?.version ?? null;
  // The version the Test and Preview buttons act on: the one just saved, else the open draft that was loaded.
  const draftVersion = saved?.version ?? (v !== null && (v.status === 'DRAFT' || v.status === 'TESTED') ? v.ruleVersion : null);
  const draftStatus = saved?.status ?? (draftVersion !== null ? (v?.status ?? null) : null);
  const problem = draftProblem(form);
  const set = (key: keyof DraftForm) => (value: string) => {
    setForm((f) => ({ ...f, [key]: value }));
    setDirty(true);
  };

  async function save() {
    if (problem !== null || busy !== null) return;
    setBusy('save');
    setError(null);
    try {
      const answer = await saveRuleDraft(draftArguments(form, isNew && saved === null));
      if (answer.ruleVersion !== null) setSaved({ version: answer.ruleVersion, status: answer.ruleStatus });
      setDirty(false);
      setTest(null);
      setPreview(null);
      if (isNew && answer.ruleId) navigate(`/rules/${encodeURIComponent(answer.ruleId)}/edit`, undefined, { replace: true });
    } catch (failure) {
      setError(errorText(failure));
    } finally {
      setBusy(null);
    }
  }

  async function runTest() {
    if (draftVersion === null || busy !== null) return;
    setBusy('test');
    setError(null);
    try {
      const answer = await testRule(form.ruleId.trim().toUpperCase(), draftVersion);
      setTest(answer);
      setSaved({ version: draftVersion, status: answer.testStatus === 'SUCCEEDED' ? 'TESTED' : 'DRAFT' });
    } catch (failure) {
      setError(errorText(failure));
    } finally {
      setBusy(null);
    }
  }

  async function runPreview() {
    if (draftVersion === null || busy !== null) return;
    setBusy('preview');
    setError(null);
    try {
      setPreview(await previewRule(form.ruleId.trim().toUpperCase(), draftVersion));
    } catch (failure) {
      setError(errorText(failure));
    } finally {
      setBusy(null);
    }
  }

  if (!mayEdit) {
    return (
      <p role="note" className="rounded-md border border-border bg-card px-400 py-300 text-300">
        Only a member of the rule&apos;s owner group ({v?.ownerGroup ?? 'unknown'}) with the right to edit rules, or an admin, can change this rule.
      </p>
    );
  }

  return (
    <>
      <header className="space-y-200">
        <h1 className="text-600 font-semibold">{isNew && saved === null ? 'New rule' : `Edit ${form.ruleName || form.ruleId}`}</h1>
        <p className="flex flex-wrap items-center gap-200 text-300">
          {draftVersion !== null ? (
            <span className={ruleStatusBadge(draftStatus)}>
              draft version {draftVersion}: {ruleStatusLabel(draftStatus)}
              {dirty ? ' (unsaved changes)' : ''}
            </span>
          ) : v !== null ? (
            <span className={badge.neutral}>Saving creates version {(v.ruleVersion ?? 0) + 1}; version {v.ruleVersion} stays as it is.</span>
          ) : null}
        </p>
      </header>
      <SourceNotice rulesSource={v?.rulesSource ?? null} />

      <form
        className="grid gap-400 lg:grid-cols-3"
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <section className={`${card} space-y-300 p-400 lg:col-span-2`} aria-label="The rule">
          <div className="grid gap-300 sm:grid-cols-2">
            <Field id={`${ids}-id`} label="Rule id" hint={isNew && saved === null ? 'Fixed after the first save.' : 'Fixed (AC-1).'}>
              <input
                id={`${ids}-id`}
                className={`${input} font-mono`}
                value={form.ruleId}
                readOnly={!isNew || saved !== null}
                maxLength={64}
                onChange={(e) => set('ruleId')(e.target.value)}
              />
            </Field>
            <Field id={`${ids}-name`} label="Name">
              <input id={`${ids}-name`} className={input} value={form.ruleName} maxLength={200} onChange={(e) => set('ruleName')(e.target.value)} />
            </Field>
          </div>
          <Field id={`${ids}-desc`} label="What it checks (description)">
            <textarea id={`${ids}-desc`} className={input} rows={2} maxLength={2000} value={form.description} onChange={(e) => set('description')(e.target.value)} />
          </Field>
          <Field
            id={`${ids}-query`}
            label="Query"
            hint={`One SELECT (or WITH ... SELECT) over the tokens on the right, returning ${CONTRACT_COLUMNS.join(', ')}; optionally ${OPTIONAL_COLUMNS.join(', ')}. ${form.queryText.length} / ${QUERY_MAX}`}
          >
            <textarea
              id={`${ids}-query`}
              className={`${input} font-mono text-200`}
              rows={14}
              spellCheck={false}
              value={form.queryText}
              onChange={(e) => set('queryText')(e.target.value)}
            />
          </Field>
          <div className="grid gap-300 sm:grid-cols-3">
            <Field id={`${ids}-entity`} label="Checks">
              <select id={`${ids}-entity`} className={input} value={form.entityType} onChange={(e) => set('entityType')(e.target.value)}>
                <option value="EQUIPMENT">Equipment</option>
                <option value="FLOC">Functional locations</option>
              </select>
            </Field>
            <Field id={`${ids}-sev`} label="Severity">
              <select id={`${ids}-sev`} className={input} value={form.severity} onChange={(e) => set('severity')(e.target.value)}>
                <option value="ERROR">ERROR</option>
                <option value="WARN">WARN</option>
              </select>
            </Field>
            <Field id={`${ids}-mode`} label="Routing" hint={requestModeHint(form.requestMode)}>
              <select id={`${ids}-mode`} className={input} value={form.requestMode} onChange={(e) => set('requestMode')(e.target.value)}>
                <option value="CREATE_REQUEST">{requestModeLabel('CREATE_REQUEST')}</option>
                <option value="REPORT_ONLY">{requestModeLabel('REPORT_ONLY')}</option>
              </select>
            </Field>
          </div>
          <div className="grid gap-300 sm:grid-cols-3">
            <Field id={`${ids}-classes`} label="Applies to classes" hint="Comma separated; * = every class.">
              <input id={`${ids}-classes`} className={`${input} font-mono`} value={form.classes} onChange={(e) => set('classes')(e.target.value)} />
            </Field>
            <Field id={`${ids}-owner`} label="Owner group (edits the rule)">
              <input id={`${ids}-owner`} className={input} list={`${ids}-groups`} value={form.ownerGroup} maxLength={64} onChange={(e) => set('ownerGroup')(e.target.value)} />
              <datalist id={`${ids}-groups`}>
                {myGroups.map((g) => (
                  <option key={g} value={g} />
                ))}
              </datalist>
            </Field>
            <Field id={`${ids}-res`} label="Resolution group (gives a missing value)">
              <input id={`${ids}-res`} className={input} value={form.resolutionGroup} maxLength={64} onChange={(e) => set('resolutionGroup')(e.target.value)} />
            </Field>
          </div>
          <div className="grid gap-300 sm:grid-cols-2">
            <Field id={`${ids}-bad`} label="Known-bad objects (ATLAS ids the rule must find)" hint="At least one: an empty result is not proof that the rule works.">
              <input id={`${ids}-bad`} className={`${input} font-mono`} value={form.badIds} onChange={(e) => set('badIds')(e.target.value)} />
            </Field>
            <Field id={`${ids}-good`} label="Known-good objects (ATLAS ids it must not find)">
              <input id={`${ids}-good`} className={`${input} font-mono`} value={form.goodIds} onChange={(e) => set('goodIds')(e.target.value)} />
            </Field>
          </div>
          <Field id={`${ids}-why`} label="Why this change">
            <input id={`${ids}-why`} className={input} value={form.changeReason} maxLength={400} onChange={(e) => set('changeReason')(e.target.value)} />
          </Field>

          {error !== null ? (
            <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
              {error}
            </p>
          ) : null}
          <div className="flex flex-wrap items-center gap-200">
            <button type="submit" className={button.primary} disabled={problem !== null || busy !== null}>
              {busy === 'save' ? 'Saving…' : 'Save draft'}
            </button>
            <button type="button" className={button.secondary} onClick={() => void runTest()} disabled={draftVersion === null || dirty || busy !== null}>
              {busy === 'test' ? 'Testing…' : 'Test'}
            </button>
            <button type="button" className={button.secondary} onClick={() => void runPreview()} disabled={draftVersion === null || dirty || busy !== null}>
              {busy === 'preview' ? 'Previewing…' : 'Preview requests'}
            </button>
            <span className="text-200 text-muted-foreground">
              {problem ?? (dirty && draftVersion !== null ? 'Save before testing: a test is of the saved query.' : draftStatus === 'TESTED' ? 'Tested: a publisher can publish it from the rule page.' : '')}
            </span>
          </div>
        </section>

        <aside className={`${card} p-400`} aria-label="Table tokens">
          <h2 className="text-200 font-semibold uppercase tracking-wide text-muted-foreground">Table tokens</h2>
          <p className="mt-100 text-200 text-muted-foreground">A rule reads data only through these. The engine fills in the tables when it runs.</p>
          <dl className="mt-300 space-y-200">
            {TOKENS.map((t) => (
              <div key={t.token}>
                <dt className="font-mono text-200">{t.token}</dt>
                <dd className="text-200 text-muted-foreground">{t.meaning}</dd>
              </div>
            ))}
          </dl>
        </aside>
      </form>

      {test !== null ? <TestPanel answer={test} /> : null}
      {preview !== null ? <PreviewPanel answer={preview} /> : null}
    </>
  );
}

function Field({ id, label, hint, children }: { id: string; label: string; hint?: string; children: ReactNode }) {
  return (
    <div>
      <label htmlFor={id} className="text-200 font-medium">
        {label}
      </label>
      <div className="mt-100">{children}</div>
      {hint ? <p className="mt-100 text-200 text-muted-foreground">{hint}</p> : null}
    </div>
  );
}

function TestPanel({ answer }: { answer: TestAnswer }) {
  const passed = answer.testStatus === 'SUCCEEDED';
  return (
    <section aria-label="Test result" className={`${card} overflow-hidden`}>
      <div className="space-y-200 border-b border-border px-400 py-300">
        <h2 className="flex flex-wrap items-center gap-200 text-400 font-semibold">
          Test <span className={passed ? badge.success : badge.warning}>{passed ? 'passed' : 'failed'}</span>
        </h2>
        <p className="text-300">
          {answer.rowCount !== null ? `${answer.rowCount} finding${answer.rowCount === 1 ? '' : 's'}` : 'No findings counted'}
          {answer.durationMs !== null ? ` in ${answer.durationMs} ms` : ''}.
        </p>
        {answer.testMessage ? (
          <p role={passed ? undefined : 'alert'} className="text-300">
            {answer.testMessage}
          </p>
        ) : null}
      </div>
      {answer.rows.length === 0 ? (
        <p className="px-400 py-300 text-300 text-muted-foreground">No sample rows.</p>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full min-w-max border-collapse text-250 leading-250">
            <caption className="sr-only">Sample rows of the test (up to 200)</caption>
            <thead>
              <tr className="bg-muted text-left text-200 uppercase tracking-wide text-muted-foreground">
                <th scope="col" className="px-400 py-200 font-semibold">Object</th>
                <th scope="col" className="px-400 py-200 font-semibold">Field</th>
                <th scope="col" className="px-400 py-200 font-semibold">Now</th>
                <th scope="col" className="px-400 py-200 font-semibold">Proposed</th>
                <th scope="col" className="px-400 py-200 font-semibold">Finding</th>
              </tr>
            </thead>
            <tbody>
              {answer.rows.map((r, i) => (
                <tr key={`${r.atlasEntityId}|${i}`} className="border-t border-divider align-top transition-colors hover:bg-row-hover">
                  <th scope="row" className="px-400 py-300 text-left font-mono font-normal">
                    {r.atlasEntityId}
                  </th>
                  <td className="px-400 py-300">{targetText(r)}</td>
                  <td className="px-400 py-300">{r.currentValue ?? BLANK}</td>
                  <td className="px-400 py-300">{r.proposedValue ?? <span className="text-muted-foreground">needs a value</span>}</td>
                  <td className="px-400 py-300">{r.violationDescription ?? BLANK}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
