# Z-Credit Checkout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The cart's "המשך להזמנה" button opens Z-Credit's hosted payment page in the phone's browser, and a payment the server has verified becomes a paid order.

**Architecture:** A new server file `server/pay.js` holds all payment logic with its dependencies injected (fetch, a small Firestore store, clock), so it runs under `node --test` with fakes; `server.js` only wires it in. The app gets three API calls, a small payment state in `AppState`, and a new cart button and status card. The Z-Credit key exists only as the server variable `ZC_KEY`.

**Tech Stack:** Node (CommonJS, zero npm dependencies, built-in `node --test`), Firestore REST, Flutter/Dart (`url_launcher`, `app_links`, `shared_preferences`, all already in `pubspec.yaml`).

**Spec:** `docs/superpowers/specs/2026-12-16-zcredit-checkout-design.md`. Read it first; this plan does not repeat its reasoning.

## Global Constraints

- Work on a new local branch `zcredit-checkout` from `main`. No push, no deploy, no Cloud Build, no APK: each needs the owner's own approval.
- The Z-Credit key, terminal number and password never appear in code, tests, commits, logs or chat. Tests use the literal `'test-key'`. Do not read or print any secret.
- `server.js` and `pay.js`: plain CommonJS, no `require` of an npm package. Match the dense style of `server.js`.
- No amount, price or order state is ever taken from the app or from a request body.
- From Z-Credit's callback only `UniqueID` is read. Never store or log card digits, token, holder id, name, phone or email from it. Logs carry no personal data.
- App UI text is Hebrew RTL only. Test data is fictional (`demo.dart`, object names like `u/demo/a.jpg`).
- Z-Credit facts (URLs, field names) come from the docs as read on 16 December 2026 and are unverified against a live call. Nothing in this plan calls Z-Credit; do not claim otherwise in commit messages or docs.
- Do not enter card details anywhere.
- App version becomes `0.12.2+21`; the header label `v0.12.2 (21)`.
- Flutter binary: `~/development/flutter/bin/flutter`. Local Node is 18 (`node --test` and global `fetch` exist).

## Review Focus

1. Two taps on the button before the first answer: one session is created, not two (Task 3).
2. The process is killed while the browser is open: on the next start the saved order is checked and the card appears (Task 3).
3. The callback and the done page arrive together: exactly one order is appended and the pay document ends `paid` with `ow` set (Task 1).
4. A request to `/pay/cb`, `/pay/done` or `/api/pay/status` with a malformed or unknown order id, or a garbage body: no Firestore write, no Z-Credit call, no crash (Tasks 1, 2).
5. The customer logs out, or signs in as someone else, between paying and returning: the status call answers 404, the app drops the saved order and shows no card (Tasks 2, 3).
6. No network when the app returns: the card says "התשלום בבדיקה" with "בדקו שוב", and the saved order is kept (Task 3).

---

### Task 1: Payment core (`server/pay.js`)

**Files:**
- Create: `server/pay.js`
- Test: `server/pay.test.js`

**Interfaces:**
- Produces: `module.exports = { mkPay, okId, parseCb, memStore }`.
  - `okId(id: any): boolean` true only for a string matching `/^[a-f0-9]{20}$/`.
  - `parseCb(text: string): string|null` returns the body's `UniqueID` (also accepts `UniqueId`) from JSON, or, when JSON parsing fails, from a form-encoded body; null otherwise.
  - Store interface (the real one is built in Task 2): `get(path): Promise<{data: object, ut: string}|null>`; `put(path, data, ut): Promise<boolean>` where `ut` is the `ut` returned by `get` (write only if unchanged) or `null` (write only if the document does not exist); returns false when the precondition fails.
  - `memStore(): store & { docs: Map<string, {data, ut}> }`, an in-memory store with the same precondition behaviour, for tests.
  - `mkPay({ fetch, store, key, price, zcBase, now, rnd, log })` returns:
    - `info(): {on: boolean, price: number}`; `on` is true only when `key` is a non-empty string and `price` is a finite number > 0. `price` 0 when off.
    - `start({email, docId, photos, base}): Promise<{code: number, id?: string, url?: string}>`
    - `verify(id): Promise<{code: number, st?: 'pending'|'paid'|'review', docId?: string}>`
  - `rnd(): string` returns hex; `now(): number` ms; `log(...args)`.
- Paths: pay documents at `/pay/<id>`, user documents at `/users/<docId>`.
- Pay document data: `{docId, email, amt, photos, sid, st, ts, ow?, ref?}`.
- User document data: `{email, o}` where `o` is the object stored today under `{v:1,o}` (the store in Task 2 does the wrapping).

