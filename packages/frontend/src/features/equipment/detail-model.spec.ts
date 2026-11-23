import { describe, expect, it } from 'vitest';

import { characteristicLines, displayValue, fieldLines, type CharacteristicInput } from './detail-model';
import { buildTargetChoices } from './request-dialog-model';
import { formOptions, target } from './test-fixtures';

const choices = () => buildTargetChoices(formOptions().targets, []);

function char(over: Partial<CharacteristicInput> = {}): CharacteristicInput {
  return {
    className: 'SYN_HEATER_CLASS',
    characteristic: 'FIRED_UNFIRED',
    description: 'Fired or unfired',
    dataType: 'CHAR',
    unit: null,
    currentValue: 'FIRED',
    sapSyncStatus: null,
    hasDefinition: true,
    ...over,
  };
}

describe('displayValue', () => {
  it('keeps blanks blank and trims trailing zeros of numbers only', () => {
    expect(displayValue(null, 'TEXT')).toBeNull();
    expect(displayValue('  ', 'TEXT')).toBeNull();
    expect(displayValue('2.5000', 'DECIMAL')).toBe('2.5');
    expect(displayValue('2.5000', 'TEXT')).toBe('2.5000');
  });
});

describe('fieldLines', () => {
  it('splits the FIELDS targets into key and additional, in the server order', () => {
    const all = buildTargetChoices(
      [target(), target({ targetCode: 'F:MODEL_NUMBER', fieldCode: 'MODEL_NUMBER', label: 'Model', isKeyField: false }), ...formOptions().targets.slice(2)],
      []
    );
    const lines = fieldLines(all);
    expect(lines.key.map((c) => c.targetCode)).toEqual(['F:MANUFACTURER']);
    expect(lines.additional.map((c) => c.targetCode)).toEqual(['F:MODEL_NUMBER']);
  });

  it('leaves characteristics and classes out', () => {
    const lines = fieldLines(choices());
    expect([...lines.key, ...lines.additional].every((c) => c.group === 'FIELDS')).toBe(true);
  });
});

describe('characteristicLines', () => {
  it('links a characteristic to the target that changes it', () => {
    const [line] = characteristicLines([char()], choices());
    expect(line?.targetCode).toBe('C:SYN_HEATER_CLASS:FIRED_UNFIRED');
    expect(line?.label).toBe('Fired or unfired');
    expect(line?.value).toBe('FIRED');
  });

  it('has no target when the server offers none, and keeps a value without a SAP definition', () => {
    const [line] = characteristicLines([char({ characteristic: 'SYN_ATLAS_ONLY', description: null, hasDefinition: false })], choices());
    expect(line?.targetCode).toBeNull();
    expect(line?.label).toBe('SYN_ATLAS_ONLY');
    expect(line?.hasDefinition).toBe(false);
  });

  it('sorts by class then label', () => {
    const lines = characteristicLines(
      [char({ className: 'SYN_B', description: 'b' }), char({ className: 'SYN_A', description: 'z' }), char({ className: 'SYN_A', description: 'a' })],
      []
    );
    expect(lines.map((l) => `${l.className}/${l.label}`)).toEqual(['SYN_A/a', 'SYN_A/z', 'SYN_B/b']);
  });
});
