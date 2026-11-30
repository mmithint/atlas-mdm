import { describe, expect, it } from 'vitest';

import { breadcrumbOf, FULL_WIDTH_SCREENS, menuScreenOf, pathFor, ROUTES } from './routes';

const titles = (id: Parameters<typeof breadcrumbOf>[0], params: Record<string, string> = {}) => breadcrumbOf(id, params).map((c) => c.route.title);
const paths = (id: Parameters<typeof breadcrumbOf>[0], params: Record<string, string> = {}) => breadcrumbOf(id, params).map((c) => c.path);

describe('breadcrumbOf', () => {
  it('is just Home on the home page', () => {
    expect(titles('home')).toEqual(['Home']);
  });

  it('is Home and the page for a top-level screen', () => {
    expect(titles('approvals')).toEqual(['Home', 'Approvals']);
    expect(paths('approvals')).toEqual(['/', '/approvals']);
  });

  it('puts the list a page hangs under between Home and the page', () => {
    expect(titles('request', { id: '7' })).toEqual(['Home', 'Approvals', 'Request']);
    expect(titles('equipment-detail', { id: '12' })).toEqual(['Home', 'Equipment', 'Heater']);
    expect(titles('new-heater')).toEqual(['Home', 'Equipment', 'New heater']);
    expect(titles('new-field')).toEqual(['Home', 'Equipment', 'New field request']);
    expect(titles('rule', { id: 'R1' })).toEqual(['Home', 'Rules', 'Rule']);
    expect(titles('rule-new')).toEqual(['Home', 'Rules', 'New rule']);
  });

  it('goes through the rule itself for the rule editor, so the way back to the rule is kept', () => {
    expect(titles('rule-edit', { id: 'HEATER_CLASS_FIRED' })).toEqual(['Home', 'Rules', 'Rule', 'Edit rule']);
    expect(paths('rule-edit', { id: 'HEATER_CLASS_FIRED' })).toEqual(['/', '/rules', '/rules/HEATER_CLASS_FIRED', '/rules/HEATER_CLASS_FIRED/edit']);
  });

  it('encodes a parameter that is not plain text', () => {
    expect(paths('rule-edit', { id: 'a b/c' })[2]).toBe('/rules/a%20b%2Fc');
  });

  it('cannot link to a step whose parameter is unknown', () => {
    expect(paths('rule-edit')[2]).toBeNull();
    expect(paths('rule-edit')[1]).toBe('/rules'); // the steps that need nothing still link
  });

  it('covers every screen with a trail that starts at Home and ends at the screen', () => {
    for (const route of ROUTES) {
      const trail = breadcrumbOf(route.id, { id: '1' });
      expect(trail[0]?.route.id).toBe('home');
      expect(trail[trail.length - 1]?.route.id).toBe(route.id);
    }
  });
});

describe('FULL_WIDTH_SCREENS', () => {
  it('lists the list and table screens, and leaves forms and text-heavy pages with a readable width', () => {
    for (const id of ['home', 'equipment', 'equipment-detail', 'approvals', 'request', 'field'] as const) expect(FULL_WIDTH_SCREENS.has(id)).toBe(true);
    for (const id of ['rules', 'rule', 'rule-edit', 'new-heater', 'new-field', 'admin', 'export'] as const) expect(FULL_WIDTH_SCREENS.has(id)).toBe(false);
  });
});

describe('menuScreenOf', () => {
  it('is the screen itself when it is a menu entry', () => {
    expect(menuScreenOf('approvals')).toBe('approvals');
    expect(menuScreenOf('home')).toBe('home');
  });

  it('is the top of the chain a page hangs under', () => {
    expect(menuScreenOf('request')).toBe('approvals');
    expect(menuScreenOf('equipment-detail')).toBe('equipment');
    expect(menuScreenOf('new-heater')).toBe('equipment');
    expect(menuScreenOf('new-field')).toBe('equipment');
    expect(menuScreenOf('rule')).toBe('rules');
    expect(menuScreenOf('rule-new')).toBe('rules');
    expect(menuScreenOf('rule-edit')).toBe('rules');
  });
});

describe('pathFor', () => {
  it('fills the parameters of a pattern', () => {
    expect(pathFor('/', {})).toBe('/');
    expect(pathFor('/equipment/:id', { id: '12' })).toBe('/equipment/12');
    expect(pathFor('/rules/:id/edit', { id: 'X' })).toBe('/rules/X/edit');
    expect(pathFor('/equipment/:id', {})).toBeNull();
  });
});
