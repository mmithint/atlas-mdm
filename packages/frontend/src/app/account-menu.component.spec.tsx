import { fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

import { AccountMenu } from './account-menu.component';

const LONG_ROLES = 'GeneralViewer, Operations-IOC, Operations-Midland, Reliability-Engineering, Maintenance-Planning';

function renderMenu(over: Partial<Parameters<typeof AccountMenu>[0]> = {}) {
  const onSignOut = vi.fn<() => Promise<void>>().mockResolvedValue(undefined);
  render(
    <div>
      <p>outside</p>
      <AccountMenu name="Tester One" roleLine="Admin" initials="TO" collapsed={false} onSignOut={onSignOut} {...over} />
    </div>
  );
  return { onSignOut };
}

const trigger = () => screen.getByRole('button', { name: /^Account:/ });

describe('Account menu', () => {
  it('shows the avatar with the name and the roles', () => {
    renderMenu();
    expect(screen.getByLabelText('Signed in as')).toHaveTextContent('Tester One');
    expect(screen.getByLabelText('Your roles')).toHaveTextContent('Admin');
    expect(trigger()).toHaveTextContent('TO');
    expect(screen.queryByRole('menu')).toBeNull();
  });

  it('cuts a name or role list that does not fit with an ellipsis, and keeps the full text as the tooltip', () => {
    renderMenu({ roleLine: LONG_ROLES, name: 'A Person With A Very Long Display Name Indeed' });
    expect(screen.getByLabelText('Your roles')).toHaveClass('truncate');
    expect(screen.getByLabelText('Signed in as')).toHaveClass('truncate');
    expect(trigger()).toHaveAttribute('title', `A Person With A Very Long Display Name Indeed · ${LONG_ROLES}`);
  });

  it('shows a person icon, not letters, when there are no initials', () => {
    renderMenu({ initials: null, name: 'someone@example.test' });
    expect(trigger()).not.toHaveTextContent(/[A-Z]{2}/);
    expect(trigger().querySelector('svg')).not.toBeNull();
  });

  it('is only the avatar when the menu is folded, and the tooltip still says who it is', () => {
    renderMenu({ collapsed: true });
    expect(screen.queryByLabelText('Signed in as')).toBeNull();
    expect(screen.queryByLabelText('Your roles')).toBeNull();
    expect(trigger()).toHaveAttribute('title', 'Tester One · Admin');
  });

  it('opens a menu with Logout as its only action, writing the roles out in full', () => {
    renderMenu({ roleLine: LONG_ROLES });
    fireEvent.click(trigger());
    expect(trigger()).toHaveAttribute('aria-expanded', 'true');
    const menu = screen.getByRole('menu', { name: 'Account' });
    expect(within(menu).getAllByRole('menuitem')).toHaveLength(1);
    expect(within(menu).getByRole('menuitem', { name: 'Logout' })).toHaveFocus();
    expect(within(menu).getByText(LONG_ROLES)).not.toHaveClass('truncate');
  });

  it('closes with Escape (focus goes back to the person), with a click outside, and by clicking the person again', () => {
    renderMenu();
    fireEvent.click(trigger());
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(screen.queryByRole('menu')).toBeNull();
    expect(trigger()).toHaveFocus();

    fireEvent.click(trigger());
    fireEvent.mouseDown(screen.getByText('outside'));
    expect(screen.queryByRole('menu')).toBeNull();

    fireEvent.click(trigger());
    fireEvent.mouseDown(screen.getByRole('menu')); // inside: stays open
    expect(screen.getByRole('menu')).toBeInTheDocument();
    fireEvent.click(trigger());
    expect(screen.queryByRole('menu')).toBeNull();
  });

  it('signs out when Logout is chosen', async () => {
    const { onSignOut } = renderMenu();
    fireEvent.click(trigger());
    fireEvent.click(screen.getByRole('menuitem', { name: 'Logout' }));
    await waitFor(() => expect(onSignOut).toHaveBeenCalledTimes(1));
  });

  it('says so when the sign-out fails, and lets the person try again', async () => {
    const onSignOut = vi
      .fn<() => Promise<void>>()
      .mockRejectedValueOnce(new Error('network down'))
      .mockResolvedValueOnce(undefined);
    renderMenu({ onSignOut });
    fireEvent.click(trigger());
    fireEvent.click(screen.getByRole('menuitem', { name: 'Logout' }));

    expect(await screen.findByRole('alert')).toHaveTextContent('You could not be logged out: network down');
    expect(screen.getByRole('menuitem', { name: 'Logout' })).toBeEnabled();

    fireEvent.click(screen.getByRole('menuitem', { name: 'Logout' }));
    await waitFor(() => expect(onSignOut).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull());
  });

  it('cannot be chosen twice while the sign-out is running', async () => {
    let finish: () => void = () => undefined;
    const onSignOut = vi.fn<() => Promise<void>>().mockReturnValue(new Promise<void>((resolve) => (finish = resolve)));
    renderMenu({ onSignOut });
    fireEvent.click(trigger());
    fireEvent.click(screen.getByRole('menuitem', { name: 'Logout' }));

    const busy = await screen.findByRole('menuitem', { name: 'Logging out…' });
    expect(busy).toBeDisabled();
    fireEvent.click(busy);
    expect(onSignOut).toHaveBeenCalledTimes(1);
    finish();
    await waitFor(() => expect(screen.getByRole('menuitem', { name: 'Logout' })).toBeEnabled());
  });
});