Behaviour to implement:

- `start`: when `info().on` is false, `{code: 503}`. `photos` must be an array of 1 to 400 strings, else `{code: 400}` (ownership is checked by the caller in Task 2). `id = rnd().slice(0, 20)`. POST `zcBase + '/CreateSession'` with header `Content-Type: application/json; charset=utf-8` and body `{Key: key, Local: 'He', UniqueId: id, SuccessUrl: base + '/pay/done?o=' + id, CancelUrl: base + '/pay/cancel?o=' + id, CallbackUrl: base + '/pay/cb', CartItems: [{Amount: price, Currency: 'ILS', Name: 'ספר תמונות SmileyON', Quantity: 1}]}`. On a non-2xx answer, `HasError` true, or a missing `SessionId`/`SessionUrl`: `log('pay start', ReturnCode)` and `{code: 502}`. `SessionUrl` must start with `https://`, else 502. Then `store.put('/pay/' + id, {docId, email, amt: price, photos, sid, st: 'pending', ts: now()}, null)`; false gives 502. Returns `{code: 200, id, url}`.
- `verify(id)`:
  1. `!okId(id)` gives `{code: 404}` with no store access. No document gives `{code: 404}`.
  2. State `pending`: at most one Z-Credit call per 5000 ms per id (an in-memory `Map` inside `mkPay`; a throttled call returns `{code: 200, st: 'pending', docId}`). POST `zcBase + '/GetSessionStatus'` with `{Key: key, SessionId: <sid from the document>}`. A thrown or non-2xx answer gives `{code: 502}`. `HasError` true or `TransactionSuccess !== true` gives `{code: 200, st: 'pending', docId}`. Otherwise parse `CallBackJSON` (a string; a parse failure is treated as no total): `Total` read with `Number()`; `st = 'review'` when it is finite and `Math.abs(Total - amt) >= 0.005`, else `'paid'`; `ref = String(ReferenceNumber || '').slice(0, 40)`. On the first success in the process, `log('pay cb shape', <field name: typeof value pairs only>)`. `store.put('/pay/' + id, {...doc, st, ref}, ut)`; when it returns false, read the document again and continue from its state.
  3. State `paid` or `review` without `ow`: append the order (below), then `store.put('/pay/' + id, {...doc, ow: 1}, ut)`. An append that cannot be done gives `{code: 200, st, docId}` anyway (the next verify retries) after `log('pay order not written', reason)`.
  4. Returns `{code: 200, st, docId}`.
- Append: up to 3 tries of: `store.get('/users/' + docId)`; when missing start from `{email, o: {}}` with `ut` null; when `o.orders` already has this id, done; push the order; when `JSON.stringify({v: 1, o}).length > 950000` stop with reason `'cap'`; `store.put(path, data, ut)`; true ends, false retries.
- **Room for later pricing (owner, 16 December 2026: payment per number of pages and for shipping will come later; neither is built now).** The cart lines come from one function inside `mkPay`, `lines(): {Name, Amount, Quantity}[]`, today returning the single book line; `CartItems` is `lines()` with `Currency: 'ILS'` added, and `amt` is the sum of `Amount * Quantity` over them. Nothing else in `start` or `verify` may assume one line. No page count or shipping input is added now.
- The order:

```js
{ id, created: doc.ts, status: st, total: doc.amt, email: doc.email, src: 'app', photos: doc.photos, payRef: doc.ref,
  notes: st === 'review' ? ['סכום התשלום שונה מהמחיר'] : [], history: [{ ts: now(), status: st }],
  detail: { name: 'ספר תמונות', sub: doc.amt, disc: 0, shipping: 0, vat: 0 },
  project: { id, created: doc.ts, updated: doc.ts, photos: [], selected: [], cover: '', settings: { title: 'ספר תמונות', qty: 1 }, confidence: 0, flags: [], captions: {}, sections: {} } }
```

  (`detail` and `project` exist only so the leftover web wizard, which reads `o.project.settings.title`, `o.project.settings.qty` and `o.detail.*`, does not throw on this order.)

- [ ] **Step 1: Create the branch**

Run: `git checkout -b zcredit-checkout`

- [ ] **Step 2: Write the failing tests** in `server/pay.test.js` (`node:test`, `node:assert/strict`). A helper `zc(replies)` builds a fake `fetch` that records `{url, body}` per call and answers from `replies` keyed by the URL's last path segment. `rnd` returns `'ab'.repeat(24)`, so the id is `'abababababababababab'`. `price` 149, `key` `'test-key'`, `zcBase` `'https://zc.test/api'`.

