import { ChevronLeft, ChevronRight, Search, Send } from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import clsx from "clsx";

import { hrefFor } from "@/app/router";
import { ErrorState, LoadingState } from "@/components/states";
import { badge, button, card, input } from "@/components/ui";
import { errorText } from "@/lib/act-answer";

import { uploadPhoto } from "../field/field-api";
import { LocationStep } from "../field/location-step";
import { newVisitId } from "../field/field-model";
import type { PendingPhoto } from "../field/pending-photo";
import { PhotosStep } from "../field/photos-step";
import { useKeyedLoad } from "../field/use-keyed-load";
import {
  findCandidates,
  loadNewRecordForm,
  searchParentFloc,
  submitNewRecord,
  NO_FIELD_FACTS,
  type FieldFacts,
  type NewRecordField,
  type NewRecordListValue,
  type ParentFloc,
  type SubmitNewRecordAnswer,
} from "./new-heater-api";
import {
  candidateLine,
  CLASS,
  MATCH_TEXT,
  optionsFor,
  PID_TAG,
  SECTIONS,
  SERIAL,
  submitProblems,
  TECH_ID,
  valuesJson,
  withPrefill,
} from "./new-heater-model";

export interface ParentChoice {
  atlasFlocId: number;
  functionalLocation: string;
  description: string | null;
}

export interface NewHeaterFormProps {
  /** Field view: the location picked in the visit, locked (NEW-01). Desktop: null, the form starts with a FLOC picker. */
  lockedParent: ParentChoice | null;
  /** Field view's facts of the visit; the desktop sends none. */
  facts?: FieldFacts;
  /** A returned request sent again (D-118): its id and its values. */
  resend?: {
    requestId: number;
    parent: ParentChoice | null;
    values: Record<string, string>;
  } | null;
  /** Shown after the server accepted the request. */
  onStartOver?: () => void;
}

type Step = "details" | "photos" | "done";

/**
 * S-7 New heater request (APP-7b; PLAN_3.0/11 section 9 NEW-01 to NEW-06): one form, two ways in. The server decides
 * which fields exist, what it pre-fills (from the parent FLOC and the class), what is refused and how it is routed; this
 * screen collects the values, shows "Is it one of these?" (NEW-02) as the person types, and sends. Photos follow the
 * request, one by one, with the form's id (D-110, D-120).
 */
