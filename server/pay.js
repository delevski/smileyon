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
      if (!r.ok) { log('zc ' + name + ' http', r.status); return null; }
      const j = await r.json();
      // CreateSession answers inside Data (seen live, 17 December 2026); GetSessionStatus answers flat
      return isObj(j) ? (isObj(j.Data) ? j.Data : j) : null;
    } catch (e) { log('zc ' + name + ' err', String(e && e.message || e).slice(0, 80)); return null; }
  }
  async function start({ email, docId, photos, base }) {
    if (!on()) return { code: 503 };
    if (!Array.isArray(photos) || photos.length < 1 || photos.length > 400 || !photos.every((p) => typeof p === 'string')) return { code: 400 };
    const id = rnd().slice(0, 20);
    const j = await zpost('CreateSession', { Key: key, Local: 'He', UniqueId: id, SuccessUrl: base + '/pay/done?o=' + id, CancelUrl: base + '/pay/cancel?o=' + id, CallbackUrl: base + '/pay/cb', CartItems: lines().map((l) => ({ ...l, Currency: 'ILS' })) });
    if (!j || j.HasError || !j.SessionId || typeof j.SessionUrl !== 'string' || !j.SessionUrl.startsWith('https://')) { log('pay start', j ? j.ReturnCode : undefined, j ? String(j.ReturnMessage || '').replace(/[A-Fa-f0-9]{16,}/g, '<hex>').slice(0, 120) : ''); return { code: 502 }; }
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
        if (await store.put(path, { ...doc, st: r.st, ref: r.ref }, g.ut)) last.delete(id); // false: read again and go on from the stored state, the throttle stays
        continue;
      }
      last.delete(id);
      if (!doc.ow) {
        const why = await append(id, doc.st, doc);
        if (why) { log('pay order not written', why); return why === 'cap' ? { code: 200, st: doc.st, docId } : { code: 200, st: doc.st, docId, why }; }
        await store.put(path, { ...doc, ow: 1 }, g.ut);
      }
      return { code: 200, st: doc.st, docId };
    }
    return { code: 502 };
  }
  return { info, start, verify };
}