```js
test('okId', () => { assert.equal(okId('abababababababababab'), true); for (const x of ['', 'ABABABABABABABABABAB', 'abab', 'ab'.repeat(10) + '/', null, 5]) assert.equal(okId(x), false); });
test('parseCb reads JSON and form bodies', () => {
  assert.equal(parseCb('{"UniqueID":"abababababababababab","CardNum":"1111"}'), 'abababababababababab');
  assert.equal(parseCb('SessionId=x&UniqueID=abababababababababab'), 'abababababababababab');
  for (const x of ['', 'not json', '{"a":1}', '[1,2]']) assert.equal(parseCb(x), null);
});
test('info is off without a key or a price', () => { /* key '' -> {on:false,price:0}; price NaN, 0, -5 -> off; 'test-key' + 149 -> {on:true,price:149} */ });
test('start sends the server price and stores a pending document', async () => {
  // reply CreateSession: {HasError:false, SessionId:'S1', SessionUrl:'https://pay.test/s/S1'}
  // r = start({email:'demo@example.com', docId:'d'.repeat(40), photos:['u/demo/a.jpg'], base:'https://app.test'})
  // r deepEqual {code:200, id:'abababababababababab', url:'https://pay.test/s/S1'}
  // sent body: Key 'test-key', UniqueId = id, CartItems deepEqual [{Amount:149,Currency:'ILS',Name:'ספר תמונות SmileyON',Quantity:1}],
  //   SuccessUrl 'https://app.test/pay/done?o='+id, CancelUrl 'https://app.test/pay/cancel?o='+id, CallbackUrl 'https://app.test/pay/cb', Local 'He'
  // store.docs.get('/pay/'+id).data: st 'pending', sid 'S1', amt 149, photos ['u/demo/a.jpg']
});
test('start refuses bad input and Z-Credit errors', async () => { /* photos [] -> 400; 401 strings -> 400; not an array -> 400; off -> 503; HasError true -> 502 and no document; SessionUrl 'http://x' -> 502; fetch throws -> 502 */ });
test('verify: malformed or unknown id touches nothing', async () => { /* 'x' -> {code:404}, fetch calls 0, store.get calls 0; a valid unknown id -> 404, fetch calls 0 */ });
test('verify: not paid yet stays pending', async () => { /* GetSessionStatus {HasError:false,TransactionSuccess:false} -> st 'pending', no user document */ });
test('verify: paid writes one order and sets ow', async () => {
  // GetSessionStatus {HasError:false,TransactionSuccess:true,CallBackJSON: JSON.stringify({Total:'149.00',ReferenceNumber:'R77',CardNum:'1111',Token:'tok',HolderId:'123'})}
  // sent body deepEqual {Key:'test-key', SessionId:'S1'}
  // result st 'paid'; pay doc st 'paid', ow 1, ref 'R77'
  // user doc o.orders length 1: id, status 'paid', total 149, payRef 'R77', photos, history[0].status 'paid', project.settings.title 'ספר תמונות'
  // JSON.stringify of both documents contains none of '1111', 'tok', '"123"'
  // a second verify: fetch not called again, orders still length 1
});
test('verify: a different total goes to review with a note', async () => { /* Total 1 -> st 'review', order status 'review', notes ['סכום התשלום שונה מהמחיר'] */ });
test('verify: an unreadable total counts as paid', async () => { /* CallBackJSON 'garbage' -> 'paid'; CallBackJSON {} -> 'paid' */ });
test('verify: Z-Credit is asked at most once per 5 s per order', async () => { /* pending reply; verify twice at now=0 and now=4999 -> 1 fetch; at now=5000 -> 2 */ });
test('verify: two at once write one order', async () => { /* await Promise.all([verify(id), verify(id)]) -> orders length 1, pay doc ow 1 */ });
test('verify: a failed order write is repaired by the next verify', async () => { /* store whose put to /users/... throws once: first verify -> st 'paid', no ow; second verify -> order written, ow 1, no second GetSessionStatus call */ });
test('verify: keeps existing orders and creates a missing user document', async () => { /* seed user doc with o.orders [{id:'old'}] and o.projects [1] -> after: both kept, 2 orders; without a seed -> document created with email */ });
test('verify: a user document at the cap is left alone', async () => { /* seed o.big = 'x'.repeat(950000) -> st 'paid', no ow, user doc unchanged */ });
test('verify: Z-Credit down gives 502 and changes nothing', async () => { /* fetch throws -> {code:502}; pay doc still pending */ });
```

Write each commented test out in full with those values.

- [ ] **Step 3: Run the tests and see them fail**

