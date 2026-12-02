/**
 * Holds EquipmentIQ's conversations and panel for the whole app (mounted once in the app shell). Talks to the
 * assistant only through `getAssistant()`, so the sample service and a real endpoint are interchangeable.
 */
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';

import { useRegisteredProfile } from '@/app/profile.context';
import { routeById } from '@/app/routes';
import { useHashRoute } from '@/hooks/use-hash-route';

import { AssistantContext, type AssistantState, type FloatBox, type PanelMode } from './assistant-context';
import { getAssistant } from './assistant-service';
import { contextLabel, type AssistantEvent, type AssistantMessage, type Attachment, type Conversation, type PageContext, type UserMessage, type Viewer } from './assistant-types';

const PREFS_KEY = 'atlas.equipmentiq.panel';
export const PANEL_MIN = 440;
export const PANEL_MAX = 640;

interface Prefs {
  mode: PanelMode;
  width: number;
  float: FloatBox;
}

function readPrefs(): Prefs {
  const fallback: Prefs = { mode: 'docked', width: PANEL_MIN, float: { x: -1, y: 88, w: 420, h: 620 } };
  try {
    const p = JSON.parse(window.localStorage.getItem(PREFS_KEY) ?? 'null') as Partial<Prefs> | null;
    return p ? { ...fallback, ...p } : fallback;
  } catch {
    return fallback;
  }
}

const uid = () => (typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : `m${Date.now()}${Math.random()}`);
const firstNameOf = (name: string | null | undefined) => (name ?? '').replace(/\(.*?\)/g, '').trim().split(/\s+/)[0] || 'there';

/** The context a route gives on its own; screens with more to say register it with useAssistantPage. */
function routeContext(id: string | undefined): PageContext | null {
  switch (id) {
    case 'home':
      return { kind: 'home' };
    case 'equipment':
      return { kind: 'equipment', filterCount: 0 };
    case 'approvals':
      return { kind: 'approvals' };
    case 'field':
      return { kind: 'field', equipmentNumber: null };
    case undefined:
    case 'assistant':
      return null;
    default:
      return { kind: 'page', label: routeById(id as never).title };
  }
}

