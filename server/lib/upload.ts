// Resumable chunked upload to private Cloud Storage via a server-opened session. Retries per chunk, reports progress.
const CH = 4 * 1024 * 1024; // multiple of 256KB
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
export async function uploadOriginal(file: File, onProg?: (f: number) => void): Promise<string | null> {
  try {
    const r = await fetch('/api/up/start', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: file.name, size: file.size }) });
    if (!r.ok) return null; const { uri, obj } = await r.json() as { uri: string; obj: string };
    let off = 0; const total = file.size;
    while (off < total) {
      const end = Math.min(off + CH, total); let ok = false;
      for (let a = 0; a < 4 && !ok; a++) {
        try {
          const p = await fetch(uri, { method: 'PUT', headers: { 'content-range': `bytes ${off}-${end - 1}/${total}` }, body: file.slice(off, end) });
          if (p.status === 308 || p.status === 200 || p.status === 201) ok = true; else await sleep(600 * (a + 1));
        } catch { await sleep(600 * (a + 1)); }
      }
      if (!ok) return null; off = end; onProg?.(off / total);
    }
    return obj;
  } catch { return null; }
}
export async function fetchOriginal(obj: string, name: string): Promise<File | null> {
  try { const r = await fetch('/api/up/get?o=' + encodeURIComponent(obj)); if (!r.ok) return null; return new File([await r.blob()], name, { type: /\.png$/i.test(name) ? 'image/png' : /\.webp$/i.test(name) ? 'image/webp' : /\.hei[cf]$/i.test(name) ? 'image/heic' : 'image/jpeg' }); } catch { return null; }
}
export const deleteAllRemote = () => fetch('/api/up/all', { method: 'DELETE' }).catch(() => undefined);