Run: `node --test server/pay.test.js`
Expected: FAIL, `Cannot find module './pay.js'`.

- [ ] **Step 4: Implement `server/pay.js`** as specified above (`okId`, `parseCb`, `memStore`, `mkPay`).

- [ ] **Step 5: Run the tests**

Run: `node --test server/pay.test.js`
Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add server/pay.js server/pay.test.js
git commit -m "feat(server): Z-Credit payment core with verified orders (not wired, not deployed)"
```

---

### Task 2: Routes, limits, Firestore store, wiring

**Files:**
- Modify: `server/pay.js`, `server/pay.test.js`
- Modify: `server/server.js` (next to the `/album` branch around line 138, and in `api()` before the `if (!s) return json(res, 401, {})` line)
- Modify: `server/Dockerfile` (add `COPY pay.js ./` after `COPY server.js ./`)

**Interfaces:**
- Consumes: `mkPay`, `okId`, `parseCb` from Task 1.
- Produces, added to `module.exports`:
  - `fsStore({fetch, tok, fsb}): store`. `tok(): Promise<string>`, `fsb` the Firestore documents base URL. Documents under `/pay/` are stored as `{fields: {d: {stringValue: JSON}}}`; documents under `/users/` in the existing format `{fields: {data: {stringValue: JSON.stringify({v: 1, o})}, ts: {integerValue}, email: {stringValue}}}`. `get` returns `ut` = the document's `updateTime`. `put` sends `PATCH <fsb><path>?currentDocument.updateTime=<ut>` or `?currentDocument.exists=false` when `ut` is null; HTTP 400, 409 and 412 return false; any other non-2xx throws. (Which status Firestore's REST API gives for a failed precondition is not verified; all three are treated the same.)
  - `routes({pay, now, readBody, json, ownsPhoto, docIdOf, audit}): async (req, res, U, s) => boolean`, true when the request was answered. `s` is the session object or null; `ownsPhoto(email, name): boolean`; `docIdOf(email): string` (40 hex).
- HTTP contract (the app in Task 3 relies on it):
  - `GET /api/pay/info` -> 200 `{on, price}`. No session.
  - `POST /api/pay/start` body `{photos: string[]}` -> 200 `{id, url}`; 401 without a session; 400 bad photos or a photo the caller does not own; 429 over a limit; 503 payment off; 502 Z-Credit or Firestore failed.
  - `GET /api/pay/status?o=<id>` -> 200 `{st, id}`; 401 without a session; 404 when the id is malformed, unknown, or belongs to another user (`docId` differs from `docIdOf(s.email)`); 502.
  - `POST /pay/cb` -> 200 `ok` when `verify` answers 200 or 404, or the body has no usable id; 500 when verify answers 502 or throws. Body limit 16384 bytes (over it: 413).
  - `GET /pay/done?o=<id>`, `GET /pay/cancel?o=<id>` -> 200 HTML, `cache-control: no-store`.
- Limits, in-process, reset when the UTC date changes: `/api/pay/start` 10 per email and 200 overall per day; `/pay/cb` + `/pay/done` + `/pay/cancel` 2000 per day together, then 429.

Pages (`lang="he" dir="rtl"`, same inline look as the sign-in return page at `server.js:46`), no personal data, the id inserted only after `okId`:

- done, verify says `paid` or `review`: heading "התשלום התקבל", button "חזרה לאפליקציה" to `smileyon://auth/pay?o=<id>`, and a script that opens the same link once on load.
- done, anything else (pending, 404, 502, bad id): heading "התשלום עדיין בבדיקה", text "אפשר לחזור לאפליקציה, הסטטוס יתעדכן שם.", the same button (link without `o` when the id is not valid).
- cancel: heading "התשלום לא הושלם", button to `smileyon://auth/pay?o=<id>&c=1`. Cancel never calls `verify`.

On a `verify` that returns `paid` or `review`, `routes` calls `audit('zcredit', 'system', 'pay ' + st + ' ' + id)` (duplicates across callers are acceptable).

- [ ] **Step 1: Write the failing tests** (appended to `server/pay.test.js`). A helper `call(h, {method, path, body, s})` builds a minimal `req` (`method`, `url`, `headers: {host: 'app.test'}`), a `res` recording `code`, `headers`, `text`, and `U = new URL(path, 'http://x')`; `readBody` returns `body`. `ownsPhoto = (e, n) => n.startsWith('u/demo/')`, `docIdOf = () => 'd'.repeat(40)`.

