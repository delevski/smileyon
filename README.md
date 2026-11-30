# SmileyON

Private project. Hebrew (RTL) photo-album app that picks the best photos from a user's Google Photos using on-device analysis plus a Gemini ranker.

- `app/` Flutter app (Android and iOS). Customer features live only here.
- `server/` Next.js + Node server on Cloud Run: auth, per-user storage, Gemini ranking proxy, admin panel (web, admins only).

Secrets (Gemini key, OAuth client secret) live in Secret Manager and are never committed. The APK signing keystore is stored outside the repo.
Free tier only. Cost guards: 40 Gemini calls/day, 6/min.
