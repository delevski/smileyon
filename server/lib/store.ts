import { Order, Project, Theme } from './types';
import { DEFAULT_THEMES, SIZES } from './layout';
const g = <T,>(k: string, d: T): T => { try { const v = localStorage.getItem('smy:' + k); return v ? JSON.parse(v) as T : d; } catch { return d; } };
let pushT: ReturnType<typeof setTimeout> | undefined; let applying = false;
const SYNC_KEYS = ['projects', 'orders', 'themes', 'catalog', 'audit', 'consent', 'notifs'];
const slim = (k: string, v: unknown) => (k === 'projects' ? (v as Project[]).map((p) => ({ ...p, photos: p.photos.map((x) => ({ ...x, thumb: x.demo ? x.thumb : '' })) })) : k === 'orders' ? (v as Order[]).map((o) => ({ ...o, project: { ...o.project, photos: o.project.photos.map((x) => ({ ...x, thumb: '' })) } })) : v);
export function syncState(): 'off' | 'ok' | 'err' | 'busy' { return ((window as unknown as { __sync?: 'off' | 'ok' | 'err' | 'busy' }).__sync) || 'off'; }
const setSync = (v: string) => { (window as unknown as { __sync: string }).__sync = v; window.dispatchEvent(new Event('smy-sync')); };
export async function pushNow() {
  try { const u = JSON.parse(localStorage.getItem('smy:user') || 'null'); if (!u || !u.real) return; setSync('busy'); const o: Record<string, unknown> = {};
    for (const k of SYNC_KEYS) { const v = localStorage.getItem('smy:' + k); if (v) o[k] = slim(k, JSON.parse(v)); }
    const body = JSON.stringify({ v: 1, o }); if (body.length > 900000) { setSync('err'); return; }
    const r = await fetch('/api/sync', { method: 'PUT', body, headers: { 'content-type': 'application/json' } }); if (!r.ok) throw new Error('x'); const d = await r.json(); localStorage.setItem('smy:syncts', String(d.ts)); setSync('ok');
  } catch { setSync('err'); }
}
export async function pullNow(): Promise<boolean> {
  try { setSync('busy'); const r = await fetch('/api/sync'); if (!r.ok) throw new Error('x'); const d = await r.json(); if (!d.data) { setSync('ok'); void pushNow(); return false; }
    const srv = JSON.parse(d.data).o as Record<string, unknown>; applying = true;
    const lp: Project[] = g('projects', []); const sp = (srv.projects as Project[]) || []; const byLocal = new Map(lp.map((p) => [p.id, p])); const merged: Project[] = [];
    for (const p of sp) { const l = byLocal.get(p.id); if (l && l.updated >= p.updated) { merged.push(l); byLocal.delete(p.id); } else { if (l) { const t = new Map(l.photos.map((x) => [x.id, x.thumb])); p.photos.forEach((x) => { if (!x.thumb && t.get(x.id)) x.thumb = t.get(x.id)!; }); byLocal.delete(p.id); } merged.push(p); } }
    byLocal.forEach((l) => merged.push(l)); merged.sort((a, b) => b.updated - a.updated); s('projects', merged.slice(0, 20));
    const lo: Order[] = g('orders', []); const om = new Map<string, Order>(); [...((srv.orders as Order[]) || []), ...lo].forEach((o) => { const e = om.get(o.id); if (!e || o.history.length >= e.history.length) om.set(o.id, o); }); s('orders', [...om.values()].sort((a, b) => b.created - a.created));
    for (const k of ['themes', 'catalog']) if (srv[k] && d.ts > +(localStorage.getItem('smy:syncts') || 0)) s(k, srv[k]);
    for (const k of ['audit', 'consent', 'notifs']) if (srv[k]) { const a = [...(srv[k] as { ts: number }[]), ...g<{ ts: number }[]>(k, [])]; const seen = new Set<number>(); s(k, a.filter((x) => (seen.has(x.ts) ? false : (seen.add(x.ts), true))).sort((x, y) => y.ts - x.ts).slice(0, 200)); }
    applying = false; localStorage.setItem('smy:syncts', String(d.ts)); setSync('ok'); void pushNow(); return true;
  } catch { applying = false; setSync('err'); return false; }
}
const s = (k: string, v: unknown) => { try { localStorage.setItem('smy:' + k, JSON.stringify(v)); if (!applying && SYNC_KEYS.includes(k)) { clearTimeout(pushT); pushT = setTimeout(() => void pushNow(), 2500); } return true; } catch { return false; } };
export const store = {
  projects: () => g<Project[]>('projects', []), saveProjects: (p: Project[]) => s('projects', p),
  orders: () => g<Order[]>('orders', []), saveOrders: (o: Order[]) => s('orders', o),
  audit: () => g<{ ts: number; who: string; act: string }[]>('audit', []), log(who: string, act: string) { const a = this.audit(); a.unshift({ ts: Date.now(), who, act }); s('audit', a.slice(0, 200)); },
  consent: () => g<{ ts: number; type: string; ok: boolean }[]>('consent', []), addConsent(type: string, ok: boolean) { const c = this.consent(); c.unshift({ ts: Date.now(), type, ok }); s('consent', c); },
  themes: () => g<Theme[]>('themes', DEFAULT_THEMES), saveThemes: (t: Theme[]) => s('themes', t),
  catalog: () => g('catalog', { coupons: { SMILEY10: 10, WELCOME15: 15 } as Record<string, number>, sizes: SIZES.map((x) => ({ id: x.id, base: x.base, perPage: x.perPage })), shipping: { standard: 29, express: 49, pickup: 0 }, gift: 25, hard: 40, premium: 0.6 }), saveCatalog: (c: unknown) => s('catalog', c),
  notifs: () => g<{ ts: number; ch: string; to: string; subject: string }[]>('notifs', []), notify(ch: string, to: string, subject: string) { const n = this.notifs(); n.unshift({ ts: Date.now(), ch, to, subject }); s('notifs', n.slice(0, 100)); },
  user: () => g<{ email: string; name: string; role: string; prefs: Record<string, boolean> } | null>('user', null), saveUser: (u: unknown) => s('user', u),
  async deleteRemote() { try { await fetch('/api/sync', { method: 'DELETE' }); await fetch('/api/up/all', { method: 'DELETE' }); } catch { /* ignore */ } },
  clearAll() { Object.keys(localStorage).filter((k) => k.startsWith('smy:')).forEach((k) => localStorage.removeItem(k)); },
  exportAll() { const o: Record<string, unknown> = {}; Object.keys(localStorage).filter((k) => k.startsWith('smy:')).forEach((k) => { try { o[k] = JSON.parse(localStorage.getItem(k)!); } catch { /* skip */ } }); return o; },
};
export type Catalog = ReturnType<typeof store.catalog>;
export function price(pr: Project, cat: Catalog, ship: 'standard' | 'express' | 'pickup', coupon: string, pages: number) {
  const sz = cat.sizes.find((x) => x.id === pr.settings.sizeId) || cat.sizes[0]; const unit = sz.base + sz.perPage * pages + (pr.settings.cover === 'hard' ? cat.hard : 0) + pages * (pr.settings.paper === 'premium' ? cat.premium : 0);
  const sub = Math.round(unit * pr.settings.qty) + (pr.settings.gift ? cat.gift : 0); const pct = cat.coupons[coupon.trim().toUpperCase()] || 0; const disc = Math.round(sub * pct / 100);
  const shipping = cat.shipping[ship]; const total = sub - disc + shipping; const vat = Math.round(total - total / 1.18);
  return { unit: Math.round(unit), sub, pct, disc, shipping, total, vat };
}
