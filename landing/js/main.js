/* smileyON landing. Default CSS is the static, readable page; this file adds motion when GSAP is present
   and the visitor has not asked for reduced motion (html.anim). */
(function () {
  const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
  const html = document.documentElement;
  const RM = matchMedia('(prefers-reduced-motion: reduce)');
  const hasG = !!(window.gsap && window.ScrollTrigger);
  if (hasG) gsap.registerPlugin(ScrollTrigger);
  const rnd = (n) => { const x = Math.sin(n * 99.13) * 43758.5453; return (x - Math.floor(x)) * 2 - 1; };

  /* ---------- language ---------- */
  const EN = window.EN || {}, HE = { title: document.title }, HEA = {};
  $$('[data-i18n]').forEach((el) => { const k = el.dataset.i18n; if (!(k in HE)) HE[k] = el.innerHTML; });
  $$('[data-i18n-aria]').forEach((el) => { HEA[el.dataset.i18nAria] = el.getAttribute('aria-label'); });
  const WHY = { dup: ['כפילות', 'Duplicate'], blur: ['מטושטשת', 'Blurry'], dark: ['חשוכה מדי', 'Too dark'], shot: ['צילום מסך', 'Screenshot'] };
  let lang = 'he';
  const T = (k) => (lang === 'en' && EN[k] != null ? EN[k] : HE[k]);
  const titleIn = $('#title-in'), langBtn = $('#lang');

  function splitWords() {
    $$('[data-split]').forEach((el) => {
      el.setAttribute('aria-label', el.textContent);
      el.innerHTML = el.textContent.trim().split(/\s+/).map((w) => `<span class="w" aria-hidden="true">${w}</span>`).join(' ');
    });
  }
  function setLang(l, initial) {
    const prevDefault = T('coverTitle');
    lang = l; html.lang = l; html.dir = l === 'he' ? 'rtl' : 'ltr';
    $$('[data-i18n]').forEach((el) => { el.innerHTML = T(el.dataset.i18n); });
    $$('[data-i18n-aria]').forEach((el) => { const k = el.dataset.i18nAria; el.setAttribute('aria-label', lang === 'en' && EN[k] ? EN[k] : HEA[k]); });
    document.title = T('title');
    langBtn.firstElementChild.textContent = l === 'he' ? 'EN' : 'עב';
    langBtn.setAttribute('aria-label', l === 'he' ? 'Switch to English' : 'מעבר לעברית');
    if (titleIn.value === prevDefault || !titleIn.value) titleIn.value = T('coverTitle');
    syncTitle(); splitWords();
    if (!initial) rebuild();
  }
  function syncTitle() { $$('.book-title').forEach((b) => { b.textContent = titleIn.value.trim() || T('coverTitle'); }); }
  titleIn.addEventListener('input', syncTitle);
  langBtn.addEventListener('click', () => setLang(lang === 'he' ? 'en' : 'he'));

  /* ---------- marquee: fill the row, then double it for a seamless loop ---------- */
  (function marquee() {
    const track = $('.mq-track'), set = $('.mq-set');
    for (let i = 0; i < 7; i++) track.appendChild(set.cloneNode(true));
  })();

  /* ---------- book ---------- */
  const book = $('.book3d'), leaves = $$('.leaf', book), maxPage = leaves.length - 1;
  let page = 0;
  function showPage(p) {
    p = Math.max(0, Math.min(maxPage, p)); if (p === page) return;
    const moving = leaves[p > page ? page : p];
    page = p; book.dataset.page = p;
    leaves.forEach((lf, i) => { lf.classList.toggle('turned', i < p); lf.style.zIndex = i < p ? i + 1 : leaves.length - i; });
    moving.style.zIndex = leaves.length + 2;
    $('#bk-pg').textContent = `${p + 1} / ${maxPage + 1}`;
    $('#bk-prev').disabled = p === 0; $('#bk-next').disabled = p === maxPage;
  }
  leaves.forEach((lf, i) => { lf.style.zIndex = leaves.length - i; lf.addEventListener('click', () => showPage(lf.classList.contains('turned') ? page - 1 : page + 1)); });
  $('#bk-prev').disabled = true;
  $('#bk-prev').addEventListener('click', () => showPage(page - 1));
  $('#bk-next').addEventListener('click', () => showPage(page + 1));
  $$('.sw').forEach((b) => b.addEventListener('click', () => {
    $$('.sw').forEach((x) => { x.classList.toggle('on', x === b); x.setAttribute('aria-pressed', x === b); });
    book.dataset.theme = b.dataset.theme;
  }));

  /* ---------- small observers that work with or without GSAP ---------- */
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add('play'); io.unobserve(e.target); } }), { threshold: 0.45 });
    $$('[data-demo]').forEach((c) => { io.observe(c); c.addEventListener('mouseenter', () => { c.classList.remove('play'); void c.offsetWidth; c.classList.add('play'); }); });
    const bo = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { bo.disconnect(); if (page === 0 && !RM.matches) setTimeout(() => showPage(1), 350); } }), { threshold: 0.7 });
    bo.observe(book);
  }

  /* ---------- CTA: demo toast, anchors ---------- */
  const toast = $('#toast'); let toastT;
  let lenis = null;
  document.addEventListener('click', (e) => {
    const a = e.target.closest('a[href^="#"]'); if (!a) return;
    const target = $(a.getAttribute('href')); if (!target) return;
    e.preventDefault();
    if (a.closest('.cta')) { toast.classList.add('show'); clearTimeout(toastT); toastT = setTimeout(() => toast.classList.remove('show'), 3200); return; }
    if (lenis) lenis.scrollTo(target, { duration: 1.4 }); else target.scrollIntoView({ behavior: RM.matches ? 'auto' : 'smooth' });
  });

  /* ---------- motion ---------- */
  let ctx = null, first = true;

  function hero(clean) {
    const cards = $$('.hc').filter((c) => c.offsetParent !== null);
    if (first) {
      const hr = $('.hero').getBoundingClientRect(), mx = hr.left + hr.width / 2, my = hr.top + hr.height / 2;
      const tl = gsap.timeline({ defaults: { ease: 'expo.out' } });
      tl.from('.sun', { scale: 0.45, autoAlpha: 0, duration: 1.5 }, 0)
        .from('.top', { yPercent: -180, duration: 1 }, 0.2)
        .from('h1 .ln>span', { yPercent: 118, duration: 1.15, stagger: 0.13 }, 0.15)
        .from(cards.map((c) => $('.hc-c', c)), {
          autoAlpha: 0, scale: 0.55, duration: 1.4, stagger: 0.07,
          x: (i) => { const r = cards[i].getBoundingClientRect(); return (mx - (r.left + r.width / 2)) * 0.7; },
          y: (i) => { const r = cards[i].getBoundingClientRect(); return (my - (r.top + r.height / 2)) * 0.7; },
          rotation: (i) => rnd(i + 3) * 26,
        }, 0.3)
        .from('.hero-txt .eyebrow, .lead, .hero-act', { autoAlpha: 0, y: 26, duration: 0.9, stagger: 0.09 }, 0.6)
        .fromTo('h1 em', { '--u': 0 }, { '--u': 1, duration: 0.7, ease: 'power3.out' }, 1.05);
    }
    cards.forEach((c, i) => {
      gsap.to(c, { yPercent: -(40 + (i % 3) * 45), ease: 'none', scrollTrigger: { trigger: '.hero', start: 'top top', end: 'bottom top', scrub: true } });
    });
    gsap.to('.sun', { scale: 1.25, ease: 'none', scrollTrigger: { trigger: '.hero', start: 'top top', end: 'bottom top', scrub: true } });
    if (matchMedia('(hover:hover) and (pointer:fine)').matches) {
      const movers = cards.map((c, i) => { const p = $('.hc-p', c), d = 10 + (i % 4) * 9; return { x: gsap.quickTo(p, 'x', { duration: 0.9, ease: 'power3' }), y: gsap.quickTo(p, 'y', { duration: 0.9, ease: 'power3' }), d }; });
      const onMove = (e) => { const nx = e.clientX / innerWidth - 0.5, ny = e.clientY / innerHeight - 0.5; movers.forEach((m) => { m.x(-nx * m.d * 2); m.y(-ny * m.d * 2); }); };
      window.addEventListener('pointermove', onMove, { passive: true });
      clean.push(() => window.removeEventListener('pointermove', onMove));
    }
  }

  function statement() {
    const el = $('.st');
    gsap.fromTo($$('.w', el), { opacity: 0.13 }, { opacity: 1, stagger: 0.1, ease: 'none', scrollTrigger: { trigger: el, start: 'top 80%', end: 'bottom 48%', scrub: 0.4 } });
  }

  const DATA = [
    { i: '08', s: 97, slot: 0 }, { i: '10', s: 71, why: 'dup', cls: 'shift' }, { i: '12', s: 91, slot: 2 }, { i: '14', s: 28, why: 'dark', cls: 'dark' },
    { i: '10', s: 93, slot: 1 }, { shot: 1, s: 12, why: 'shot' }, { i: '09', s: 90, slot: 3 }, { i: '15', s: 35, why: 'blur', cls: 'blur' },
    { i: '18', s: 58, why: 'dup' }, { i: '04', s: 88, slot: 4 }, { i: '12', s: 31, why: 'blur', cls: 'blur' }, { i: '08', s: 64, why: 'dup', cls: 'shift' },
  ];
  const CAP_AT = [0, 1.6, 3.3, 5.4, 7.7];

  function core(clean) {
    const sec = $('.core'), stage = $('.stage'), spread = $('.spread'), wrap = $('.cards'), flip = $('.page.flip');
    const caps = $$('.cap'), dots = $$('.dots i');
    const sgn = html.dir === 'rtl' ? -1 : 1;
    const sw = stage.clientWidth, sh = stage.clientHeight;
    const W = Math.round(Math.min(sw * 0.96, sh * 0.66 * 2));
    spread.style.width = W + 'px';
    const cols = sw > sh * 1.05 ? 4 : 3, rows = DATA.length / cols;
    const cell = Math.min(sw / (cols + 0.15), sh / (rows + 0.25)), cs = Math.round(cell * 0.86);
    stage.style.setProperty('--c', cs + 'px');

    wrap.innerHTML = DATA.map((d) => {
      const pic = d.shot ? '<div class="shot"><i></i><i></i><i></i><i></i><i></i><i></i></div>' : `<img src="img/p${d.i}.jpg" alt="" class="${d.cls || ''}">`;
      const rc = d.s >= 80 ? '#35C48D' : d.s >= 50 ? '#F2B600' : '#D8452B';
      return `<div class="pc">${pic}${d.why ? '<i class="veil"></i>' : ''}<span class="ring" style="--rc:${rc}"><b>0</b></span>${d.why ? `<span class="why">${WHY[d.why][lang === 'en' ? 1 : 0]}</span>` : ''}</div>`;
    }).join('');
    const cards = $$('.pc', wrap), rings = $$('.ring', wrap);
    const chosen = cards.filter((c, n) => DATA[n].slot != null), rej = cards.filter((c, n) => DATA[n].slot == null);

    gsap.set(spread, { xPercent: -50, yPercent: -50 });
    const sr = stage.getBoundingClientRect(), cx = sr.left + sr.width / 2, cy = sr.top + sr.height / 2;
    const slots = {};
    $$('.slot', spread).forEach((s) => { const r = s.getBoundingClientRect(); slots[s.dataset.slot] = { x: r.left + r.width / 2 - cx, y: r.top + r.height / 2 - cy, k: r.width / cs }; });
    cards.forEach((c, n) => {
      const col = n % cols, row = Math.floor(n / cols);
      c._g = { x: (col - (cols - 1) / 2) * cell, y: (row - (rows - 1) / 2) * cell };
      c._s = DATA[n].slot != null ? slots[DATA[n].slot] : null;
    });

    gsap.set(cards, { x: (n) => rnd(n + 1) * cell * 0.95, y: (n) => rnd(n + 20) * cell * 0.55, rotation: (n) => rnd(n + 50) * 26, zIndex: (n) => Math.round((rnd(n + 7) + 1) * 6) });
    gsap.set(rings, { autoAlpha: 0, scale: 0.5 });
    gsap.set($$('.why', wrap), { autoAlpha: 0, y: 8 });
    gsap.set(spread, { autoAlpha: 0, scale: 0.94 });

    let cur = -1;
    const setCap = (t) => {
      let k = 0; CAP_AT.forEach((v, n) => { if (t >= v) k = n; });
      if (k === cur) return; cur = k;
      caps.forEach((c, n) => c.classList.toggle('on', n === k)); dots.forEach((d, n) => d.classList.toggle('on', n === k));
    };
    const tl = gsap.timeline({
      defaults: { ease: 'power2.inOut' }, onUpdate() { setCap(this.time()); },
      scrollTrigger: { trigger: sec, start: 'top top', end: '+=430%', pin: true, scrub: 0.6, anticipatePin: 1 },
    });
    // 1 → 2: the pile sorts itself into a grid
    tl.to(cards, { x: (n, c) => c._g.x, y: (n, c) => c._g.y, rotation: 0, duration: 1.2, stagger: 0.03 }, 0.4);
    // 2: every photo gets a score
    tl.to(rings, { autoAlpha: 1, scale: 1, duration: 0.3, stagger: 0.03, ease: 'back.out(2)' }, 1.9);
    cards.forEach((c, n) => {
      const o = { v: 0 }, ring = rings[n], b = ring.firstElementChild;
      tl.to(o, { v: DATA[n].s, duration: 0.9, ease: 'power1.out', onUpdate() { b.textContent = Math.round(o.v); ring.style.setProperty('--s', o.v.toFixed(1)); } }, 1.95 + n * 0.03);
    });
    // 3: rejected photos are labelled and fall away
    tl.to($$('.why', wrap), { autoAlpha: 1, y: 0, duration: 0.3, stagger: 0.04, ease: 'power2.out' }, 3.4)
      .to($$('.veil', wrap), { opacity: 1, duration: 0.4 }, 3.4)
      .to(rej, { y: (n, c) => c._g.y + sh * 1.15, rotation: (n) => rnd(n + 80) * 38, autoAlpha: 0, duration: 1, stagger: 0.06, ease: 'power2.in' }, 4.2);
    // 4: the chosen ones fly into the page template
    tl.to(chosen.map((c) => $('.ring', c)), { autoAlpha: 0, scale: 0.5, duration: 0.3 }, 5.4)
      .to(spread, { autoAlpha: 1, scale: 1, duration: 0.7, ease: 'power2.out' }, 5.5)
      .to(chosen, { x: (n, c) => c._s.x, y: (n, c) => c._s.y, scale: (n, c) => c._s.k, borderRadius: (n, c) => 6 / c._s.k, boxShadow: '0 0 0 0 rgba(0,0,0,0)', duration: 1.2, stagger: 0.07 }, 5.7)
      .set($$('.slot img', spread), { opacity: 1 }, 7.3)
      .set(chosen, { autoAlpha: 0 }, 7.32);
    // 5: the spread closes into a book
    const fit = Math.min(1.7, (sw * 0.8) / (W / 2), (sh * 0.84) / (W / 2));
    tl.to(flip, { rotationY: sgn * 180, duration: 1.4 }, 7.6)
      .to(spread, { x: -sgn * W / 4 * fit, scale: fit, duration: 1.3 }, 8.2)
      .to({}, { duration: 0.7 });
    clean.push(() => { wrap.innerHTML = ''; spread.style.width = ''; caps.forEach((c, n) => c.classList.toggle('on', n === 0)); dots.forEach((d, n) => d.classList.toggle('on', n === 0)); });
  }

  function rest() {
    $$('.sec-head').forEach((h) => gsap.from(h.children, { y: 40, autoAlpha: 0, duration: 1, ease: 'expo.out', stagger: 0.1, scrollTrigger: { trigger: h, start: 'top 85%', once: true } }));
    gsap.set('.bento .card', { autoAlpha: 0, y: 60 });
    ScrollTrigger.batch('.bento .card', { start: 'top 90%', once: true, onEnter: (b) => gsap.to(b, { autoAlpha: 1, y: 0, duration: 1, ease: 'expo.out', stagger: 0.1, clearProps: 'transform' }) });
    gsap.fromTo('.step-row', { '--sp': 0 }, { '--sp': 1, ease: 'none', scrollTrigger: { trigger: '.step-row', start: 'top 78%', end: 'top 30%', scrub: 0.5 } });
    gsap.from('.num', { scale: 0.4, autoAlpha: 0, duration: 0.7, ease: 'back.out(2.2)', stagger: 0.2, scrollTrigger: { trigger: '.step-row', start: 'top 76%', once: true } });
    gsap.from('.book-stage', { y: 80, rotation: -4, autoAlpha: 0, duration: 1.2, ease: 'expo.out', scrollTrigger: { trigger: '.book-stage', start: 'top 80%', once: true } });
    gsap.from('.trust li', { y: 40, autoAlpha: 0, duration: 0.9, ease: 'expo.out', stagger: 0.1, scrollTrigger: { trigger: '.trust', start: 'top 82%', once: true } });
    const ct = gsap.timeline({ scrollTrigger: { trigger: '.cta', start: 'top 62%', once: true } });
    ct.from('.big-smiley', { scale: 0.5, rotation: -30, autoAlpha: 0, duration: 1, ease: 'back.out(1.8)' })
      .fromTo('.bs-mouth', { '--m': 100 }, { '--m': 0, duration: 0.8, ease: 'power2.out' }, 0.35)
      .from('.cta h2, .cta .btn', { y: 40, autoAlpha: 0, duration: 0.9, ease: 'expo.out', stagger: 0.1 }, 0.2);
  }

  // the smiley's eyes follow the pointer
  function eyes(clean) {
    const svg = $('.big-smiley'), gs = $$('[data-eye]', svg);
    const onMove = (e) => {
      const r = svg.getBoundingClientRect(); if (r.bottom < 0 || r.top > innerHeight) return;
      const dx = e.clientX - (r.left + r.width / 2), dy = e.clientY - (r.top + r.height / 2), d = Math.hypot(dx, dy) || 1, m = Math.min(7, d / 40);
      gs.forEach((g) => g.setAttribute('transform', `translate(${(dx / d * m).toFixed(2)} ${(dy / d * m).toFixed(2)})`));
    };
    window.addEventListener('pointermove', onMove, { passive: true });
    clean.push(() => { window.removeEventListener('pointermove', onMove); gs.forEach((g) => g.removeAttribute('transform')); });
  }

  function build() {
    if (!hasG || RM.matches) { html.classList.remove('anim'); if (lenis) { lenis.destroy(); lenis = null; } return; }
    html.classList.add('anim');
    if (!lenis && window.Lenis) {
      lenis = new Lenis({ autoRaf: false });
      lenis.on('scroll', ScrollTrigger.update);
      gsap.ticker.add((t) => { if (lenis) lenis.raf(t * 1000); });
      gsap.ticker.lagSmoothing(0);
    }
    ctx = gsap.context(() => {
      const clean = [];
      hero(clean); statement(); core(clean); rest(); eyes(clean);
      return () => clean.forEach((f) => f());
    });
    first = false;
    ScrollTrigger.refresh();
  }
  function rebuild() { if (ctx) { ctx.revert(); ctx = null; } build(); }

  let lastW = innerWidth, rt;
  window.addEventListener('resize', () => { if (innerWidth === lastW) return; lastW = innerWidth; clearTimeout(rt); rt = setTimeout(rebuild, 220); });
  RM.addEventListener('change', rebuild);

  const want = new URLSearchParams(location.search).get('lang');
  splitWords();
  if (want === 'en') setLang('en', true);
  const start = () => build();
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(start); else start();
})();
