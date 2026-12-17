const test = require('node:test');
const assert = require('node:assert/strict');
const { mkPay, okId, parseCb, memStore, fsStore, routes } = require('./pay.js');

const ID = 'abababababababababab', DOC = 'd'.repeat(40), SEQ = 'S1';
// fake fetch: replies keyed by the URL's last path segment; a value is a body object, an Error (thrown), or {_st: n, ...} for a non-2xx status
function zc(replies) {
  const calls = [];
  const fetch = async (url, o) => {
    calls.push({ url, body: JSON.parse(o.body), headers: o.headers });
    let r = replies[url.split('/').pop()];
    if (typeof r === 'function') r = r(calls.length);
    if (r instanceof Error) throw r;
    const st = r && r._st || 200;
    return { ok: st >= 200 && st < 300, status: st, json: async () => r };
  };
  fetch.calls = calls;
  return fetch;
}
const CREATE = { HasError: false, SessionId: SEQ, SessionUrl: 'https://pay.test/s/S1' };
const PENDING = { HasError: false, TransactionSuccess: false };
const paidReply = (cb) => ({ HasError: false, TransactionSuccess: true, CallBackJSON: typeof cb === 'string' ? cb : JSON.stringify(cb) });
const PAID = paidReply({ Total: '149.00', ReferenceNumber: 'R77', CardNum: '1111', Token: 'tok', HolderId: '123' });
function mk(replies, o = {}) {
  const fetch = zc(replies), store = o.store || memStore(), logs = [];
  let t = 'now' in o ? o.now : 1000;
  const pay = mkPay({ fetch, store, key: 'key' in o ? o.key : 'test-key', price: 'price' in o ? o.price : 149, zcBase: 'https://zc.test/api', now: () => t, rnd: () => 'ab'.repeat(24), log: (...a) => logs.push(a) });
  return { pay, fetch, store, logs, at: (x) => { t = x; } };
}
const seedPay = (store, extra = {}) => store.put('/pay/' + ID, { docId: DOC, email: 'demo@example.com', amt: 149, photos: ['u/demo/a.jpg'], sid: SEQ, st: 'pending', ts: 500, ...extra }, null);
const userOrders = (store) => { const d = store.docs.get('/users/' + DOC); return d && d.data.o.orders; };

