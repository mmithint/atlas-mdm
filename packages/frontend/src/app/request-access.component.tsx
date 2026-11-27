import { useCallback, useEffect, useState, type FormEvent } from 'react';

import { button, input } from '@/components/ui';
import { errorText, unwrapAct } from '@/lib/act-answer';
import { formatUtc } from '@/lib/format';
import { getRayfinClient } from '@/lib/rayfin-client';

export interface AccessRequestState {
  requestStatus: string | null;
  requestedAtUtc: string | null;
  decisionNote: string | null;
}

export interface RequestAccessApi {
  mine: () => Promise<AccessRequestState>;
  send: (email: string, name: string) => Promise<AccessRequestState>;
}

const serverApi: RequestAccessApi = {
  mine: async () => unwrapAct(await (await getRayfinClient()).functions.getMyAccessRequest.invoke()),
  send: async (reportedEmail, reportedName) => {
    const a = unwrapAct(await (await getRayfinClient()).functions.requestAccess.invoke({ reportedEmail, reportedName }));
    return { requestStatus: a.requestStatus, requestedAtUtc: a.requestedAtUtc, decisionNote: null };
  },
};

/**
 * ADM-01 registration, step 1 and 2 (D-78 option (ii)): a person who signed in but is not linked yet asks for access.
 * The server records the verified user id from the sign-in; the e-mail and name typed here are hints an admin checks
 * before confirming. One open request per person: sending again changes nothing.
 */
export function RequestAccess({ defaultEmail, api = serverApi }: { defaultEmail: string; api?: RequestAccessApi }) {
  const [mine, setMine] = useState<{ status: 'loading' | 'ready' | 'error'; value?: AccessRequestState; message?: string }>({ status: 'loading' });
  const [email, setEmail] = useState(defaultEmail);
  const [name, setName] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(() => {
    api.mine().then(
      (value) => setMine({ status: 'ready', value }),
      (e: unknown) => setMine({ status: 'error', message: errorText(e) })
    );
  }, [api]);
  useEffect(load, [load]);

  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      setMine({ status: 'ready', value: await api.send(email.trim(), name.trim()) });
    } catch (err) {
      setError(errorText(err));
    } finally {
      setBusy(false);
    }
  };

  const status = mine.value?.requestStatus ?? null;
  if (mine.status === 'loading') return <p className="mt-100">Checking whether you asked already…</p>;

  if (status === 'PENDING') {
    return (
      <p className="mt-100">
        Your request was sent on {formatUtc(mine.value?.requestedAtUtc ?? null)}. An administrator will confirm it; then press &quot;I was added: check again&quot;.
      </p>
    );
  }

  return (
    <form onSubmit={(e) => void submit(e)} className="mt-200 flex flex-wrap items-end gap-200">
      {status === 'REJECTED' ? (
        <p className="w-full">
          Your last request was not confirmed{mine.value?.decisionNote ? `: ${mine.value.decisionNote}` : ''}. Check the e-mail and send it again.
        </p>
      ) : null}
      {mine.status === 'error' ? <p className="w-full">Your earlier request could not be checked ({mine.message}). You can still send one.</p> : null}
      <label className="text-300">
        Your work e-mail
        <input className={`${input} mt-100 block`} type="email" required maxLength={256} value={email} onChange={(e) => setEmail(e.target.value)} />
      </label>
      <label className="text-300">
        Your name
        <input className={`${input} mt-100 block`} maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
      </label>
      <button type="submit" className={button.primary} disabled={busy || email.trim() === ''}>
        {busy ? 'Sending…' : 'Request access'}
      </button>
      {error ? (
        <p role="alert" className="w-full font-medium">
          {error}
        </p>
      ) : null}
    </form>
  );
}
