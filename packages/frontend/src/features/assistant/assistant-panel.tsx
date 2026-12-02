/**
 * EquipmentIQ's panel: header (history, new chat, pop out / dock, expand, close), the conversation or the empty
 * state, and the composer. The same panel sits in the docked drawer, the floating window and the full page.
 */
import clsx from 'clsx';
import { ArrowUp, BotMessageSquare, Check, Copy, History, Maximize2, Mic, Minimize2, PanelRight, Paperclip, PictureInPicture2, Plus, RotateCcw, Sparkles, Square, ThumbsDown, ThumbsUp, WifiOff, X } from 'lucide-react';
import { useEffect, useRef, useState, type KeyboardEvent as ReactKeyboardEvent, type PointerEvent as ReactPointerEvent, type ReactNode } from 'react';

import { navigate } from '@/app/router';
import { button } from '@/components/ui';

import { AnswerCard, HowIGotThis } from './assistant-cards';
import { useAssistant, useAssistantMaybe as useAssistantSafe } from './assistant-context';
import { getAssistant } from './assistant-service';
import { contextLabel, type AssistantMessage, type Attachment, type PageContext, type RecordHit, type UserMessage, type Viewer } from './assistant-types';
import './assistant.css';

/** EquipmentIQ's own colour: a deep navy, darker than the page's blue, so the assistant reads as its own thing. */
const IQ_BG = 'bg-[linear-gradient(135deg,var(--oxy-blue-800),var(--oxy-slate-900))] text-white';

const iconBtn =
  'inline-flex h-[30px] w-[30px] shrink-0 items-center justify-center rounded-md text-muted-foreground transition-colors duration-150 hover:bg-hover-overlay hover:text-foreground focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-ring disabled:pointer-events-none disabled:opacity-40';

export function Avatar({ size = 24 }: { size?: number }) {
  return (
    <span aria-hidden="true" className={`inline-flex shrink-0 items-center justify-center rounded-full ${IQ_BG}`} style={{ width: size, height: size }}>
      <BotMessageSquare style={{ width: size * 0.58, height: size * 0.58 }} />
    </span>
  );
}

/** The whole panel. `variant` only changes the header buttons. */
export function AssistantPanel({ variant, onHeaderPointerDown }: { variant: 'docked' | 'floating' | 'page'; onHeaderPointerDown?: (e: ReactPointerEvent<HTMLElement>) => void }) {
  const a = useAssistant();
  const [historyOpen, setHistoryOpen] = useState(false);
  const rootRef = useRef<HTMLElement>(null);

  const onKeyDown = (e: ReactKeyboardEvent) => {
    if (e.key === 'Escape' && variant !== 'page') {
      if (historyOpen) setHistoryOpen(false);
      else a.closePanel();
    }
  };

  return (
    <section ref={rootRef} role="region" aria-label="EquipmentIQ assistant" onKeyDown={onKeyDown} className="flex h-full min-h-0 flex-col bg-card text-foreground">
      <header
        onPointerDown={onHeaderPointerDown}
        className={clsx('relative flex shrink-0 items-center gap-200 border-b border-border px-300 py-200', onHeaderPointerDown && 'cursor-grab active:cursor-grabbing select-none touch-none')}
      >
        <Avatar />
        <h2 className="min-w-0 flex-1 truncate text-300 font-semibold">EquipmentIQ</h2>
        <button type="button" className={iconBtn} aria-label="History" title="History" aria-expanded={historyOpen} onClick={() => setHistoryOpen(!historyOpen)}>
          <History aria-hidden="true" className="icon-size-200" />
        </button>
        <button type="button" className={iconBtn} aria-label="New chat" title="New chat" onClick={a.newChat}>
          <Plus aria-hidden="true" className="icon-size-200" />
        </button>
        {variant === 'docked' ? (
          <button type="button" className={iconBtn} aria-label="Pop out and move" title="Pop out and move" onClick={() => a.setMode('floating')}>
            <PictureInPicture2 aria-hidden="true" className="icon-size-200" />
          </button>
        ) : null}
        {variant === 'floating' ? (
          <button type="button" className={iconBtn} aria-label="Dock to the right" title="Dock to the right" onClick={() => a.setMode('docked')}>
            <PanelRight aria-hidden="true" className="icon-size-200" />
          </button>
        ) : null}
        {variant === 'page' ? (
          <button
            type="button"
            className={iconBtn}
            aria-label="Back to the panel"
            title="Back to the panel"
            onClick={() => {
              if (window.history.length > 1) window.history.back();
              else navigate('/');
              a.openPanel();
            }}
          >
            <Minimize2 aria-hidden="true" className="icon-size-200" />
          </button>
        ) : (
          <>
            <button type="button" className={iconBtn} aria-label="Open full page" title="Open full page" onClick={() => navigate('/assistant')}>
              <Maximize2 aria-hidden="true" className="icon-size-200" />
            </button>
            <button type="button" className={iconBtn} aria-label="Close EquipmentIQ" title="Close (Esc)" onClick={a.closePanel}>
              <X aria-hidden="true" className="icon-size-200" />
            </button>
          </>
        )}
        {historyOpen ? <HistoryMenu onClose={() => setHistoryOpen(false)} /> : null}
      </header>

      <Conversation wide={variant === 'page'} />

      <footer className="shrink-0 border-t border-border px-300 pb-200 pt-300">
        {a.pageContext ? <ContextChip ctx={a.context} page={a.pageContext} onRemove={a.removeContext} /> : null}
        <Composer />
        <p className="mt-200 text-center text-[11px] text-muted-foreground">Answers use ATLAS sample data. Check before acting.</p>
      </footer>
      <span className="sr-only" aria-live="polite">
        {a.announcement}
      </span>
    </section>
  );
}

