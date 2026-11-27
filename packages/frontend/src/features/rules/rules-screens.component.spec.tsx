import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { fetchRules, fetchRuleDefinition, fetchRuleResults } = vi.hoisted(() => ({
  fetchRules: vi.fn(),
  fetchRuleDefinition: vi.fn(),
  fetchRuleResults: vi.fn(),
}));
vi.mock('./rules-api', () => ({ fetchRules, fetchRuleDefinition, fetchRuleResults }));
const { previewRule, publishRule, retireRule, runRulesNow } = vi.hoisted(() => ({
  previewRule: vi.fn(),
  publishRule: vi.fn(),
  retireRule: vi.fn(),
  runRulesNow: vi.fn(),
}));
vi.mock('./rule-editor-api', () => ({ previewRule, publishRule, retireRule, runRulesNow }));

import { RuleDetail } from './rule-detail.component';
import { RulesCatalog } from './rules-catalog.component';

const ENVELOPE = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };

const catalogRow = (over: Record<string, unknown>) => ({
  ruleId: 'SYN_A', catalogStatus: 'PUBLISHED', shownVersion: 1, currentVersion: 1, latestVersion: 1, hasDraft: false,
  ruleName: 'SYN rule A', description: null, entityType: 'EQUIPMENT', severity: 'ERROR', requestMode: 'CREATE_REQUEST',
  ownerGroup: 'G', resolutionGroup: 'G', classes: 'HEATER_TREATER', testedAtUtc: null, testedBy: null, publishedAtUtc: null,
  publishedBy: null, lastRunId: '-1', lastRunStatus: 'SUCCEEDED', lastRunAtUtc: '2026-11-22T02:10:00.000Z', lastRunError: null,
  validRunId: '-1', validRunAtUtc: '2026-11-22T02:11:00.000Z', resultCount: 20, objectCount: 20, requestsCreated: 18,
  requestsSuppressed: 2, ...over,
});

describe('S-9 rule catalogue', () => {
  beforeEach(() => fetchRules.mockReset());

  it('lists every rule with status, mode, classes and its last run, and labels stand-in data', async () => {
    fetchRules.mockResolvedValue({
      ...ENVELOPE, rulesSource: 'DEV', canEditRules: false, canPublishRules: false, canRunRules: false,
      rules: [
        catalogRow({}),
        catalogRow({ ruleId: 'SYN_B', ruleName: 'SYN rule B', catalogStatus: 'DRAFT', requestMode: 'REPORT_ONLY', classes: '*', lastRunStatus: null, validRunId: null, hasDraft: true }),
      ],
    });
    render(<RulesCatalog />);
    const table = await screen.findByRole('table', { name: /Every business rule/ });
    const a = within(table).getByRole('row', { name: /SYN rule A/ });
    expect(within(a).getByRole('link', { name: 'SYN rule A' })).toHaveAttribute('href', '#/rules/SYN_A');
    expect(within(a).getByText('Auto-route')).toBeInTheDocument();
    expect(within(a).getByText('Published')).toBeInTheDocument();
    expect(within(a).getByText('20')).toBeInTheDocument();
    const b = within(table).getByRole('row', { name: /SYN rule B/ });
    expect(within(b).getByText('Manual (report only)')).toBeInTheDocument();
    expect(within(b).getByText('Every class')).toBeInTheDocument();
    expect(within(b).getByText('never run')).toBeInTheDocument();
    expect(within(b).getByText(/a newer draft exists/)).toBeInTheDocument();
    expect(screen.getByRole('note')).toHaveTextContent('stand-in');
  });

  it('offers New rule to editors and Run rules now to admins, and reports the run (MIG-7)', async () => {
    fetchRules.mockResolvedValue({ ...ENVELOPE, rulesSource: 'DEV', canEditRules: true, canPublishRules: false, canRunRules: true, rules: [catalogRow({})] });
    runRulesNow.mockResolvedValue({ ...ENVELOPE, runId: '-9', rulesRun: 3, rulesFailed: 0, results: 50, requestsCreated: 20, requestsSuppressed: 10 });
    render(<RulesCatalog />);
    expect(await screen.findByRole('link', { name: 'New rule' })).toHaveAttribute('href', '#/rules/new');
    fireEvent.click(screen.getByRole('button', { name: 'Run rules now' }));
    expect(await screen.findByRole('status')).toHaveTextContent('3 rules ran, 50 findings, 20 new requests');
    expect(runRulesNow).toHaveBeenCalledWith('');
  });

  it('shows no stand-in notice for the real rules, and an empty state without rules', async () => {
    fetchRules.mockResolvedValue({ ...ENVELOPE, rulesSource: 'GOLD', canEditRules: false, canPublishRules: false, canRunRules: false, rules: [] });
    render(<RulesCatalog />);
    expect(await screen.findByText('No rules yet')).toBeInTheDocument();
    expect(screen.queryByRole('note')).toBeNull();
  });

  it('shows a failure with a way to try again', async () => {
    fetchRules.mockRejectedValueOnce(new Error('function said no'));
    render(<RulesCatalog />);
    expect(await screen.findByRole('alert')).toHaveTextContent('function said no');
  });
});

