# Z-Credit checkout from the cart: design

16 December 2026. Status: draft for the owner's approval. Nothing here is built.

## Intent

The cart tab's button "המשך להזמנה (בקרוב)" is disabled today (`app/lib/main.dart`, `_cart`). The owner wants it to open Z-Credit's hosted payment page so a customer can pay for one photo book, and wants the shop's Z-Credit account connected for that.

## Decided by the owner

- One book at a fixed price. No shipping for now.
- The payment page opens in the phone's browser (the same way Google sign-in opens), not inside the app.

## Goals

- Pressing the button opens Z-Credit's payment page with the right amount.
- A payment counts only after the server has confirmed it with Z-Credit.
- A confirmed payment appears as a paid order in the existing admin panel.
- The customer comes back to the app and sees whether the payment went through.

## Non-goals

The owner said on 16 December 2026 that pricing per number of pages and a shipping charge will come later. They stay out of this work; the server builds the amount from a list of lines so they can be added without changing the flow.

- Shipping, address, quantity, book sizes, coupons, installments.
- Invoices and receipts (`CreateInvoice` stays off).
- Refunds and cancellations through Z-Credit (the admin panel's "refund" only changes the order's status, as today).
- Sending the designed book (cover, page layouts, captions, PDF) to the server. See "Open points".
- The leftover web wizard's checkout. iOS.
- Saved cards and tokens (Z-Credit's WebService API is not used).

## Anti-goals

- The Z-Credit key in the app, in the repo (it is public), in logs or in chat.
- An amount that comes from the app.
- An order marked paid because of a redirect or an unverified callback.
- Card data passing through or stored on our server or in the app.

## Constraints

- `server.js` stays plain CommonJS with zero npm dependencies; calls go through `fetch`.
- Free tier only. This adds a few Firestore reads and writes per payment attempt.
- Secrets are read server-side only, from Secret Manager. The owner (or the operator account) puts the key there; a session of Claude does not handle its value.
- App UI is Hebrew RTL. Demo data in tests is fictional.
- Deploying the server and pushing need the owner's fresh approval each time. No APK or Cloud Build unless asked; the app change is checked on the owner's phone through `flutter run` and hot reload.
- Claude does not type card details into a payment page. Paying in a test is done by the owner.

## What Z-Credit's API gives (WebCheckout)

Read from docs.zcredit.co.il on 16 December 2026; not checked against a live call.

- `POST https://pci.zcredit.co.il/webcheckout/api/WebCheckout/CreateSession`, JSON body. Authentication is one body field, `Key`. Required: `Key`, `SuccessUrl` (HTTPS), `CallbackUrl` (HTTPS), `CartItems` (each: `Amount`, `Currency`, `Name`, `Quantity`). Optional fields used here: `Local`, `UniqueId`, `CancelUrl`. Response: `HasError`, `ReturnCode`, `ReturnMessage`, `SessionId`, `SessionUrl`.
- After a successful payment Z-Credit POSTs to `CallbackUrl` (server to server, up to 5 tries) with, among others, `SessionId`, `UniqueID` (capital ID), `Total`, `ReferenceNumber`. **The callback is not signed**; the docs say to verify with `GetSessionStatus`.
- `POST .../GetSessionStatus` with `Key`, `SessionId`. Response includes `HasError`, `TransactionSuccess` (boolean), `CallBackJSON` (string, the callback body).
- The docs list only a production URL and no test cards. The terminal number and password the owner received belong to the other API (WebService) and are not needed here.

## Approaches

How the payment page is opened:

1. **The phone's browser** (`url_launcher`, external application), return through a `smileyon://` link. Same mechanism as sign-in, no new package; Google Pay works in Chrome according to Z-Credit's docs. The customer leaves the app for a moment. **Chosen by the owner.**
2. Chrome tab inside the app (`LaunchMode.inAppBrowserView`). Looks more like part of the app, no new package. Whether the tab closes by itself on return is not known for every phone. A one-line change from 1 later.
3. Embedded WebView. A new native plugin; Google Pay and Bit usually do not work in a WebView.

The server side is the same for all three.

## Design

### Server (`server/server.js`)

Environment: `ZC_KEY` (Secret Manager), `PRICE_ILS` (plain variable, the book's price in shekels, a positive number), `ZC_BASE` (optional, defaults to the production URL above; lets a stub stand in for Z-Credit). When `ZC_KEY` or `PRICE_ILS` is missing, payment is off.

Routes:

- `GET /api/pay/info` (no session): `{on, price}`. The app shows the price on the button and disables it when `on` is false.
- `POST /api/pay/start` (session required). Body: `{photos: [object names]}`, the cart. Every name must start with the caller's `u/<uid>/` prefix; at least 1, at most 400. The server creates an order id, calls `CreateSession` with one cart item (`Amount` = `PRICE_ILS`, `Currency` `ILS`, `Name` "ספר תמונות SmileyON", `Quantity` 1), `Local` `He`, `UniqueId` = the order id, `SuccessUrl` = `/pay/done?o=<id>`, `CancelUrl` = `/pay/cancel?o=<id>`, `CallbackUrl` = `/pay/cb`. It writes a Firestore document `pay/<order id>`: user doc id, email, amount, photo names, `SessionId` (the `SessionUrl` is returned to the app and not stored (changed after the final review, 16 December 2026)), state `pending`, time. Returns `{id, url}`. Every press creates a new session: how long a Z-Credit session lives, and whether it can be reopened after a cancel or a declined card, is not in the docs, so none is reused.
- `POST /pay/cb` (no session; Z-Credit calls it). Body at most 16 KB. The body is read as JSON and, when that fails, as form-encoded (the docs do not say which). Only `UniqueID` is taken from it, then **verify** (below) runs. Answers 200 when the order is settled either way, 500 on a transient error so Z-Credit tries again.
- `GET /pay/done?o=<id>` (browser, no session): runs verify, then a small Hebrew page: "התשלום התקבל" or "התשלום עדיין בבדיקה", with a button that opens `smileyon://auth/pay?o=<id>` (and tries it automatically, as the sign-in page does). `GET /pay/cancel?o=<id>`: "התשלום לא הושלם" with the same return button; it changes no state (the customer can still pay in that session). The pages show no personal data: the order id is unguessable but travels in a URL.
- `GET /api/pay/status?o=<id>` (session required, owner check against the `pay` document): when the order is pending, runs verify; returns `{st: pending | paid | review, id}`.

**States of `pay/<id>`:** `pending`, `paid`, `review`. There is no `failed` state: a declined card or a cancel leaves the order `pending`, because the customer may still pay in the same session; an order that stays pending is simply never paid.

**Verify** (one function, used by the callback, the done page and the status route):

1. The id must look like an order id, otherwise 404 with no Firestore read. Load `pay/<id>`.
2. If the state is `pending`: call `GetSessionStatus` with the `SessionId` **stored in the document** (never one from the request). Not paid unless `HasError` is false and `TransactionSuccess` is true. Then compare the `Total` inside `CallBackJSON` with the stored amount as numbers (difference under 0.005). Equal, or `Total` cannot be read as a number: state `paid`. Different: state `review`. The state change is a Firestore write with an `updateTime` precondition, so of two verifies arriving together only one wins and the other reads the document again. The first real callback's field names and value types (not values) are logged once, to settle the format.
3. If the state is `paid` or `review` and the order is not yet written (`ow` not set): append the order to the user's document, then set `ow`. So a failure between the two writes is repaired by the next callback, done page or status call.

The callback answers 200 when the order is `paid` or `review` and written, when the user document is at the cap, for an unknown order (404) and for a malformed or missing id; it answers 500, so that Z-Credit tries again, when the order is still `pending` (also when the 5-second throttle skipped the Z-Credit call), when Z-Credit could not be reached, and when the state is `paid` or `review` but the order could not be appended for a reason other than the cap (changed after the final review, 16 December 2026).

The order appended to the user's document: `{id, status, total, created, history: [{ts, status}], src: 'app', photos, payRef: ReferenceNumber}` with status `paid`, or `review` plus a note "סכום התשלום שונה מהמחיר" when the totals differ, so the owner sees it in the admin panel. The append reads the document, skips when an order with that id is already there, and writes with an `updateTime` precondition (3 tries), so an admin action or a sync at the same moment cannot drop it. A user without a document (the app never syncs) gets a new `{v:1,o:{orders:[...]}}` with the `email` and `data` fields. When the document would pass the 950,000 character cap the order is not appended, `ow` stays unset and the case is logged; the `pay` document still holds the paid record. `DELETE /api/sync` keeps deleting the whole user document as today; the `pay` collection is not touched by it. An `audit` line is written. Nothing else from the callback is stored: no card digits, token, holder id, name, phone or email.

Limits (in-process, like the others): `/api/pay/start` 10 per user per day and 200 per day overall. A verify calls Z-Credit at most once per 5 seconds per order, whoever asks. `/pay/cb` answers at most 2000 requests a day on its own counter, then 429; `/pay/done` and `/pay/cancel` share a separate 2000 a day, then 429 with a Hebrew RTL HTML page ("יותר מדי בקשות, נסו שוב מאוחר יותר", no link) (changed after the final review, 16 December 2026).

### App (`app/lib`)

- `api.dart`: `payInfo`, `payStart`, `payStatus`.
- Cart (`_cart` in `main.dart`): the subtitle no longer says payment is not connected. The button reads "המשך להזמנה · N ₪"; it is enabled when signed in, the cart is not empty and payment is on; otherwise disabled, with "התשלום לא זמין כרגע" when payment is off. Pressing it calls `payStart`, saves the order id (SharedPreferences), and opens the URL in the browser. A failure shows "לא הצלחנו לפתוח את דף התשלום, נסו שוב".
- Return: `_onLink` handles `smileyon://auth/pay` (before its token check) and the app also checks on returning to the foreground while an order id is saved. Both call `payStatus` (a few tries, some seconds apart, while pending). The cart then shows a card: "התשלום התקבל. מספר הזמנה: …", or "התשלום לא הושלם", or, while still pending after the tries, "התשלום בבדיקה" with "בדקו שוב"; for `review`: "התשלום התקבל ונבדק אצלנו. מספר הזמנה: …". "התשלום לא הושלם" is shown when the app returns through the cancel page's link (`smileyon://auth/pay?o=<id>&c=1`) and the status is still pending.
- After a paid order, pressing the button again first asks "כבר שילמתם על הזמנה. להזמין ספר נוסף?".
- Logout clears the saved order id.
- Version 0.12.2+21 in `pubspec.yaml` and in the header label.

### Calls made by the designer (for the owner to correct)

1. The return link is `smileyon://auth/pay`, not `smileyon://pay`: the Android intent filter accepts only the host `auth` (`patch.py`), so this needs no native change and works with hot reload.
2. The price lives in a server variable, so it changes without a new app build.
3. The customer's email is not sent to Z-Credit to pre-fill the form.
4. Pending payments are kept in a new Firestore collection `pay`, because the server keeps no state in memory across restarts and the callback has to find the order.
5. The cart is not emptied after payment.
6. `PRICE_ILS` is the amount charged as it is (shekels, decimals allowed); nothing is added to it.
7. No session is reused and there is no `failed` state (see above).
8. Wallet buttons (Bit, Google Pay, Apple Pay) stay at Z-Credit's defaults.

## Testing

- App: unit and widget tests with fictional data for the button's states, the link handling and the status card.
- Server: `npx tsc` does not cover `server.js`. Firestore needs Google Cloud, and `CallbackUrl` needs a public HTTPS address, so the whole flow can only be checked on Cloud Run after a deploy the owner approves, with a payment the owner makes.
- **Untested until then:** every Z-Credit call, the callback's real format, `Total`'s format, the return to the app from Chrome.

## Open points for the owner

- **The first payment.** Proposed: `PRICE_ILS` set to 1 for the first test, paid by the owner, cancelled by the owner in Z-Credit's back office; only after Z-Credit has said what kind of key this is.
- On the owner's phone the `.dev` app and the release app both register `smileyon://auth`, so Android may ask which app to open on return.
- The owner approved this design on 16 December 2026 and stated that the key is a test key (the owner's statement; not confirmed here against Z-Credit, and whether a test key charges a card is still unknown).
- **Is the key a test key?** The docs show no sandbox. Whether a payment with it charges a real card has to be asked of Z-Credit before the first test payment.
- **What the print side receives.** A paid order lists the cart's photos. The designed book exists only on the phone, and the bucket deletes originals after 14 days. Getting a printable book to the server is a separate project.
- Selling to the public brings obligations (terms, cancellation, invoices) that need professional advice; this design does not cover them.
- The key appeared in a chat message; consider generating a new one in Z-Credit's back office before going live.

## Left to the builder

- The rest of the order's shape. The admin panel reads only id, status, total, created and tolerates a missing `project` (`server.js` overview). The leftover web wizard does not (`o.project.settings`, `o.project.photos` in `server/app/extra.tsx` and `server/lib/store.ts`), so if the same user signs in on the web an order without `project` breaks it: give the order a minimal `project` or guard those reads.
- A deploy from the repo needs `DL_TOKEN` set and the live flags read first (CLAUDE.md, "Deploying the server").
- Where the status card sits in the cart and its styling, in the existing look.
- How the app tests stub the three API calls.
