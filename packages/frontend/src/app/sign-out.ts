import { SIGN_IN_VIA, type SignInVia } from '@/components/sign-in-route';
import { beginLeavingForSignIn, cancelLeavingForSignIn } from '@/hooks/use-leaving-for-sign-in';
import { getRayfinClient } from '@/lib/rayfin-client';

/** Goes to the app's address with no screen in it (`#/…`) and no history entry, so Fabric's page is not one Back away from the app. */
const goToSignIn = () => window.location.replace(`${window.location.origin}${window.location.pathname}`);

/**
 * Ends the signed-in session.
 *
 * In the deployed app (`via: 'host'`) Fabric signs people in before any of the app loads, so once the session is cleared
 * the page goes straight to Fabric's own sign-in page. `AuthGate` shows a plain "Signing you out…" screen from the moment
 * this starts, so the signed-out screen never flashes in between. In development (`via: 'popup'`) there is no such page:
 * the auth provider already listens for session changes, so when the SDK clears the session it moves to "not signed in"
 * and the auth gate shows its signed-out screen in place of the app.
 *
 * The SDK clears the session even when its call to the server fails; in that case it throws afterwards, and the caller
 * should say so. The page then does not move on: it stays where it is (the signed-out screen, as the session is gone), rather than
 * sending a person who may still be signed in at Fabric straight back into the app.
 *
 * `via` and `navigate` are parameters so a test can stand in for them.
 */
export async function signOutOfApp({
  via = SIGN_IN_VIA,
  navigate = goToSignIn,
}: { via?: SignInVia; navigate?: () => void } = {}): Promise<void> {
  const client = await getRayfinClient();
  const leaving = via === 'host';
  if (leaving) beginLeavingForSignIn();
  try {
    await client.auth.signOut();
  } catch (error) {
    if (leaving) cancelLeavingForSignIn();
    throw error;
  }
  if (leaving) navigate();
}
