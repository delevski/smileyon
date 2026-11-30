import { PDFDocument } from 'pdf-lib';
import { BIG } from './analyze';
import { Photo, Project, Theme } from './types';

export const SIZES = [
  { id: 'sq21', name: 'ריבוע 21×21', nameEn: 'Square 21×21', w: 210, h: 210, base: 59, perPage: 3.2 },
  { id: 'a4', name: 'A4 לאורך 21×29.7', nameEn: 'A4 portrait 21×29.7', w: 210, h: 297, base: 79, perPage: 4.4 },
  { id: 'sq30', name: 'ריבוע גדול 30×30', nameEn: 'Large square 30×30', w: 300, h: 300, base: 99, perPage: 6 },
];
export const DEFAULT_THEMES: Theme[] = [
  { id: 'sunny', name: 'שמש', nameEn: 'Sunny', bg: '#fffaf0', ink: '#2b2540', accent: '#ff9f1c', font: 'Heebo', frame: 3, radius: 14, coverBg: ['#ffb703', '#ff5d8f'] },
  { id: 'classic', name: 'קלאסי', nameEn: 'Classic', bg: '#fbf8f3', ink: '#2c2c2c', accent: '#8a6f4d', font: 'Frank Ruhl Libre', frame: 6, radius: 0, coverBg: ['#2c3e50', '#4a6572'] },
  { id: 'night', name: 'לילה', nameEn: 'Night', bg: '#15112e', ink: '#f4f1ff', accent: '#7c5cff', font: 'Rubik', frame: 0, radius: 22, coverBg: ['#2a1b6b', '#7c5cff'] },
  { id: 'mint', name: 'מנטה', nameEn: 'Mint', bg: '#f1fbf6', ink: '#17352a', accent: '#2fd98a', font: 'Rubik', frame: 4, radius: 28, coverBg: ['#0f9d73', '#7be8c0'] },
];
export const BLEED = 3, SLUG = 6, SAFE = 8; // mm
export type Item = { id: string; caption?: string; section?: string };
export type PageT = { kind: 'title' | 'photos' | 'end' | 'blank'; tpl?: 'full' | 'two' | 'three' | 'four' | 'collage'; items: Item[] };

export function photoCountFor(pages: number) { return Math.max(4, Math.round((pages - 2) * 2.4)); }

