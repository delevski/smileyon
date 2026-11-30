import { Photo } from './types';

export const DEMO_LABELS = ['יום הולדת','גן שעשועים','חוף הים','משפחה','ארוחת ערב','טיול','חיבוק','פארק','גלידה','בריכה','סבתא','אופניים','קניון','גן חיות','חג','ליל שישי','בוקר','פורטרט','יום הולדת (כפולה)','חוף הים (כפולה)'];
const DEMO_STATS = {
  sharp: [95,40,88,92,55,90,85,30,93,80,97,60,86,91,78,89,45,96,93,86],
  faces: [3,1,2,4,2,1,2,0,2,3,2,1,2,3,4,3,1,1,3,2],
  smile: [90,50,70,95,60,80,98,0,85,75,92,40,70,88,90,85,30,97,88,70],
};
export function demoPhotos(): Photo[] {
  return DEMO_LABELS.map((label, i) => {
    const base = i >= 18 ? i - 18 === 0 ? 0 : 2 : i; // duplicates of #1 and #3
    const p: Photo = { id: 'demo' + (i + 1), name: label, thumb: '', w: 3000, h: 2000, dateMs: Date.UTC(2026, Math.floor(base / 4), 3 + base * 2),
      demo: true, sharp: DEMO_STATS.sharp[i], expo: 70 + (i % 5) * 5, hash: i >= 18 ? 'dup' + base : 'u' + i, lowRes: i === 7 };
    p.faces = DEMO_STATS.faces[i]; p.smile = DEMO_STATS.smile[i];
    p.thumb = renderDemo(i, p);
    return p;
  });
}
// Fictional illustrated "photo": always labelled, never a real person.
export function renderDemo(i: number, p: Photo, size = 256): string {
  const hue = ((i >= 18 ? (i - 18 === 0 ? 0 : 2) : i) * 37) % 360;
  const c = document.createElement('canvas'); c.width = size; c.height = size; const g = c.getContext('2d')!; const k = size / 192;
  const gr = g.createLinearGradient(0, 0, size, size); gr.addColorStop(0, `hsl(${hue} 70% 74%)`); gr.addColorStop(1, `hsl(${(hue + 50) % 360} 70% 55%)`);
  g.fillStyle = gr; g.fillRect(0, 0, size, size);
  g.fillStyle = 'rgba(255,255,255,.55)'; g.beginPath(); g.arc(150 * k, 40 * k, 22 * k, 0, 7); g.fill();
  g.fillStyle = 'rgba(40,140,70,.95)'; g.beginPath(); g.ellipse(96 * k, 205 * k, 160 * k, 70 * k, 0, 0, 7); g.fill();
  const n = Math.min(p.faces ?? 0, 4);
  for (let f = 0; f < n; f++) {
    const cx = (96 + (f - (n - 1) / 2) * 44) * k, cy = 100 * k;
    g.fillStyle = ['#fad2aa', '#e8b88a', '#f6c8a0', '#d9a577'][f]; g.strokeStyle = '#222'; g.lineWidth = 2 * k; g.beginPath(); g.arc(cx, cy, 18 * k, 0, 7); g.fill(); g.stroke();
    g.fillStyle = '#222'; g.fillRect(cx - 8 * k, cy - 6 * k, 4 * k, 4 * k); g.fillRect(cx + 4 * k, cy - 6 * k, 4 * k, 4 * k);
    g.beginPath(); if ((p.smile ?? 0) > 50) g.arc(cx, cy + 2 * k, 9 * k, 0.2, Math.PI - 0.2); else { g.moveTo(cx - 7 * k, cy + 9 * k); g.lineTo(cx + 7 * k, cy + 9 * k); }
    g.strokeStyle = '#a00'; g.stroke(); g.fillStyle = ['#c33', '#36c', '#3a6', '#c93'][f]; g.fillRect(cx - 14 * k, cy + 20 * k, 28 * k, 44 * k);
  }
  const o = document.createElement('canvas'); o.width = size; o.height = size; const x = o.getContext('2d')!;
  x.filter = `blur(${Math.max(0, (90 - p.sharp) / 8) * k}px)`; x.drawImage(c, 0, 0);
  x.filter = 'none'; x.fillStyle = 'rgba(0,0,0,.45)'; x.fillRect(0, size - 22 * k, size, 22 * k); x.fillStyle = '#fff'; x.font = `${12 * k}px sans-serif`; x.textAlign = 'center';
  x.fillText('דמו · ' + DEMO_LABELS[i], size / 2, size - 7 * k);
  return o.toDataURL('image/jpeg', 0.8);
}

