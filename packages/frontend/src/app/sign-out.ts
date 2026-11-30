import { getRayfinClient } from '@/lib/rayfin-client';

/**
 * Ends the signed-in session.
 *
 * Nothing else needs to happen here: the auth provider already listens for session changes, so when the SDK clears the
 * session it moves to "not signed in" and the auth gate shows its sign-in page in place of the app. The SDK clears the
 * session even when its call to the server fails; in that case it throws afterwards, and the caller should say so.
 */
export async function signOutOfApp(): Promise<void> {
  const client = await getRayfinClient();
  await client.auth.signOut();
}
