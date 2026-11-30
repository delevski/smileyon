import { Photo, Settings } from './types';
import { hamming } from './analyze';

export const DEFAULT_PROMPT_HE = `אתה סוכן עריכה של ספרי תמונות מודפסים. תפקידך לבחור את התמונות הטובות ביותר מתוך אלבום.
כללי בחירה:
1. העדף תמונות חדות, בחשיפה טובה, עם פנים ברורות, עיניים פקוחות וחיוכים טבעיים.
2. העדף תמונות קבוצתיות על פני תמונות עם פנים חתוכות.
3. הענש טשטוש, חושך, חוסר פנים בתמונות שאמורות להיות אנושיות, ופנים עצומות או חתוכות.
4. שמור על גיוון: סצנות, אנשים ואירועים שונים. אל תחזור על אותו רגע.
5. אסור לזהות אנשים לפי שם. אפשר לתת תווית אנונימית כמו "אדם א", רק אם התבקש.
6. כתוב כיתוב קצר וחם (עד 6 מילים) וסיבה קצרה, בעברית.`;
export const DEFAULT_PROMPT_EN = `You are the editing agent of a printed photo book. Pick the best photos from an album.
Rules: 1) Prefer sharp, well exposed photos with clear faces, open eyes and natural smiles. 2) Prefer group shots over cut-off faces. 3) Penalize blur, darkness and closed or cropped faces. 4) Keep variety across scenes, people and events. 5) Never identify anyone by name; anonymous labels like "person A" only when asked. 6) Write a warm caption (max 6 words) and a short reason, in the UI language.`;

export type AiRow = { i: number; score: number; faces: number; smile: number; eyes: number; aesthetic: number; scene: string; person: string; caption: string; reason: string };

// 1) technical score + duplicate groups (local, free, instant). 2) shortlist (fast first pass). 3) Gemini agent with editable system prompt.
export function techScore(p: Photo, minPx: number): number {
  const res = Math.min(100, Math.round((Math.max(p.w, p.h) / minPx) * 100));
  return Math.round(p.sharp * 0.5 + p.expo * 0.2 + res * 0.3);
}
export function markDuplicates(ps: Photo[], minPx: number) {
  ps.forEach((p) => { p.tech = techScore(p, minPx); p.lowRes = Math.max(p.w, p.h) < minPx * 0.6; p.dupOf = undefined; });
  const sorted = [...ps].sort((a, b) => (b.tech ?? 0) - (a.tech ?? 0)); const keep: Photo[] = [];
  for (const p of sorted) { const d = keep.find((k) => hamming(k.hash, p.hash) <= 6 && Math.abs(k.dateMs - p.dateMs) < 864e5 * 400); if (d) p.dupOf = d.id; else keep.push(p); }
}
export function shortlist(ps: Photo[], max = 24): Photo[] { return ps.filter((p) => !p.dupOf).sort((a, b) => (b.tech ?? 0) - (a.tech ?? 0)).slice(0, max); }

export async function callAgent(list: Photo[], settings: Settings, bigOf: (p: Photo) => string): Promise<AiRow[] | null> {
  try {
    const imgs = list.map((p) => { const u = bigOf(p) || p.thumb; return u.split(',')[1]; });
    const small = await Promise.all(list.map((p, i) => shrink(imgs[i], 224)));
    const r = await fetch('/api/rank', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ images: small, prompt: settings.prompt, lang: settings.lang, person: settings.person }) });
    if (!r.ok) return null; const d = await r.json(); return Array.isArray(d.results) ? d.results : null;
  } catch { return null; }
}
function shrink(b64: string, max: number): Promise<string> {
  return new Promise((res) => { const im = new Image(); im.onload = () => { const s = Math.min(1, max / Math.max(im.width, im.height)); const c = document.createElement('canvas'); c.width = Math.round(im.width * s); c.height = Math.round(im.height * s); c.getContext('2d')!.drawImage(im, 0, 0, c.width, c.height); res(c.toDataURL('image/jpeg', 0.65).split(',')[1]); }; im.onerror = () => res(b64); im.src = 'data:image/jpeg;base64,' + b64; });
}