```js
test('routes: unrelated paths are not handled', async () => { /* GET /api/me, GET /, POST /api/rank -> false, res untouched */ });
test('routes: info needs no session', async () => { /* s null -> 200 {on:true, price:149} */ });
test('routes: start needs a session and owned photos', async () => { /* s null -> 401; photos ['u/other/a.jpg'] -> 400 and no fetch; body 'x' -> 400; ok -> 200 {id,url} and SuccessUrl starts with 'https://app.test/' */ });
test('routes: start limits', async () => { /* 10 ok for one email, 11th -> 429; next UTC day -> 200 again; 200 overall across emails, 201st -> 429 */ });
test('routes: status is owner-only', async () => { /* own pending -> 200 {st:'pending', id}; pay doc with another docId -> 404; bad id -> 404; s null -> 401 */ });
test('routes: callback verifies by the stored session only', async () => {
  // body {"UniqueID": id, "SessionId":"FORGED", "Total":"1"} with GetSessionStatus paid -> 200; the GetSessionStatus body has SessionId 'S1'; order total 149
  // body 'garbage' -> 200, no fetch; unknown valid id -> 200, no fetch; Z-Credit down -> 500
});
test('routes: done and cancel pages', async () => {
  // done paid: contains 'התשלום התקבל' and 'smileyon://auth/pay?o=' + id; header cache-control no-store
  // done pending: 'התשלום עדיין בבדיקה'; done ?o=<script> : 200, text does not contain '<script>alert' nor the raw value
  // cancel: 'התשלום לא הושלם', link ends '&c=1', fetch calls 0
});
test('routes: the public pay routes stop at 2000 a day', async () => { /* 2000 GET /pay/cancel -> 200, next -> 429 */ });
test('fsStore: paths, formats and preconditions', async () => {
  // put('/pay/x', {a:1}, null) -> PATCH <fsb>/pay/x?currentDocument.exists=false, body fields.d.stringValue '{"a":1}', authorization 'Bearer T'
  // put('/users/u', {email:'demo@example.com', o:{orders:[]}}, 'T1') -> url ends 'currentDocument.updateTime=T1' (encoded), fields.data.stringValue '{"v":1,"o":{"orders":[]}}', fields.email, fields.ts
  // get('/users/u') on {fields:{data:{stringValue:'{"v":1,"o":{"orders":[1]}}'},email:{stringValue:'demo@example.com'}},updateTime:'T1'} -> {data:{email:'demo@example.com',o:{orders:[1]}}, ut:'T1'}
  // get on 404 -> null; put on 409, 400, 412 -> false; put on 500 -> throws
});
```

Write each out in full.

- [ ] **Step 2: Run and see them fail**

Run: `node --test server/pay.test.js`
Expected: the new tests FAIL (`routes is not a function`, `fsStore is not a function`); Task 1's tests pass.

- [ ] **Step 3: Implement `fsStore` and `routes` in `server/pay.js`.**

- [ ] **Step 4: Wire into `server/server.js`.** After the `DLTOK` line:

```js
const P = require('./pay.js'); const PAY = P.routes({ pay: P.mkPay({ fetch, store: P.fsStore({ fetch, tok: mtok, fsb: FSB }), key: process.env.ZC_KEY || '', price: +process.env.PRICE_ILS, zcBase: process.env.ZC_BASE || 'https://pci.zcredit.co.il/webcheckout/api/WebCheckout', now: Date.now, rnd, log: console.log }), now: Date.now, readBody, json, ownsPhoto: (e, n) => typeof n === 'string' && n.startsWith('u/' + uidOf(e) + '/') && !n.includes('..') && n.length < 200, docIdOf: (e) => docUrl(e).split('/').pop(), audit });
```

In the request handler, before the `/album` branch: `if (U.pathname.startsWith('/pay/') || U.pathname.startsWith('/api/pay/')) { try { if (await PAY(req, res, U, sess(req))) return; } catch (e) { console.log('pay error', String(e).slice(0, 120)); return json(res, 502, {}); } }`. Check first how the handler reaches `api()` for `/api/*` so that `/api/pay/*` is answered here and never falls into the 401 there.

- [ ] **Step 5: Add `COPY pay.js ./` to `server/Dockerfile`** after `COPY server.js ./`.

- [ ] **Step 6: Verify**

Run: `node --test server/pay.test.js` Expected: all pass.
Run: `node --check server/server.js && node --check server/pay.js` Expected: no output.
Run: `cd server && PORT=8099 node server.js & sleep 1; curl -s localhost:8099/api/pay/info; curl -s -o /dev/null -w '%{http_code}\n' 'localhost:8099/pay/done?o=zz'; curl -s -o /dev/null -w '%{http_code}\n' -X POST localhost:8099/api/pay/start; kill %1`
Expected: `{"on":false,"price":0}`, `200`, `401`. (No `ZC_KEY` locally, so payment is off; nothing reaches Z-Credit or Firestore.)