function ContextChip({ ctx, page, onRemove }: { ctx: PageContext | null; page: PageContext; onRemove: () => void }) {
  if (!ctx) return <p className="mb-200 text-[11px] text-muted-foreground">Not using {contextLabel(page)} as context.</p>;
  return (
    <div className="mb-200 flex">
      <span className="inline-flex max-w-full items-center gap-100 rounded-full border border-primary-subtle-border bg-primary-subtle-bg py-[2px] pl-300 pr-100 text-200 text-primary">
        <span className="truncate">
          <span className="text-muted-foreground">Context: </span>
          {contextLabel(ctx)}
        </span>
        <button type="button" aria-label={`Remove context ${contextLabel(ctx)}`} className="inline-flex h-[20px] w-[20px] items-center justify-center rounded-full hover:bg-card focus-visible:outline-2 focus-visible:outline-ring" onClick={onRemove}>
          <X aria-hidden="true" className="icon-size-100" />
        </button>
      </span>
    </div>
  );
}

function HistoryMenu({ onClose }: { onClose: () => void }) {
  const a = useAssistant();
  return (
    <div role="menu" aria-label="Recent conversations" className="absolute right-200 top-full z-30 mt-100 w-[17rem] rounded-lg border border-border bg-popover p-100 shadow-lg" onPointerDown={(e) => e.stopPropagation()}>
      {a.conversations.length === 0 ? (
        <p className="px-300 py-300 text-200 text-muted-foreground">No conversations yet.</p>
      ) : (
        a.conversations.slice(0, 12).map((c) => (
          <button
            key={c.id}
            role="menuitem"
            type="button"
            className={clsx('block w-full truncate rounded-md px-300 py-200 text-left text-300 hover:bg-hover-overlay', c.id === a.active?.id && 'bg-primary-subtle-bg')}
            onClick={() => {
              a.openConversation(c.id);
              onClose();
            }}
          >
            {c.title}
          </button>
        ))
      )}
    </div>
  );
}

/* ---- conversation ---------------------------------------------------------------------------------------------- */

function Conversation({ wide }: { wide: boolean }) {
  const a = useAssistant();
  const end = useRef<HTMLDivElement>(null);
  const messages = a.active?.messages ?? [];
  const last = messages[messages.length - 1];
  const progress = last?.role === 'assistant' ? `${last.steps.length}|${last.text.length}|${last.cards.length}|${last.status}` : String(messages.length);

  useEffect(() => {
    end.current?.scrollIntoView?.({ block: 'end', behavior: 'smooth' });
  }, [progress]);

  return (
    <div className="min-h-0 flex-1 overflow-y-auto">
      <div className={clsx('mx-auto space-y-500 px-400 py-500', wide && 'max-w-3xl')}>
        {messages.length === 0 ? <EmptyState viewer={a.viewer} ctx={a.pageContext} /> : null}
        {messages.map((m) => (m.role === 'user' ? <UserBubble key={m.id} m={m} /> : <Answer key={m.id} m={m} />))}
        <div ref={end} />
      </div>
    </div>
  );
}