const version = (over: Record<string, unknown>) => ({
  ruleId: 'SYN_A', ruleVersion: 2, ruleName: 'SYN rule A', description: 'SYN checks something', entityType: 'EQUIPMENT',
  severity: 'ERROR', requestMode: 'CREATE_REQUEST', queryText: 'SELECT 1 FROM {EQUIPMENT} AS e', queryHash: 'h', status: 'PUBLISHED',
  testedHash: 'h', testRowCount: 20, testCheckStatus: 'PASSED', testCheckMessage: null, fixtureStatus: 'PASSED', testedBy: 't', testedAtUtc: '2026-11-21T00:00:00.000Z', effectiveFromUtc: null, effectiveToUtc: null,
  ownerGroup: 'OWNERS', resolutionGroup: 'FIXERS', changeReason: 'SYN reason', createdBy: 'c', createdAtUtc: null, updatedBy: 'u',
  updatedAtUtc: null, publishedBy: 'p', publishedAtUtc: '2026-11-21T01:00:00.000Z', isInForce: true, testIsCurrent: true, rulesSource: 'DEV',
  ...over,
});

const definition = (over: Record<string, unknown> = {}) => ({
  ...ENVELOPE, found: true, version: version({}),
  classes: [{ entityType: 'EQUIPMENT', classCode: '*' }],
  versions: [
    { ruleVersion: 2, status: 'PUBLISHED', changeReason: null, updatedBy: null, updatedAtUtc: null, publishedBy: null, publishedAtUtc: null, effectiveFromUtc: null, effectiveToUtc: null, queryHash: null, isInForce: true },
    { ruleVersion: 1, status: 'RETIRED', changeReason: null, updatedBy: null, updatedAtUtc: null, publishedBy: null, publishedAtUtc: null, effectiveFromUtc: null, effectiveToUtc: null, queryHash: null, isInForce: false },
  ],
  rights: { mayEdit: false, mayPreview: false, mayPublish: false, isAdmin: false, openDraftVersion: null },
  fixtures: [{ entityType: 'EQUIPMENT', atlasEntityId: -45, expectedOutcome: 'VIOLATES', note: null }],
  runs: [
    { runId: '-1', ruleVersion: 2, triggerSource: 'NIGHTLY', runStatus: 'SUCCEEDED', startedAtUtc: '2026-11-22T02:10:00.000Z', completedAtUtc: null, durationMs: 10, errorMessage: null, resultCount: 3, objectCount: 3, inPopulation: 2, outsidePopulation: 1, requestsCreated: 3, requestsSuppressed: 0, notTurned: 0, notProcessed: 0, sampleAtlasIds: null },
  ],
  ...over,
});

const results = (over: Record<string, unknown> = {}) => ({
  ...ENVELOPE, runId: '-1', ruleVersion: 2, runStatus: 'SUCCEEDED', startedAtUtc: null, completedAtUtc: '2026-11-22T02:11:00.000Z',
  totalRows: 30, hasMore: true,
  rows: [
    { resultId: '-5', entityType: 'EQUIPMENT', atlasEntityId: -45, objectNumber: '990000000045', techId: 'SYN-TAG-45', objectDescription: null,
      functionalLocation: 'SYN-FL-45', profitCenterName: null, inHeaterPopulation: true, targetTable: 'equipment_characteristic', columnName: null,
      className: 'HEATER_TREATER', characteristicName: 'VE_FIRED_OR_UNFIRED', currentValue: 'UNFIRED', proposedValue: 'FIRED',
      violationDescription: 'SYN treater marked UNFIRED', note: 'SYN note', requestMode: 'CREATE_REQUEST', outcome: 'CREATED', requestId: 12,
      requestRef: 'CR-000012', requestStatus: 'PENDING_RESPONSIBLE' },
  ],
  ...over,
});