export function NewHeaterForm({
  lockedParent,
  facts = NO_FIELD_FACTS,
  resend = null,
  onStartOver,
}: NewHeaterFormProps) {
  const [formId, setFormId] = useState(newVisitId);
  const [parent, setParent] = useState<ParentChoice | null>(
    lockedParent ?? resend?.parent ?? null,
  );
  const [values, setValues] = useState<Record<string, string>>(
    resend?.values ?? {},
  );
  const [touched, setTouched] = useState<Set<string>>(
    () => new Set(Object.keys(resend?.values ?? {})),
  );
  const [reason, setReason] = useState("");
  const [step, setStep] = useState<Step>("details");
  const [photos, setPhotos] = useState<PendingPhoto[]>([]);
  const [sending, setSending] = useState(false);
  const [sendError, setSendError] = useState<string | null>(null);
  const [answer, setAnswer] = useState<SubmitNewRecordAnswer | null>(null);
  const [attempt, setAttempt] = useState(0);
  const [showAll, setShowAll] = useState(false);

  const cls = (values[CLASS] ?? "").trim();
  // the form: fields, lists and the pre-fill of the chosen parent and class
  const formKey = JSON.stringify([parent?.atlasFlocId ?? 0, cls, attempt]);
  const form = useKeyedLoad(formKey, () =>
    loadNewRecordForm(parent?.atlasFlocId ?? null, cls),
  );
  const fields: NewRecordField[] = useMemo(
    () => (form.status === "ready" ? form.data.fields : []),
    [form],
  );
  const lists: NewRecordListValue[] =
    form.status === "ready" ? form.data.lists : [];
  const shown = useMemo(
    () => withPrefill(fields, values, touched),
    [fields, values, touched],
  );

  // "Is it one of these?" (NEW-02): as soon as a tag or serial is typed; on the desktop also the equipment at the FLOC
  const pid = (shown[PID_TAG] ?? "").trim();
  const tech = (shown[TECH_ID] ?? "").trim();
  const serial = (shown[SERIAL] ?? "").trim();
  const desktop = lockedParent === null;
  const [query, setQuery] = useState("");
  useEffect(() => {
    const t = setTimeout(
      () =>
        setQuery(JSON.stringify([parent?.atlasFlocId ?? 0, pid, tech, serial])),
      400,
    );
    return () => clearTimeout(t);
  }, [parent, pid, tech, serial]);
  const wantCandidates =
    (pid !== "" ||
      tech !== "" ||
      serial !== "" ||
      (desktop && parent !== null)) &&
    query !== "";
  const candidates = useKeyedLoad(
    wantCandidates ? `${query}|${showAll}` : null,
    () => {
      const [floc, p, t, s] = JSON.parse(query) as [
        number,
        string,
        string,
        string,
      ];
      return findCandidates({
        parentAtlasFlocId: floc || null,
        pidTag: p,
        techId: t,
        serial: s,
        includeAtFloc: desktop,
        excludeRequestId: resend?.requestId ?? null,
      });
    },
  );
  const blocking =
    candidates.status === "ready"
      ? candidates.data.filter((c) => c.isBlocking)
      : [];

  const problems = useMemo(
    () => submitProblems(fields, shown, parent !== null),
    [fields, shown, parent],
  );
  const canSend =
    form.status === "ready" &&
    Object.keys(problems).length === 0 &&
    blocking.length === 0;

  const set = (code: string, value: string) => {
    setValues((v) => ({ ...shown, ...v, [code]: value }));
    setTouched((t) => new Set(t).add(code));
  };

  const uploadAll = async (id: string, list: PendingPhoto[]) => {
    let next = [...list];
    for (const p of list) {
      if (p.status === "done") continue;
      next = next.map((x) =>
        x.key === p.key ? { ...x, status: "uploading", error: null } : x,
      );
      setPhotos(next);
      try {
        const r = await uploadPhoto({
          submissionId: id,
          photoSlot: p.slot,
          fileName: p.fileName,
          contentType: p.shrunk.contentType,
          dataBase64: p.shrunk.dataBase64,
          capturedAtUtc: p.capturedAtUtc,
        });
        next = next.map((x) =>
          x.key === p.key ? { ...x, status: "done", fileId: r.fileId } : x,
        );
      } catch (e) {
        next = next.map((x) =>
          x.key === p.key ? { ...x, status: "failed", error: errorText(e) } : x,
        );
      }
      setPhotos(next);
    }
  };

  const send = async () => {
    if (!parent || !canSend) return;
    setSending(true);
    setSendError(null);
    try {
      const a = await submitNewRecord({
        submissionId: formId,
        parentAtlasFlocId: parent.atlasFlocId,
        valuesJson: valuesJson(fields, shown),
        reason,
        facts,
        requestId: resend?.requestId ?? null,
      });
      setAnswer(a);
      setStep("done");
      if (photos.length > 0) await uploadAll(formId, photos);
    } catch (e) {
      setSendError(errorText(e));
    } finally {
      setSending(false);
    }
  };

  const startOver = () => {
    setFormId(newVisitId());
    setParent(lockedParent);
    setValues({});
    setTouched(new Set());
    setReason("");
    setPhotos([]);
    setAnswer(null);
    setSendError(null);
    setStep("details");
    onStartOver?.();
  };

  if (step === "done" && answer) {
    return (
      <Done
        answer={answer}
        photos={photos}
        onRetryPhotos={() => void uploadAll(formId, photos)}
        onNew={startOver}
      />
    );
  }

  if (step === "photos") {
    return (
      <div className="flex flex-col gap-400">
        <PhotosStep
          photos={photos}
          onChange={setPhotos}
          sampleUsed={[]}
          onUseSample={(code, value) => set(code, value)}
        />
        {sendError ? (
          <p
            role="alert"
            className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text"
          >
            {sendError}
          </p>
        ) : null}
        <div className="flex flex-wrap justify-between gap-200">
          <button
            type="button"
            className={button.secondary}
            onClick={() => setStep("details")}
            disabled={sending}
          >
            <ChevronLeft className="icon-size-300" aria-hidden />
            Back
          </button>
          <button
            type="button"
            className={button.primary}
            onClick={() => void send()}
            disabled={sending || !canSend}
          >
            <Send className="icon-size-300" aria-hidden />
            {sending ? "Sending…" : resend ? "Send again" : "Send request"}
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className="flex flex-col gap-400">
      {lockedParent ? (
        <p className="text-300">
          Parent location:{" "}
          <span className="id-plate">{lockedParent.functionalLocation}</span>
          {lockedParent.description ? (
            <span className="text-muted-foreground">
              {" "}
              · {lockedParent.description}
            </span>
          ) : null}
        </p>
      ) : (
        <ParentPicker
          parent={parent}
          onPick={setParent}
          problem={problems["_PARENT"] ?? null}
        />
      )}

      {form.status === "loading" ? <LoadingState rows={6} /> : null}
      {form.status === "error" ? (
        <ErrorState
          message={form.message}
          onRetry={() => setAttempt((n) => n + 1)}
        />
      ) : null}
      {form.status === "ready" &&
      parent !== null &&
      form.data.parent &&
      !form.data.parent.inSap ? (
        <p
          role="alert"
          className="rounded-md border border-warning-border bg-warning px-300 py-200 text-300 text-warning-foreground"
        >
          This location is not in SAP yet, so it cannot be the parent of a new
          heater. Choose a location that exists in SAP.
        </p>
      ) : null}

      {form.status === "ready"
        ? SECTIONS.map((s) => {
            const mine = fields.filter((f) => f.section === s.id);
            if (mine.length === 0) return null;
            return (
              <section
                key={s.id}
                className={clsx(card, "flex flex-col gap-300 p-400")}
                aria-label={s.title}
              >
                <div>
                  <h2 className="text-400 font-semibold">{s.title}</h2>
                  <p className="text-200 text-muted-foreground">{s.hint}</p>
                </div>
                <div className="grid grid-cols-1 gap-300 sm:grid-cols-2">
                  {mine.map((f) => (
                    <FieldInput
                      key={f.fieldCode}
                      field={f}
                      value={shown[f.fieldCode] ?? ""}
                      options={optionsFor(f, lists, shown)}
                      problem={problems[f.fieldCode] ?? null}
                      onChange={(v) => set(f.fieldCode, v)}
                    />
                  ))}
                </div>
                {s.id === "IDENTITY" && problems["_TAG"] ? (
                  <p className="text-200 text-muted-foreground">
                    {problems["_TAG"]}
                  </p>
                ) : null}
                {s.id === "IDENTITY" ? (
                  <Candidates
                    state={candidates}
                    desktop={desktop}
                    showAll={showAll}
                    onShowAll={setShowAll}
                  />
                ) : null}
              </section>
            );
          })
        : null}

      {form.status === "ready" ? (
        <label className="flex flex-col gap-100">
          <span className="text-200 font-medium text-muted-foreground">
            Why is it needed? (optional)
          </span>
          <input
            className={input}
            maxLength={400}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            placeholder="New heater missing from SAP"
          />
        </label>
      ) : null}

      <div className="flex justify-end">
        <button
          type="button"
          className={button.primary}
          disabled={!canSend}
          onClick={() => setStep("photos")}
        >
          Next
          <ChevronRight className="icon-size-300" aria-hidden />
        </button>
      </div>
    </div>
  );
}

function ParentPicker({
  parent,
  onPick,
  problem,
}: {
  parent: ParentChoice | null;
  onPick: (p: ParentChoice | null) => void;
  problem: string | null;
}) {
  // NEW-01: by FLOC code or description, or by the Field view's cascade (Business Unit > Sub Asset > Facility / Well)
  const [way, setWay] = useState<"search" | "browse">("search");
  const [q, setQ] = useState("");
  const [hits, setHits] = useState<ParentFloc[] | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const search = async () => {
    setBusy(true);
    setError(null);
    try {
      setHits(await searchParentFloc(q));
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(false);
    }
  };
  if (parent) {
    return (
      <section
        className={clsx(card, "flex flex-wrap items-center gap-200 p-400")}
        aria-label="Parent location"
      >
        <span className="text-300">Parent location:</span>
        <span className="id-plate">{parent.functionalLocation}</span>
        {parent.description ? (
          <span className="text-300 text-muted-foreground">
            {parent.description}
          </span>
        ) : null}
        <span className="flex-1" />
        <button
          type="button"
          className={button.small}
          onClick={() => onPick(null)}
        >
          Change
        </button>
      </section>
    );
  }
  return (
    <section
      className={clsx(card, "flex flex-col gap-300 p-400")}
      aria-label="Parent location"
    >
      <h2 className="text-400 font-semibold">Parent functional location</h2>
      <p className="text-200 text-muted-foreground">
        Search by FLOC code or description, or browse by business unit, sub
        asset and facility or well. Only a location that exists in SAP can be
        the parent.
      </p>
      <div
        role="group"
        aria-label="How to find the location"
        className="flex gap-200"
      >
        <button
          type="button"
          className={way === "search" ? button.primary : button.secondary}
          aria-pressed={way === "search"}
          onClick={() => setWay("search")}
        >
          Search
        </button>
        <button
          type="button"
          className={way === "browse" ? button.primary : button.secondary}
          aria-pressed={way === "browse"}
          onClick={() => setWay("browse")}
        >
          Browse by location
        </button>
      </div>
      {way === "browse" ? (
        <LocationStep
          pick={null}
          onPick={(p) => {
            if (p)
              onPick({
                atlasFlocId: p.atlasFlocId,
                functionalLocation: p.placeCode,
                description: p.placeLabel === p.placeCode ? null : p.placeLabel,
              });
          }}
        />
      ) : null}
      {way === "search" ? (
        <form
          className="flex gap-200"
          onSubmit={(e) => {
            e.preventDefault();
            void search();
          }}
        >
          <input
            className={clsx(input, "flex-1")}
            aria-label="FLOC code or description"
            value={q}
            onChange={(e) => setQ(e.target.value)}
          />
          <button
            type="submit"
            className={button.secondary}
            disabled={busy || q.trim().length < 2}
          >
            <Search className="icon-size-300" aria-hidden />
            {busy ? "Searching…" : "Search"}
          </button>
        </form>
      ) : null}
      {way === "search" && error ? (
        <p role="alert" className="text-300 text-destructive">
          {error}
        </p>
      ) : null}
      {way === "search" && problem && hits === null ? (
        <p className="text-200 text-muted-foreground">{problem}</p>
      ) : null}
      {way === "search" && hits !== null && hits.length === 0 ? (
        <p className="text-300 text-muted-foreground">
          No functional location in SAP matches.
        </p>
      ) : null}
      {way === "search" && hits !== null && hits.length > 0 ? (
        <ul className="flex flex-col divide-y divide-divider rounded-md border border-border">
          {hits.map((h) => (
            <li key={h.atlasFlocId}>
              <button
                type="button"
                className="flex w-full flex-wrap items-center gap-200 px-300 py-200 text-left text-300 hover:bg-hover-overlay"
                onClick={() =>
                  onPick({
                    atlasFlocId: h.atlasFlocId,
                    functionalLocation: h.functionalLocation,
                    description: h.description,
                  })
                }
              >
                <span className="id-plate">{h.functionalLocation}</span>
                <span className="min-w-0 flex-1 truncate">
                  {h.description ?? ""}
                </span>
                <span className="text-200 text-muted-foreground">
                  {h.equipmentCount} equipment
                </span>
              </button>
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  );
}

function FieldInput({
  field,
  value,
  options,
  problem,
  onChange,
}: {
  field: NewRecordField;
  value: string;
  options: readonly NewRecordListValue[];
  problem: string | null;
  onChange: (v: string) => void;
}) {
  const id = `nh-${field.fieldCode.replace(/[^A-Za-z0-9]/g, "-")}`;
  const required =
    field.isRequiredSubmit ||
    field.fieldCode === PID_TAG ||
    field.fieldCode === TECH_ID;
  const list = field.listKind !== "NONE" && options.length > 0;
  return (
    <div className="flex flex-col gap-100">
      <label
        htmlFor={id}
        className="flex flex-wrap items-center gap-100 text-200 font-medium text-muted-foreground"
      >
        {field.label}
        {field.unit ? ` (${field.unit})` : ""}
        {field.isRequiredSubmit ? (
          <span className={badge.neutral}>required</span>
        ) : null}
        {field.isRequiredFinal ? (
          <span className={badge.info}>needed for SAP</span>
        ) : null}
        {field.prefillSource && value !== "" ? (
          <span className="text-200">
            · filled in from the{" "}
            {field.prefillSource === "FLOC" ? "location" : "class"}
          </span>
        ) : null}
      </label>
      {list ? (
        <select
          id={id}
          className={input}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          aria-invalid={problem !== null}
          aria-required={required}
        >
          <option value="">Choose…</option>
          {value !== "" && !options.some((o) => o.code === value) ? (
            <option value={value}>{value}</option>
          ) : null}
          {options.map((o) => (
            <option key={`${o.parentCode}|${o.code}`} value={o.code}>
              {o.label === o.code ? o.code : `${o.code} · ${o.label}`}
            </option>
          ))}
        </select>
      ) : (
        <input
          id={id}
          className={input}
          type={field.dataType === "DATE" ? "date" : "text"}
          inputMode={
            field.dataType === "DECIMAL"
              ? "decimal"
              : field.dataType === "INTEGER"
                ? "numeric"
                : undefined
          }
          maxLength={
            field.dataType === "DATE"
              ? undefined
              : (field.maxLength ?? undefined)
          }
          value={value}
          onChange={(e) => onChange(e.target.value)}
          aria-invalid={problem !== null}
          aria-required={required}
        />
      )}
      {problem ? (
        <span className="text-200 text-destructive">{problem}</span>
      ) : null}
    </div>
  );
}

function Candidates({
  state,
  desktop,
  showAll,
  onShowAll,
}: {
  state: ReturnType<
    typeof useKeyedLoad<import("./new-heater-api").NewRecordCandidate[]>
  >;
  desktop: boolean;
  showAll: boolean;
  onShowAll: (v: boolean) => void;
}) {
  if (state.status === "idle") return null;
  if (state.status === "loading") return <LoadingState rows={1} />;
  if (state.status === "error")
    return (
      <p className="text-200 text-muted-foreground">
        Existing equipment could not be checked: {state.message}
      </p>
    );
  const rows = showAll
    ? state.data
    : state.data
        .filter((c) => c.matchOn !== "AT_FLOC")
        .concat(state.data.filter((c) => c.matchOn === "AT_FLOC").slice(0, 5));
  if (state.data.length === 0)
    return (
      <p className="text-200 text-muted-foreground">
        No existing equipment or open request matches.
      </p>
    );
  return (
    <div
      className="flex flex-col gap-200 rounded-md border border-info-border bg-info px-300 py-300 text-info-foreground"
      aria-label="Is it one of these?"
    >
      <p className="text-300 font-semibold">Is it one of these?</p>
      <ul className="flex flex-col gap-100">
        {rows.map((c, i) => (
          <li
            key={`${c.source}-${c.atlasEquipmentId ?? c.requestId ?? i}`}
            className="flex flex-wrap items-center gap-200 text-300"
          >
            <span className={c.isBlocking ? badge.danger : badge.neutral}>
              {c.source === "REQUEST" ? "Open request" : "In the records"}
            </span>
            <span className="min-w-0 flex-1">{candidateLine(c)}</span>
            <span className="text-200">{MATCH_TEXT[c.matchOn] ?? ""}</span>
            <a
              className="text-300 font-medium text-brand-foreground underline-offset-2 hover:underline"
              href={
                c.source === "REQUEST"
                  ? hrefFor(`/requests/${c.requestId ?? 0}`)
                  : hrefFor(`/equipment/${c.atlasEquipmentId ?? 0}`)
              }
            >
              Open it
            </a>
          </li>
        ))}
      </ul>
      {state.data.some((c) => c.isBlocking) ? (
        <p role="alert" className="text-300">
          A heater with the same tag is already at this location (or already
          requested). Open it instead; a second request would be refused.
        </p>
      ) : null}
      {desktop &&
      state.data.filter((c) => c.matchOn === "AT_FLOC").length > 5 ? (
        <label className="flex items-center gap-200 text-200">
          <input
            type="checkbox"
            checked={showAll}
            onChange={(e) => onShowAll(e.target.checked)}
          />
          Show all equipment at this location
        </label>
      ) : null}
    </div>
  );
}

function Done({
  answer,
  photos,
  onRetryPhotos,
  onNew,
}: {
  answer: SubmitNewRecordAnswer;
  photos: readonly PendingPhoto[];
  onRetryPhotos: () => void;
  onNew: () => void;
}) {
  const failed = photos.filter((p) => p.status === "failed").length;
  const uploading = photos.some((p) => p.status === "uploading");
  return (
    <section
      className={clsx(card, "flex flex-col gap-300 p-400")}
      aria-label="Request sent"
    >
      <h2 className="text-400 font-semibold">
        {answer.outcome === "RESUBMITTED"
          ? "Request sent again"
          : "Request sent"}
      </h2>
      <p className="text-300">
        <span className="id-plate">{answer.requestRef}</span> now waits for its
        first approval. After both approvals the heater is created in the master
        data; until the data engineer's build is connected, it shows "Approved,
        waiting for gold".
      </p>
      {photos.length > 0 ? (
        <p className="text-300 text-muted-foreground">
          {uploading
            ? "Sending the photos…"
            : `${photos.length - failed} of ${photos.length} photo(s) saved.`}
          {failed > 0 && !uploading ? (
            <button
              type="button"
              className={clsx(button.small, "ml-200")}
              onClick={onRetryPhotos}
            >
              Try the photos again
            </button>
          ) : null}
        </p>
      ) : null}
      <div className="flex flex-wrap gap-200">
        {answer.requestId !== null ? (
          <a
            className={button.secondary}
            href={hrefFor(`/requests/${answer.requestId}`)}
          >
            Open the request
          </a>
        ) : null}
        <button type="button" className={button.primary} onClick={onNew}>
          New request
        </button>
      </div>
    </section>
  );
}
