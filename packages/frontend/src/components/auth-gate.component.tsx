//-----------------------------------------------------------------------
// <copyright company="Microsoft Corporation">
//        Copyright (c) Microsoft Corporation.  All rights reserved.
//        Licensed under the MIT license. See LICENSE file in the project root for full license information.
// </copyright>
//-----------------------------------------------------------------------

import clsx from 'clsx';
import { type ReactNode } from 'react';

import { SIGN_IN_VIA } from '@/components/sign-in-route';
import { button, card } from '@/components/ui';
import { useAuth } from '@/hooks/auth.context';
import { useLeavingForSignIn } from '@/hooks/use-leaving-for-sign-in';

interface AuthGateProps {
  children: ReactNode;
}

export function AuthGate({ children }: AuthGateProps) {
  const {
    isLoading,
    isAuthenticated,
    canSignIn,
    signIn,
    isSigningIn,
    signInError,
    config,
    error,
  } = useAuth();
  const leavingForSignIn = useLeavingForSignIn();

  // Logout in the deployed app is on its way to Fabric's sign-in page: show nothing of the app or the signed-out screen.
  if (leavingForSignIn) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background">
        <div role="status" className="text-sm text-muted-foreground">
          Signing you out…
        </div>
      </div>
    );
  }

  if (isLoading) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background">
        <div className="text-sm text-muted-foreground">
          Connecting to Fabric…
        </div>
      </div>
    );
  }

  if (config.kind === 'not-deployed') {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-4">
        <div className="w-full max-w-md text-center">
          <h2 className="mb-2 text-lg font-semibold text-foreground">
            Configure this app to sign in
          </h2>
          <p className="mb-4 text-sm text-muted-foreground">
            Signing in needs a Fabric backend. Start{' '}
            <code className="rounded bg-muted px-1 py-0.5">npm run dev</code>{' '}
            with an approved workspace, or deploy this app, then reload.
          </p>
        </div>
      </div>
    );
  }

  if (config.kind === 'incomplete') {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-4">
        <div className="w-full max-w-md text-center">
          <h2 className="mb-2 text-lg font-semibold text-foreground">
            This app is missing its Rayfin configuration
          </h2>
          <p className="mb-4 text-sm text-muted-foreground">
            The dev server started without {config.missing.join(', ')}. Check
            the warnings it printed, then restart it.
          </p>
        </div>
      </div>
    );
  }

  if (config.kind === 'config-error') {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-4">
        <div className="w-full max-w-md text-center">
          <h2 className="mb-2 text-lg font-semibold text-foreground">
            Couldn't load this app's configuration
          </h2>
          <p className="mb-4 text-sm text-muted-foreground">
            The app stopped rather than fall back to the values it was built
            with, which in a promoted environment point at the wrong backend.
            Redeploy this stage, then reload.
          </p>
          <p className="text-xs text-muted-foreground">{config.message}</p>
        </div>
      </div>
    );
  }

  if (error && !canSignIn) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-4">
        <div className="w-full max-w-md rounded-lg border border-border bg-card p-6 text-center shadow-elevated">
          <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-primary">
            Fabric App
          </p>
          <h2 className="mb-2 text-lg font-semibold text-card-foreground">
            Couldn't sign you in
          </h2>
          <p className="text-sm text-muted-foreground">{error.message}</p>
        </div>
      </div>
    );
  }

  // Signed out with the app open and no Logout click: the session ended, or the silent sign-in failed. In the deployed app
  // Fabric signs people in before any of the app loads, so signing in again is a reload into Fabric's own sign-in page
  // (and back to the same screen); in development it is the SDK's sign-in window. See `sign-in-route.ts`.
  if (!isAuthenticated && canSignIn) {
    const viaHost = SIGN_IN_VIA === 'host';
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-400">
        <div className={clsx(card, 'w-full max-w-md p-600 text-center shadow-elevated')}>
          <h1 className="text-500 font-semibold">
            {error ? "Couldn't sign you in automatically" : "You're signed out"}
          </h1>
          {error ? (
            <p role="alert" className="mt-200 text-300 text-destructive">
              {error.message}
            </p>
          ) : (
            <p className="mt-200 text-300 text-muted-foreground">
              Sign in again to continue in ATLAS.
            </p>
          )}
          <button
            type="button"
            className={clsx(button.large, 'mt-500 w-full')}
            disabled={isSigningIn}
            onClick={viaHost ? () => window.location.reload() : () => void signIn()}
          >
            {isSigningIn
              ? 'Signing in…'
              : error
                ? 'Try Sign in with Microsoft'
                : 'Sign in with Microsoft'}
          </button>
          {signInError ? (
            <p role="alert" className="mt-400 text-300 text-destructive">
              {signInError.message}
            </p>
          ) : null}
        </div>
      </div>
    );
  }

  if (!isAuthenticated) {
    return (
      <div className="flex min-h-screen items-center justify-center bg-background p-4">
        <div className="w-full max-w-md text-center">
          <h2 className="mb-2 text-lg font-semibold text-foreground">
            Sign-in is unavailable
          </h2>
          <p className="mb-4 text-sm text-muted-foreground">
            This app requires an authenticated session. Check the authentication
            configuration, then reload to try again.
          </p>
        </div>
      </div>
    );
  }

  return <>{children}</>;
}
