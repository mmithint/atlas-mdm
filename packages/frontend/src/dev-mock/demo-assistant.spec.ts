import { beforeEach, describe, expect, it, vi } from 'vitest';

import type { AssistantEvent, AssistantRequest, Card, PageContext } from '@/features/assistant/assistant-types';

import { demoAssistant } from './demo-assistant';
import { resetDemoAndPersona } from './demo-store';

const viewer = { firstName: 'Alex', seesProgramme: true, canApprove: true, canSubmit: true, isAdmin: true };

/** Plays one answer out with the pauses skipped; returns its text, cards and options. */
async function ask(prompt: string, context: PageContext | null = null, over: Partial<AssistantRequest> = {}) {
  const events: AssistantEvent[] = [];
  const done = demoAssistant.ask({ prompt, context, attachment: null, viewer, history: [], ...over }, (e) => events.push(e), new AbortController().signal);
  await vi.runAllTimersAsync();
  await done;
  return {
    text: events.flatMap((e) => (e.type === 'text' ? [e.delta] : [])).join(''),
    cards: events.flatMap((e) => (e.type === 'card' ? [e.card.type] : [])) as Card['type'][],
    options: events.flatMap((e) => (e.type === 'options' ? e.options : [])),
    steps: events.filter((e) => e.type === 'step').length,
  };
}

describe('EquipmentIQ sample assistant', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    resetDemoAndPersona();
  });

  it('answers every scripted intent with its card', async () => {
    expect((await ask('Show unverified heaters in OP RES MB')).cards).toEqual(['table', 'map']);
    expect((await ask('Which areas are furthest from the 75% target?')).cards).toEqual(['chart']);
    expect((await ask('Which heaters are missing heat duty?')).cards).toEqual(['table']);
    expect((await ask('Summarise this unit', { kind: 'record', equipmentId: 12, equipmentNumber: 'SYN-EQ-0012' })).cards).toEqual(['record']);
    expect((await ask('Why is SYN-EQ-0007 failing HEATER_DUTY?')).cards).toEqual(['rule', 'draft']);
    expect((await ask('Is this the right unit?', { kind: 'field', equipmentNumber: null })).cards).toEqual(['match']);
    expect((await ask('Follow SYN-EQ-0012')).cards).toEqual(['confirm']);
    expect((await ask('Summarise my queue')).cards).toEqual(['chart']);
    expect((await ask('What needs my attention today?')).text).toMatch(/waiting|Nothing/);
  });

  it('says when a unit passes the rule it is asked about', async () => {
    const a = await ask('Why is this unit failing HEATER_DUTY?', { kind: 'record', equipmentId: 12, equipmentNumber: 'SYN-EQ-0012' });
    expect(a.text).toContain('passes HEATER_DUTY');
  });

  it('respects the role: no programme numbers for a field user', async () => {
    const a = await ask('Which areas are furthest from the 75% target?', null, { viewer: { ...viewer, seesProgramme: false } });
    expect(a.cards).toEqual([]);
    expect(a.text).toMatch(/approvers and admins/);
  });

  it('asks a short question with options when the ask is vague, and falls back kindly', async () => {
    expect((await ask('Show unverified heaters')).options.length).toBeGreaterThan(1);
    expect((await ask('show heaters')).options.length).toBeGreaterThan(1);
    expect((await ask('blue sky thinking')).text).toMatch(/did not catch that/);
  });

  it('stops when the signal aborts', async () => {
    const ctrl = new AbortController();
    const done = demoAssistant.ask({ prompt: 'Summarise my queue', context: null, attachment: null, viewer, history: [] }, () => ctrl.abort(), ctrl.signal);
    const caught = done.catch((e: unknown) => e);
    await vi.runAllTimersAsync();
    expect((await caught) as DOMException).toHaveProperty('name', 'AbortError');
  });

  it('finds records for @ mentions', async () => {
    const hits = await demoAssistant.findRecords('0012');
    expect(hits[0]?.equipmentNumber).toBe('SYN-EQ-0012');
  });
});
