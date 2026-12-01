import { render, screen } from '@testing-library/react';
import { describe, expect, it } from 'vitest';

import { Placeholder } from './placeholder.component';
import type { RouteDef } from './routes';

// No route shows the placeholder today (every screen is built), but it stays for any later screen.
const UNBUILT: RouteDef = {
  id: 'home',
  screen: 'S-99',
  title: 'Some later screen',
  summary: 'What the later screen is for.',
  pattern: '/later',
  inMenu: true,
  needsAdmin: false,
  builtIn: 'APP-99',
};

describe('Placeholder', () => {
  it('says in plain words, without a phase code, that the screen is not built yet (D-76)', () => {
    render(<Placeholder route={UNBUILT} />);
    expect(screen.getByRole('heading', { level: 1, name: 'Some later screen' })).toBeInTheDocument();
    expect(screen.getByText('What the later screen is for.')).toBeInTheDocument();
    expect(screen.getByText('This screen is not built yet. It is coming later.')).toBeInTheDocument();
    expect(screen.queryByText(/APP-\d/)).toBeNull();
  });
});
