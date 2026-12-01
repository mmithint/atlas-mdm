import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

import { cancelLeavingForSignIn, isLeavingForSignIn } from '@/hooks/use-leaving-for-sign-in';

import { signOutOfApp } from './sign-out';

const { signOut } = vi.hoisted(() => ({ signOut: vi.fn<() => Promise<void>>() }));
vi.mock('@/lib/rayfin-client', () => ({
  getRayfinClient: async () => ({ auth: { signOut } }),
}));

describe('signOutOfApp', () => {
  beforeEach(() => {
    signOut.mockReset();
    signOut.mockResolvedValue(undefined);
  });

  afterEach(() => {
    cancelLeavingForSignIn();
  });

  describe('in the deployed app (Fabric signs people in before the app loads)', () => {
    it('signs out, then goes straight to Fabric’s sign-in page', async () => {
      const navigate = vi.fn();
      await signOutOfApp({ via: 'host', navigate });
      expect(signOut).toHaveBeenCalledTimes(1);
      expect(navigate).toHaveBeenCalledTimes(1);
    });

    it('has the app out of sight before the session is cleared, so the signed-out screen never shows', async () => {
      let leavingWhileSigningOut: boolean | null = null;
      signOut.mockImplementation(async () => {
        leavingWhileSigningOut = isLeavingForSignIn();
      });
      await signOutOfApp({ via: 'host', navigate: vi.fn() });
      expect(leavingWhileSigningOut).toBe(true);
      // And it stays that way until the page is replaced.
      expect(isLeavingForSignIn()).toBe(true);
    });

    it('does not move on when the sign-out fails: the error goes back to the caller and the app is shown again', async () => {
      const navigate = vi.fn();
      signOut.mockRejectedValue(new Error('The server did not answer.'));
      await expect(signOutOfApp({ via: 'host', navigate })).rejects.toThrow('The server did not answer.');
      expect(navigate).not.toHaveBeenCalled();
      expect(isLeavingForSignIn()).toBe(false);
    });

    it('goes to the app’s address with no screen in it, and leaves no history entry', async () => {
      const replace = vi.fn();
      const original = window.location;
      Object.defineProperty(window, 'location', {
        configurable: true,
        value: { origin: 'https://atlas.example.test', pathname: '/', hash: '#/approvals/CR-000017', replace },
      });
      try {
        await signOutOfApp({ via: 'host' });
      } finally {
        Object.defineProperty(window, 'location', { configurable: true, value: original });
      }
      expect(replace).toHaveBeenCalledWith('https://atlas.example.test/');
    });
  });

  describe('in development (no Fabric gate: the signed-out screen is the way back in)', () => {
    it('only signs out: the signed-out screen shows, and the page stays where it is', async () => {
      const navigate = vi.fn();
      await signOutOfApp({ via: 'popup', navigate });
      expect(signOut).toHaveBeenCalledTimes(1);
      expect(navigate).not.toHaveBeenCalled();
      expect(isLeavingForSignIn()).toBe(false);
    });

    it('passes a failed sign-out back to the caller', async () => {
      signOut.mockRejectedValue(new Error('The server did not answer.'));
      await expect(signOutOfApp({ via: 'popup', navigate: vi.fn() })).rejects.toThrow('The server did not answer.');
    });
  });
});
