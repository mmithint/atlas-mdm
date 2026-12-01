import { render, screen, within } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

// Every menu screen is built today, so a not-built one is simulated: Rules counts as "not built" here.
vi.mock('./routes', async (importOriginal) => {
  const actual = await importOriginal<typeof import('./routes')>();
  return { ...actual, isBuilt: (route: { id: string }) => route.id !== 'rules' };
});

import { Nav } from './nav.component';

const menu = () => screen.getByRole('navigation', { name: 'Main' });

describe('Nav', () => {
  it('dims a screen that is not built yet, with a "soon" mark and a tooltip', () => {
    render(<Nav current="home" canManageAdmin={false} />);
    const rules = within(menu()).getByRole('link', { name: /Rules/ });
    expect(rules).toHaveAttribute('title', 'Coming later');
    expect(rules).toHaveTextContent('soon');
    expect(within(menu()).getByRole('link', { name: /Home/ })).not.toHaveAttribute('title');
  });

  it('names a not-built screen in the folded strip tooltip', () => {
    render(<Nav current="home" canManageAdmin={false} collapsed />);
    expect(within(menu()).getByRole('link', { name: /Rules/ })).toHaveAttribute('title', 'Rules · coming later');
    expect(within(menu()).getByRole('link', { name: /Home/ })).toHaveAttribute('title', 'Home');
  });
});