function exifDate(buf: ArrayBuffer): number | 0 {
  try {
    const v = new DataView(buf); if (v.getUint16(0) !== 0xffd8) return 0; let off = 2;
    while (off < Math.min(v.byteLength - 4, 70000)) {
      const m = v.getUint16(off); const len = v.getUint16(off + 2);
      if (m === 0xffe1 && v.getUint32(off + 4) === 0x45786966) {
        const t = off + 10, le = v.getUint16(t) === 0x4949; const u16 = (o: number) => v.getUint16(t + o, le), u32 = (o: number) => v.getUint32(t + o, le);
        const rd = (ifd: number): number => { const n = u16(ifd); for (let i = 0; i < n; i++) { const e = ifd + 2 + i * 12, tag = u16(e);
          if (tag === 0x9003 || tag === 0x0132) { const p = u32(e + 8); let s = ''; for (let j = 0; j < 19; j++) s += String.fromCharCode(v.getUint8(t + p + j)); const m2 = s.match(/(\d+):(\d+):(\d+) (\d+):(\d+):(\d+)/); if (m2) return Date.UTC(+m2[1], +m2[2] - 1, +m2[3], +m2[4], +m2[5], +m2[6]); }
          if (tag === 0x8769) { const r = rd(u32(e + 8)); if (r) return r; } } return 0; };
        return rd(u32(4));
      }
      off += 2 + len;
    }
  } catch { /* ignore */ }
  return 0;
}

export const BIG = new Map<string, string>();
export async function analyzeFile(file0: File, keepId?: string): Promise<Photo> {
  let file = file0;
  if (/heic|heif/i.test(file0.type) || /\.(heic|heif)$/i.test(file0.name)) { // HEIC/HEIF: decode in-browser with a lazy-loaded library
    try { await createImageBitmap(file0).then((b) => b.close()); } catch { const mod = await import('heic2any'); const out = await mod.default({ blob: file0, toType: 'image/jpeg', quality: 0.92 }); const bl = Array.isArray(out) ? out[0] : out; file = new File([bl], file0.name.replace(/\.(heic|heif)$/i, '.jpg'), { type: 'image/jpeg', lastModified: file0.lastModified }); }
  }
  const buf = await file.arrayBuffer(); const dateMs = exifDate(buf) || file.lastModified || Date.now();
  const bmp = await createImageBitmap(file, { imageOrientation: 'from-image' } as ImageBitmapOptions); // applies EXIF orientation fix
  const w = bmp.width, h = bmp.height;
  const draw = (max: number) => { const s = Math.min(1, max / Math.max(w, h)); const c = document.createElement('canvas'); c.width = Math.round(w * s); c.height = Math.round(h * s); c.getContext('2d')!.drawImage(bmp, 0, 0, c.width, c.height); return c; };
  const thumbC = draw(256), t = thumbC.toDataURL('image/jpeg', 0.75); // re-encoding strips EXIF incl. GPS
  const an = draw(160), ag = an.getContext('2d')!, d = ag.getImageData(0, 0, an.width, an.height).data;
  const gray = new Float32Array(an.width * an.height); let sum = 0;
  for (let i = 0; i < gray.length; i++) { gray[i] = 0.299 * d[i * 4] + 0.587 * d[i * 4 + 1] + 0.114 * d[i * 4 + 2]; sum += gray[i]; }
  const mean = sum / gray.length; let lv = 0, cnt = 0, hi = 0, lo = 0;
  for (let y = 1; y < an.height - 1; y++) for (let x = 1; x < an.width - 1; x++) { const i = y * an.width + x; const l = 4 * gray[i] - gray[i - 1] - gray[i + 1] - gray[i - an.width] - gray[i + an.width]; lv += l * l; cnt++; }
  for (const gv of gray) { if (gv > 245) hi++; if (gv < 10) lo++; }
  const sharp = Math.max(0, Math.min(100, Math.round(Math.log10(1 + lv / cnt) * 28)));
  const clip = (hi + lo) / gray.length; const expo = Math.max(0, Math.min(100, Math.round(100 - Math.abs(mean - 120) * 0.9 - clip * 150)));
  // dHash 9x8
  const hc = document.createElement('canvas'); hc.width = 9; hc.height = 8; const hg = hc.getContext('2d')!; hg.drawImage(bmp, 0, 0, 9, 8); const hd = hg.getImageData(0, 0, 9, 8).data; let bits = '';
  for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x++) { const a = hd[(y * 9 + x) * 4], b = hd[(y * 9 + x + 1) * 4]; bits += a > b ? '1' : '0'; }
  const id = keepId || 'u' + Math.random().toString(36).slice(2, 9); BIG.set(id, draw(1800).toDataURL('image/jpeg', 0.88));
  bmp.close();
  return { id, name: file.name, thumb: t, w, h, dateMs, demo: false, sharp, expo, hash: bits };
}
export const hamming = (a: string, b: string) => { if (a.length !== b.length) return a === b ? 0 : 99; let n = 0; for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) n++; return n; };
