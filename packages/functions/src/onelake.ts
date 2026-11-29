/**
 * Photo files in the lakehouse Files area, through the OneLake file API (APP-7a; decisions D-09, D-110).
 *
 * The same path spike S4 proved (storage.ts): the function, running as the app identity, uses the platform's
 * `AudienceType.Storage` token against `https://onelake.dfs.fabric.microsoft.com/<workspace>/<lakehouse>/Files/...`.
 * The ADLS Gen2 calls are create (PUT ?resource=file), append (PATCH ?action=append), flush (PATCH ?action=flush),
 * read (GET) and delete (DELETE). The browser never gets this token or a storage URL: photos go in through
 * uploadPhoto and come back through getPhoto.
 *
 * Errors carry a plain message and the HTTP status; the token is never in a message or the log.
 */
import { ONELAKE_LAKEHOUSE_ITEM, ONELAKE_WORKSPACE } from './config.js';

const HOST = 'https://onelake.dfs.fabric.microsoft.com';
const MAX_DETAIL = 200;

export class OneLakeError extends Error {
  constructor(message: string, readonly httpStatus: number | null) {
    super(message);
  }
}

/** `Files/App/images/...` inside the lakehouse -> the full OneLake URL. */
export function oneLakeUrl(filePath: string): string {
  return `${HOST}/${encodeURI(`${ONELAKE_WORKSPACE}/${ONELAKE_LAKEHOUSE_ITEM}/${filePath}`)}`;
}

function hint(status: number): string {
  if (status === 401) return 'The storage token was refused (401).';
  if (status === 403) return 'Storage access was refused (403): the app identity needs Contributor on the workspace (RB-12 item 4).';
  if (status === 404) return 'The file or the lakehouse was not found (404).';
  return `The storage service answered ${status}.`;
}

async function call(token: string, url: string, method: string, expected: readonly number[], body?: Uint8Array, contentType?: string): Promise<Response> {
  const res = await fetch(url, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      ...(body ? { 'Content-Type': contentType ?? 'application/octet-stream' } : {}),
    },
    ...(body ? { body } : {}),
  });
  if (expected.includes(res.status)) return res;
  const detail = (await res.text().catch(() => '')).slice(0, MAX_DETAIL).split(token).join('[token]');
  throw new OneLakeError(`${hint(res.status)}${detail ? ` ${detail}` : ''}`, res.status);
}

/** Writes a new file (create, append, flush). Fails if the token is missing or a step answers otherwise. */
export async function oneLakeWrite(getToken: () => string, filePath: string, bytes: Uint8Array, contentType: string): Promise<void> {
  const token = getToken();
  if (!token) throw new OneLakeError('No storage token was given to the function.', null);
  const url = oneLakeUrl(filePath);
  await call(token, `${url}?resource=file`, 'PUT', [201]);
  await call(token, `${url}?action=append&position=0`, 'PATCH', [202], bytes, contentType);
  await call(token, `${url}?action=flush&position=${bytes.length}`, 'PATCH', [200]);
}

/** Reads a whole file. */
export async function oneLakeRead(getToken: () => string, filePath: string): Promise<Uint8Array> {
  const token = getToken();
  if (!token) throw new OneLakeError('No storage token was given to the function.', null);
  const res = await call(token, oneLakeUrl(filePath), 'GET', [200]);
  return new Uint8Array(await res.arrayBuffer());
}

/** Deletes a file; best effort (used to clean up after a refused registration). Never throws. */
export async function oneLakeDelete(getToken: () => string, filePath: string): Promise<boolean> {
  try {
    const token = getToken();
    if (!token) return false;
    await call(token, oneLakeUrl(filePath), 'DELETE', [200, 202, 404]);
    return true;
  } catch {
    return false;
  }
}