function fsStore({ fetch, tok, fsb }) {
  const isPay = (p) => p.startsWith('/pay/');
  return {
    async get(p) {
      const r = await fetch(fsb + p, { headers: { authorization: 'Bearer ' + await tok() } });
      if (r.status === 404) return null;
      if (!r.ok) throw new Error('fs ' + r.status);
      const d = await r.json(), f = d.fields || {};
      if (isPay(p)) return { data: JSON.parse(f.d.stringValue), ut: d.updateTime };
      return { data: { email: f.email ? f.email.stringValue : '', o: (f.data ? JSON.parse(f.data.stringValue).o : null) || {} }, ut: d.updateTime };
    },
    async put(p, data, ut) {
      const fields = isPay(p) ? { d: { stringValue: JSON.stringify(data) } } : { data: { stringValue: JSON.stringify({ v: 1, o: data.o }) }, ts: { integerValue: String(Date.now()) }, email: { stringValue: String(data.email || '') } };
      const q = ut === null ? 'currentDocument.exists=false' : 'currentDocument.updateTime=' + encodeURIComponent(ut);
      const r = await fetch(fsb + p + '?' + q, { method: 'PATCH', headers: { authorization: 'Bearer ' + await tok(), 'content-type': 'application/json' }, body: JSON.stringify({ fields }) });
      if (r.ok) return true;
      if (r.status === 400 || r.status === 409 || r.status === 412) return false;
      throw new Error('fs ' + r.status);
    },
  };
}
const PAGE = (h, body, script) => '<!doctype html><html lang="he" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>SmileyON</title></head><body dir="rtl" style="font-family:sans-serif;text-align:center;padding:40px"><h2>' + h + '</h2>' + body + (script || '') + '</body></html>';
const DAY = 86400000, HTML = { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' };
function routes({ pay, now, readBody, json, ownsPhoto, docIdOf, audit }) {
  const day = () => Math.floor(now() / DAY);
  let sd = -1, sTotal = 0, sUser = new Map(), pd = -1, pTotal = 0, cd = -1, cTotal = 0;
  const link = (id, extra) => 'smileyon://auth/pay' + (okId(id) ? '?o=' + id + (extra ? '&' + extra : '') : (extra ? '?' + extra : ''));
  const btn = (href) => '<p><a style="font-size:22px" href="' + href + '">חזרה לאפליקציה</a></p>';
  const html = (res, code, text) => { res.writeHead(code, HTML); res.end(text); };
  const publicOk = () => { if (pd !== day()) { pd = day(); pTotal = 0; } return ++pTotal <= 2000; }; // /pay/done and /pay/cancel
  const cbOk = () => { if (cd !== day()) { cd = day(); cTotal = 0; } return ++cTotal <= 2000; }; // /pay/cb
  const busy = (res) => html(res, 429, PAGE('יותר מדי בקשות, נסו שוב מאוחר יותר', ''));
  return async (req, res, U, s) => {
    const p = U.pathname, m = req.method;
    if (m === 'GET' && p === '/api/pay/info') { json(res, 200, pay.info()); return true; }
    if (m === 'POST' && p === '/api/pay/start') {
      if (!s) { json(res, 401, {}); return true; }
      let b; try { b = JSON.parse(await readBody(req, 65536)); } catch (e) { json(res, 400, {}); return true; }
      const ph = b && b.photos;
      if (!Array.isArray(ph) || !ph.every((x) => ownsPhoto(s.email, x))) { json(res, 400, {}); return true; }
      if (sd !== day()) { sd = day(); sTotal = 0; sUser = new Map(); }
      const n = (sUser.get(s.email) || 0) + 1;
      if (n > 10 || sTotal >= 200) { json(res, 429, {}); return true; }
      sUser.set(s.email, n); sTotal++;
      let r; try { r = await pay.start({ email: s.email, docId: docIdOf(s.email), photos: ph, base: 'https://' + req.headers.host }); } catch (e) { r = { code: 502 }; }
      json(res, r.code, r.code === 200 ? { id: r.id, url: r.url } : {}); return true;
    }
    if (m === 'GET' && p === '/api/pay/status') {
      if (!s) { json(res, 401, {}); return true; }
      const id = U.searchParams.get('o');
      if (!okId(id)) { json(res, 404, {}); return true; }
      let r; try { r = await pay.verify(id); } catch (e) { json(res, 502, {}); return true; }
      if (r.code !== 200 || r.docId !== docIdOf(s.email)) json(res, r.code === 502 ? 502 : 404, {}); else json(res, 200, { st: r.st, id });
      return true;
    }
    if (m === 'POST' && p === '/pay/cb') {
      if (!cbOk()) { json(res, 429, {}); return true; }
      let t; try { t = await readBody(req, 16384); } catch (e) { json(res, 413, {}); return true; }
      const id = parseCb(t);
      if (!okId(id)) { res.writeHead(200, { 'content-type': 'text/plain' }); res.end('ok'); return true; }
      let r; try { r = await pay.verify(id); } catch (e) { r = { code: 502 }; }
      if (r.code === 502 || (r.code === 200 && (r.st === 'pending' || r.why))) { res.writeHead(500, { 'content-type': 'text/plain' }); res.end('retry'); return true; } // not paid yet or order not written: Z-Credit retries
      if (r.st === 'paid' || r.st === 'review') await audit('zcredit', 'system', 'pay ' + r.st + ' ' + id);
      res.writeHead(200, { 'content-type': 'text/plain' }); res.end('ok'); return true;
    }
    if (m === 'GET' && p === '/pay/done') {
      if (!publicOk()) { busy(res); return true; }
      const id = U.searchParams.get('o'); let r = null;
      if (okId(id)) { try { r = await pay.verify(id); } catch (e) { r = null; } }
      const href = link(id);
      if (r && r.code === 200 && (r.st === 'paid' || r.st === 'review')) { await audit('zcredit', 'system', 'pay ' + r.st + ' ' + id); html(res, 200, PAGE('התשלום התקבל', btn(href), '<script>location.href=' + JSON.stringify(href) + '</script>')); }
      else html(res, 200, PAGE('התשלום עדיין בבדיקה', '<p>אפשר לחזור לאפליקציה, הסטטוס יתעדכן שם.</p>' + btn(href), okId(id) ? '<script>location.href=' + JSON.stringify(href) + '</script>' : ''));
      return true;
    }
    if (m === 'GET' && p === '/pay/cancel') {
      if (!publicOk()) { busy(res); return true; }
      html(res, 200, PAGE('התשלום לא הושלם', btn(link(U.searchParams.get('o'), 'c=1')))); return true;
    }
    return false;
  };
}
module.exports = { mkPay, okId, parseCb, memStore, fsStore, routes };