test('okId', () => { assert.equal(okId(ID), true); for (const x of ['', 'ABABABABABABABABABAB', 'abab', 'ab'.repeat(10) + '/', null, 5]) assert.equal(okId(x), false); });
test('parseCb reads JSON and form bodies', () => {
  assert.equal(parseCb('{"UniqueID":"abababababababababab","CardNum":"1111"}'), ID);
  assert.equal(parseCb('{"UniqueId":"abababababababababab"}'), ID);
  assert.equal(parseCb('SessionId=x&UniqueID=abababababababababab'), ID);
  for (const x of ['', 'not json', '{"a":1}', '[1,2]']) assert.equal(parseCb(x), null);
});
test('info is off without a key or a price', () => {
  assert.deepEqual(mk({}, { key: '' }).pay.info(), { on: false, price: 0 });
  for (const p of [NaN, 0, -5, Infinity]) assert.deepEqual(mk({}, { price: p }).pay.info(), { on: false, price: 0 });
  assert.deepEqual(mk({}).pay.info(), { on: true, price: 149 });
});
test('start sends the server price and stores a pending document', async () => {
  const m = mk({ CreateSession: CREATE });
  const r = await m.pay.start({ email: 'demo@example.com', docId: DOC, photos: ['u/demo/a.jpg'], base: 'https://app.test' });
  assert.deepEqual(r, { code: 200, id: ID, url: 'https://pay.test/s/S1' });
  const c = m.fetch.calls[0];
  assert.equal(c.url, 'https://zc.test/api/CreateSession');
  assert.equal(c.headers['Content-Type'], 'application/json; charset=utf-8');
  assert.equal(c.body.Key, 'test-key'); assert.equal(c.body.UniqueId, ID); assert.equal(c.body.Local, 'He');
  assert.deepEqual(c.body.CartItems, [{ Amount: 149, Currency: 'ILS', Name: 'ספר תמונות SmileyON', Quantity: 1 }]);
  assert.equal(c.body.SuccessUrl, 'https://app.test/pay/done?o=' + ID);
  assert.equal(c.body.CancelUrl, 'https://app.test/pay/cancel?o=' + ID);
  assert.equal(c.body.CallbackUrl, 'https://app.test/pay/cb');
  const d = m.store.docs.get('/pay/' + ID).data;
  assert.equal(d.st, 'pending'); assert.equal(d.sid, 'S1'); assert.equal(d.amt, 149); assert.deepEqual(d.photos, ['u/demo/a.jpg']);
  assert.equal(d.docId, DOC); assert.equal(d.email, 'demo@example.com'); assert.equal(d.ts, 1000);
});
test('start refuses bad input and Z-Credit errors', async () => {
  const a = { email: 'demo@example.com', docId: DOC, photos: ['u/demo/a.jpg'], base: 'https://app.test' };
  const m = mk({ CreateSession: CREATE });
  for (const photos of [[], Array(401).fill('u/demo/a.jpg'), 'u/demo/a.jpg', [5], undefined]) assert.deepEqual(await m.pay.start({ ...a, photos }), { code: 400 });
  assert.equal(m.fetch.calls.length, 0);
  assert.deepEqual(await mk({}, { key: '' }).pay.start(a), { code: 503 });
  for (const rep of [{ HasError: true, ReturnCode: 5 }, { ...CREATE, SessionUrl: 'http://x' }, { HasError: false, SessionUrl: 'https://p/x' }, { HasError: false, SessionId: 'S' }, { _st: 500 }, new Error('down')]) {
    const k = mk({ CreateSession: rep });
    assert.deepEqual(await k.pay.start(a), { code: 502 });
    assert.equal(k.store.docs.size, 0);
  }
  const k = mk({ CreateSession: { HasError: true, ReturnCode: 5 } }); await k.pay.start(a);
  assert.deepEqual(k.logs[0], ['pay start', 5, '']);
  const full = mk({ CreateSession: CREATE }); await full.pay.start(a);
  assert.deepEqual(await full.pay.start(a), { code: 502 }); // same id again: document exists
});
test('start reads a reply wrapped in Data, as Z-Credit sends it', async () => {
  const a = { email: 'demo@example.com', docId: DOC, photos: ['u/demo/a.jpg'], base: 'https://app.test' };
  const wrap = (d) => ({ HasError: d.HasError, Errors: [], ObjectName: 'ZCreditWebCheckoutCreateSessionResponse', Data: d, ResponseType: 0 });
  const m = mk({ CreateSession: wrap(CREATE) });
  assert.deepEqual(await m.pay.start(a), { code: 200, id: ID, url: 'https://pay.test/s/S1' });
  assert.equal(m.store.docs.get('/pay/' + ID).data.sid, SEQ);
  const k = mk({ CreateSession: wrap({ HasError: true, ReturnCode: -98001, ReturnMessage: 'Key is not valid', SessionId: null, SessionUrl: null }) });
  assert.deepEqual(await k.pay.start(a), { code: 502 });
  assert.deepEqual(k.logs[0], ['pay start', -98001, 'Key is not valid']);
});
test('verify: malformed or unknown id touches nothing', async () => {
  const m = mk({});
  let gets = 0; const g = m.store.get; m.store.get = async (p) => { gets++; return g(p); };
  assert.deepEqual(await m.pay.verify('x'), { code: 404 });
  assert.equal(gets, 0); assert.equal(m.fetch.calls.length, 0);
  assert.deepEqual(await m.pay.verify(ID), { code: 404 });
  assert.equal(m.fetch.calls.length, 0);
});
test('verify: not paid yet stays pending', async () => {
  const m = mk({ GetSessionStatus: PENDING }); await seedPay(m.store);
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'pending', docId: DOC });
  assert.equal(m.store.docs.get('/pay/' + ID).data.st, 'pending');
  assert.equal(m.store.docs.has('/users/' + DOC), false);
  const e = mk({ GetSessionStatus: { HasError: true } }); await seedPay(e.store);
  assert.equal((await e.pay.verify(ID)).st, 'pending');
});
test('verify: paid writes one order and sets ow', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store);
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC });
  assert.deepEqual(m.fetch.calls[0].body, { Key: 'test-key', SessionId: 'S1' });
  const p = m.store.docs.get('/pay/' + ID).data;
  assert.equal(p.st, 'paid'); assert.equal(p.ow, 1); assert.equal(p.ref, 'R77');
  const os = userOrders(m.store); assert.equal(os.length, 1);
  const o = os[0];
  assert.equal(o.id, ID); assert.equal(o.status, 'paid'); assert.equal(o.total, 149); assert.equal(o.payRef, 'R77');
  assert.deepEqual(o.photos, ['u/demo/a.jpg']); assert.equal(o.history[0].status, 'paid'); assert.equal(o.project.settings.title, 'ספר תמונות');
  assert.equal(o.src, 'app'); assert.equal(o.email, 'demo@example.com'); assert.equal(o.created, 500); assert.deepEqual(o.notes, []);
  assert.deepEqual(o.detail, { name: 'ספר תמונות', sub: 149, disc: 0, shipping: 0, vat: 0 });
  assert.equal(m.store.docs.get('/users/' + DOC).data.email, 'demo@example.com');
  const all = JSON.stringify([...m.store.docs.values()]);
  for (const s of ['1111', 'tok', '"123"']) assert.equal(all.includes(s), false);
  m.at(99999);
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC });
  assert.equal(m.fetch.calls.length, 1); assert.equal(userOrders(m.store).length, 1);
});
test('verify: logs the callback field shape once, names and types only', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store); await m.pay.verify(ID);
  const l = m.logs.filter((x) => x[0] === 'pay cb shape'); assert.equal(l.length, 1);
  const s = JSON.stringify(l[0]); assert.ok(s.includes('Total') && s.includes('string'));
  for (const v of ['1111', 'tok', '123', 'R77']) assert.equal(s.includes(v), false);
});
test('verify: a different total goes to review with a note', async () => {
  const m = mk({ GetSessionStatus: paidReply({ Total: 1, ReferenceNumber: 'R1' }) }); await seedPay(m.store);
  assert.equal((await m.pay.verify(ID)).st, 'review');
  const o = userOrders(m.store)[0]; assert.equal(o.status, 'review'); assert.deepEqual(o.notes, ['סכום התשלום שונה מהמחיר']);
  assert.equal(m.store.docs.get('/pay/' + ID).data.st, 'review');
});
test('verify: an unreadable total counts as paid', async () => {
  for (const cb of ['garbage', {}]) {
    const m = mk({ GetSessionStatus: paidReply(cb) }); await seedPay(m.store);
    assert.equal((await m.pay.verify(ID)).st, 'paid');
    assert.equal(m.store.docs.get('/pay/' + ID).data.ref, '');
  }
});
test('verify: Z-Credit is asked at most once per 5 s per order', async () => {
  const m = mk({ GetSessionStatus: PENDING }); await seedPay(m.store);
  m.at(0); await m.pay.verify(ID); m.at(4999); const r = await m.pay.verify(ID);
  assert.deepEqual(r, { code: 200, st: 'pending', docId: DOC }); assert.equal(m.fetch.calls.length, 1);
  m.at(5000); await m.pay.verify(ID); assert.equal(m.fetch.calls.length, 2);
});
test('verify: two at once write one order', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store);
  await Promise.all([m.pay.verify(ID), m.pay.verify(ID)]);
  assert.equal(userOrders(m.store).length, 1); assert.equal(m.store.docs.get('/pay/' + ID).data.ow, 1);
});
test('verify: a failed order write is repaired by the next verify', async () => {
  const store = memStore(), put = store.put; let thrown = false;
  store.put = async (p, d, u) => { if (p.startsWith('/users/') && !thrown) { thrown = true; throw new Error('boom'); } return put(p, d, u); };
  const m = mk({ GetSessionStatus: PAID }, { store }); await seedPay(store);
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC, why: 'boom' });
  assert.equal(store.docs.get('/pay/' + ID).data.ow, undefined);
  assert.ok(m.logs.some((x) => x[0] === 'pay order not written'));
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC });
  assert.equal(userOrders(store).length, 1); assert.equal(store.docs.get('/pay/' + ID).data.ow, 1);
  assert.equal(m.fetch.calls.length, 1);
});
test('verify: keeps existing orders and creates a missing user document', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store);
  await m.store.put('/users/' + DOC, { email: 'demo@example.com', o: { orders: [{ id: 'old' }], projects: [1] } }, null);
  await m.pay.verify(ID);
  const d = m.store.docs.get('/users/' + DOC).data; assert.equal(d.o.orders.length, 2); assert.deepEqual(d.o.projects, [1]); assert.equal(d.o.orders[0].id, 'old');
  const n = mk({ GetSessionStatus: PAID }); await seedPay(n.store); await n.pay.verify(ID);
  assert.equal(n.store.docs.get('/users/' + DOC).data.email, 'demo@example.com'); assert.equal(userOrders(n.store).length, 1);
});
test('verify: a user document at the cap is left alone', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store);
  await m.store.put('/users/' + DOC, { email: 'demo@example.com', o: { big: 'x'.repeat(950000) } }, null);
  const before = JSON.stringify(m.store.docs.get('/users/' + DOC));
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC });
  assert.equal(m.store.docs.get('/pay/' + ID).data.ow, undefined);
  assert.equal(JSON.stringify(m.store.docs.get('/users/' + DOC)), before);
  assert.ok(m.logs.some((x) => x[0] === 'pay order not written' && x[1] === 'cap'));
});
test('verify: Z-Credit down gives 502 and changes nothing', async () => {
  for (const rep of [new Error('down'), { _st: 500 }]) {
    const m = mk({ GetSessionStatus: rep }); await seedPay(m.store);
    assert.deepEqual(await m.pay.verify(ID), { code: 502 });
    assert.equal(m.store.docs.get('/pay/' + ID).data.st, 'pending');
  }
});
test('memStore preconditions', async () => {
  const s = memStore();
  assert.equal(await s.get('/a'), null);
  assert.equal(await s.put('/a', { x: 1 }, null), true);
  assert.equal(await s.put('/a', { x: 2 }, null), false);
  const g = await s.get('/a');
  assert.equal(await s.put('/a', { x: 3 }, g.ut), true);
  assert.equal(await s.put('/a', { x: 4 }, g.ut), false);
  assert.equal(await s.put('/b', { x: 1 }, 'zz'), false);
  assert.equal((await s.get('/a')).data.x, 3);
});

