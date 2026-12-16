// Z-Credit hosted checkout core. Plain CommonJS, no npm packages; fetch, store, clock and randomness are injected.
// Only the callback's UniqueID is ever read from Z-Credit's push; the amount and state come from here and from GetSessionStatus.
const okId = (id) => typeof id === 'string' && /^[a-f0-9]{20}$/.test(id);
const isObj = (x) => x && typeof x === 'object' && !Array.isArray(x);
function parseCb(text) {
  let j;
  try { j = JSON.parse(text); } catch (e) {
    try { const p = new URLSearchParams(String(text)); const v = p.get('UniqueID') || p.get('UniqueId'); return v || null; } catch (e2) { return null; }
  }
  if (!isObj(j)) return null;
  const v = j.UniqueID || j.UniqueId;
  return typeof v === 'string' && v ? v : null;
}
function memStore() {
  const docs = new Map(); let n = 0;
  const cp = (x) => JSON.parse(JSON.stringify(x));
  return {
    docs,
    async get(p) { const d = docs.get(p); return d ? { data: cp(d.data), ut: d.ut } : null; },
    async put(p, data, ut) { const d = docs.get(p); if (ut === null ? d : !d || d.ut !== ut) return false; docs.set(p, { data: cp(data), ut: String(++n) }); return true; },
  };
}
const THROTTLE = 5000, CAP = 950000, NOTE = 'סכום התשלום שונה מהמחיר';
function mkPay({ fetch, store, key, price, zcBase, now, rnd, log }) {
  const on = () => typeof key === 'string' && key.length > 0 && Number.isFinite(price) && price > 0;
  const info = () => ({ on: on(), price: on() ? price : 0 });
  // the cart; later pricing (pages, shipping) adds lines here and nothing else changes
  const lines = () => [{ Name: 'ספר תמונות SmileyON', Amount: price, Quantity: 1 }];
  const sum = () => lines().reduce((a, l) => a + l.Amount * l.Quantity, 0);
  const last = new Map(); let shaped = false;
  async function zpost(name, body) {
    try {
      const r = await fetch(zcBase + '/' + name, { method: 'POST', headers: { 'Content-Type': 'application/json; charset=utf-8' }, body: JSON.stringify(body) });
      if (!r.ok) return null;
      const j = await r.json();
      return isObj(j) ? j : null;
    } catch (e) { return null; }
  }
  async function start({ email, docId, photos, base }) {
    if (!on()) return { code: 503 };
    if (!Array.isArray(photos) || photos.length < 1 || photos.length > 400 || !photos.every((p) => typeof p === 'string')) return { code: 400 };
    const id = rnd().slice(0, 20);
    const j = await zpost('CreateSession', { Key: key, Local: 'He', UniqueId: id, SuccessUrl: base + '/pay/done?o=' + id, CancelUrl: base + '/pay/cancel?o=' + id, CallbackUrl: base + '/pay/cb', CartItems: lines().map((l) => ({ ...l, Currency: 'ILS' })) });
    if (!j || j.HasError || !j.SessionId || typeof j.SessionUrl !== 'string' || !j.SessionUrl.startsWith('https://')) { log('pay start', j ? j.ReturnCode : undefined); return { code: 502 }; }
    let ok = false;
    try { ok = await store.put('/pay/' + id, { docId, email, amt: sum(), photos, sid: j.SessionId, st: 'pending', ts: now() }, null); } catch (e) { log('pay start store', String(e && e.message || e).slice(0, 80)); }
    return ok ? { code: 200, id, url: j.SessionUrl } : { code: 502 };
  }
  function order(id, st, doc) {
    return { id, created: doc.ts, status: st, total: doc.amt, email: doc.email, src: 'app', photos: doc.photos, payRef: doc.ref,
      notes: st === 'review' ? [NOTE] : [], history: [{ ts: now(), status: st }],
      detail: { name: 'ספר תמונות', sub: doc.amt, disc: 0, shipping: 0, vat: 0 },
      project: { id, created: doc.ts, updated: doc.ts, photos: [], selected: [], cover: '', settings: { title: 'ספר תמונות', qty: 1 }, confidence: 0, flags: [], captions: {}, sections: {} } };
  }
  // returns null when the order is in the user document, else the reason it could not be put there
  async function append(id, st, doc) {
    const path = '/users/' + doc.docId;
    try {
      for (let i = 0; i < 3; i++) {
        const g = await store.get(path);
        const data = g ? g.data : { email: doc.email, o: {} };
        if (!isObj(data.o)) data.o = {};
        if (!Array.isArray(data.o.orders)) data.o.orders = [];
        if (data.o.orders.some((x) => x && x.id === id)) return null;
        data.o.orders.push(order(id, st, doc));
        if (JSON.stringify({ v: 1, o: data.o }).length > CAP) return 'cap';
        if (await store.put(path, data, g ? g.ut : null)) return null;
      }
      return 'conflict';
    } catch (e) { return String(e && e.message || e).slice(0, 80); }
  }
  async function check(id, doc) { // one GetSessionStatus; the new state or null when not (yet) paid; false when Z-Credit failed
    const j = await zpost('GetSessionStatus', { Key: key, SessionId: doc.sid });
    if (!j) return false;
    if (j.HasError || j.TransactionSuccess !== true) return null;
    let cb = {};
    try { const p = JSON.parse(j.CallBackJSON); if (isObj(p)) cb = p; } catch (e) { /* no total */ }
    if (!shaped) { shaped = true; log('pay cb shape', Object.keys(cb).map((k) => k + ':' + typeof cb[k])); }
    const t = Number(cb.Total);
    return { st: Number.isFinite(t) && Math.abs(t - doc.amt) >= 0.005 ? 'review' : 'paid', ref: String(cb.ReferenceNumber || '').slice(0, 40) };
  }
  async function verify(id) {
    if (!okId(id)) return { code: 404 };
    const path = '/pay/' + id;
    for (let i = 0; i < 4; i++) {
      const g = await store.get(path);
      if (!g) return { code: 404 };
      const doc = g.data, docId = doc.docId;
      if (doc.st === 'pending') {
        const t = now();
        if (last.has(id) && t - last.get(id) < THROTTLE) return { code: 200, st: 'pending', docId };
        last.set(id, t);
        const r = await check(id, doc);
        if (r === false) return { code: 502 };
        if (r === null) return { code: 200, st: 'pending', docId };
        await store.put(path, { ...doc, st: r.st, ref: r.ref }, g.ut); // true or false, read again and go on from the stored state
        continue;
      }
      if (!doc.ow) {
        const why = await append(id, doc.st, doc);
        if (why) { log('pay order not written', why); return { code: 200, st: doc.st, docId }; }
        await store.put(path, { ...doc, ow: 1 }, g.ut);
      }
      return { code: 200, st: doc.st, docId };
    }
    return { code: 502 };
  }
  return { info, start, verify };
}
module.exports = { mkPay, okId, parseCb, memStore };