describe('S-9 one rule', () => {
  beforeEach(() => {
    fetchRuleDefinition.mockReset();
    fetchRuleResults.mockReset();
    fetchRuleDefinition.mockResolvedValue(definition());
    fetchRuleResults.mockResolvedValue(results());
  });

  it('shows the rule, its SQL for everyone, routing, runs and the stand-in notice', async () => {
    render(<RuleDetail idText="SYN_A" />);
    expect(await screen.findByRole('heading', { level: 1, name: 'SYN rule A' })).toBeInTheDocument();
    expect(fetchRuleDefinition).toHaveBeenCalledWith('SYN_A', 0);
    expect(screen.getByText('SELECT 1 FROM {EQUIPMENT} AS e')).toBeInTheDocument();
    expect(screen.getByText('every class')).toBeInTheDocument();
    expect(screen.getByText('OWNERS')).toBeInTheDocument();
    expect(screen.getByText('this exact query')).toBeInTheDocument();
    expect(screen.getByRole('note')).toHaveTextContent('stand-in');
    const runs = screen.getByRole('table', { name: /runs/ });
    expect(within(runs).getByText('2 / 1')).toBeInTheDocument();
  });

  it('lists the findings with links to the equipment and the request, and pages', async () => {
    render(<RuleDetail idText="SYN_A" />);
    const table = await screen.findByRole('table', { name: 'The findings of the run' });
    expect(within(table).getByRole('link', { name: 'SYN-TAG-45' })).toHaveAttribute('href', '#/equipment/-45');
    expect(within(table).getByRole('link', { name: 'CR-000012' })).toHaveAttribute('href', '#/requests/12');
    expect(within(table).getByText('VE_FIRED_OR_UNFIRED (class HEATER_TREATER)')).toBeInTheDocument();
    expect(fetchRuleResults).toHaveBeenLastCalledWith('SYN_A', { runId: '', population: 'ALL', offset: 0, pageSize: 25 });
    fireEvent.click(screen.getByRole('button', { name: 'Next' }));
    await waitFor(() => expect(fetchRuleResults).toHaveBeenLastCalledWith('SYN_A', { runId: '', population: 'ALL', offset: 25, pageSize: 25 }));
    fireEvent.change(await screen.findByLabelText('Show'), { target: { value: 'POV_HEATER' } });
    await waitFor(() => expect(fetchRuleResults).toHaveBeenLastCalledWith('SYN_A', { runId: '', population: 'POV_HEATER', offset: 0, pageSize: 25 }));
  });

  it('reads another version when one is picked', async () => {
    render(<RuleDetail idText="SYN_A" />);
    fireEvent.change(await screen.findByLabelText('Version'), { target: { value: '1' } });
    await waitFor(() => expect(fetchRuleDefinition).toHaveBeenCalledWith('SYN_A', 1));
  });

  it('shows no actions to a reader, and the test objects (MIG-7)', async () => {
    render(<RuleDetail idText="SYN_A" />);
    await screen.findByRole('heading', { level: 1, name: 'SYN rule A' });
    expect(screen.queryByRole('region', { name: 'Rule actions' })).toBeNull();
    expect(screen.queryByRole('button', { name: /Publish/ })).toBeNull();
    expect(screen.getByText('-45 / —')).toBeInTheDocument();
  });

  it('lets a publisher publish a tested version and an editor open the editor (MIG-7)', async () => {
    fetchRuleDefinition.mockResolvedValue(
      definition({
        version: version({ status: 'TESTED', isInForce: false }),
        rights: { mayEdit: true, mayPreview: true, mayPublish: true, isAdmin: false, openDraftVersion: 2 },
      })
    );
    publishRule.mockResolvedValue({ ...ENVELOPE, outcome: 'PUBLISHED' });
    render(<RuleDetail idText="SYN_A" />);
    expect(await screen.findByRole('link', { name: 'Edit draft (version 2)' })).toHaveAttribute('href', '#/rules/SYN_A/edit');
    fireEvent.click(screen.getByRole('button', { name: 'Publish version 2' }));
    await waitFor(() => expect(publishRule).toHaveBeenCalledWith('SYN_A', 2));
    expect(await screen.findByRole('status')).toHaveTextContent('published and in force');
  });

  it('shows the preview with the would-be outcome of each finding (MIG-7)', async () => {
    fetchRuleDefinition.mockResolvedValue(definition({ rights: { mayEdit: false, mayPreview: true, mayPublish: false, isAdmin: false, openDraftVersion: null } }));
    previewRule.mockResolvedValue({
      ...ENVELOPE, ruleId: 'SYN_A', ruleVersion: 2, requestMode: 'CREATE_REQUEST', rowCount: 2, checked: 2, wouldCreate: 1, wouldNeedValue: 0,
      duplicates: 1, rejectedBefore: 0, blocked: 0, cannotRequest: 0, errors: 0, previewError: null,
      rows: [
        { entityType: 'EQUIPMENT', atlasEntityId: -45, targetTable: 'equipment_characteristic', columnName: null, characteristicName: 'VE_FIRED_OR_UNFIRED',
          currentValue: 'UNFIRED', proposedValue: 'FIRED', violationDescription: 'x', note: null, className: 'HEATER_TREATER', classCode: 'HEATER_TREATER',
          profitCenterName: null, targetCode: 'C:HEATER_TREATER:VE_FIRED_OR_UNFIRED', wouldBe: 'CREATED', requestRef: null, message: null },
        { entityType: 'EQUIPMENT', atlasEntityId: -90, targetTable: 'equipment_characteristic', columnName: null, characteristicName: 'VE_FIRED_OR_UNFIRED',
          currentValue: 'UNFIRED', proposedValue: 'FIRED', violationDescription: 'x', note: null, className: 'HEATER_TREATER', classCode: 'HEATER_TREATER',
          profitCenterName: null, targetCode: 'C:HEATER_TREATER:VE_FIRED_OR_UNFIRED', wouldBe: 'DUPLICATE_SUPPRESSED', requestRef: 'CR-000012', message: null },
      ],
    });
    render(<RuleDetail idText="SYN_A" />);
    fireEvent.click(await screen.findByRole('button', { name: 'Preview version 2' }));
    const table = await screen.findByRole('table', { name: 'What each finding would become' });
    expect(within(table).getByText('New request')).toBeInTheDocument();
    expect(within(table).getByText('Already requested')).toBeInTheDocument();
    expect(within(table).getByText('CR-000012')).toBeInTheDocument();
  });

  it('retires the rule with a reason (MIG-7)', async () => {
    fetchRuleDefinition.mockResolvedValue(definition({ rights: { mayEdit: false, mayPreview: false, mayPublish: true, isAdmin: false, openDraftVersion: null } }));
    retireRule.mockResolvedValue({ ...ENVELOPE, ruleVersion: 2 });
    render(<RuleDetail idText="SYN_A" />);
    fireEvent.click(await screen.findByRole('button', { name: 'Retire…' }));
    const go = screen.getByRole('button', { name: 'Retire the rule' });
    expect(go).toBeDisabled();
    fireEvent.change(screen.getByLabelText('Why retire the rule'), { target: { value: 'Replaced' } });
    fireEvent.click(go);
    await waitFor(() => expect(retireRule).toHaveBeenCalledWith('SYN_A', 'Replaced'));
  });

  it('says when a rule never ran successfully', async () => {
    fetchRuleResults.mockResolvedValue(results({ runId: null, totalRows: 0, hasMore: false, rows: [] }));
    render(<RuleDetail idText="SYN_A" />);
    expect(await screen.findByText(/has no successful run yet/)).toBeInTheDocument();
  });

  it('says there is no such rule', async () => {
    fetchRuleDefinition.mockResolvedValue(null);
    render(<RuleDetail idText="SYN_NONE" />);
    expect(await screen.findByText('No such rule')).toBeInTheDocument();
  });
});