test('verify: two at once race the order append and still write one order', async () => {
  const store = memStore(), get = store.get;
  store.get = async (p) => { const r = await get(p); await new Promise(setImmediate); return r; };
  const m = mk({}, { store }); await seedPay(store, { st: 'paid', ref: 'R1' });
  await Promise.all([m.pay.verify(ID), m.pay.verify(ID)]);
  assert.equal(userOrders(store).length, 1); assert.equal(store.docs.get('/pay/' + ID).data.ow, 1);
});
test('verify: an order that left pending is never asked about again, whatever the clock says', async () => {
  const m = mk({ GetSessionStatus: PAID }); await seedPay(m.store);
  m.at(0); await m.pay.verify(ID); m.at(1); await m.pay.verify(ID); // paid at once, then the entry must not delay anything
  assert.equal(m.fetch.calls.length, 1);
  const p = mk({ GetSessionStatus: (n) => (n === 1 ? PENDING : PAID) }); await seedPay(p.store);
  p.at(0); await p.pay.verify(ID); p.at(5000); assert.equal((await p.pay.verify(ID)).st, 'paid');
  p.at(5001); await p.pay.verify(ID); assert.equal(p.fetch.calls.length, 2);
});

// ---- routes
const OWN = (e, n) => typeof n === 'string' && n.startsWith('u/demo/'), DIDF = () => DOC;
const jsonOut = (res, c, o) => { res.writeHead(c, { 'content-type': 'application/json' }); res.end(JSON.stringify(o)); };
const SES = { email: 'demo@example.com', name: 'Demo' };
function rt(replies, o = {}) {
  const m = mk(replies, o), audits = [], clk = { t: Date.parse('2026-12-16T10:00:00Z') };
  const h = routes({ pay: o.pay || m.pay, now: () => clk.t, readBody: async (req) => { if (req.body instanceof Error) throw req.body; return req.body; }, json: jsonOut, ownsPhoto: OWN, docIdOf: DIDF, audit: async (...a) => { audits.push(a); } });
  return { ...m, h, audits, clk };
}
async function call(r, { method = 'GET', path, body, s = null }) {
  const req = { method, url: path, headers: { host: 'app.test' }, body }, res = { code: 0, headers: {}, text: '', writeHead(c, hd) { this.code = c; this.headers = hd || {}; }, end(t) { this.text = t || ''; } };
  const handled = await r.h(req, res, new URL(path, 'http://x'), s);
  return { handled, res };
}
const stub = () => ({ info: () => ({ on: true, price: 149 }), start: async () => ({ code: 200, id: ID, url: 'https://pay.test/s/S1' }), verify: async () => ({ code: 404 }) });
const startBody = JSON.stringify({ photos: ['u/demo/a.jpg'] });

