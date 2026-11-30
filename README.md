# SmileyON demo

Hebrew RTL, mobile-first demo of a photo-to-print flow: Google sign-in (mock), upload (18 labelled fictional photos), automatic best-photo selection with scores, two layout templates (grid, story), approval.

- `lib/rank.ts`: mock ranking. Replace `rankPhotos` with an AWS Bedrock vision-model call (same return shape).
- All data is fictional. Run: `npm install && npm run dev`.
