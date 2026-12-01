import { fireEvent, render, screen } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';

import { AuthContext, type AuthContextValue } from '@/hooks/auth.context';

import { AuthGate } from './auth-gate.component';

// The deployed app: Fabric signs people in before any of the app loads. (Tests otherwise run as development.)
vi.mock('@/components/sign-in-route', () => ({ SIGN_IN_VIA: 'host' }));

function renderSignedOut(over: Partial<AuthContextValue> = {}) {
  const signIn = vi.fn(async () => {});
  const value: AuthContextValue = {
    session: null,
    isAuthenticated: false,
    isLoading: false,
    canSignIn: true,
    signIn,
    isSigningIn: false,
    signInError: null,
    config: { kind: 'ready' },
    error: null,
    ...over,
  };
  render(
    <AuthContext.Provider value={value}>
      <AuthGate>
        <p>the app</p>
      </AuthGate>
    </AuthContext.Provider>
  );
  return { signIn };
}

describe('AuthGate signed-out screen in the deployed app', () => {
  const original = window.location;

  afterEach(() => {
    Object.defineProperty(window, 'location', { configurable: true, value: original });
  });

  it('keeps the app hidden and says the person is signed out', () => {
    renderSignedOut();
    expect(screen.queryByText('the app')).toBeNull();
    expect(screen.getByRole('heading', { level: 1, name: "You're signed out" })).toBeVisible();
  });

  it('reloads into Fabric’s sign-in page instead of opening the sign-in window', () => {
    const reload = vi.fn();
    Object.defineProperty(window, 'location', { configurable: true, value: { ...original, reload } });
    const { signIn } = renderSignedOut();
    fireEvent.click(screen.getByRole('button', { name: 'Sign in with Microsoft' }));
    expect(reload).toHaveBeenCalledTimes(1);
    expect(signIn).not.toHaveBeenCalled();
  });

  it('shows why a silent sign-in failed, with a way to try again', () => {
    renderSignedOut({ error: new Error('Local sign-in unavailable.') });
    expect(screen.getByRole('heading', { level: 1, name: "Couldn't sign you in automatically" })).toBeVisible();
    expect(screen.getByRole('alert')).toHaveTextContent('Local sign-in unavailable.');
    expect(screen.getByRole('button', { name: 'Try Sign in with Microsoft' })).toBeEnabled();
  });
});