function suggestionsFor(ctx: PageContext | null, v: Viewer): string[] {
  const areaOrMine = v.seesProgramme ? 'Which areas are furthest from the 75% target?' : 'Show unverified heaters in OP RES DB NM';
  switch (ctx?.kind) {
    case 'record':
      return ['Summarise this unit', 'What changed in the last 90 days?', 'Why is this unit failing HEATER_DUTY?', 'Follow this unit'];
    case 'equipment':
      return ['Show unverified heaters in OP RES MB', 'Which heaters are missing heat duty?', areaOrMine, 'Save these filters as a view'];
    case 'approvals':
      return ['Which requests conflict with each other?', 'Summarise my queue', 'What needs my attention today?', areaOrMine];
    case 'request':
      return ['Summarise this request', 'Which requests conflict with each other?', 'Summarise my queue', 'What needs my attention today?'];
    case 'field':
      return ['Is this the right unit?', 'Show unverified heaters in OP RES DB NM', 'Which heaters are missing heat duty?', 'What needs my attention today?'];
    default:
      return ['What needs my attention today?', areaOrMine, 'Which heaters are missing heat duty?', 'Summarise my queue'];
  }
}

function EmptyState({ viewer, ctx }: { viewer: Viewer; ctx: PageContext | null }) {
  const a = useAssistant();
  const hour = new Date().getHours();
  const greeting = hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening';
  return (
    <div className="assistant-in space-y-500">
      <div>
        <Avatar size={36} />
        <p className="mt-300 text-500 font-semibold">
          {greeting}, {viewer.firstName}.
        </p>
        <p className="mt-100 text-300 text-muted-foreground">I find heaters, explain rule breaks, summarise requests and draft changes for you to review.</p>
      </div>
      <div className="grid gap-200 sm:grid-cols-2">
        {suggestionsFor(ctx, viewer).map((s) => (
          <button
            key={s}
            type="button"
            disabled={!a.online}
            onClick={() => a.send(s)}
            className="rounded-lg border border-border bg-card px-300 py-300 text-left text-300 leading-300 transition-colors duration-150 hover:border-primary hover:bg-primary-subtle-bg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-50"
          >
            {s}
          </button>
        ))}
      </div>
      <div>
        <p className="text-200 font-semibold text-muted-foreground">Recent conversations</p>
        {a.conversations.length === 0 ? (
          <p className="mt-200 text-200 text-muted-foreground">No conversations yet. They stay here while you move between pages.</p>
        ) : (
          <ul className="mt-100">
            {a.conversations.slice(0, 5).map((c) => (
              <li key={c.id}>
                <button type="button" className="flex w-full items-center gap-200 rounded-md px-200 py-200 text-left text-300 hover:bg-hover-overlay" onClick={() => a.openConversation(c.id)}>
                  <History aria-hidden="true" className="icon-size-100 shrink-0 text-muted-foreground" />
                  <span className="truncate">{c.title}</span>
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

function UserBubble({ m }: { m: UserMessage }) {
  return (
    <div className="assistant-in flex flex-col items-end gap-100">
      {m.attachment ? <img src={m.attachment.url} alt={m.attachment.name} className="h-[5.5rem] rounded-lg border border-border object-cover" /> : null}
      <p className="max-w-[85%] whitespace-pre-wrap rounded-2xl rounded-br-md bg-primary-subtle-bg px-400 py-200 text-300 leading-300">{m.text}</p>
    </div>
  );
}

function Answer({ m }: { m: AssistantMessage }) {
  const a = useAssistant();
  const working = m.status === 'working' || m.status === 'streaming';
  return (
    <div className="assistant-in flex gap-300">
      <Avatar />
      <div className="min-w-0 flex-1 space-y-300">
        {m.status === 'working' || (m.steps.length > 0 && !m.text) ? (
          <ul className="space-y-100" aria-hidden={m.status !== 'working'}>
            {(m.steps.length ? m.steps : ['Thinking…']).map((s, i, all) => (
              <li key={`${s}${i}`} className={clsx('flex items-center gap-200 text-200', i === all.length - 1 && working ? 'text-foreground' : 'text-muted-foreground')}>
                {i === all.length - 1 && working ? <span className="assistant-pulse h-[6px] w-[6px] rounded-full bg-primary" /> : <Check aria-hidden="true" className="icon-size-100" />}
                {s}
              </li>
            ))}
          </ul>
        ) : null}
        {m.text ? (
          <p className="text-300 leading-400">
            {m.text}
            {m.status === 'streaming' ? <span className="assistant-caret" aria-hidden="true" /> : null}
          </p>
        ) : null}
        {m.cards.map((c, i) => (
          <div key={i} className="assistant-in">
            <AnswerCard card={c} />
          </div>
        ))}
        {m.options.length > 0 && m.status === 'done' ? (
          <div className="flex flex-wrap gap-200">
            {m.options.map((o) => (
              <button
                key={o}
                type="button"
                disabled={a.busy || !a.online}
                onClick={() => a.send(o)}
                className="rounded-full border border-primary-subtle-border bg-card px-300 py-100 text-200 text-primary transition-colors duration-150 hover:bg-primary-subtle-bg focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-50"
              >
                {o}
              </button>
            ))}
          </div>
        ) : null}
        {m.status === 'stopped' ? <p className="text-200 text-muted-foreground">Stopped.</p> : null}
        {m.status === 'error' ? (
          <div role="alert" className="flex flex-wrap items-center gap-300 rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
            <span className="flex-1">{m.error ?? 'Something went wrong.'}</span>
            <button type="button" className={button.small} onClick={() => a.retry(m.id)} disabled={!a.online}>
              <RotateCcw aria-hidden="true" className="icon-size-100" />
              Retry
            </button>
          </div>
        ) : null}
        {m.sources && m.status === 'done' ? <HowIGotThis sources={m.sources} /> : null}
        {m.status === 'done' || m.status === 'stopped' ? <AnswerActions m={m} /> : null}
      </div>
    </div>
  );
}

function AnswerActions({ m }: { m: AssistantMessage }) {
  const a = useAssistant();
  const [copied, setCopied] = useState(false);
  const [asking, setAsking] = useState(false);
  const [reason, setReason] = useState('');
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(m.text);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      setCopied(false);
    }
  };
  const v = m.feedback?.vote;
  return (
    <div>
      <div className="flex items-center gap-100">
        <button type="button" className={iconBtn} aria-label={copied ? 'Copied' : 'Copy answer'} title={copied ? 'Copied' : 'Copy'} onClick={() => void copy()}>
          {copied ? <Check aria-hidden="true" className="icon-size-100" /> : <Copy aria-hidden="true" className="icon-size-100" />}
        </button>
        <button type="button" className={clsx(iconBtn, v === 'up' && 'text-primary')} aria-label="Good answer" aria-pressed={v === 'up'} title="Good answer" onClick={() => a.vote(m.id, 'up')}>
          <ThumbsUp aria-hidden="true" className="icon-size-100" />
        </button>
        <button
          type="button"
          className={clsx(iconBtn, v === 'down' && 'text-primary')}
          aria-label="Bad answer"
          aria-pressed={v === 'down'}
          title="Bad answer"
          onClick={() => {
            a.vote(m.id, 'down');
            setAsking(true);
          }}
        >
          <ThumbsDown aria-hidden="true" className="icon-size-100" />
        </button>
        <button type="button" className={iconBtn} aria-label="Regenerate" title="Regenerate" disabled={a.busy || !a.online} onClick={() => a.regenerate(m.id)}>
          <RotateCcw aria-hidden="true" className="icon-size-100" />
        </button>
      </div>
      {asking ? (
        <form
          className="mt-200 flex gap-200"
          onSubmit={(e) => {
            e.preventDefault();
            a.vote(m.id, 'down', reason);
            setAsking(false);
          }}
        >
          <input
            autoFocus
            aria-label="What was wrong? (optional)"
            placeholder="What was wrong? (optional)"
            className="h-[30px] min-w-0 flex-1 rounded-md border border-border bg-card px-200 text-200"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
          <button type="submit" className={button.small}>
            Send
          </button>
        </form>
      ) : m.feedback?.vote === 'down' && m.feedback.reason ? (
        <p className="mt-100 text-200 text-muted-foreground">Thanks, noted.</p>
      ) : null}
    </div>
  );
}

/* ---- composer -------------------------------------------------------------------------------------------------- */

function Composer() {
  const a = useAssistant();
  const [text, setText] = useState('');
  const [attachment, setAttachment] = useState<Attachment | null>(null);
  const [mention, setMention] = useState<{ query: string; hits: RecordHit[]; index: number } | null>(null);
  const box = useRef<HTMLTextAreaElement>(null);
  const file = useRef<HTMLInputElement>(null);

  // Focus moves to the input when the panel opens (not on page load, while the docked panel is still closed).
  useEffect(() => {
    if (a.focusTick > 0 || window.location.hash.startsWith('#/assistant')) box.current?.focus();
  }, [a.focusTick]);

  const send = () => {
    if (a.busy || !a.online || (!text.trim() && !attachment)) return;
    a.send(text, attachment);
    setText('');
    setAttachment(null);
    setMention(null);
  };

  const onChange = (value: string) => {
    setText(value);
    const at = /(^|\s)@([\w-]*)$/.exec(value.slice(0, box.current?.selectionStart ?? value.length));
    if (!at) return setMention(null);
    const query = at[2] ?? '';
    void getAssistant()
      .then((s) => s.findRecords(query))
      .then((hits) => setMention(hits.length ? { query, hits, index: 0 } : null));
  };

  const pick = (h: RecordHit) => {
    const caret = box.current?.selectionStart ?? text.length;
    const before = text.slice(0, caret).replace(/@([\w-]*)$/, `@${h.equipmentNumber} `);
    setText(before + text.slice(caret));
    setMention(null);
    box.current?.focus();
  };

  const onKeyDown = (e: ReactKeyboardEvent<HTMLTextAreaElement>) => {
    if (mention) {
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        const n = mention.hits.length;
        setMention({ ...mention, index: (mention.index + (e.key === 'ArrowDown' ? 1 : n - 1)) % n });
        return;
      }
      if (e.key === 'Enter' || e.key === 'Tab') {
        e.preventDefault();
        pick(mention.hits[mention.index]!);
        return;
      }
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setMention(null);
        return;
      }
    }
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      send();
    }
  };

  return (
    <div className="relative">
      {!a.online ? (
        <p role="status" className="mb-200 flex items-center gap-200 rounded-md border border-warning-border bg-warning px-300 py-200 text-200 text-warning-foreground">
          <WifiOff aria-hidden="true" className="icon-size-100" />
          You are offline. EquipmentIQ comes back when the connection does.
        </p>
      ) : null}
      {mention ? (
        <ul role="listbox" aria-label="Records" className="absolute bottom-full left-0 z-30 mb-100 w-full max-w-[20rem] rounded-lg border border-border bg-popover p-100 shadow-lg">
          {mention.hits.map((h, i) => (
            <li key={h.equipmentId} role="option" aria-selected={i === mention.index}>
              <button
                type="button"
                onMouseDown={(e) => e.preventDefault()}
                onClick={() => pick(h)}
                className={clsx('flex w-full items-center gap-200 rounded-md px-200 py-100 text-left text-200', i === mention.index ? 'bg-primary-subtle-bg' : 'hover:bg-hover-overlay')}
              >
                <span className="id-plate">{h.equipmentNumber}</span>
                <span className="truncate text-muted-foreground">{h.tag}</span>
              </button>
            </li>
          ))}
        </ul>
      ) : null}
      <div className="rounded-xl border border-border-control/40 bg-card transition-colors duration-150 focus-within:border-primary focus-within:ring-2 focus-within:ring-focus-ring">
        {attachment ? (
          <div className="flex items-center gap-200 px-300 pt-300">
            <img src={attachment.url} alt="" className="h-[40px] w-[52px] rounded-md border border-border object-cover" />
            <span className="min-w-0 flex-1 truncate text-200">{attachment.name}</span>
            <button type="button" className={iconBtn} aria-label="Remove the photo" onClick={() => setAttachment(null)}>
              <X aria-hidden="true" className="icon-size-100" />
            </button>
          </div>
        ) : null}
        <textarea
          ref={box}
          rows={2}
          value={text}
          disabled={!a.online}
          onChange={(e) => onChange(e.target.value)}
          onKeyDown={onKeyDown}
          aria-label="Ask EquipmentIQ"
          placeholder={a.online ? 'Ask about heaters, rules or requests. Type @ to mention a record.' : 'Offline'}
          className="block max-h-[10rem] min-h-[3.25rem] w-full resize-none bg-transparent px-300 pt-300 text-300 leading-300 outline-none placeholder:text-muted-foreground disabled:cursor-not-allowed"
        />
        <div className="flex items-center gap-100 px-200 pb-200">
          <button type="button" className={iconBtn} aria-label="Attach a photo" title="Attach a photo" disabled={!a.online} onClick={() => file.current?.click()}>
            <Paperclip aria-hidden="true" className="icon-size-200" />
          </button>
          <input
            ref={file}
            type="file"
            accept="image/*"
            className="sr-only"
            tabIndex={-1}
            onChange={(e) => {
              const f = e.target.files?.[0];
              if (f) setAttachment({ url: URL.createObjectURL(f), name: f.name });
              e.target.value = '';
            }}
          />
          <span title="Voice input · Vision · 3 yr" className="inline-flex">
            <button type="button" className={iconBtn} aria-label="Voice input, not available yet (Vision · 3 yr)" disabled>
              <Mic aria-hidden="true" className="icon-size-200" />
            </button>
          </span>
          <span className="ml-auto hidden text-[11px] text-muted-foreground sm:inline">Enter to send · Shift+Enter for a new line</span>
          {a.busy ? (
            <button type="button" className="inline-flex h-[32px] w-[32px] items-center justify-center rounded-full bg-foreground text-card focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring" aria-label="Stop" title="Stop" onClick={a.stop}>
              <Square aria-hidden="true" className="h-[12px] w-[12px] fill-current" />
            </button>
          ) : (
            <button
              type="button"
              className="ml-200 inline-flex h-[32px] w-[32px] items-center justify-center rounded-full bg-primary text-primary-foreground transition-opacity duration-150 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring disabled:opacity-40"
              aria-label="Send"
              title="Send"
              disabled={!a.online || (!text.trim() && !attachment)}
              onClick={send}
            >
              <ArrowUp aria-hidden="true" className="icon-size-200" />
            </button>
          )}
        </div>
      </div>
    </div>
  );
}

const LAUNCHER_KEY = 'atlas.equipmentiq.launcher';
const LAUNCHER_SIZE = 48;
const MARGIN = 12;

/** Where the button sits, as distances from the right and bottom edges, so it stays put when the window resizes. */
function readLauncherSpot(): { right: number; bottom: number } {
  try {
    const v = JSON.parse(window.localStorage.getItem(LAUNCHER_KEY) ?? 'null') as { right: number; bottom: number } | null;
    if (v && Number.isFinite(v.right) && Number.isFinite(v.bottom)) return v;
  } catch {
    // Remembering the spot is a convenience only.
  }
  return { right: 24, bottom: 24 };
}

const clampSpot = (s: { right: number; bottom: number }) => ({
  right: Math.min(Math.max(MARGIN, s.right), window.innerWidth - LAUNCHER_SIZE - MARGIN),
  bottom: Math.min(Math.max(MARGIN, s.bottom), window.innerHeight - LAUNCHER_SIZE - MARGIN),
});

/**
 * "Ask EquipmentIQ": a round floating button, icon only, with a tooltip on hover or focus. Drag it anywhere (it
 * remembers the spot); a click without a drag opens the panel. Arrow keys move it when focused. It steps aside while
 * the panel is open and on the full-page view.
 */
export function AssistantLauncher() {
  const a = useAssistantSafe();
  const [spot, setSpot] = useState(readLauncherSpot);
  const [dragging, setDragging] = useState(false);
  const drag = useRef<{ x: number; y: number; right: number; bottom: number; moved: boolean } | null>(null);

  useEffect(() => {
    const onResize = () => setSpot((s) => clampSpot(s));
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, []);

  if (!a) return null;
  const { registerLauncher, open, togglePanel } = a;
  const onPage = window.location.hash.startsWith('#/assistant');
  const hidden = open || onPage;
  const mac = typeof navigator !== 'undefined' && /Mac|iPhone|iPad/.test(navigator.platform);
  const shortcut = mac ? '⌘J' : 'Ctrl+J';

  const save = (next: { right: number; bottom: number }) => {
    try {
      window.localStorage.setItem(LAUNCHER_KEY, JSON.stringify(next));
    } catch {
      // Remembering the spot is a convenience only.
    }
  };

  const onPointerDown = (e: ReactPointerEvent<HTMLButtonElement>) => {
    if (e.button !== 0) return;
    drag.current = { x: e.clientX, y: e.clientY, right: spot.right, bottom: spot.bottom, moved: false };
    e.currentTarget.setPointerCapture(e.pointerId);
  };
  const onPointerMove = (e: ReactPointerEvent<HTMLButtonElement>) => {
    const d = drag.current;
    if (!d) return;
    if (!d.moved && Math.hypot(e.clientX - d.x, e.clientY - d.y) < 5) return;
    if (!d.moved) setDragging(true);
    d.moved = true;
    setSpot(clampSpot({ right: d.right - (e.clientX - d.x), bottom: d.bottom - (e.clientY - d.y) }));
  };
  const onPointerUp = () => {
    const d = drag.current;
    drag.current = null;
    setDragging(false);
    if (d?.moved) save(spot);
    else if (d) togglePanel();
  };
  const onKeyDown = (e: ReactKeyboardEvent<HTMLButtonElement>) => {
    const step = e.shiftKey ? 48 : 16;
    const moves: Record<string, [number, number]> = { ArrowLeft: [step, 0], ArrowRight: [-step, 0], ArrowUp: [0, step], ArrowDown: [0, -step] };
    const m = moves[e.key];
    if (!m) return;
    e.preventDefault();
    const next = clampSpot({ right: spot.right + m[0], bottom: spot.bottom + m[1] });
    setSpot(next);
    save(next);
  };
  // The tooltip opens on the side with room.
  const tipLeft = typeof window !== 'undefined' && spot.right > window.innerWidth / 2;

  return (
    <div
      className={clsx('group fixed z-40 transition-opacity duration-200 motion-reduce:transition-none', hidden ? 'pointer-events-none opacity-0' : 'opacity-100')}
      style={{ right: spot.right, bottom: spot.bottom }}
    >
      <button
        ref={registerLauncher}
        type="button"
        aria-label={`Ask EquipmentIQ (${shortcut}). Drag to move.`}
        aria-expanded={open}
        aria-hidden={hidden || undefined}
        tabIndex={hidden ? -1 : 0}
        aria-keyshortcuts={mac ? 'Meta+J' : 'Control+J'}
        onPointerDown={onPointerDown}
        onPointerMove={onPointerMove}
        onPointerUp={onPointerUp}
        onPointerCancel={onPointerUp}
        onKeyDown={onKeyDown}
        onClick={(e) => {
          // Keyboard activation (Enter/Space) arrives as a click with no pointer; pointer clicks are handled on pointerup.
          if (e.detail === 0) togglePanel();
        }}
        className={clsx(
          'flex touch-none select-none items-center justify-center rounded-full shadow-lg ring-1 ring-white/10',
          IQ_BG,
          'transition-[transform,box-shadow] duration-150 hover:scale-105 hover:shadow-xl focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring motion-reduce:transition-none',
          dragging ? 'scale-105 cursor-grabbing shadow-2xl' : 'cursor-pointer'
        )}
        style={{ width: LAUNCHER_SIZE, height: LAUNCHER_SIZE }}
      >
        <BotMessageSquare aria-hidden="true" className="icon-size-300" />
      </button>
      {/* Tooltip: on hover or keyboard focus, never while dragging. */}
      <span
        role="tooltip"
        aria-hidden="true"
        className={clsx(
          'pointer-events-none absolute top-1/2 -translate-y-1/2 whitespace-nowrap rounded-md bg-foreground px-200 py-100 text-200 font-medium text-card opacity-0 shadow-md transition-opacity duration-150',
          tipLeft ? 'left-full ml-200' : 'right-full mr-200',
          !dragging && !hidden && 'group-hover:opacity-100 group-has-[:focus-visible]:opacity-100'
        )}
      >
        Ask EquipmentIQ <span className="opacity-70">{shortcut}</span>
      </span>
    </div>
  );
}

/** A small "ask" link for contextual entry points (rule breaks, request summary, Field view). */
export function AskLink({ prompt, children, className }: { prompt: string; children: ReactNode; className?: string }) {
  const a = useAssistantSafe();
  if (!a) return null;
  return (
    <button
      type="button"
      onClick={() => a.openPanel({ prompt })}
      className={clsx('inline-flex items-center gap-100 rounded-sm text-200 font-medium text-link underline-offset-2 hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ring', className)}
    >
      <Sparkles aria-hidden="true" className="icon-size-100" />
      {children}
    </button>
  );
}

