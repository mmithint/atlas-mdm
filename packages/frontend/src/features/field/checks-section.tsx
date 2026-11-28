import clsx from 'clsx';

import { badge, input } from '@/components/ui';

import type { FieldFormField, FieldListValue } from './field-api';
import { MARKS, type CheckState, type FormState, type Mark } from './field-model';

const MARK_STYLE: Record<Mark, { on: string; off: string }> = {
  VERIFIED_CORRECT: { on: 'border-success-border bg-success text-success-foreground', off: 'border-border text-muted-foreground' },
  CORRECTION_REQUIRED: { on: 'border-danger-border bg-danger-bg text-danger-text', off: 'border-border text-muted-foreground' },
  DID_NOT_VERIFY: { on: 'border-warning-border bg-warning text-warning-foreground', off: 'border-border text-muted-foreground' },
};

const shown = (f: FieldFormField): string => {
  if (f.currentValue === null || f.currentValue === '') return '(blank)';
  return f.currentLabel ? `${f.currentValue} · ${f.currentLabel}` : f.currentValue;
};

/** One of the nine checks (FV-08): the golden value, three marks, and the correction only for Correction Required. */
function CheckRow({
  field,
  check,
  list,
  problem,
  onChange,
}: {
  field: FieldFormField;
  check: CheckState;
  list: readonly FieldListValue[];
  problem: string | null;
  onChange: (next: CheckState) => void;
}) {
  const id = `fv-check-${field.fieldCode}`;
  const hasList = field.listKind !== 'NONE' && list.length > 0;
  const listId = `${id}-list`;
  // the gold-value lists (up to 3000 models) are a type-to-search box; the short SAP lists a drop-down
  const goldList = hasList && field.listKind.startsWith('GOLD_');
  const free = !hasList || check.typed || goldList;
  const useDatalist = goldList && !check.typed;
  return (
    <div className="flex flex-col gap-200 border-t border-divider px-400 py-300 first:border-t-0">
      <div className="flex flex-wrap items-baseline justify-between gap-200">
        <span id={`${id}-label`} className="text-300 font-medium">
          {field.formLabel}
        </span>
        {field.openRequestRef ? <span className={badge.info}>Open request {field.openRequestRef}</span> : null}
      </div>
      <p className="text-300">
        <span className="text-muted-foreground">Current: </span>
        <span className="font-medium">{shown(field)}</span>
      </p>
      <div role="radiogroup" aria-labelledby={`${id}-label`} className="grid grid-cols-3 gap-100">
        {MARKS.map((m) => {
          const on = check.mark === m.mark;
          const disabled = m.mark === 'CORRECTION_REQUIRED' && !field.isOffered;
          return (
            <button
              key={m.mark}
              type="button"
              role="radio"
              aria-checked={on}
              disabled={disabled}
              title={disabled ? 'This field cannot be corrected on this heater now.' : undefined}
              className={clsx(
                'min-h-800 rounded-md border px-200 py-100 text-200 font-medium transition-colors focus-visible:outline-2 focus-visible:outline-ring disabled:cursor-not-allowed disabled:opacity-50',
                on ? MARK_STYLE[m.mark].on : MARK_STYLE[m.mark].off
              )}
              onClick={() => onChange({ ...check, mark: m.mark })}
            >
              {m.label}
            </button>
          );
        })}
      </div>
      {check.mark === 'CORRECTION_REQUIRED' ? (
        <div className="flex flex-col gap-100">
          <label htmlFor={id} className="text-200 font-medium text-muted-foreground">
            {`What is the correct ${field.formLabel.replace(/^Equipment /, '')}?`}
          </label>
          {free ? (
            <input
              id={id}
              className={input}
              value={check.value}
              maxLength={field.maxLength ?? undefined}
              list={useDatalist ? listId : undefined}
              inputMode={field.dataType === 'DECIMAL' || field.dataType === 'INTEGER' ? 'decimal' : undefined}
              aria-invalid={problem !== null}
              onChange={(e) => onChange({ ...check, value: e.target.value })}
            />
          ) : (
            <select id={id} className={input} value={check.value} aria-invalid={problem !== null} onChange={(e) => onChange({ ...check, value: e.target.value })}>
              <option value="">Choose…</option>
              {list.map((v) => (
                <option key={v.code} value={v.code}>
                  {v.label && v.label !== v.code ? `${v.code} · ${v.label}` : v.code}
                </option>
              ))}
            </select>
          )}
          {useDatalist ? (
            <datalist id={listId}>
              {list.map((v) => (
                <option key={v.code} value={v.code} />
              ))}
            </datalist>
          ) : null}
          {field.allowsDoesNotExist && hasList ? (
            <label className="flex items-center gap-200 text-200 text-muted-foreground">
              <input type="checkbox" checked={check.typed} onChange={(e) => onChange({ ...check, typed: e.target.checked, value: '' })} />
              {`${field.formLabel.replace(/^Equipment /, '')} does not exist on drop down - Enter correct ${field.formLabel.replace(/^Equipment /, '')}`}
            </label>
          ) : null}
          {problem ? (
            <p role="alert" className="text-200 text-danger-text">
              {problem}
            </p>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}

/** One of the eight attribute inputs (FV-11): no marks; empty changes nothing. */
function AttributeInput({ field, value, problem, onChange }: { field: FieldFormField; value: string; problem: string | null; onChange: (v: string) => void }) {
  const id = `fv-attr-${field.fieldCode}`;
  const numeric = field.dataType === 'DECIMAL' || field.dataType === 'INTEGER';
  return (
    <div className="flex flex-col gap-100">
      <label htmlFor={id} className="text-200 font-medium text-muted-foreground">
        {field.formLabel}
      </label>
      <input
        id={id}
        className={input}
        value={value}
        disabled={!field.isOffered}
        placeholder={field.currentValue ? `Now: ${field.currentValue}` : 'Tap to answer'}
        inputMode={numeric ? 'decimal' : undefined}
        maxLength={field.maxLength ?? undefined}
        aria-invalid={problem !== null}
        onChange={(e) => onChange(e.target.value)}
      />
      {!field.isOffered ? <p className="text-200 text-muted-foreground">Cannot be changed on this heater now.</p> : null}
      {problem ? (
        <p role="alert" className="text-200 text-danger-text">
          {problem}
        </p>
      ) : null}
    </div>
  );
}

export function ChecksSection({
  fields,
  lists,
  state,
  problems,
  onChange,
}: {
  fields: readonly FieldFormField[];
  lists: readonly FieldListValue[];
  state: FormState;
  problems: Record<string, string>;
  onChange: (next: FormState) => void;
}) {
  const checks = fields.filter((f) => f.formSection === 'CHECKED');
  const attrs = fields.filter((f) => f.formSection === 'ATTRIBUTE');
  return (
    <div className="flex flex-col gap-400">
      <section aria-labelledby="fv-sap-title" className="rounded-lg border border-border bg-card">
        <h3 id="fv-sap-title" className="border-b border-border bg-muted px-400 py-200 text-300 font-semibold">
          SAP Information - Heater / Reboiler
        </h3>
        {checks.map((f) => (
          <CheckRow
            key={f.fieldCode}
            field={f}
            check={state.checks[f.fieldCode] ?? { mark: 'DID_NOT_VERIFY', value: '', typed: false }}
            list={lists.filter((v) => v.listKind === f.listKind)}
            problem={problems[f.fieldCode] ?? null}
            onChange={(next) => onChange({ ...state, checks: { ...state.checks, [f.fieldCode]: next } })}
          />
        ))}
      </section>
      <section aria-labelledby="fv-char-title" className="rounded-lg border border-border bg-card">
        <h3 id="fv-char-title" className="border-b border-border bg-muted px-400 py-200 text-300 font-semibold">
          Equipment Characteristics
        </h3>
        <div className="grid grid-cols-1 gap-300 px-400 py-300 sm:grid-cols-2">
          {attrs.map((f) => (
            <AttributeInput
              key={f.fieldCode}
              field={f}
              value={state.values[f.fieldCode] ?? ''}
              problem={problems[f.fieldCode] ?? null}
              onChange={(v) => onChange({ ...state, values: { ...state.values, [f.fieldCode]: v } })}
            />
          ))}
        </div>
      </section>
    </div>
  );
}
