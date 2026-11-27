import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';

const { fetchRuleDefinition, saveRuleDraft, testRule, previewRule } = vi.hoisted(() => ({
  fetchRuleDefinition: vi.fn(),
  saveRuleDraft: vi.fn(),
  testRule: vi.fn(),
  previewRule: vi.fn(),
}));
vi.mock('./rules-api', () => ({ fetchRuleDefinition }));
vi.mock('./rule-editor-api', () => ({ saveRuleDraft, testRule, previewRule }));

import { RuleEditor } from './rule-editor.component';

const ENVELOPE = { ok: true, status: 'OK', error: null, errorCode: null, userId: 'u', timing: { connectMs: 0, queryMs: 0, totalMs: 0 } };

const type = (label: string | RegExp, value: string) => fireEvent.change(screen.getByLabelText(label), { target: { value } });

const loaded = (over: Record<string, unknown> = {}) => ({
  ...ENVELOPE,
  found: true,
  version: {
    ruleId: 'SYN_A', ruleVersion: 3, ruleName: 'SYN rule A', description: 'd', entityType: 'EQUIPMENT', severity: 'ERROR',
    requestMode: 'CREATE_REQUEST', queryText: 'SELECT 1 FROM {EQUIPMENT} AS e', queryHash: 'h', status: 'DRAFT', testedHash: null,
    testRowCount: null, testCheckStatus: null, testCheckMessage: null, fixtureStatus: null, testedBy: null, testedAtUtc: null, effectiveFromUtc: null, effectiveToUtc: null, ownerGroup: 'DataQualityOwner',
    resolutionGroup: null, changeReason: 'r', createdBy: 'c', createdAtUtc: null, updatedBy: 'u', updatedAtUtc: null, publishedBy: null,
    publishedAtUtc: null, isInForce: false, testIsCurrent: false, rulesSource: 'DEV',
  },
  classes: [{ entityType: 'EQUIPMENT', classCode: 'HEATER_TREATER' }],
  versions: [],
  runs: [],
  rights: { mayEdit: true, mayPreview: true, mayPublish: false, isAdmin: false, openDraftVersion: 3 },
  fixtures: [{ entityType: 'EQUIPMENT', atlasEntityId: -45, expectedOutcome: 'VIOLATES', note: null }],
  ...over,
});

describe('S-9 rule editor', () => {
  beforeEach(() => {
    fetchRuleDefinition.mockReset();
    saveRuleDraft.mockReset();
    testRule.mockReset();
    previewRule.mockReset();
  });

  it('keeps Save off until the form is complete, then saves a new rule and tests it', async () => {
    saveRuleDraft.mockResolvedValue({ ...ENVELOPE, ruleId: 'FXT_NEW', ruleVersion: 1, ruleStatus: 'DRAFT' });
    testRule.mockResolvedValue({
      ...ENVELOPE, runId: '-4', testStatus: 'FAILED', rowCount: 0, durationMs: 12,
      testMessage: 'The test found problems: Name at least one known-bad object (a BAD fixture).', rows: [],
    });
    render(<RuleEditor ruleId={null} myGroups={['DataQualityOwner']} />);
    expect(await screen.findByRole('heading', { level: 1, name: 'New rule' })).toBeInTheDocument();
    const save = screen.getByRole('button', { name: 'Save draft' });
    expect(save).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Test' })).toBeDisabled();
    expect(screen.getByText('{VALUE_ALIAS}')).toBeInTheDocument();

    type('Rule id', 'fxt_new');
    type('Name', 'FXT new rule');
    type('Query', 'SELECT 1 FROM {EQUIPMENT} AS e');
    type(/Owner group/, 'DataQualityOwner');
    type('Why this change', 'First version');
    expect(save).toBeEnabled();
    fireEvent.click(save);
    await waitFor(() => expect(saveRuleDraft).toHaveBeenCalledTimes(1));
    expect(saveRuleDraft.mock.calls[0]?.[0]).toMatchObject({ isNew: 1, ruleId: 'FXT_NEW', classesJson: '["*"]', fixturesJson: '' });

    expect(await screen.findByLabelText('Rule id')).toHaveAttribute('readonly');
    fireEvent.click(screen.getByRole('button', { name: 'Test' }));
    await waitFor(() => expect(testRule).toHaveBeenCalledWith('FXT_NEW', 1));
    expect(await screen.findByRole('region', { name: 'Test result' })).toHaveTextContent('failed');
    expect(screen.getByRole('alert')).toHaveTextContent('known-bad');
  });

  it('opens the open draft of an existing rule with its fixtures, and a change needs a save before a test', async () => {
    fetchRuleDefinition.mockResolvedValue(loaded());
    render(<RuleEditor ruleId="SYN_A" myGroups={[]} />);
    expect(await screen.findByLabelText('Rule id')).toHaveValue('SYN_A');
    expect(screen.getByLabelText('Rule id')).toHaveAttribute('readonly');
    expect(screen.getByLabelText(/Known-bad/)).toHaveValue('-45');
    expect(screen.getByLabelText(/Applies to classes/)).toHaveValue('HEATER_TREATER');
    expect(screen.getByRole('button', { name: 'Test' })).toBeEnabled();
    type('Why this change', 'Second try');
    type('Query', 'SELECT 2 FROM {EQUIPMENT} AS e');
    expect(screen.getByRole('button', { name: 'Test' })).toBeDisabled();
    expect(screen.getByText(/Save before testing/)).toBeInTheDocument();
  });

  it('previews the saved draft', async () => {
    fetchRuleDefinition.mockResolvedValue(loaded());
    previewRule.mockResolvedValue({
      ...ENVELOPE, ruleId: 'SYN_A', ruleVersion: 3, requestMode: 'CREATE_REQUEST', rowCount: 0, checked: 0, wouldCreate: 0, wouldNeedValue: 0,
      duplicates: 0, rejectedBefore: 0, blocked: 0, cannotRequest: 0, errors: 0, previewError: null, rows: [],
    });
    render(<RuleEditor ruleId="SYN_A" myGroups={[]} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Preview requests' }));
    await waitFor(() => expect(previewRule).toHaveBeenCalledWith('SYN_A', 3));
    expect(await screen.findByText('The rule finds nothing now.')).toBeInTheDocument();
  });

  it('tells a person outside the owner group that they cannot edit', async () => {
    fetchRuleDefinition.mockResolvedValue(loaded({ rights: { mayEdit: false, mayPreview: true, mayPublish: false, isAdmin: false, openDraftVersion: null } }));
    render(<RuleEditor ruleId="SYN_A" myGroups={[]} />);
    expect(await screen.findByRole('note')).toHaveTextContent('owner group (DataQualityOwner)');
    expect(screen.queryByRole('button', { name: 'Save draft' })).toBeNull();
  });
});
