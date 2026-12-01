import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { afterEach, describe, expect, it, vi } from 'vitest';

describe('how the signed-out screen signs a person in again', () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    vi.resetModules();
  });

  it('goes through the host in the deployed build, and through the sign-in window in development', async () => {
    vi.stubEnv('PROD', true);
    vi.resetModules();
    expect((await import('./sign-in-route')).SIGN_IN_VIA).toBe('host');

    vi.stubEnv('PROD', false);
    vi.resetModules();
    expect((await import('./sign-in-route')).SIGN_IN_VIA).toBe('popup');
  });

  it('relies on Fabric signing visitors in first, so the hosting must stay protected', () => {
    // packages/frontend/src/components -> repository root. (`import.meta.url` is not a file URL under jsdom.)
    const yml = readFileSync(resolve(import.meta.dirname, '../../../../rayfin/rayfin.yml'), 'utf8');
    // If this fails, hosted assets are no longer behind Fabric's sign-in: set SIGN_IN_VIA to 'popup' for the deployed
    // build (see sign-in-route.ts) before changing the setting.
    expect(yml).toMatch(/^\s*assetAccess:\s*protected\b/m);
  });
});