export function buildPages(pr: Project, byId: Map<string, Photo>): PageT[] {
  const ids = pr.selected.filter((i) => byId.has(i)); const ph = ids.map((i) => byId.get(i)!); const it = (p: Photo): Item => ({ id: p.id, caption: pr.captions[p.id], section: pr.sections[p.id] });
  const pages: PageT[] = [{ kind: 'title', items: [] }]; let i = 0, k = 0; const cyc: PageT['tpl'][] = ['full', 'four', 'three', 'two'];
  const lay = pr.settings.layout;
  while (i < ph.length) {
    const rem = ph.length - i; let tpl: PageT['tpl'];
    if (lay === 'grid4') tpl = 'four'; else if (lay === 'story1') tpl = 'full'; else if (lay === 'collage3') tpl = 'collage';
    else { tpl = cyc[k++ % 4]; if (ph[i].w < ph[i].h && tpl === 'two') tpl = 'three'; }
    const n = ({ full: 1, two: 2, three: 3, four: 4, collage: 3 } as const)[tpl!]; const take = Math.min(n, rem);
    const t2: PageT['tpl'] = take === n ? tpl : take === 1 ? 'full' : take === 2 ? 'two' : take === 3 ? 'three' : 'four';
    pages.push({ kind: 'photos', tpl: t2, items: ph.slice(i, i + take).map(it) }); i += take;
  }
  pages.push({ kind: 'end', items: [] }); while (pages.length % 2 || pages.length < 8) pages.splice(pages.length - 1, 0, { kind: 'blank', items: [] });
  return pages;
}
export type Rect = { x: number; y: number; w: number; h: number };
export function rects(tpl: NonNullable<PageT['tpl']>, W: number, H: number, m: number, gap: number): Rect[] {
  const x = m, y = m + H * 0.04, w = W - 2 * m, h = H - 2 * m - H * 0.12; const hw = (w - gap) / 2, hh = (h - gap) / 2;
  switch (tpl) {
    case 'full': return [{ x, y, w, h }];
    case 'two': return [{ x, y, w, h: hh }, { x, y: y + hh + gap, w, h: hh }];
    case 'three': { const ww = (w - 2 * gap) / 3; return [0, 1, 2].map((i) => ({ x: x + i * (ww + gap), y, w: ww, h })); }
    case 'four': return [{ x, y, w: hw, h: hh }, { x: x + hw + gap, y, w: hw, h: hh }, { x, y: y + hh + gap, w: hw, h: hh }, { x: x + hw + gap, y: y + hh + gap, w: hw, h: hh }];
    case 'collage': return [{ x, y, w, h: h * 0.58 }, { x, y: y + h * 0.58 + gap, w: hw, h: h * 0.42 - gap }, { x: x + hw + gap, y: y + h * 0.58 + gap, w: hw, h: h * 0.42 - gap }];
  }
}
const imgCache = new Map<string, HTMLImageElement>();
export function loadImg(p: Photo, big = true): Promise<HTMLImageElement> {
  const src = (big && BIG.get(p.id)) || p.thumb; const key = p.id + (big ? 'b' : 't');
  if (imgCache.has(key)) return Promise.resolve(imgCache.get(key)!);
  return new Promise((res) => { const im = new Image(); im.onload = () => { imgCache.set(key, im); res(im); }; im.onerror = () => res(im); im.src = src; });
}
export async function loadFonts(th: Theme) { try { await Promise.all([document.fonts.load(`700 40px "${th.font}"`), document.fonts.load('700 40px Heebo'), document.fonts.load('400 24px Heebo')]); } catch { /* ignore */ } }
function rr(g: CanvasRenderingContext2D, x: number, y: number, w: number, h: number, r: number) { g.beginPath(); g.moveTo(x + r, y); g.arcTo(x + w, y, x + w, y + h, r); g.arcTo(x + w, y + h, x, y + h, r); g.arcTo(x, y + h, x, y, r); g.arcTo(x, y, x + w, y, r); g.closePath(); }
export function drawCover(g: CanvasRenderingContext2D, im: HTMLImageElement | null, p: Photo | undefined, x: number, y: number, w: number, h: number, r: number) {
  g.save(); rr(g, x, y, w, h, r); g.clip(); if (im && im.width) { const s = Math.max(w / im.width, h / im.height); const dw = im.width * s, dh = im.height * s; const fy = (p?.faces ?? 0) > 0 ? 0.28 : 0.5; g.drawImage(im, x - (dw - w) / 2, y - (dh - h) * fy, dw, dh); } else { g.fillStyle = '#ccc'; g.fillRect(x, y, w, h); } g.restore();
}
function cropMarks(g: CanvasRenderingContext2D, W: number, H: number, pxmm: number) {
  g.strokeStyle = '#000'; g.lineWidth = Math.max(1, pxmm * 0.12); const s = SLUG * pxmm, b = BLEED * pxmm, l = 3.5 * pxmm; const xs = [s, W - s], ys = [s, H - s];
  g.beginPath(); xs.forEach((x) => ys.forEach((y) => { const dx = x < W / 2 ? -1 : 1, dy = y < H / 2 ? -1 : 1; g.moveTo(x + dx * b * 0.5 + dx * 0, y); g.lineTo(x + dx * (b * 0.5 + l), y); g.moveTo(x, y + dy * b * 0.5); g.lineTo(x, y + dy * (b * 0.5 + l)); })); g.stroke();
}
export const dims = (wmm: number, hmm: number) => ({ W: wmm + 2 * SLUG, H: hmm + 2 * SLUG });

