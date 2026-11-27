import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

import { RequestAccess, type RequestAccessApi } from './request-access.component';

const api = (over: Partial<RequestAccessApi> = {}): RequestAccessApi => ({
  mine: vi.fn().mockResolvedValue({ requestStatus: null, requestedAtUtc: null, decisionNote: null }),
  send: vi.fn().mockResolvedValue({ requestStatus: 'PENDING', requestedAtUtc: '2026-11-27T10:00:00.000Z', decisionNote: null }),
  ...over,
});

describe('RequestAccess (ADM-01 registration)', () => {
  it('offers Request access with the session e-mail, sends it, then says it is waiting', async () => {
    const a = api();
    render(<RequestAccess defaultEmail="me@example.test" api={a} />);
    const email = await screen.findByLabelText('Your work e-mail');
    expect(email).toHaveValue('me@example.test');
    fireEvent.change(screen.getByLabelText('Your name'), { target: { value: ' Me ' } });
    fireEvent.click(screen.getByRole('button', { name: 'Request access' }));
    expect(await screen.findByText(/Your request was sent on/)).toBeInTheDocument();
    expect(a.send).toHaveBeenCalledWith('me@example.test', 'Me');
  });

  it('does not offer a second request while one is open', async () => {
    render(<RequestAccess defaultEmail="" api={api({ mine: vi.fn().mockResolvedValue({ requestStatus: 'PENDING', requestedAtUtc: '2026-11-27T10:00:00.000Z', decisionNote: null }) })} />);
    expect(await screen.findByText(/Your request was sent on/)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Request access' })).toBeNull();
  });

  it('says a rejected request was not confirmed, and lets the person send again', async () => {
    render(<RequestAccess defaultEmail="" api={api({ mine: vi.fn().mockResolvedValue({ requestStatus: 'REJECTED', requestedAtUtc: null, decisionNote: 'wrong e-mail' }) })} />);
    expect(await screen.findByText(/not confirmed: wrong e-mail/)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Request access' })).toBeInTheDocument();
  });

  it("shows the server's refusal", async () => {
    render(<RequestAccess defaultEmail="me@example.test" api={api({ send: vi.fn().mockRejectedValue(new Error('Your sign-in is already registered. Reload the app.')) })} />);
    fireEvent.click(await screen.findByRole('button', { name: 'Request access' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('already registered');
  });
});
