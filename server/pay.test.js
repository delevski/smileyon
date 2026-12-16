const test = require('node:test');
const assert = require('node:assert/strict');
const { mkPay, okId, parseCb, memStore } = require('./pay.js');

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
  assert.deepEqual(k.logs[0], ['pay start', 5]);
  const full = mk({ CreateSession: CREATE }); await full.pay.start(a);
  assert.deepEqual(await full.pay.start(a), { code: 502 }); // same id again: document exists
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
  assert.deepEqual(await m.pay.verify(ID), { code: 200, st: 'paid', docId: DOC });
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