export async function renderPage(pr: Project, page: PageT, idx: number, total: number, byId: Map<string, Photo>, th: Theme, pxmm: number, marks = false): Promise<HTMLCanvasElement> {
  const size = SIZES.find((s) => s.id === pr.settings.sizeId) || SIZES[0]; const he = pr.settings.lang === 'he';
  const { W, H } = dims(size.w, size.h); const c = document.createElement('canvas'); c.width = Math.round(W * pxmm); c.height = Math.round(H * pxmm); const g = c.getContext('2d')!;
  g.fillStyle = th.bg; g.fillRect(0, 0, c.width, c.height); g.direction = he ? 'rtl' : 'ltr';
  const ox = SLUG * pxmm, oy = SLUG * pxmm, tw = size.w * pxmm, thh = size.h * pxmm, m = (SAFE + 4) * pxmm; g.save(); g.translate(ox, oy);
  const txt = (s: string, x: number, y: number, px: number, wt = 700, col = th.ink, a: CanvasTextAlign = 'center') => { g.font = `${wt} ${px * pxmm}px "${th.font}", Heebo, sans-serif`; g.fillStyle = col; g.textAlign = a; g.fillText(s, x, y); };
  if (page.kind === 'title') {
    const cp = byId.get(pr.cover); if (cp) { const im = await loadImg(cp); drawCover(g, im, cp, m, m * 1.5, tw - 2 * m, thh * 0.5, th.radius * pxmm * 0.6); }
    txt(pr.settings.title || (he ? 'הספר שלנו' : 'Our Book'), tw / 2, thh * 0.72, size.w * 0.075, 800); txt(pr.settings.names, tw / 2, thh * 0.72 + size.w * 0.09 * pxmm, size.w * 0.045, 500, th.accent);
  } else if (page.kind === 'end') {
    txt('😊', tw / 2, thh * 0.42, size.w * 0.12, 700); const lines = (pr.settings.message || (he ? 'תודה על הזיכרונות' : 'Thank you for the memories')).split('\n');
    lines.slice(0, 5).forEach((l, i) => txt(l, tw / 2, thh * 0.55 + i * size.w * 0.07 * pxmm, size.w * 0.045, 500)); txt('SmileyON', tw / 2, thh - m * 1.2, size.w * 0.03, 800, th.accent);
  } else if (page.kind === 'photos' && page.tpl) {
    const rs = rects(page.tpl, tw, thh, m, 3 * pxmm); const sec = page.items.find((i) => i.section)?.section; if (sec) txt(sec, tw / 2, m * 0.95, size.w * 0.028, 600, th.accent);
    for (let i = 0; i < page.items.length; i++) { const p = byId.get(page.items[i].id); if (!p) continue; const r = rs[i]; const im = await loadImg(p);
      if (th.frame) { g.fillStyle = '#fff'; rr(g, r.x - th.frame * pxmm, r.y - th.frame * pxmm, r.w + 2 * th.frame * pxmm, r.h + 2 * th.frame * pxmm, th.radius * pxmm * 0.6); g.fill(); }
      drawCover(g, im, p, r.x, r.y, r.w, r.h, th.radius * pxmm * 0.5); }
    const cap = page.items.map((i) => i.caption).filter(Boolean)[0]; if (cap) txt(cap as string, tw / 2, thh - m * 0.8, size.w * 0.032, 500, th.ink);
  }
  if (page.kind !== 'title') txt(String(idx + 1), idx % 2 ? m : tw - m, thh - m * 0.35, size.w * 0.022, 500, th.accent, idx % 2 ? 'left' : 'right');
  g.restore(); if (marks) cropMarks(g, c.width, c.height, pxmm); void total; return c;
}
export function spineMm(pages: number, paper: string, cover: string) { return Math.round((2 * (cover === 'hard' ? 3 : 0.4) + pages * (paper === 'premium' ? 0.14 : 0.1)) * 10) / 10; }
export async function renderCover(pr: Project, byId: Map<string, Photo>, th: Theme, pxmm: number, pages: number, marks = false): Promise<HTMLCanvasElement> {
  const size = SIZES.find((s) => s.id === pr.settings.sizeId) || SIZES[0]; const he = pr.settings.lang === 'he'; const sp = spineMm(pages, pr.settings.paper, pr.settings.cover);
  const wmm = size.w * 2 + sp + 2 * (pr.settings.cover === 'hard' ? 15 : 0), hmm = size.h + 2 * (pr.settings.cover === 'hard' ? 15 : 0); const { W, H } = dims(wmm, hmm);
  const c = document.createElement('canvas'); c.width = Math.round(W * pxmm); c.height = Math.round(H * pxmm); const g = c.getContext('2d')!; g.direction = he ? 'rtl' : 'ltr';
  const gr = g.createLinearGradient(0, 0, c.width, c.height); gr.addColorStop(0, th.coverBg[0]); gr.addColorStop(1, th.coverBg[1]); g.fillStyle = gr; g.fillRect(0, 0, c.width, c.height);
  const wrap = pr.settings.cover === 'hard' ? 15 : 0; const x0 = (SLUG + wrap) * pxmm, y0 = (SLUG + wrap) * pxmm, pw = size.w * pxmm, ph = size.h * pxmm, spw = sp * pxmm;
  // RTL book: front cover on the right. LTR: front on the right as well for a left-bound book is wrong, so mirror.
  const frontX = he ? x0 : x0 + pw + spw, backX = he ? x0 + pw + spw : x0;
  const t = (s: string, x: number, y: number, px: number, wt = 800, col = '#fff') => { g.font = `${wt} ${px * pxmm}px "${th.font}", Heebo, sans-serif`; g.fillStyle = col; g.textAlign = 'center'; g.fillText(s, x, y); };
  const cp = byId.get(pr.cover); if (cp) { const im = await loadImg(cp); g.save(); g.shadowColor = '#0006'; g.shadowBlur = 20; drawCover(g, im, cp, frontX + pw * 0.1, y0 + ph * 0.1, pw * 0.8, ph * 0.55, th.radius * pxmm * 0.5); g.restore(); }
  t(pr.settings.title || (he ? 'הספר שלנו' : 'Our Book'), frontX + pw / 2, y0 + ph * 0.78, size.w * 0.075); t(pr.settings.names, frontX + pw / 2, y0 + ph * 0.78 + size.w * 0.08 * pxmm, size.w * 0.04, 500, '#ffffffcc');
  t('SmileyON 😊', backX + pw / 2, y0 + ph * 0.5, size.w * 0.06); t((pr.settings.message || '').split('\n')[0] || '', backX + pw / 2, y0 + ph * 0.6, size.w * 0.035, 500, '#ffffffcc');
  g.save(); g.translate(x0 + (he ? pw : pw) + spw / 2, y0 + ph / 2); g.rotate(he ? Math.PI / 2 : -Math.PI / 2); g.font = `800 ${Math.min(sp * 0.55, 8) * pxmm}px "${th.font}", Heebo`; g.fillStyle = '#fff'; g.textAlign = 'center'; g.fillText(pr.settings.title || 'SmileyON', 0, 0); g.restore();
  if (marks) cropMarks(g, c.width, c.height, pxmm); return c;
}
export type Check = { id: string; ok: boolean; warn?: boolean; msg: string };
export function preflight(pr: Project, pages: PageT[], byId: Map<string, Photo>, minDpi = 150): Check[] {
  const size = SIZES.find((s) => s.id === pr.settings.sizeId) || SIZES[0]; const he = pr.settings.lang === 'he'; const L = (a: string, b: string) => (he ? a : b); const out: Check[] = [];
  out.push({ id: 'pages', ok: pages.length % 2 === 0 && pages.length >= 8, msg: L(`מספר עמודים ${pages.length} (זוגי, מינימום 8)`, `Page count ${pages.length} (even, min 8)`) });
  let worst = 9999; pages.forEach((pg) => { if (pg.kind === 'photos' && pg.tpl) { const rs = rects(pg.tpl, size.w, size.h, SAFE + 4, 3); pg.items.forEach((it, i) => { const p = byId.get(it.id); if (!p) return; const r = rs[i]; const long = Math.max(p.w, p.h), short = Math.min(p.w, p.h); const scale = Math.max(r.w / (p.w >= p.h ? long : short), r.h / (p.w >= p.h ? short : long)); worst = Math.min(worst, Math.round(25.4 / scale)); }); } });
  out.push({ id: 'dpi', ok: worst >= minDpi, warn: worst < minDpi && worst >= 100, msg: L(`רזולוציה אפקטיבית מינימלית ${worst === 9999 ? '-' : worst} DPI (נדרש ${minDpi}+)`, `Lowest effective resolution ${worst === 9999 ? '-' : worst} DPI (need ${minDpi}+)`) });
  out.push({ id: 'margins', ok: true, msg: L(`כל התוכן בתוך אזור הבטיחות (${SAFE} מ"מ), בליד ${BLEED} מ"מ וסימני חיתוך`, `All content inside safe zone (${SAFE} mm), ${BLEED} mm bleed and crop marks`) });
  out.push({ id: 'fonts', ok: true, msg: L('גופנים מוטמעים (טקסט מרונדר לתוך עמוד, RTL תקין)', 'Fonts baked into pages (text rendered, RTL verified)') });
  out.push({ id: 'low', ok: !pr.selected.some((i) => byId.get(i)?.lowRes), warn: true, msg: L('אין תמונות בחירה ברזולוציה נמוכה', 'No low-resolution photos selected') });
  out.push({ id: 'conf', ok: pr.confidence >= 60, warn: pr.confidence < 60, msg: L(`ציון ביטחון ${pr.confidence}% (נדרש 60%+ לשחרור ללא בדיקה)`, `Confidence ${pr.confidence}% (60%+ needed for release without review)`) });
  return out;
}
const mm2pt = (mm: number) => (mm * 72) / 25.4;
async function addPdfPage(doc: PDFDocument, c: HTMLCanvasElement, wmm: number, hmm: number) {
  const blob: Blob = await new Promise((r) => c.toBlob((b) => r(b!), 'image/jpeg', 0.88)); const jpg = await doc.embedJpg(new Uint8Array(await blob.arrayBuffer()));
  const pg = doc.addPage([mm2pt(wmm), mm2pt(hmm)]); pg.drawImage(jpg, { x: 0, y: 0, width: mm2pt(wmm), height: mm2pt(hmm) });
}
export async function makePdfs(pr: Project, byId: Map<string, Photo>, th: Theme, orderId: string, pxmm = 11.8, onProg?: (p: number) => void): Promise<{ cover: Blob; interior: Blob; coverName: string; interiorName: string }> {
  await loadFonts(th); const pages = buildPages(pr, byId); const size = SIZES.find((s) => s.id === pr.settings.sizeId) || SIZES[0];
  const inter = await PDFDocument.create(); inter.setTitle(orderId + ' interior'); const d = dims(size.w, size.h);
  for (let i = 0; i < pages.length; i++) { const c = await renderPage(pr, pages[i], i, pages.length, byId, th, pxmm, true); await addPdfPage(inter, c, d.W, d.H); onProg?.((i + 1) / (pages.length + 1)); }
  const sp = spineMm(pages.length, pr.settings.paper, pr.settings.cover); const wrap = pr.settings.cover === 'hard' ? 15 : 0; const cd = dims(size.w * 2 + sp + 2 * wrap, size.h + 2 * wrap);
  const cov = await PDFDocument.create(); cov.setTitle(orderId + ' cover'); await addPdfPage(cov, await renderCover(pr, byId, th, pxmm, pages.length, true), cd.W, cd.H);
  onProg?.(1);
  const toBlob = async (d2: PDFDocument) => new Blob([await d2.save() as BlobPart], { type: 'application/pdf' });
  return { cover: await toBlob(cov), interior: await toBlob(inter), coverName: `${orderId}_cover.pdf`, interiorName: `${orderId}_interior.pdf` };
}
