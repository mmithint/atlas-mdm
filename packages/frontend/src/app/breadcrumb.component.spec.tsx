import { render, screen, within } from '@testing-library/react';
import { describe, expect, it } from 'vitest';

import { Breadcrumb } from './breadcrumb.component';
import { breadcrumbOf } from './routes';

const crumbs = () => screen.getByRole('navigation', { name: 'Breadcrumb' });

describe('Breadcrumb', () => {
  it('links every step but the last, and marks the last as the current page', () => {
    render(<Breadcrumb trail={breadcrumbOf('request', { id: '7' })} />);
    const links = within(crumbs()).getAllByRole('link');
    expect(links.map((a) => [a.textContent, a.getAttribute('href')])).toEqual([
      ['Home', '#/'],
      ['Approvals', '#/approvals'],
    ]);
    const current = within(crumbs()).getByText('Request');
    expect(current).toHaveAttribute('aria-current', 'page');
    expect(current.closest('a')).toBeNull();
  });

  it('shows a lone, unlinked Home on the home page', () => {
    render(<Breadcrumb trail={breadcrumbOf('home')} />);
    expect(within(crumbs()).queryByRole('link')).toBeNull();
    expect(within(crumbs()).getByText('Home')).toHaveAttribute('aria-current', 'page');
  });

  it('links the way back to the rule from its editor', () => {
    render(<Breadcrumb trail={breadcrumbOf('rule-edit', { id: 'R-1' })} />);
    expect(within(crumbs()).getByRole('link', { name: 'Rule' })).toHaveAttribute('href', '#/rules/R-1');
    expect(within(crumbs()).getByText('Edit rule')).toHaveAttribute('aria-current', 'page');
  });

  it('shows a step it cannot link to as plain text', () => {
    render(<Breadcrumb trail={breadcrumbOf('rule-edit')} />);
    expect(within(crumbs()).queryByRole('link', { name: 'Rule' })).toBeNull();
    expect(within(crumbs()).getByText('Rule')).toBeInTheDocument();
  });
});
