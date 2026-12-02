/**
 * EquipmentIQ's shared state, reachable from any screen: open the panel, ask something, and tell the assistant
 * what the screen is showing (`useAssistantPage`). The provider lives in the app shell, so the conversation stays
 * the same while the person moves between pages.
 */
import { createContext, useContext, useEffect } from 'react';

import type { Attachment, Conversation, PageContext, Viewer } from './assistant-types';

export type PanelMode = 'docked' | 'floating';

export interface FloatBox {
  x: number;
  y: number;
  w: number;
  h: number;
}

export interface AssistantState {
  open: boolean;
  mode: PanelMode;
  width: number;
  float: FloatBox;
  online: boolean;
  viewer: Viewer;
  conversations: Conversation[];
  active: Conversation | null;
  busy: boolean;
  /** What the screen shows, before the person removes the chip. */
  pageContext: PageContext | null;
  /** The context answers use: null once the chip is removed. */
  context: PageContext | null;
  /** Bumped to ask the composer to take focus. */
  focusTick: number;
  announcement: string;
  /** A callback ref for the top-bar launcher, so closing can return focus to it. */
  registerLauncher: (el: HTMLButtonElement | null) => void;

  openPanel: (ask?: { prompt: string; attachment?: Attachment | null }) => void;
  closePanel: () => void;
  togglePanel: () => void;
  setMode: (mode: PanelMode, float?: FloatBox) => void;
  setWidth: (w: number) => void;
  setFloat: (f: FloatBox) => void;
  removeContext: () => void;
  send: (prompt: string, attachment?: Attachment | null) => void;
  stop: () => void;
  retry: (assistantId: string) => void;
  regenerate: (assistantId: string) => void;
  vote: (assistantId: string, vote: 'up' | 'down', reason?: string) => void;
  newChat: () => void;
  openConversation: (id: string) => void;
  setPage: (ctx: PageContext | null) => void;
}

export const AssistantContext = createContext<AssistantState | null>(null);

export function useAssistant(): AssistantState {
  const s = useContext(AssistantContext);
  if (!s) throw new Error('useAssistant must be used inside AssistantProvider.');
  return s;
}

/** The assistant, or null outside the shell (tests render screens on their own). */
export const useAssistantMaybe = (): AssistantState | null => useContext(AssistantContext);

/**
 * Tells EquipmentIQ what this screen is about ("Context: SYN-EQ-0012"). Pass a stable key: the context is set when it
 * changes and cleared when the screen goes away.
 */
export function useAssistantPage(ctx: PageContext | null, key: string) {
  const a = useAssistantMaybe();
  const setPage = a?.setPage;
  useEffect(() => {
    if (!setPage) return;
    setPage(ctx);
    return () => setPage(null);
    // `key` names everything in ctx.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [setPage, key]);
}
