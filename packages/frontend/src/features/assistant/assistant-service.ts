/**
 * The one door to EquipmentIQ's brain. Today it is the scripted sample assistant (dev-mock/demo-assistant.ts) under
 * `npm run dev:mock`; a real LLM endpoint replaces it by implementing `AssistantService` and returning it from
 * `getAssistant()`. The panel never knows which one it talks to.
 *
 * Contract: `ask` streams events through `onEvent` (status steps, text deltas, cards, options, sources) and resolves
 * when the answer is complete. It rejects with an Error whose message is shown to the person; an aborted `signal`
 * rejects with an AbortError. It never writes: changes go back to the person to confirm.
 */
import type { AssistantEvent, AssistantRequest, RecordHit } from './assistant-types';

export interface AssistantService {
  ask: (request: AssistantRequest, onEvent: (e: AssistantEvent) => void, signal: AbortSignal) => Promise<void>;
  /** For "@" mentions. */
  findRecords: (text: string) => Promise<RecordHit[]>;
}

const notConnected: AssistantService = {
  ask: () => Promise.reject(new Error('EquipmentIQ is not connected yet. It runs on sample data in the demo build (npm run dev:mock).')),
  findRecords: () => Promise.resolve([]),
};

let service: Promise<AssistantService> | null = null;

export function getAssistant(): Promise<AssistantService> {
  service ??=
    import.meta.env.DEV && import.meta.env.MODE === 'mock'
      ? import('@/dev-mock/demo-assistant').then((m) => m.demoAssistant)
      : Promise.resolve(notConnected);
  return service;
}