test('routes: unrelated paths are not handled', async () => {
  const r = rt({});
  for (const [method, path] of [['GET', '/api/me'], ['GET', '/'], ['POST', '/api/rank'], ['GET', '/api/pay/other'], ['GET', '/pay/other']]) {
    const x = await call(r, { method, path, s: SES }); assert.equal(x.handled, false); assert.equal(x.res.code, 0);
  }
  const w = await call(r, { method: 'POST', path: '/api/pay/info', s: SES }); assert.equal(w.handled, false);
});
test('routes: info needs no session', async () => {
  const x = await call(rt({}), { path: '/api/pay/info' });
  assert.equal(x.handled, true); assert.equal(x.res.code, 200); assert.deepEqual(JSON.parse(x.res.text), { on: true, price: 149 });
});
test('routes: start needs a session and owned photos', async () => {
  const r = rt({ CreateSession: CREATE });
  assert.equal((await call(r, { method: 'POST', path: '/api/pay/start', body: startBody })).res.code, 401);
  assert.equal((await call(r, { method: 'POST', path: '/api/pay/start', body: JSON.stringify({ photos: ['u/other/a.jpg'] }), s: SES })).res.code, 400);
  assert.equal((await call(r, { method: 'POST', path: '/api/pay/start', body: 'x', s: SES })).res.code, 400);
  assert.equal((await call(r, { method: 'POST', path: '/api/pay/start', body: JSON.stringify({ photos: 'u/demo/a.jpg' }), s: SES })).res.code, 400);
  assert.equal((await call(r, { method: 'POST', path: '/api/pay/start', body: new Error('big'), s: SES })).res.code, 400);
  assert.equal(r.fetch.calls.length, 0);
  const x = await call(r, { method: 'POST', path: '/api/pay/start', body: startBody, s: SES });
  assert.equal(x.res.code, 200); assert.deepEqual(JSON.parse(x.res.text), { id: ID, url: 'https://pay.test/s/S1' });
  assert.ok(r.fetch.calls[0].body.SuccessUrl.startsWith('https://app.test/'));
  assert.equal(r.store.docs.get('/pay/' + ID).data.docId, DOC);
});
test('routes: start answers 503 when off, 502 when Z-Credit or the store fails', async () => {
  assert.equal((await call(rt({}, { key: '' }), { method: 'POST', path: '/api/pay/start', body: startBody, s: SES })).res.code, 503);
  assert.equal((await call(rt({ CreateSession: { _st: 500 } }), { method: 'POST', path: '/api/pay/start', body: startBody, s: SES })).res.code, 502);
  const store = memStore(); store.put = async () => { throw new Error('fs down'); };
  assert.equal((await call(rt({ CreateSession: CREATE }, { store }), { method: 'POST', path: '/api/pay/start', body: startBody, s: SES })).res.code, 502);
  const p = stub(); p.start = async () => { throw new Error('boom'); };
  assert.equal((await call(rt({}, { pay: p }), { method: 'POST', path: '/api/pay/start', body: startBody, s: SES })).res.code, 502);
});
test('routes: start limits', async () => {
  const r = rt({}, { pay: stub() }), go = (email) => call(r, { method: 'POST', path: '/api/pay/start', body: startBody, s: { email } });
  for (let i = 0; i < 10; i++) assert.equal((await go('a@example.com')).res.code, 200);
  assert.equal((await go('a@example.com')).res.code, 429);
  assert.equal((await go('b@example.com')).res.code, 200);
  r.clk.t += 86400000; assert.equal((await go('a@example.com')).res.code, 200);
  const q = rt({}, { pay: stub() }), g2 = (email) => call(q, { method: 'POST', path: '/api/pay/start', body: startBody, s: { email } });
  for (let i = 0; i < 200; i++) assert.equal((await g2('u' + i + '@example.com')).res.code, 200);
  assert.equal((await g2('late@example.com')).res.code, 429);
});
test('routes: status is owner-only', async () => {
  const r = rt({ GetSessionStatus: PENDING }); await seedPay(r.store);
  const x = await call(r, { path: '/api/pay/status?o=' + ID, s: SES }); assert.equal(x.res.code, 200); assert.deepEqual(JSON.parse(x.res.text), { st: 'pending', id: ID });
  assert.equal((await call(r, { path: '/api/pay/status?o=' + ID })).res.code, 401);
  assert.equal((await call(r, { path: '/api/pay/status?o=zz', s: SES })).res.code, 404);
  assert.equal((await call(r, { path: '/api/pay/status', s: SES })).res.code, 404);
  const o = rt({ GetSessionStatus: PENDING }); await seedPay(o.store, { docId: 'e'.repeat(40) });
  assert.equal((await call(o, { path: '/api/pay/status?o=' + ID, s: SES })).res.code, 404);
  const n = rt({}); assert.equal((await call(n, { path: '/api/pay/status?o=' + ID, s: SES })).res.code, 404);
  const d = rt({ GetSessionStatus: new Error('down') }); await seedPay(d.store);
  assert.equal((await call(d, { path: '/api/pay/status?o=' + ID, s: SES })).res.code, 502);
  const st = memStore(), g = st.get; const e = rt({}, { store: st }); await seedPay(st); st.get = async () => { throw new Error('fs down'); };
  assert.equal((await call(e, { path: '/api/pay/status?o=' + ID, s: SES })).res.code, 502); st.get = g;
});
test('routes: callback verifies by the stored session only', async () => {
  const r = rt({ GetSessionStatus: PAID }); await seedPay(r.store);
  const x = await call(r, { method: 'POST', path: '/pay/cb', body: JSON.stringify({ UniqueID: ID, SessionId: 'FORGED', Total: '1' }) });
  assert.equal(x.res.code, 200); assert.equal(x.res.text, 'ok');
  assert.equal(r.fetch.calls.length, 1); assert.equal(r.fetch.calls[0].body.SessionId, 'S1');
  assert.equal(userOrders(r.store)[0].total, 149);
  assert.ok(r.audits.some((a) => a[0] === 'zcredit' && a[1] === 'system' && a[2] === 'pay paid ' + ID));
  const g = rt({}); const y = await call(g, { method: 'POST', path: '/pay/cb', body: 'garbage' }); assert.equal(y.res.code, 200); assert.equal(g.fetch.calls.length, 0);
  const u = await call(g, { method: 'POST', path: '/pay/cb', body: JSON.stringify({ UniqueID: ID }) }); assert.equal(u.res.code, 200); assert.equal(g.fetch.calls.length, 0);
  const d = rt({ GetSessionStatus: new Error('down') }); await seedPay(d.store);
  assert.equal((await call(d, { method: 'POST', path: '/pay/cb', body: JSON.stringify({ UniqueID: ID }) })).res.code, 500);
  const big = await call(g, { method: 'POST', path: '/pay/cb', body: new Error('big') }); assert.equal(big.res.code, 413);
  const st = memStore(), e = rt({}, { store: st }); st.get = async () => { throw new Error('fs down'); };
  assert.equal((await call(e, { method: 'POST', path: '/pay/cb', body: JSON.stringify({ UniqueID: ID }) })).res.code, 500);
});
test('routes: done and cancel pages', async () => {
  const r = rt({ GetSessionStatus: PAID }); await seedPay(r.store);
  const a = await call(r, { path: '/pay/done?o=' + ID });
  assert.equal(a.res.code, 200); assert.equal(a.res.headers['cache-control'], 'no-store'); assert.match(a.res.headers['content-type'], /text\/html/);
  assert.ok(a.res.text.includes('התשלום התקבל') && a.res.text.includes('smileyon://auth/pay?o=' + ID) && a.res.text.includes('dir="rtl"') && a.res.text.includes('<script>'));
  const p = rt({ GetSessionStatus: PENDING }); await seedPay(p.store);
  const b = await call(p, { path: '/pay/done?o=' + ID }); assert.ok(b.res.text.includes('התשלום עדיין בבדיקה') && !b.res.text.includes('התשלום התקבל'));
  const bad = await call(p, { path: '/pay/done?o=' + encodeURIComponent('<script>alert(1)</script>') });
  assert.equal(bad.res.code, 200); assert.ok(bad.res.text.includes('התשלום עדיין בבדיקה')); assert.equal(bad.res.text.includes('<script>alert'), false); assert.equal(bad.res.text.includes('alert'), false);
  assert.ok(bad.res.text.includes('smileyon://auth/pay"') && !bad.res.text.includes('?o='));
  const st = memStore(), e = rt({}, { store: st }); st.get = async () => { throw new Error('fs down'); };
  const f = await call(e, { path: '/pay/done?o=' + ID }); assert.equal(f.res.code, 200); assert.ok(f.res.text.includes('התשלום עדיין בבדיקה'));
  const n0 = r.fetch.calls.length;
  const c = await call(r, { path: '/pay/cancel?o=' + ID });
  assert.equal(c.res.code, 200); assert.equal(c.res.headers['cache-control'], 'no-store'); assert.ok(c.res.text.includes('התשלום לא הושלם') && c.res.text.includes('smileyon://auth/pay?o=' + ID + '&c=1'));
  assert.equal(r.fetch.calls.length, n0);
  const c2 = await call(r, { path: '/pay/cancel?o=%3Cb%3E' }); assert.equal(c2.res.text.includes('<b>'), false);
});
test('routes: callback and pages have separate 2000 a day counters', async () => {
  const r = rt({});
  for (let i = 0; i < 2000; i++) assert.equal((await call(r, { path: '/pay/cancel?o=' + ID })).res.code, 200);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: '{}' })).res.code, 200);
  const c = await call(r, { path: '/pay/cancel?o=' + ID });
  assert.equal(c.res.code, 429); assert.match(c.res.headers['content-type'], /text\/html/); assert.ok(c.res.text.includes('יותר מדי בקשות, נסו שוב מאוחר יותר') && c.res.text.includes('dir="rtl"') && !c.res.text.includes('<a'));
  const d = await call(r, { path: '/pay/done?o=' + ID }); assert.equal(d.res.code, 429); assert.ok(d.res.text.includes('יותר מדי בקשות'));
  r.clk.t += 86400000; assert.equal((await call(r, { path: '/pay/cancel?o=' + ID })).res.code, 200);
});
test('routes: the 2001st callback is 429', async () => {
  const r = rt({});
  for (let i = 0; i < 2000; i++) assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: '{}' })).res.code, 200);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: '{}' })).res.code, 429);
  assert.equal((await call(r, { path: '/pay/cancel?o=' + ID })).res.code, 200);
  r.clk.t += 86400000; assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: '{}' })).res.code, 200);
});
const CB = JSON.stringify({ UniqueID: ID });
test('routes: callback answers 500 while the order is pending, also when throttled', async () => {
  const r = rt({ GetSessionStatus: PENDING }); await seedPay(r.store);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: CB })).res.code, 500);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: CB })).res.code, 500);
  assert.equal(r.fetch.calls.length, 1);
});
test('routes: callback 500 when the order append failed, repaired later with 200; cap is 200', async () => {
  const store = memStore(), put = store.put; let thrown = false;
  store.put = async (p, d, u) => { if (p.startsWith('/users/') && !thrown) { thrown = true; throw new Error('boom'); } return put(p, d, u); };
  const r = rt({ GetSessionStatus: PAID }, { store }); await seedPay(store);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: CB })).res.code, 500);
  assert.equal((await call(r, { method: 'POST', path: '/pay/cb', body: CB })).res.code, 200);
  assert.equal(userOrders(store).length, 1);
  const c = rt({ GetSessionStatus: PAID }); await seedPay(c.store);
  await c.store.put('/users/' + DOC, { email: 'demo@example.com', o: { big: 'x'.repeat(950000) } }, null);
  assert.equal((await call(c, { method: 'POST', path: '/pay/cb', body: CB })).res.code, 200);
});
test('verify: the throttle entry is kept when the state write did not succeed', async () => {
  const store = memStore(), put = store.put;
  store.put = async (p, d, u) => p.startsWith('/pay/') && d.st !== 'pending' ? false : put(p, d, u);
  const m = mk({ GetSessionStatus: PAID }, { store }); await seedPay(store);
  const r = await m.pay.verify(ID);
  assert.deepEqual(r, { code: 200, st: 'pending', docId: DOC }); assert.equal(m.fetch.calls.length, 1);
});
test('routes: the pending page also tries the app link once on load', async () => {
  const p = rt({ GetSessionStatus: PENDING }); await seedPay(p.store);
  const b = await call(p, { path: '/pay/done?o=' + ID });
  assert.ok(b.res.text.includes('התשלום עדיין בבדיקה') && b.res.text.includes('<script>location.href=' + JSON.stringify('smileyon://auth/pay?o=' + ID) + '</script>'));
  const bad = await call(p, { path: '/pay/done?o=zz' }); assert.equal(bad.res.text.includes('<script>'), false);
});
test('fsStore: paths, formats and preconditions', async () => {
  const calls = []; let reply = { status: 200, body: {} };
  const fetch = async (url, o) => { calls.push({ url, o }); return { ok: reply.status >= 200 && reply.status < 300, status: reply.status, json: async () => reply.body }; };
  const st = fsStore({ fetch, tok: async () => 'T', fsb: 'https://fs.test/docs' });
  assert.equal(await st.put('/pay/x', { a: 1 }, null), true);
  assert.equal(calls[0].url, 'https://fs.test/docs/pay/x?currentDocument.exists=false'); assert.equal(calls[0].o.method, 'PATCH');
  assert.equal(calls[0].o.headers.authorization, 'Bearer T'); assert.equal(JSON.parse(calls[0].o.body).fields.d.stringValue, '{"a":1}');
  await st.put('/users/u', { email: 'demo@example.com', o: { orders: [] } }, 'T1');
  const f = JSON.parse(calls[1].o.body).fields;
  assert.ok(calls[1].url.endsWith('/users/u?currentDocument.updateTime=T1'));
  assert.equal(f.data.stringValue, '{"v":1,"o":{"orders":[]}}'); assert.equal(f.email.stringValue, 'demo@example.com'); assert.ok(/^\d+$/.test(f.ts.integerValue));
  await st.put('/users/u', { email: 'demo@example.com', o: {} }, '2026-12-16T10:00:00.123456Z');
  assert.ok(calls[2].url.endsWith('updateTime=' + encodeURIComponent('2026-12-16T10:00:00.123456Z')));
  reply = { status: 200, body: { fields: { data: { stringValue: '{"v":1,"o":{"orders":[1]}}' }, email: { stringValue: 'demo@example.com' } }, updateTime: 'T1' } };
  assert.deepEqual(await st.get('/users/u'), { data: { email: 'demo@example.com', o: { orders: [1] } }, ut: 'T1' });
  assert.equal(calls[3].url, 'https://fs.test/docs/users/u'); assert.equal(calls[3].o.headers.authorization, 'Bearer T');
  reply = { status: 200, body: { fields: { d: { stringValue: '{"st":"pending"}' } }, updateTime: 'T2' } };
  assert.deepEqual(await st.get('/pay/x'), { data: { st: 'pending' }, ut: 'T2' });
  reply = { status: 404, body: {} }; assert.equal(await st.get('/users/u'), null);
  for (const c of [409, 400, 412]) { reply = { status: c, body: {} }; assert.equal(await st.put('/pay/x', {}, 'T'), false); }
  reply = { status: 500, body: {} }; await assert.rejects(() => st.put('/pay/x', {}, 'T')); await assert.rejects(() => st.get('/pay/x'));
});
