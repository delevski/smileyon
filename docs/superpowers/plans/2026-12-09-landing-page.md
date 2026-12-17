# SmileyON Landing Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A standalone, animated, bilingual (Hebrew RTL default, English LTR) pitch landing page for SmileyON that demonstrates the product's gallery → selection → layout → book flow through scroll.

**Architecture:** Static files in `landing/`, no build step. GSAP + ScrollTrigger drive scroll scenes, Lenis smooths scrolling, the book is CSS 3D transforms. All copy lives in one dictionary keyed by `data-i18n`, so a language switch swaps text and `dir` without reload.

**Tech Stack:** HTML, CSS (custom properties, logical properties), vanilla JS (ES modules not used, so `file://` works), GSAP 3 + ScrollTrigger, Lenis, all vendored locally.

**Spec:** `docs/superpowers/specs/2026-12-09-landing-page-design.md`

## Global Constraints

- Nothing under `app/` or `server/` is touched.
- No fabricated reviews, sales figures or prices.
- Hebrew is the default; every visible string has an English twin.
- `prefers-reduced-motion: reduce` disables pinning, parallax and smooth scroll; content stays fully readable.
- Text contrast at WCAG AA. Dark ink on yellow, never white on yellow.
- Works from `file://` with no network: scripts, fonts fallback and images are local.
- Layout uses logical properties (`inset-inline`, `margin-inline`, `text-align:start`) so LTR needs no second stylesheet.

## Review Focus

- Language switch mid-scroll: pinned scene must not jump or leave stale transforms (refresh ScrollTrigger after the switch).
- Narrow phone (360px): headline must not overflow; core scene must fit one viewport height.
- Reduced motion: every section shows its end state without scrolling animation.
- JS disabled or GSAP failed to load: content is visible (no `opacity:0` set in CSS; hidden states are set by JS only).
- Resize / orientation change: pinned scene recomputes positions.

---

### Task 1: Scaffold, assets, tokens

**Files:** Create `landing/index.html`, `landing/css/style.css`, `landing/js/i18n.js`, `landing/js/main.js`, `landing/vendor/{gsap.min.js,ScrollTrigger.min.js,lenis.min.js}`, `landing/img/p01.jpg … p16.jpg`, `landing/img/CREDITS.md`.

**Produces:** CSS tokens `--sun --sun-deep --ink --cream --paper --mut --r`; `window.I18N = {he:{…}, en:{…}}`; `setLang(lang: 'he'|'en'): void`.

- [ ] Vendor GSAP, ScrollTrigger and Lenis from npm into `landing/vendor/`.
- [ ] Download 16 free-licence photos (family, kids, travel, pets, celebrations), resize to 900px wide JPEG, record sources in `CREDITS.md`.
- [ ] Page skeleton with all nine sections from the spec as empty landmarks, sticky header with wordmark, language toggle and CTA.
- [ ] Verify: page opens from `file://`, no console errors, toggle flips `dir` and all strings.

### Task 2: Hero, marquee, statement

- [ ] Hero: oversized headline with per-line masked entrance, sub-line, CTA, floating photo cards with pointer and scroll parallax, phone mockup showing the "selected photos" screen.
- [ ] Marquee strip of capabilities, direction follows `dir`, pauses on hover.
- [ ] Statement: large sentence revealed word by word, scrubbed to scroll.
- [ ] Verify with screenshots at 1440px and 390px, both languages.

### Task 3: Core pinned scene

**Produces:** `buildCoreScene(): gsap.core.Timeline`, rebuilt on language switch and on resize through `ScrollTrigger.matchMedia`.

- [ ] Stage with 12 photo cards. Phases, scrubbed to one pinned timeline: scattered pile → score rings count up → rejected cards (duplicate, blurry, eyes closed, each labelled) fall away → six chosen cards fly into a two-page spread → spread closes into a book cover.
- [ ] Side caption changes per phase, with a four-dot progress indicator.
- [ ] Reduced motion and no-JS: show the final spread and the four captions as a static list.
- [ ] Verify by scrolling through the scene at 1440px and 390px and screenshotting each phase.

### Task 4: Capabilities, steps, 3D book, trust, CTA

- [ ] Capability cards in an uneven grid, each with a small looping micro-demo built from CSS (smile detection ring, duplicate stack, auto cover, caption typing, confidence meter).
- [ ] Three steps with a line that draws on scroll.
- [ ] CSS 3D book: pages turn on click and on a timer while in view; theme swatches change cover colour, title font and page background.
- [ ] Trust section from spec section 4 (private storage, no AI training on photos, delete anytime, consent for minors).
- [ ] Final CTA band on yellow, footer.
- [ ] Verify: book flips both directions correctly in RTL and LTR.

### Task 5: Polish and review

- [ ] Run the Review Focus list by hand in a browser; fix what fails.
- [ ] Check 360px, 390px, 768px, 1440px; check reduced motion; check keyboard focus order and visible focus rings.
- [ ] Final screenshots for the hand-off message.