export type SelResult = { selected: string[]; cover: string; confidence: number; flags: string[]; sections: Record<string, string>; captions: Record<string, string>; usedAi: boolean };
export function runSelection(all: Photo[], ai: AiRow[] | null, short: Photo[], s: Settings, count: number): SelResult {
  const L = (he: string, en: string) => (s.lang === 'he' ? he : en);
  if (ai) ai.forEach((r) => { const p = short[r.i]; if (!p) return; p.ai = true; p.aiScore = r.score; p.faces = r.faces; p.smile = r.smile; p.eyes = r.eyes; p.aesthetic = r.aesthetic; p.scene = r.scene; p.person = r.person; p.caption = r.caption; p.reason = r.reason; });
  all.forEach((p) => { const t = p.tech ?? 0; if (p.ai) p.score = Math.round(t * 0.35 + (p.aiScore ?? 0) * 0.65); else if (p.demo && p.faces !== undefined) p.score = Math.round(t * 0.6 + ((p.smile ?? 0) * 0.5 + Math.min(p.faces ?? 0, 3) * 16) * 0.4); else p.score = t;
    if (!p.reason) p.reason = p.dupOf ? L('כפולה', 'duplicate') : p.sharp < 45 ? L('מטושטשת', 'blurry') : p.expo < 45 ? L('חשיפה לא טובה', 'poor exposure') : L('איכות טובה', 'good quality'); });
  const pool = all.filter((p) => !p.dupOf).sort((a, b) => (b.score ?? 0) - (a.score ?? 0));
  const times = pool.map((p) => p.dateMs); const t0 = Math.min(...times), t1 = Math.max(...times) + 1;
  const bucketOf = (p: Photo) => Math.floor(((p.dateMs - t0) / (t1 - t0)) * Math.max(3, Math.ceil(count / 3)));
  const chosen: Photo[] = []; const bc: Record<number, number> = {}, sc: Record<string, number> = {}, pc: Record<string, number> = {};
  while (chosen.length < Math.min(count, pool.length)) { // balanced greedy (variety across time, scene, person)
    let best: Photo | null = null, bv = -1e9;
    for (const p of pool) { if (chosen.includes(p)) continue; const v = (p.score ?? 0) - 7 * (bc[bucketOf(p)] || 0) - 6 * (sc[p.scene || ''] || 0) - (s.person ? 5 : 3) * (pc[p.person || ''] || 0); if (v > bv) { bv = v; best = p; } }
    if (!best) break; chosen.push(best); bc[bucketOf(best)] = (bc[bucketOf(best)] || 0) + 1; if (best.scene) sc[best.scene] = (sc[best.scene] || 0) + 1; if (best.person) pc[best.person] = (pc[best.person] || 0) + 1;
  }
  chosen.sort((a, b) => a.dateMs - b.dateMs); // chronological
  const coverP = [...chosen].sort((a, b) => ((b.score ?? 0) + (b.faces ?? 0) * 3 + (b.w >= b.h ? 4 : 0) + (b.aesthetic ?? 0) * 0.2) - ((a.score ?? 0) + (a.faces ?? 0) * 3 + (a.w >= a.h ? 4 : 0) + (a.aesthetic ?? 0) * 0.2))[0];
  const flags: string[] = []; const good = pool.filter((p) => (p.score ?? 0) >= 60).length;
  if (pool.length < count) flags.push(L(`יש רק ${pool.length} תמונות ייחודיות, פחות מהיעד (${count}).`, `Only ${pool.length} unique photos, fewer than the target (${count}).`));
  if (good < count) flags.push(L(`רק ${good} תמונות באיכות טובה (ציון 60+) מתוך ${count} נדרשות.`, `Only ${good} good photos (score 60+) out of ${count} needed.`));
  const low = chosen.filter((p) => p.lowRes).length; if (low) flags.push(L(`${low} תמונות נבחרות ברזולוציה נמוכה להדפסה.`, `${low} selected photos are low resolution for print.`));
  const blur = chosen.filter((p) => p.sharp < 45).length; if (blur) flags.push(L(`${blur} תמונות נבחרות מטושטשות.`, `${blur} selected photos are blurry.`));
  const dups = all.filter((p) => p.dupOf).length; if (dups) flags.push(L(`${dups} כפילויות הוסרו אוטומטית.`, `${dups} duplicates were removed automatically.`));
  if (!ai) flags.push(L('סוכן ה-AI לא היה זמין, נעשה שימוש בניתוח טכני בלבד.', 'AI agent unavailable, technical scoring only was used.'));
  let conf = 100 - Math.max(0, count - good) * 8 - low * 6 - blur * 8 - (pool.length < count ? 15 : 0) - (ai ? 0 : 12); conf = Math.max(5, Math.min(99, Math.round(conf)));
  const sections: Record<string, string> = {}, captions: Record<string, string> = {};
  let prevDay = -1, sec = 0; const mn = (ms: number) => new Date(ms).toLocaleDateString(s.lang === 'he' ? 'he-IL' : 'en-GB', { month: 'long', year: 'numeric' });
  chosen.forEach((p) => { const day = Math.floor(p.dateMs / 864e5); if (prevDay < 0 || day - prevDay > 20) { sec++; sections[p.id] = (p.scene ? p.scene + ' · ' : '') + mn(p.dateMs); } prevDay = day; if (p.caption) captions[p.id] = p.caption; });
  return { selected: chosen.map((p) => p.id), cover: coverP?.id ?? '', confidence: conf, flags, sections, captions, usedAi: !!ai };
}
