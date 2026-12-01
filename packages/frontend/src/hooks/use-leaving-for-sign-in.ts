import { useSyncExternalStore } from 'react';

/**
 * "The page is about to go to Fabric's sign-in page": set by Logout in the deployed app (see `app/sign-out.ts`), read by
 * `AuthGate`, which then shows a plain "Signing you out…" screen instead of the app or the signed-out screen. Without it
 * that screen would show for as long as the browser takes to reach Fabric's page.
 *
 * It only lives until the page is replaced, so it is a flag in this module and not saved anywhere. It is not data.
 */
let leaving = false;
const listeners = new Set<() => void>();

function set(next: boolean): void {
  if (leaving === next) return;
  leaving = next;
  listeners.forEach((listener) => listener());
}

export const beginLeavingForSignIn = (): void => set(true);
export const cancelLeavingForSignIn = (): void => set(false);
export const isLeavingForSignIn = (): boolean => leaving;

function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

export function useLeavingForSignIn(): boolean {
  return useSyncExternalStore(subscribe, isLeavingForSignIn, () => false);
}