- [ ] **Step 7: Commit**

```bash
git add server/pay.js server/pay.test.js server/server.js server/Dockerfile
git commit -m "feat(server): payment routes, limits and Firestore store wired in (not deployed)"
```

---

### Task 3: App payment state and API calls

**Files:**
- Modify: `app/lib/api.dart`
- Modify: `app/lib/main.dart` (`AppState`: fields near `cart`, `init`, `_onLink` at line 235, `onLifecycle` at 513, `logout` at 268)
- Test: `app/test/pay_test.dart`

**Interfaces:**
- Consumes: the HTTP contract of Task 2.
- Produces, in `api.dart` (each catches every error; timeout 20 s):
  - `static Future<({bool on, num price})?> payInfo()`; null on failure.
  - `static Future<({int code, String? id, String? url})> payStart(String token, List<String> photos)`; `code` 0 on a network failure.
  - `static Future<({int code, String? st})> payStatus(String token, String id)`; `code` 0 on a network failure.
- Produces, in `AppState`:
  - Fields: `bool payOn = false; num payPrice = 0; String? payId; String paySt = ''; bool payBusy = false; String payMsg = '';`. `paySt` is one of `''`, `'pending'`, `'paid'`, `'review'`, `'cancel'`.
  - Overridable for tests (`@visibleForTesting`, as `uploadOne` is): `payInfoCall()`, `payStartCall(token, photos)`, `payStatusCall(token, id)` forwarding to `Api`; `Future<bool> openUrl(Uri u)` forwarding to `launchUrl(u, mode: LaunchMode.externalApplication)`; `Duration payWait = const Duration(seconds: 3)`.
  - `Future<void> loadPay()`: sets `payOn`/`payPrice` from `payInfoCall()`; a null leaves `payOn` false.
  - `Future<void> startPay()`.
  - `Future<void> checkPay({bool cancelled = false})`.
  - `String get payPriceText`: `'149'` for 149 and 149.0, `'149.90'` for 149.9.
  - `String payNo(String id)`: `id.substring(0, 8).toUpperCase()`.
- SharedPreferences keys: `payId` (string), `paySt` (string, written only for `paid` and `review`).

Behaviour:

- `init`: read `payId` and `paySt`; call `loadPay()` without awaiting it; when a `payId` is saved, a token exists and the saved state is not `paid`/`review`, call `checkPay()` without awaiting.
- `startPay`: returns at once when `payBusy`, `token == null`, `cart.isEmpty` or `!payOn`. Sets `payBusy`, clears `payMsg`. `payStartCall(token, cart.toList())`. Code 200 with id and url: save `payId`, set `paySt = 'pending'`, remove the `paySt` preference, then `openUrl`; a false or thrown `openUrl` sets `payMsg = 'לא הצלחנו לפתוח את דף התשלום, נסו שוב'`. Code 503: `payOn = false`. Any other code: the same `payMsg`. Code 429: `payMsg = 'יותר מדי ניסיונות היום, נסו שוב מחר'`. Releases `payBusy` in a `finally`, then `notifyListeners()`.
- `checkPay`: returns when `payId == null`, `token == null`, or a check is already running. Up to 4 calls of `payStatusCall`, `payWait` apart, stopping at the first answer that is not 200-pending. `paid`/`review`: set and save `paySt`. Code 404 or 401: remove `payId` and `paySt` (memory and preferences). After the tries, still pending or failing: `paySt = cancelled ? 'cancel' : 'pending'`. If `token` or `payId` changed during a wait, stop and write nothing. `notifyListeners()`.
- `_onLink`: before the existing `t` check, `if (u.scheme == 'smileyon' && u.host == 'auth' && u.path == '/pay') { tab = 3; notifyListeners(); await checkPay(cancelled: u.queryParameters['c'] == '1'); return; }` (confirm the cart's tab index in the shell; the order id in the link is ignored on purpose, only the saved one is used).
- `onLifecycle`: on `AppLifecycleState.resumed`, when `payId != null && paySt == 'pending'`, call `checkPay()` without awaiting. It must not disturb the scan hold logic already there.
- `logout`: clear `payId`, `paySt`, `payMsg` and remove both preferences.

- [ ] **Step 1: Write the failing tests** in `app/test/pay_test.dart`. A `PayState extends AppState` in the style of `UpState` in `upload_test.dart`: `ready = true`, `token = 'demo-token'`, `cart = {'u/demo/a.jpg', 'u/demo/b.jpg'}`, `payOn = true`, `payPrice = 149`, `payWait = Duration.zero`; scripted `info`, `startReply`, a queue `statusReplies`, `opened` (list of opened URIs), `openOk`; counters for each call. `SharedPreferences.setMockInitialValues({})` in `setUp`.

```dart
test('startPay sends the cart, saves the order and opens the page', ...); // startReply (200,'abababababababababab','https://pay.test/s/S1'): photos sent == cart; opened == [Uri.parse('https://pay.test/s/S1')]; payId and prefs 'payId' == id; paySt 'pending'; payBusy false
test('startPay twice at once makes one session', ...); // start held by a Completer; two calls; startCalls == 1
test('startPay does nothing signed out, with an empty cart or with payment off', ...); // startCalls == 0 in each
test('startPay failures show the message and save nothing', ...); // codes 0, 400, 502 -> payMsg 'לא הצלחנו לפתוח את דף התשלום, נסו שוב', payId null; 429 -> 'יותר מדי ניסיונות היום, נסו שוב מחר'; 503 -> payOn false; openOk false -> the first message, payId kept
test('checkPay: paid is saved', ...); // replies [(200,'pending'),(200,'paid')] -> paySt 'paid', prefs 'paySt' 'paid', statusCalls 2
test('checkPay: review is saved', ...);
test('checkPay: still pending after 4 tries', ...); // 4x pending -> paySt 'pending', statusCalls 4, payId kept
test('checkPay: no network keeps the order', ...); // 4x (0,null) -> paySt 'pending', payId kept
test('checkPay: 404 drops the saved order', ...); // (404,null) -> payId null, paySt '', prefs have neither key
test('checkPay: a logout during the wait writes nothing', ...); // logout inside the first status call -> payId null, prefs empty, paySt ''
test('pay link opens the cart and checks', ...); // onLink(Uri.parse('smileyon://auth/pay?o=abababababababababab')) with saved id and reply paid -> tab 3, paySt 'paid'; token unchanged
test('cancel link with a pending order shows cancel', ...); // '...&c=1', 4x pending -> paySt 'cancel'
test('pay link without a saved order does nothing', ...); // statusCalls 0
test('sign-in link still works', ...); // onLink('smileyon://auth?t=demo2') -> token 'demo2'
test('a saved pending order is checked at start', ...); // prefs {'token':'demo-token','payId': id}; the init path -> statusCalls >= 1 (use prepare()/init as the other tests do)
test('logout clears the payment', ...);
test('payPriceText', ...); // 149 -> '149', 149.0 -> '149', 149.9 -> '149.90'
```

Write each out in full.

- [ ] **Step 2: Run and see them fail**

Run: `cd app && ~/development/flutter/bin/flutter test test/pay_test.dart`
Expected: FAIL to compile (`payOn` not defined).

- [ ] **Step 3: Implement** the three `Api` calls and the `AppState` members.

- [ ] **Step 4: Run**

Run: `cd app && ~/development/flutter/bin/flutter test test/pay_test.dart && ~/development/flutter/bin/flutter analyze`
Expected: all pass; analyze reports no new issues.

- [ ] **Step 5: Commit**

```bash
git add app/lib/api.dart app/lib/main.dart app/test/pay_test.dart
git commit -m "feat(app): payment state, pay link and status check (no UI yet; untested on a device)"
```

---

### Task 4: Cart UI, version, docs

**Files:**
- Modify: `app/lib/main.dart` (`_cart` at lines 1094-1099; version label at 920-921)
- Modify: `app/pubspec.yaml` (line 4)
- Modify: `app/test/redesign_test.dart` (lines 49 and 944: the version string)
- Modify: `app/test/pay_test.dart`
- Modify: `CLAUDE.md`

**Interfaces:**
- Consumes: `payOn`, `payPriceText`, `payId`, `paySt`, `payBusy`, `payMsg`, `startPay`, `checkPay`, `payNo` from Task 3.

The cart, top to bottom:

- Title sub-line: `'הסרה: לחיצה על תמונה.'` (the sentence about payment not being connected is removed).
- The grid, unchanged.
- Status card (key `pay-card`), only when `payId != null && paySt != ''`, in the look of the existing cards on that screen:
  - `paid`: "התשלום התקבל. מספר הזמנה: ${payNo(payId)}"
  - `review`: "התשלום התקבל ונבדק אצלנו. מספר הזמנה: ${payNo(payId)}"
  - `pending`: "התשלום בבדיקה" with a text button "בדקו שוב" (key `pay-again`) calling `checkPay()`
  - `cancel`: "התשלום לא הושלם"
- `payMsg`, when not empty, as one line above the button.
- When `!payOn` and signed in: the line "התשלום לא זמין כרגע".
- Button (key `pay-go`): label `'המשך להזמנה · ${payPriceText} ₪'` when `payOn`, otherwise `'המשך להזמנה'`. `onTap` is null (disabled) unless `token != null && cart.isNotEmpty && payOn && !payBusy`. When `paySt` is `paid` or `review`, the tap first shows a dialog "כבר שילמתם על הזמנה. להזמין ספר נוסף?" with "כן" and "ביטול", and calls `startPay()` only on "כן"; otherwise it calls `startPay()` directly.

- [ ] **Step 1: Write the failing widget tests** (appended to `app/test/pay_test.dart`, pumping the app shell on the cart tab the way `redesign_test.dart` pumps a tab, at 390 px width, RTL):

```dart
testWidgets('cart button shows the price and starts the payment', ...); // finds 'המשך להזמנה · 149 ₪'; tap -> startCalls 1; 'בקרוב' and 'עוד לא מחוברים' found nowhere
testWidgets('cart button is disabled signed out, with an empty cart, off, or busy', ...); // tap -> startCalls 0; off shows 'התשלום לא זמין כרגע' and the label 'המשך להזמנה'
testWidgets('status card texts', ...); // paid -> 'התשלום התקבל. מספר הזמנה: ABABABAB'; review; cancel -> 'התשלום לא הושלם'; pending -> 'התשלום בבדיקה' and tapping 'בדקו שוב' -> statusCalls 1; paySt '' -> no pay-card
testWidgets('a second order after a paid one asks first', ...); // paySt 'paid': tap -> dialog text; 'ביטול' -> startCalls 0; tap, 'כן' -> startCalls 1
testWidgets('a failure message is shown', ...); // payMsg set -> found
testWidgets('no overflow at 390 px with the card, the message and the button', ...); // tester.takeException() isNull
```

- [ ] **Step 2: Run and see them fail**

Run: `cd app && ~/development/flutter/bin/flutter test test/pay_test.dart`
Expected: the new tests FAIL (label not found).

- [ ] **Step 3: Implement the cart changes.**

- [ ] **Step 4: Bump the version**: `version: 0.12.2+21` in `app/pubspec.yaml`; `'v0.12.2 (21)'` in both places in `main.dart` and in `redesign_test.dart` lines 49 and 944.

- [ ] **Step 5: Run everything**

Run: `cd app && ~/development/flutter/bin/flutter analyze && ~/development/flutter/bin/flutter test`
Expected: analyze clean; all tests pass. If a scan-control test known to be timing-dependent fails (CLAUDE.md, "Known gaps"), rerun it once and report both results.
Run: `node --test server/pay.test.js`
Expected: all pass.

- [ ] **Step 6: Update `CLAUDE.md`**: a section "Payment (Z-Credit WebCheckout, 0.12.2)" stating: the branch and that it is local, unpushed, undeployed and not run on a phone; the routes and the order of routing; `ZC_KEY` (Secret Manager), `PRICE_ILS`, `ZC_BASE`; a deploy must now also carry `ZC_KEY` and `PRICE_ILS` or payment is off; `pay.js` is copied by the Dockerfile; the `pay` Firestore collection; the limits (add them to "Limits"); `node --test server/pay.test.js` under Commands (replacing "There are no tests ... for the server" accordingly); what is untested (every Z-Credit call, the callback's format, `Total`'s format, Firestore precondition status codes, the return from Chrome, both apps registering `smileyon://auth`); the open points from the spec; the hard rule that card details are never entered by a session. Also a new hard-rule line: the Z-Credit key is a secret like the others.

- [ ] **Step 7: Commit**

```bash
git add app/lib/main.dart app/pubspec.yaml app/test/pay_test.dart app/test/redesign_test.dart CLAUDE.md
git commit -m "feat(app): cart opens the Z-Credit payment page; 0.12.2+21 (untested on a device, server not deployed)"
```

---

## After the plan (not part of it; each step needs the owner)

1. Phone check through `flutter run` and hot restart: the button and its states. Until the server is deployed the live `/api/pay/info` answers 404, so the button shows as off; that is the expected sight.
2. Deploy, only on the owner's approval: the owner adds `ZC_KEY` to Secret Manager themselves; read the live service flags first; deploy with `ZC_KEY` mapped, `PRICE_ILS=1` for the first test and `DL_TOKEN` kept; check the billing report stays at zero and the root returns 200.
3. First payment by the owner, on the owner's phone, after Z-Credit confirmed what a test key does. Read the logged callback shape, then set the real price.