export function AssistantProvider({ children }: { children: ReactNode }) {
  const profile = useRegisteredProfile();
  const route = useHashRoute();
  const routeId = route.match?.route.id;

  const [prefs, setPrefs] = useState(readPrefs);
  const [open, setOpen] = useState(false);
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [activeId, setActiveId] = useState<string | null>(null);
  const [registered, setRegistered] = useState<PageContext | null>(null);
  const [offFor, setOffFor] = useState<string | null>(null);
  const [focusTick, setFocusTick] = useState(0);
  const [announcement, setAnnouncement] = useState('');
  const [online, setOnline] = useState(() => (typeof navigator === 'undefined' ? true : navigator.onLine));
  const controllers = useRef(new Map<string, AbortController>());
  const launcherRef = useRef<HTMLButtonElement | null>(null);

  const savePrefs = useCallback((next: Partial<Prefs>) => {
    setPrefs((p) => {
      const merged = { ...p, ...next };
      try {
        window.localStorage.setItem(PREFS_KEY, JSON.stringify(merged));
      } catch {
        // Remembering the panel's place is a convenience only.
      }
      return merged;
    });
  }, []);

  const viewer: Viewer = useMemo(
    () => ({
      firstName: firstNameOf(profile?.displayName),
      seesProgramme: !!profile && (profile.canResponsibleApprove || profile.canAccountableApprove || profile.canManageAdmin),
      canApprove: !!profile && (profile.canResponsibleApprove || profile.canAccountableApprove || profile.canManageAdmin),
      canSubmit: !!profile?.canSubmitRequests,
      isAdmin: !!profile?.canManageAdmin,
    }),
    [profile]
  );

  const pageContext = registered ?? routeContext(routeId);
  const context = pageContext && offFor !== contextLabel(pageContext) ? pageContext : null;
  const active = conversations.find((c) => c.id === activeId) ?? null;
  const busy = !!active?.messages.some((m) => m.role === 'assistant' && (m.status === 'working' || m.status === 'streaming'));

  useEffect(() => {
    const on = () => setOnline(true);
    const off = () => setOnline(false);
    window.addEventListener('online', on);
    window.addEventListener('offline', off);
    return () => {
      window.removeEventListener('online', on);
      window.removeEventListener('offline', off);
    };
  }, []);

  /* ---- running an answer */

  const patch = useCallback((convId: string, msgId: string, fn: (m: AssistantMessage) => AssistantMessage) => {
    setConversations((cs) =>
      cs.map((c) => (c.id !== convId ? c : { ...c, updatedAt: Date.now(), messages: c.messages.map((m) => (m.id === msgId && m.role === 'assistant' ? fn(m) : m)) }))
    );
  }, []);

  const run = useCallback(
    async (convId: string, user: UserMessage, assistantId: string, history: Conversation['messages']) => {
      const ctrl = new AbortController();
      controllers.current.set(assistantId, ctrl);
      const apply = (e: AssistantEvent) =>
        patch(convId, assistantId, (m) => {
          switch (e.type) {
            case 'step':
              return { ...m, steps: [...m.steps, e.text] };
            case 'text':
              return { ...m, status: 'streaming', text: m.text + e.delta };
            case 'card':
              return { ...m, cards: [...m.cards, e.card] };
            case 'options':
              return { ...m, options: e.options };
            case 'sources':
              return { ...m, sources: e.sources };
          }
        });
      try {
        const service = await getAssistant();
        await service.ask(
          {
            prompt: user.text,
            context: user.context,
            attachment: user.attachment,
            viewer,
            history: history.map((m) => ({ role: m.role, text: m.text })),
          },
          apply,
          ctrl.signal
        );
        let said = '';
        patch(convId, assistantId, (m) => {
          said = m.text;
          return { ...m, status: 'done' };
        });
        setAnnouncement(`EquipmentIQ: ${said}`);
      } catch (e) {
        const stopped = ctrl.signal.aborted || (e instanceof DOMException && e.name === 'AbortError');
        patch(convId, assistantId, (m) => ({ ...m, status: stopped ? 'stopped' : 'error', error: stopped ? null : e instanceof Error ? e.message : String(e) }));
        setAnnouncement(stopped ? 'Stopped.' : 'EquipmentIQ could not answer.');
      } finally {
        controllers.current.delete(assistantId);
      }
    },
    [patch, viewer]
  );

  const blankAnswer = (replyTo: string): AssistantMessage => ({
    id: uid(),
    role: 'assistant',
    status: 'working',
    steps: [],
    text: '',
    cards: [],
    options: [],
    sources: null,
    error: null,
    feedback: null,
    replyTo,
  });

  const send = useCallback(
    (prompt: string, attachment: Attachment | null = null) => {
      const text = prompt.trim();
      if (!text && !attachment) return;
      const user: UserMessage = { id: uid(), role: 'user', text: text || 'Is this the right unit?', attachment, context };
      const reply = blankAnswer(user.id);
      const existing = conversations.find((c) => c.id === activeId);
      const convId = existing?.id ?? uid();
      const history = existing?.messages ?? [];
      setConversations((cs) =>
        existing
          ? cs.map((c) => (c.id === convId ? { ...c, updatedAt: Date.now(), messages: [...c.messages, user, reply] } : c))
          : [{ id: convId, title: user.text.slice(0, 80), updatedAt: Date.now(), messages: [user, reply] }, ...cs]
      );
      setActiveId(convId);
      void run(convId, user, reply.id, history);
    },
    [activeId, context, conversations, run]
  );

  const replay = useCallback(
    (assistantId: string) => {
      const conv = conversations.find((c) => c.messages.some((m) => m.id === assistantId));
      if (!conv) return;
      const old = conv.messages.find((m) => m.id === assistantId) as AssistantMessage;
      const user = conv.messages.find((m) => m.id === old.replyTo) as UserMessage | undefined;
      if (!user) return;
      const fresh: AssistantMessage = { ...blankAnswer(user.id), id: assistantId };
      setConversations((cs) => cs.map((c) => (c.id === conv.id ? { ...c, messages: c.messages.map((m) => (m.id === assistantId ? fresh : m)) } : c)));
      const before = conv.messages.slice(0, conv.messages.findIndex((m) => m.id === user.id));
      void run(conv.id, user, assistantId, before);
    },
    [conversations, run]
  );

  const stop = useCallback(() => {
    for (const c of controllers.current.values()) c.abort();
  }, []);

  const value: AssistantState = {
    open,
    mode: prefs.mode,
    width: prefs.width,
    float: prefs.float,
    online,
    viewer,
    conversations,
    active,
    busy,
    pageContext,
    context,
    focusTick,
    announcement,
    registerLauncher: (el) => {
      launcherRef.current = el;
    },
    openPanel: (ask) => {
      setOpen(true);
      setFocusTick((n) => n + 1);
      if (ask) send(ask.prompt, ask.attachment ?? null);
    },
    closePanel: () => {
      setOpen(false);
      launcherRef.current?.focus();
    },
    togglePanel: () => {
      setOpen((o) => !o);
      setFocusTick((n) => n + 1);
    },
    setMode: (mode, float) => savePrefs(float ? { mode, float } : { mode }),
    setWidth: (w) => savePrefs({ width: Math.round(Math.min(PANEL_MAX, Math.max(PANEL_MIN, w))) }),
    setFloat: (f) => savePrefs({ float: f }),
    removeContext: () => pageContext && setOffFor(contextLabel(pageContext)),
    send,
    stop,
    retry: replay,
    regenerate: replay,
    vote: (id, vote, reason = '') =>
      setConversations((cs) => cs.map((c) => ({ ...c, messages: c.messages.map((m) => (m.id === id && m.role === 'assistant' ? { ...m, feedback: { vote, reason } } : m)) }))),
    newChat: () => {
      stop();
      setActiveId(null);
      setFocusTick((n) => n + 1);
    },
    openConversation: (id) => {
      setActiveId(id);
      setFocusTick((n) => n + 1);
    },
    setPage: setRegistered,
  };

  // Cmd/Ctrl + J opens and closes the panel from anywhere.
  const toggle = value.togglePanel;
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && !e.altKey && e.key.toLowerCase() === 'j') {
        e.preventDefault();
        toggle();
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [toggle]);

  return <AssistantContext.Provider value={value}>{children}</AssistantContext.Provider>;
}
