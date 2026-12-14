// Attachments. On the server they're uploaded to /api/t/<slug>/files (stored by sha256 on
// the backed-up disk, served sandboxed, gated by role). In the offline demo they live in IndexedDB.
import { useEffect, useState } from 'react';
import type { Attachment } from './types';
import { getSite } from './settings';

let slug: string | null = null;
/** Called at boot: the trip slug in server mode, null in the demo. */
export function setFileContext(s: string | null) {
  slug = s;
}

/** URL of an attachment on the server. `download` asks for a download (needs the download role). */
export function fileUrl(id: string, name?: string, download = false): string {
  const q = new URLSearchParams();
  if (name) q.set('name', name);
  if (download) q.set('download', '1');
  return `/api/t/${slug}/files/${id}${q.toString() ? `?${q}` : ''}`;
}

export const serverFiles = () => slug != null;

const DB = 'hermes-design';
const STORE = 'files';
/** Largest attachment: the site's setting (maxUploadMB). */
export const maxFileBytes = () => Number(getSite().maxUploadMB ?? 25) * 1024 * 1024;

/** What the file picker offers: the site's "Allowed files" setting. */
export function acceptFor(): string | undefined {
  switch (getSite().allowedFiles) {
    case 'images':
      return 'image/*';
    case 'imagesPdf':
      return 'image/*,application/pdf';
    case 'documents':
      return 'image/*,application/pdf,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.odt,.ods,.txt,.rtf,.csv';
  }
  return undefined;
}

let dbp: Promise<IDBDatabase> | null = null;
function db(): Promise<IDBDatabase> {
  dbp ??= new Promise((resolve, reject) => {
    const req = indexedDB.open(DB, 1);
    req.onupgradeneeded = () => req.result.createObjectStore(STORE);
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  return dbp;
}

async function tx<T>(mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T>): Promise<T> {
  const d = await db();
  return new Promise((resolve, reject) => {
    const req = fn(d.transaction(STORE, mode).objectStore(STORE));
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

export const getFile = async (id: string): Promise<Blob | undefined> => {
  if (slug) {
    const r = await fetch(fileUrl(id), { credentials: 'same-origin' });
    return r.ok ? r.blob() : undefined;
  }
  return tx<Blob | undefined>('readonly', (s) => s.get(id) as IDBRequest<Blob | undefined>);
};
export const putFile = (id: string, blob: Blob) => tx('readwrite', (s) => s.put(blob, id));
// On the server blobs are write-once and shared by sha256; unreferenced ones are cleaned up later.
export const deleteFile = (id: string) => (slug ? Promise.resolve(undefined) : tx('readwrite', (s) => s.delete(id)));

async function imageSize(blob: Blob): Promise<{ width: number; height: number } | null> {
  try {
    const bmp = await createImageBitmap(blob);
    const r = { width: bmp.width, height: bmp.height };
    bmp.close();
    return r;
  } catch {
    return null; // e.g. HEIC, which Chrome can't decode
  }
}

export interface AddResult {
  added: Attachment[];
  rejected: string[];
}

/** Store files and return their metadata. Rejects files over MAX_FILE_BYTES. */
export async function storeFiles(files: FileList | File[], by: string): Promise<AddResult> {
  const added: Attachment[] = [];
  const rejected: string[] = [];
  for (const f of Array.from(files)) {
    if (f.size > maxFileBytes()) {
      rejected.push(`${f.name} is over ${maxFileBytes() / 1024 / 1024} MB`);
      continue;
    }
    if (slug) {
      const form = new FormData();
      form.append('file', f, f.name);
      const r = await fetch(`/api/t/${slug}/files`, { method: 'POST', body: form, credentials: 'same-origin' });
      const body = await r.json().catch(() => ({}));
      if (r.ok) added.push(body as Attachment);
      else rejected.push(`${f.name}: ${body.error ?? r.statusText}`);
      continue;
    }
    const id = `f${Date.now().toString(36)}${Math.random().toString(36).slice(2, 7)}`;
    await putFile(id, f);
    const dims = f.type.startsWith('image/') ? await imageSize(f) : null;
    added.push({
      id, name: f.name, mime: f.type || 'application/octet-stream', size: f.size,
      ...(dims ?? {}), addedBy: by, addedAt: new Date().toISOString(),
    });
  }
  return { added, rejected };
}

const urls = new Map<string, string>();

/** Object URL for a stored file, cached for the session. */
export function useFileUrl(id: string | undefined): string | null {
  const server = slug && id ? fileUrl(id) : null;
  const [url, setUrl] = useState<string | null>(id ? urls.get(id) ?? null : null);
  useEffect(() => {
    if (server) return;
    if (!id || urls.has(id)) {
      setUrl(id ? urls.get(id) ?? null : null);
      return;
    }
    let live = true;
    getFile(id).then((b) => {
      if (!b || !live) return;
      const u = URL.createObjectURL(b);
      urls.set(id, u);
      setUrl(u);
    });
    return () => {
      live = false;
    };
  }, [id, server]);
  return server ?? url;
}

export async function openFile(id: string, name?: string) {
  if (slug) {
    window.open(fileUrl(id, name), '_blank', 'noopener');
    return;
  }
  let u = urls.get(id);
  if (!u) {
    const b = await getFile(id);
    if (!b) return;
    u = URL.createObjectURL(b);
    urls.set(id, u);
  }
  window.open(u, '_blank', 'noopener');
}

export function fmtBytes(n: number): string {
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${Math.round(n / 1024)} KB`;
  return `${(n / 1024 / 1024).toFixed(1)} MB`;
}
