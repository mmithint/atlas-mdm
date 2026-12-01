/**
 * How a person signs in again from the signed-out screen in `AuthGate`.
 *
 * - `host`   the deployed app. `rayfin.yml` has `assetAccess: protected`, so Fabric makes a visitor sign in before any of
 *            the app loads. Signing in again is therefore a reload, which lands on Fabric's own sign-in page. The SDK's
 *            sign-in window is not offered: Fabric's broker refuses it for some accounts (`TOKEN_ACQUISITION_FAILED`),
 *            and the reload is the path that works.
 * - `popup`  local development. There is no hosting gate, so the SDK's sign-in window is the way in.
 *
 * Logout follows the same split (`app/sign-out.ts`): `host` goes straight to Fabric's sign-in page, `popup` shows the
 * signed-out screen.
 *
 * If `assetAccess` is ever changed to `public`, nothing signs visitors in before the app loads: the deployed signed-out
 * screen and Logout must go back to `popup`, and `sign-in-route.spec.ts` fails until that is decided.
 */
export type SignInVia = 'host' | 'popup';

export const SIGN_IN_VIA: SignInVia = import.meta.env.PROD ? 'host' : 'popup';
