'use client';
import { useEffect, useMemo, useRef, useState } from 'react';
import { analyzeFile, BIG, demoPhotos } from '../lib/analyze';
import { fetchOriginal, uploadOriginal } from '../lib/upload';
import { buildPages, loadFonts, makePdfs, photoCountFor, preflight, renderCover, renderPage, SIZES, spineMm, Check } from '../lib/layout';
import { callAgent, DEFAULT_PROMPT_EN, DEFAULT_PROMPT_HE, markDuplicates, runSelection, shortlist } from '../lib/select';
import { price, pullNow, store } from '../lib/store';
import { Order, Photo, Project, Settings } from '../lib/types';
import { PDFS } from '../lib/pdfs';
import { Admin, AdminServer, Account, Help, OrdersView, STATES } from './extra';

const uid = () => Math.random().toString(36).slice(2, 8);
const Logo = () => (<svg viewBox="0 0 64 64" aria-hidden><defs><linearGradient id="lg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stopColor="#ffb703" /><stop offset="1" stopColor="#ff5d8f" /></linearGradient></defs><circle cx="32" cy="32" r="28" fill="url(#lg)" /><circle cx="23" cy="27" r="3.4" fill="#2a1240" /><circle cx="41" cy="27" r="3.4" fill="#2a1240" /><path d="M20 38q12 13 24 0" stroke="#2a1240" strokeWidth="4" fill="none" strokeLinecap="round" /></svg>);
const G = () => (<svg viewBox="0 0 48 48"><path fill="#EA4335" d="M24 9.5c3.5 0 6.6 1.2 9.1 3.6l6.8-6.8C35.8 2.4 30.3 0 24 0 14.6 0 6.5 5.4 2.6 13.2l7.9 6.1C12.4 13.6 17.7 9.5 24 9.5z" /><path fill="#4285F4" d="M46.5 24.5c0-1.6-.1-3.1-.4-4.5H24v9h12.7c-.6 3-2.3 5.5-4.8 7.2l7.5 5.8c4.4-4.1 7.1-10.1 7.1-17.5z" /><path fill="#FBBC05" d="M10.5 28.7A14.5 14.5 0 0 1 9.5 24c0-1.6.3-3.2.8-4.7l-7.9-6.1A24 24 0 0 0 0 24c0 3.9.9 7.5 2.6 10.8l7.9-6.1z" /><path fill="#34A853" d="M24 48c6.5 0 11.9-2.1 15.9-5.8l-7.5-5.8c-2.1 1.4-4.8 2.3-8.4 2.3-6.3 0-11.6-4.1-13.5-9.8l-7.9 6.1C6.5 42.6 14.6 48 24 48z" /></svg>);

export default function App() {
  const [lang, setLang] = useState<'he' | 'en'>('he');
  const L = (he: string, en: string) => (lang === 'he' ? he : en);
  const [user, setUser] = useState<ReturnType<typeof store.user>>(null);
  const [view, setView] = useState<'home' | 'auth' | 'projects' | 'wizard' | 'orders' | 'account' | 'admin' | 'help'>('home');
  const [authStep, setAuthStep] = useState<'choose' | 'google' | 'consent' | 'email' | 'phone'>('choose');
  const [pr, setPr] = useState<Project | null>(null);
  const [step, setStep] = useState(1);
  const [cookie, setCookie] = useState(false);
  const [toast, setToast] = useState('');
  const [ready, setReady] = useState(false);
  const flash = (m: string) => { setToast(m); setTimeout(() => setToast(''), 3500); };

  useEffect(() => {
    const l = (localStorage.getItem('smy:lang') as 'he' | 'en') || 'he'; setLang(l);
    setUser(store.user()); setCookie(!localStorage.getItem('smy:cookie')); setReady(true);
    fetch('/api/me').then((r) => (r.ok ? r.json() : null)).then((m) => { if (m && m.email) { const u = { email: m.email, name: m.name || m.email, role: m.role || 'customer', prefs: { email: true, push: false }, real: true } as never; store.saveUser(u); setUser(u); void pullNow(); if (new URLSearchParams(location.search).get('signed')) { flash(L('מחובר עם Google (אמיתי)', 'Signed in with Google (real)')); setPr(mk([], l)); setStep(1); setView('wizard'); } } }).catch(() => {});
    { const ae = new URLSearchParams(location.search).get('autherr'); if (ae) flash(L('ההתחברות נכשלה (' + ae + '), נסו שוב', 'Sign-in failed (' + ae + '), try again')); }
    if ('serviceWorker' in navigator) navigator.serviceWorker.register('/sw.js').catch(() => {});
    const q = new URLSearchParams(location.search); const st = +(q.get('step') || 0), v = q.get('view');
    if (v) setView(v as 'home'); if (q.get('demo') || st) { void startDemo(l, st, q.get('demo')); }
  }, []);
  useEffect(() => { document.documentElement.lang = lang; document.documentElement.dir = lang === 'he' ? 'rtl' : 'ltr'; localStorage.setItem('smy:lang', lang); }, [lang]);
  useEffect(() => { if (!pr) return; const t = setTimeout(() => { const all = store.projects().filter((p) => p.id !== pr.id); if (!store.saveProjects([{ ...pr, updated: Date.now() }, ...all].slice(0, 20))) flash(L('שמירה אוטומטית מוגבלת (אחסון מלא)', 'Autosave limited (storage full)')); }, 800); return () => clearTimeout(t); }, [pr]);

  useEffect(() => { // restore previews on a new device from private cloud copies
    if (!pr) return; const miss = pr.photos.filter((x) => x.obj && (!x.thumb || !BIG.has(x.id))); if (!miss.length) return; let dead = false;
    (async () => { const got = new Map<string, string>(); let i = 0; const work = async () => { while (i < miss.length && !dead) { const x = miss[i++]; const f = await fetchOriginal(x.obj!, x.name); if (!f) continue; try { const a = await analyzeFile(f, x.id); got.set(x.id, a.thumb); } catch { /* skip */ } } };
      await Promise.all([work(), work(), work()]); if (!dead && got.size) setPr((cur) => (cur && cur.id === pr.id ? { ...cur, photos: cur.photos.map((x) => (got.has(x.id) ? { ...x, thumb: got.get(x.id)! } : x)) } : cur)); })();
    return () => { dead = true; };
  }, [pr?.id, pr?.photos.length]);
  const byId = useMemo(() => new Map((pr?.photos || []).map((p) => [p.id, p])), [pr?.photos]);
  const mk = (photos: Photo[], l: 'he' | 'en'): Project => ({ id: 'p' + uid(), created: Date.now(), updated: Date.now(), photos, selected: [], cover: '', confidence: 0, flags: [], captions: {}, sections: {},
    settings: { title: '', names: '', message: '', sizeId: 'sq21', pages: 8, themeId: 'sunny', layout: 'auto', paper: 'matte', cover: 'soft', qty: 1, gift: false, person: false, prompt: l === 'he' ? DEFAULT_PROMPT_HE : DEFAULT_PROMPT_EN, lang: l } });
  async function startDemo(l: 'he' | 'en', st: number, mode: string | null) {
    const p = mk(demoPhotos(), l); p.settings.title = l === 'he' ? 'הקיץ שלנו' : 'Our Summer'; p.settings.names = l === 'he' ? 'דנה ויובל (דמו)' : 'Dana & Yuval (demo)'; p.settings.message = l === 'he' ? 'תודה על כל הרגעים\nהמשך יהיה מדהים' : 'Thank you for every moment\nThe best is yet to come';
    setPr(p); setView('wizard'); setStep(1); if (st >= 3 || mode === 'select') { await runAgent(p, l); setStep(Math.max(st, 3)); if (st >= 4) setStep(st); }
  }
  function openProject(p: Project) { setPr(p); setStep(p.selected.length ? 4 : 1); setView('wizard'); }
  const theme = (id?: string) => store.themes().find((t) => t.id === (id || pr?.settings.themeId)) || store.themes()[0];

  // ---- selection agent ----
  const [busy, setBusy] = useState(''); const [prog, setProg] = useState(0); const [aiNote, setAiNote] = useState('');
  async function runAgent(p0: Project, l = lang) {
    const p: Project = { ...p0, photos: p0.photos.map((x) => ({ ...x })) }; const Lx = (a: string, b: string) => (l === 'he' ? a : b);
    const size = SIZES.find((s) => s.id === p.settings.sizeId) || SIZES[0]; const minPx = Math.round(Math.max(size.w, size.h) / 25.4 * 150);
    setProg(0.05); setBusy(Lx('מסנן טכנית: חדות, חשיפה, רזולוציה…', 'Technical pass: sharpness, exposure, resolution…')); await new Promise((r) => setTimeout(r, 500));
    markDuplicates(p.photos, minPx); setProg(0.3); setBusy(Lx('מזהה כפילויות ומרכז מועמדות…', 'Finding duplicates and shortlisting…')); await new Promise((r) => setTimeout(r, 500));
    const sl = shortlist(p.photos, 24); setProg(0.45); setBusy(Lx(`סוכן ה-AI בוחן ${sl.length} תמונות לפי ההנחיה שלך…`, `AI agent reviewing ${sl.length} photos with your prompt…`));
    const ai = await callAgent(sl, { ...p.settings, lang: l }, (x) => (x.demo ? '' : BIG.get(x.id) || ''));
    setProg(0.85); setBusy(Lx('בוחר בצורה מאוזנת, בוחר קאבר, מסדר כרונולוגית…', 'Balancing, picking cover, ordering by date…')); await new Promise((r) => setTimeout(r, 400));
    const count = Math.min(photoCountFor(p.settings.pages), p.photos.filter((x) => !x.dupOf).length);
    const res = runSelection(p.photos, ai, sl, { ...p.settings, lang: l }, count);
    const np = { ...p, selected: res.selected, cover: res.cover, confidence: res.confidence, flags: res.flags, sections: res.sections, captions: res.captions };
    setAiNote(res.usedAi ? Lx('הציונים והכיתובים הופקו על ידי Gemini', 'Scores and captions generated by Gemini') : Lx('מצב טכני בלבד (ה-AI לא זמין כרגע)', 'Technical mode only (AI unavailable right now)'));
    setPr(np); setProg(1); setBusy(''); return np;
  }

  const nav = (v: typeof view, label: string) => <button key={v} className={view === v ? 'on' : ''} onClick={() => { setView(v); }}>{label}</button>;
  const role = user?.role || 'customer';
  if (!ready) return <main />;
  return (<main className={view === 'wizard' || view === 'admin' ? 'wide' : ''}>
    {toast && <div className="toast" role="status">{toast}</div>}
    <header><div className="logo"><Logo /><span>SmileyON</span></div>
      <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}><span className="badge">{L('דמו · נתונים בדויים', 'Demo · fictional data')}</span>
        <button className="btn sec mini" aria-label="language" onClick={() => setLang(lang === 'he' ? 'en' : 'he')}>{lang === 'he' ? 'EN' : 'עב'}</button></div></header>
    <nav className="nav" aria-label="main">{nav('home', L('בית', 'Home'))}{nav('projects', L('הפרויקטים שלי', 'My projects'))}{nav('orders', L('הזמנות', 'Orders'))}{nav('account', L('חשבון', 'Account'))}{nav('help', L('עזרה', 'Help'))}{(role === 'admin' || role === 'support' || role === 'print') && nav('admin', L('ניהול', 'Admin'))}</nav>

    {view === 'home' && <Home L={L} user={user} onStart={() => (user ? (setPr(mk([], lang)), setStep(1), setView('wizard')) : (setAuthStep('choose'), setView('auth')))} onDemo={() => startDemo(lang, 0, null)} onGuest={() => { setPr(mk([], lang)); setStep(1); setView('wizard'); }} />}
    {view === 'auth' && <Auth L={L} step={authStep} setStep={setAuthStep} done={(u) => { store.saveUser(u); setUser(u); store.log(u.email, 'login'); setPr(mk([], lang)); setStep(1); setView('wizard'); flash(L('מחובר (דמו)', 'Signed in (demo)')); }} />}
    {view === 'projects' && <Projects L={L} lang={lang} open={openProject} newP={() => { setPr(mk([], lang)); setStep(1); setView('wizard'); }} />}
    {view === 'orders' && <OrdersView L={L} lang={lang} reorder={(o) => { const c: Project = { ...o.project, id: 'p' + uid(), created: Date.now(), approved: false }; setPr(c); setStep(4); setView('wizard'); flash(L('הפרויקט שוכפל להזמנה חוזרת', 'Project duplicated for reorder')); }} />}
    {view === 'account' && <Account L={L} user={user} setUser={(u) => { setUser(u); store.saveUser(u); }} onDelete={() => { void store.deleteRemote(); store.clearAll(); PDFS.clear(); setUser(null); setPr(null); setView('home'); flash(L('החשבון וכל הנתונים נמחקו', 'Account and all data deleted')); }} />}
    {view === 'help' && <Help L={L} />}
    {view === 'admin' && (user as { real?: boolean } | null)?.real && <AdminServer L={L} lang={lang} serverRole={role} />}
    {view === 'admin' && !(user as { real?: boolean } | null)?.real && <Admin L={L} lang={lang} role={role} setRole={(r) => { const u = user || { email: 'admin@demo.local', name: 'Demo', role: r, prefs: {} }; const nu = { ...u, role: r }; setUser(nu); store.saveUser(nu); }} byIdOf={(p) => new Map(p.photos.map((x) => [x.id, x]))} themeOf={theme} />}
    {view === 'wizard' && pr && <Wizard L={L} lang={lang} pr={pr} setPr={setPr} step={step} setStep={setStep} byId={byId} busy={busy} prog={prog} aiNote={aiNote} runAgent={runAgent} theme={theme} flash={flash} user={user} goOrders={() => setView('orders')} />}
    {cookie && <div style={{height:150}} aria-hidden />}
    {cookie && <div className="cookie" role="dialog" aria-label="cookies"><p>{L('אנחנו משתמשים רק בעוגיות הכרחיות. אנליטיקה (GA4/Meta) כבויה בדמו ותופעל רק באישורכם.', 'We use essential cookies only. Analytics (GA4/Meta) is off in this demo and would only run with your consent.')}</p>
      <div className="row2"><button className="btn gb" onClick={() => { localStorage.setItem('smy:cookie', '1'); store.addConsent('cookies-essential', true); setCookie(false); }}>{L('אישור הכרחיות', 'Essential only')}</button><button className="btn gg" onClick={() => { localStorage.setItem('smy:cookie', '1'); store.addConsent('cookies-analytics', false); setCookie(false); }}>{L('דחה אנליטיקה', 'Decline analytics')}</button></div></div>}
  </main>);
}

function Home({ L, user, onStart, onDemo, onGuest }: { L: (a: string, b: string) => string; user: unknown; onStart: () => void; onDemo: () => void; onGuest: () => void }) {
  const ph = useMemo(() => demoPhotos().slice(0, 3), []);
  return (<section className="card hero"><div className="fan" aria-hidden>{ph.map((p) => <div className="ph" key={p.id}><img className="scene" src={p.thumb} alt="" /></div>)}</div>
    <h1 style={{ margin: 0 }}><span className="sr" style={{ display: 'none' }}>SmileyON</span></h1>
    <h2>{L('הזיכרונות שלכם.', 'Your memories.')}<br /><em>{L('הספר המושלם.', 'The perfect book.')}</em></h2>
    <p>{L('מעלים תמונות. סוכן AI בוחר את הטובות ביותר, מעצב את הספר ומכין קבצי הדפסה. בלי מעצב, בלי כאב ראש.', 'Upload photos. An AI agent picks the best ones, lays out the book and prepares print files. No designer needed.')}</p>
    <button className="btn primary" onClick={onStart}>{L('בואו נתחיל', 'Get started')}</button>
    <button className="btn gbtn" onClick={onDemo}>{L('נסו עם תמונות דמו בדויות', 'Try with fictional demo photos')}</button>
    {!user && <button className="btn ghost" onClick={onGuest}>{L('המשך כאורח', 'Continue as guest')}</button>}
    <div className="fine">{L('הדמו לא דורש כרטיס אשראי. התמונות שתעלו נשארות בדפדפן שלכם, ורק תמונות מוקטנות נשלחות לניתוח AI.', 'The demo needs no credit card. Photos stay in your browser; only small thumbnails go to the AI for analysis.')}</div></section>);
}

function Auth({ L, step, setStep, done }: { L: (a: string, b: string) => string; step: string; setStep: (s: 'choose' | 'google' | 'consent' | 'email' | 'phone') => void; done: (u: { email: string; name: string; role: string; prefs: Record<string, boolean> }) => void }) {
  const [email, setEmail] = useState(''), [pw, setPw] = useState(''), [phone, setPhone] = useState(''), [code, setCode] = useState(''), [sent, setSent] = useState(false), [terms, setTerms] = useState(false), [minors, setMinors] = useState(false), [pm, setPm] = useState({ photos: true, email: true });
  const fin = (e: string, n: string) => { store.addConsent('terms+privacy', true); if (minors) store.addConsent('guardian-confirmation', true); done({ email: e, name: n, role: 'customer', prefs: { email: true, push: false } }); };
  if (step === 'google') return (<div className="gsheet"><div className="gtop"><G /> {L('כניסה באמצעות Google', 'Sign in with Google')}</div><h2>{L('בחרו חשבון', 'Choose an account')}</h2><p>{L('כדי להמשיך אל SmileyON', 'to continue to SmileyON')}</p>
    <button className="acct" onClick={() => setStep('consent')}><span className="av">ד</span><span><b>{L('דנה לוי', 'Dana Levi')}</b><small>dana.demo@example.com</small></span></button>
    <p style={{ fontSize: 12 }}>{L('מסך הדמו מדמה את חלון הבחירה של Google. בגרסה האמיתית: Google OAuth 2.0 (דורש Client ID חינמי מ-Google Cloud והגדרת דומיין).', 'This simulates Google’s account chooser. Production uses Google OAuth 2.0 (free Client ID from Google Cloud plus a verified domain).')}</p>
    <button className="btn gg" onClick={() => setStep('choose')}>{L('חזרה', 'Back')}</button></div>);
  if (step === 'consent') return (<div className="gsheet"><div className="gtop"><G /> Google</div><h2>{L('SmileyON רוצה גישה לחשבון Google שלך', 'SmileyON wants access to your Google Account')}</h2><p>dana.demo@example.com</p>
    <ul className="perms"><li><span className="ic">🖼️</span><div>{L('הצגה ובחירה של תמונות מ-Google Photos', 'View and select photos from Google Photos')}<small>{L('קריאה בלבד. רק התמונות שתבחרו במסך הבחירה.', 'Read-only. Only photos you pick in the picker.')}</small><span className="tag">photospicker.mediaitems.readonly</span></div></li>
      <li><span className="ic">👤</span><div>{L('שם, אימייל ותמונת פרופיל', 'Name, email and profile picture')}<small>{L('לזיהוי ולשליחת אישורי הזמנה.', 'To identify you and send order emails.')}</small></div></li>
      <li><span className="ic">🔒</span><div>{L('לא נשמר ולא משמש לפרסום או לאימון AI', 'Not stored, not used for ads or AI training')}<small>{L('אפשר לבטל בכל רגע ב-myaccount.google.com/permissions', 'Revoke any time at myaccount.google.com/permissions')}</small></div></li></ul>
    <label style={{ display: 'flex', gap: 8, fontSize: 14 }}><input type="checkbox" checked={terms} onChange={(e) => setTerms(e.target.checked)} />{L('אני מסכים/ה לתנאי השימוש ומדיניות הפרטיות (חוק הגנת הפרטיות ו-GDPR)', 'I accept the terms and privacy policy (Israeli privacy law and GDPR)')}</label>
    <label style={{ display: 'flex', gap: 8, fontSize: 14, marginTop: 6 }}><input type="checkbox" checked={minors} onChange={(e) => setMinors(e.target.checked)} />{L('אם יש תמונות של קטינים, אני אפוטרופוס/ית שמאשר/ת', 'If photos show minors, I confirm I am their guardian')}</label>
    <div className="row2"><button className="btn gg" onClick={() => setStep('choose')}>{L('ביטול', 'Cancel')}</button><button className="btn gb" disabled={!terms} style={{ opacity: terms ? 1 : .5 }} onClick={() => { store.addConsent('google-photos-readonly', true); fin('dana.demo@example.com', 'Dana'); }}>{L('אפשר', 'Allow')}</button></div>
    <p style={{ fontSize: 12, marginTop: 10 }}>{L('דמו: ההרשאה מדומה. אין גישה אמיתית ל-Google Photos.', 'Demo: simulated permission. No real Google Photos access.')}</p></div>);
  if (step === 'email') return (<section className="card"><h2>{L('התחברות / הרשמה', 'Sign in / Sign up')}</h2><label className="f" htmlFor="em">Email</label><input id="em" className="t" type="email" value={email} onChange={(e) => setEmail(e.target.value)} placeholder="you@example.com" />
    <label className="f" htmlFor="pw">{L('סיסמה (8+ תווים)', 'Password (8+ chars)')}</label><input id="pw" className="t" type="password" value={pw} onChange={(e) => setPw(e.target.value)} />
    <label style={{ display: 'flex', gap: 8, fontSize: 14, marginTop: 10 }}><input type="checkbox" checked={terms} onChange={(e) => setTerms(e.target.checked)} />{L('אני מסכים/ה לתנאים ולפרטיות', 'I accept terms and privacy')}</label>
    <p className="note">{L('דמו: אין שמירת סיסמאות ואין שליחת מייל אימות אמיתית. בייצור: Firebase Auth (חינמי) עם אימות מייל ואיפוס סיסמה.', 'Demo: no passwords stored, no real verification email. Production: Firebase Auth (free tier) with email verification and reset.')}</p>
    <button className="btn primary" disabled={!terms || !/.+@.+\..+/.test(email) || pw.length < 8} onClick={() => { store.notify('email', email, 'verify'); fin(email, email.split('@')[0]); }}>{L('המשך', 'Continue')}</button><button className="btn ghost" onClick={() => setStep('choose')}>{L('חזרה', 'Back')}</button></section>);
  if (step === 'phone') return (<section className="card"><h2>{L('כניסה עם קוד SMS', 'Sign in with SMS code')}</h2><input className="t" aria-label="phone" inputMode="tel" placeholder="05X-XXXXXXX" value={phone} onChange={(e) => setPhone(e.target.value)} />
    {sent && <><label className="f">{L('קוד (בדמו: 123456)', 'Code (demo: 123456)')}</label><input className="t" aria-label="code" inputMode="numeric" value={code} onChange={(e) => setCode(e.target.value)} /></>}
    <button className="btn primary mt" disabled={!/^0\d{8,9}$/.test(phone.replace(/-/g, '')) || (sent && code !== '123456')} onClick={() => (sent ? fin(phone + '@sms.demo', phone) : setSent(true))}>{sent ? L('אימות', 'Verify') : L('שלח קוד', 'Send code')}</button><button className="btn ghost" onClick={() => setStep('choose')}>{L('חזרה', 'Back')}</button></section>);
  void pm; void setPm;
  return (<section className="card center"><h2>{L('התחברות', 'Sign in')}</h2><p>{L('בחרו דרך כניסה. הכל בדמו מדומה, ללא נתונים אמיתיים.', 'Pick a method. Everything here is simulated.')}</p>
    <a className="btn gbtn" style={{ textDecoration: 'none', display: 'flex' }} href="/auth/login"><G /> {L('התחברות אמיתית עם Google', 'Sign in with Google (real)')}</a>
    <button className="btn sec" style={{ marginTop: 10 }} onClick={() => setStep('google')}>{L('דמו מדומה של Google', 'Simulated Google demo')}</button>
    <button className="btn gbtn" style={{ marginTop: 10 }} onClick={() => fin('apple.demo@privaterelay.example', 'Apple')}> {L('המשך עם Apple (מדומה)', 'Continue with Apple (simulated)')}</button>
    <button className="btn sec" style={{ marginTop: 10 }} onClick={() => setStep('email')}>{L('אימייל וסיסמה', 'Email and password')}</button>
    <button className="btn sec" style={{ marginTop: 10 }} onClick={() => setStep('phone')}>{L('קוד SMS', 'SMS code')}</button></section>);
}

function Projects({ L, lang, open, newP }: { L: (a: string, b: string) => string; lang: string; open: (p: Project) => void; newP: () => void }) {
  const [list, setList] = useState<Project[]>([]); useEffect(() => setList(store.projects()), []);
  const save = (l: Project[]) => { setList(l); store.saveProjects(l); };
  const days = (p: Project) => Math.max(0, 90 - Math.floor((Date.now() - p.updated) / 864e5));
  return (<section className="card"><div className="sp"><h2>{L('הפרויקטים שלי', 'My projects')}</h2><button className="btn primary mini" onClick={newP}>+ {L('חדש', 'New')}</button></div>
    <p>{L('נשמר אוטומטית במכשיר הזה. בדמו אין סנכרון בין מכשירים (בייצור: Firestore/Cloud SQL). טיוטות נמחקות 90 יום אחרי פעילות אחרונה, עם תזכורת מראש.', 'Autosaved on this device. No cross-device sync in the demo (production: Firestore/Cloud SQL). Drafts are deleted 90 days after last activity, with a reminder first.')}</p>
    {list.length === 0 && <p>{L('אין פרויקטים עדיין.', 'No projects yet.')}</p>}
    {list.map((p) => (<div key={p.id} className="card mt" style={{ padding: 12 }}><div className="sp"><div><b>{p.settings.title || L('ללא שם', 'Untitled')}</b><div className="note">{p.photos.length} {L('תמונות', 'photos')} · {new Date(p.updated).toLocaleString(lang === 'he' ? 'he-IL' : 'en-GB')} · {L(`נמחק בעוד ${days(p)} ימים`, `deleted in ${days(p)} days`)}</div></div>
      <div className="ctrl"><button className="btn sec mini" onClick={() => open(p)}>{L('פתח', 'Open')}</button><button className="btn sec mini" onClick={() => save([{ ...p, id: 'p' + uid(), settings: { ...p.settings, title: p.settings.title + ' (2)' }, updated: Date.now() }, ...list])}>{L('שכפל', 'Duplicate')}</button><button className="btn sec mini" onClick={() => save(list.filter((x) => x.id !== p.id))}>{L('מחק', 'Delete')}</button></div></div></div>))}</section>);
}

const stepsHe = ['תמונות', 'אפשרויות', 'בחירה', 'תצוגה', 'הזמנה', 'סיום'], stepsEn = ['Photos', 'Options', 'Selection', 'Preview', 'Checkout', 'Done'];
function Wizard(p: { L: (a: string, b: string) => string; lang: 'he' | 'en'; pr: Project; setPr: (x: Project) => void; step: number; setStep: (n: number) => void; byId: Map<string, Photo>; busy: string; prog: number; aiNote: string; runAgent: (p: Project, l?: 'he' | 'en') => Promise<Project>; theme: (id?: string) => ReturnType<typeof store.themes>[number]; flash: (m: string) => void; user: unknown; goOrders: () => void }) {
  const { L, lang, pr, setPr, step, setStep, byId, busy, prog, aiNote, runAgent, theme, flash } = p;
  const set = (k: Partial<Settings>) => setPr({ ...pr, settings: { ...pr.settings, ...k } });
  const [pk, setPk] = useState(''); const [over, setOver] = useState(false); const [loading, setLoading] = useState(0); const fileRef = useRef<HTMLInputElement>(null);
  async function pickGoogle() {
    try {
      const r = await fetch('/api/picker/start', { method: 'POST' });
      if (r.status === 401) { flash(L('צריך להתחבר עם Google קודם', 'Sign in with Google first')); location.href = '/auth/login'; return; }
      if (!r.ok) throw new Error('start');
      const ses = await r.json(); setPk(ses.pickerUri); setLoading(5); try { localStorage.setItem('smy:pk', ses.id); } catch {}
      flash(L('בחרו תמונות ב-Google Photos ואז חזרו לכאן', 'Pick photos in Google Photos, then come back here'));
      let ok = false; for (let i = 0; i < 100; i++) { await new Promise((z) => setTimeout(z, 3000)); const q = await fetch('/api/picker/poll?id=' + ses.id); if (!q.ok) break; const j = await q.json(); if (j.set) { ok = true; break; } }
      if (!ok) { setLoading(0); setPk(''); flash(L('לא נבחרו תמונות', 'No photos picked')); return; }
      const it = await (await fetch('/api/picker/items?id=' + ses.id)).json(); const files: File[] = [];
      for (let i = 0; i < it.items.length; i++) { setLoading(10 + Math.round((i / it.items.length) * 50)); const b = await fetch('/api/picker/img?u=' + encodeURIComponent(it.items[i].u)); if (b.ok) files.push(new File([await b.blob()], it.items[i].name || `gphoto-${i}.jpg`, { type: 'image/jpeg' })); }
      setPk(''); try { localStorage.removeItem('smy:pk'); } catch {} await addFiles(files);
    } catch { setLoading(0); flash(L('שגיאה בגישה ל-Google Photos', 'Google Photos error')); }
  }
  async function addFiles(fl: FileList | File[]) {
    const files = Array.from(fl as ArrayLike<File>).filter((f) => /image\/(jpeg|png|webp|heic|heif)/.test(f.type) || /\.(jpe?g|png|webp|heic|heif)$/i.test(f.name)); const out: Photo[] = []; let skipped = 0, noCloud = 0;
    for (let i = 0; i < files.length; i++) { setLoading(Math.round(((i + 1) / files.length) * 100)); if (files[i].size > 25 * 1024 * 1024) { skipped++; continue; } try { const ph = await analyzeFile(files[i]); if ((store.user() as { real?: boolean } | null)?.real) { const o = await uploadOriginal(files[i], (f) => setLoading(Math.round(((i + f) / files.length) * 100))); if (o) ph.obj = o; else noCloud++; } out.push(ph); } catch { skipped++; } }
    setLoading(0); setPr({ ...pr, photos: [...pr.photos, ...out] }); if (noCloud) flash(L(`${noCloud} תמונות לא נשמרו בענן (נשארו במכשיר)`, `${noCloud} photos not saved to cloud (kept on device)`)); if (skipped) flash(L(`${skipped} קבצים דולגו (פורמט או גודל לא נתמכים, HEIC תלוי בדפדפן)`, `${skipped} files skipped (unsupported format or size; HEIC depends on browser)`));
  }
  const stepsBar = (<div className="prog" role="progressbar" aria-valuenow={step} aria-valuemax={6}>{[1, 2, 3, 4, 5, 6].map((i) => <b key={i} className={i < step ? 'ok' : i === step ? 'on' : ''} />)}</div>);
  const lab = <div className="steplabel">{step}/6 · {(lang === 'he' ? stepsHe : stepsEn)[step - 1]}</div>;
  const zero = async () => { const np = await runAgent({ ...pr, settings: { ...pr.settings, title: pr.settings.title || L('הספר שלנו', 'Our Book') } }); void np; setStep(4); };

  if (step === 1) return (<>{stepsBar}{lab}<section className="card"><h2>{L('העלאת תמונות', 'Upload photos')}</h2>
    <div className={'drop' + (over ? ' over' : '')} role="button" tabIndex={0} onKeyDown={(e) => e.key === 'Enter' && fileRef.current?.click()} onClick={() => fileRef.current?.click()} onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={(e) => { e.preventDefault(); setOver(false); addFiles(e.dataTransfer.files); }}>
      <div style={{ fontSize: 40 }}>📷</div><b>{L('גררו תמונות לכאן או לחצו לבחירה', 'Drag photos here or tap to choose')}</b><p>{L('גלריה, מצלמה או מחשב. JPEG, PNG, WebP (HEIC כשהדפדפן תומך). עד 25MB לתמונה.', 'Gallery, camera or desktop. JPEG, PNG, WebP (HEIC where supported). Up to 25MB each.')}</p></div>
    <input ref={fileRef} type="file" accept="image/*" multiple hidden onChange={(e) => e.target.files && addFiles(e.target.files)} />
    {loading > 0 && <div className="bar mt" aria-label="upload"><i style={{ width: loading + '%' }} /></div>}
    <p className="note">{L('התמונות נשארות בדפדפן שלכם. נמחק מיקום GPS מהתצוגות המקדימות. רק תמונות קטנות נשלחות ל-AI. בדמו אין העלאה לשרת (בייצור: העלאה מקוטעת וממשיכה ל-Cloud Storage פרטי).', 'Photos stay in your browser. GPS is stripped from previews. Only small thumbnails go to the AI. The demo does no server upload (production: resumable chunked upload to private Cloud Storage).')}</p>
    {pk && <a className="btn primary" style={{ marginBottom: 10, display: 'block', textAlign: 'center' }} href={pk} target="_blank" rel="noopener">{L('פתחו את Google Photos ובחרו תמונות', 'Open Google Photos and pick photos')}</a>}
    <button className="btn gbtn" style={{ marginBottom: 10 }} onClick={pickGoogle}><G /> {L('בחירה מ-Google Photos (אמיתי)', 'Pick from Google Photos (real)')}</button>
    <button className="btn sec" onClick={() => { const d = demoPhotos(); setPr({ ...pr, photos: [...pr.photos, ...d] }); }}>{L('הוסף 20 תמונות דמו בדויות', 'Add 20 fictional demo photos')}</button>
    {pr.photos.length > 0 && <><div className="sp mt"><b>{pr.photos.length} {L('תמונות', 'photos')}</b><button className="btn ghost mini" onClick={() => setPr({ ...pr, photos: [], selected: [] })}>{L('נקה', 'Clear')}</button></div>
      <div className="grid g5">{pr.photos.map((x) => <div className="tile" key={x.id}><img className="scene" src={x.thumb} alt={x.name} /><span className="wm">{x.obj ? "☁ " : ""}{x.w}×{x.h}</span></div>)}</div>
      <button className="btn primary" onClick={zero}>⚡ {L('אוטומטי מלא: בנו לי ספר', 'Zero-touch: build my book')}</button>
      <button className="btn sec" style={{ marginTop: 8 }} onClick={() => setStep(2)}>{L('התאמה אישית', 'Customize')}</button></>}
    {busy && <Busy busy={busy} prog={prog} />}</section></>);

  if (step === 2) { const th = store.themes(); const size = SIZES.find((s) => s.id === pr.settings.sizeId)!; return (<>{stepsBar}{lab}<div className="two"><section className="card"><h2>{L('פרטי הספר', 'Book details')}</h2>
    <label className="f" htmlFor="ti">{L('כותרת', 'Title')}</label><input id="ti" className="t" value={pr.settings.title} onChange={(e) => set({ title: e.target.value })} />
    <label className="f" htmlFor="na">{L('שמות', 'Names')}</label><input id="na" className="t" value={pr.settings.names} onChange={(e) => set({ names: e.target.value })} />
    <label className="f" htmlFor="ms">{L('הקדשה / הודעה (עמוד אחרון)', 'Dedication / message (last page)')}</label><textarea id="ms" className="t" style={{ minHeight: 70 }} value={pr.settings.message} onChange={(e) => set({ message: e.target.value })} />
    <label className="f" htmlFor="sz">{L('גודל', 'Size')}</label><select id="sz" className="t" value={pr.settings.sizeId} onChange={(e) => set({ sizeId: e.target.value })}>{SIZES.map((s) => <option key={s.id} value={s.id}>{lang === 'he' ? s.name : s.nameEn}</option>)}</select>
    <label className="f" htmlFor="pg">{L(`מספר עמודים: ${pr.settings.pages} (כ-${photoCountFor(pr.settings.pages)} תמונות)`, `Pages: ${pr.settings.pages} (about ${photoCountFor(pr.settings.pages)} photos)`)}</label><input id="pg" type="range" min={8} max={60} step={2} value={pr.settings.pages} onChange={(e) => set({ pages: +e.target.value })} style={{ width: '100%', accentColor: '#ffb703' }} />
    <div className="two"><div><label className="f">{L('נייר', 'Paper')}</label><select className="t" value={pr.settings.paper} onChange={(e) => set({ paper: e.target.value as 'matte' })}><option value="matte">{L('מט 170g', 'Matte 170g')}</option><option value="premium">{L('פרימיום 200g', 'Premium 200g')}</option></select></div>
      <div><label className="f">{L('כריכה', 'Cover')}</label><select className="t" value={pr.settings.cover} onChange={(e) => set({ cover: e.target.value as 'soft' })}><option value="soft">{L('רכה', 'Softcover')}</option><option value="hard">{L('קשה', 'Hardcover')}</option></select></div></div>
    <p className="note">{L(`שדרה מחושבת: ${spineMm(pr.settings.pages, pr.settings.paper, pr.settings.cover)} מ"מ. גודל ${size.w}×${size.h} מ"מ.`, `Calculated spine: ${spineMm(pr.settings.pages, pr.settings.paper, pr.settings.cover)} mm. Size ${size.w}×${size.h} mm.`)}</p></section>
    <section className="card"><h2>{L('עיצוב', 'Design')}</h2><div className="tpls" style={{ gridTemplateColumns: 'repeat(2,1fr)' }}>{th.map((t) => <button key={t.id} className={'tpl' + (pr.settings.themeId === t.id ? ' sel' : '')} onClick={() => set({ themeId: t.id })}><div style={{ height: 54, borderRadius: 10, background: `linear-gradient(135deg,${t.coverBg[0]},${t.coverBg[1]})` }} /><b style={{ fontFamily: t.font }}>{lang === 'he' ? t.name : t.nameEn}</b></button>)}</div>
      <label className="f">{L('סוג עימוד', 'Layout style')}</label><select className="t" value={pr.settings.layout} onChange={(e) => set({ layout: e.target.value as 'auto' })}><option value="auto">{L('אוטומטי (לפי כיוון ומספר תמונות)', 'Auto (by orientation and count)')}</option><option value="grid4">{L('ארבע בעמוד', 'Four per page')}</option><option value="story1">{L('תמונה מלאה לעמוד', 'One full image per page')}</option><option value="collage3">{L('קולאז׳', 'Collage')}</option></select>
      <h2 className="mt" style={{ fontSize: 20 }}>{L('סוכן הבחירה (System Prompt)', 'Selection agent (system prompt)')}</h2>
      <p className="note">{L('זו ההנחיה שהסוכן מקבל בכל בחירה. אפשר לערוך אותה בחופשיות.', 'This is the instruction the agent receives for every selection. Edit it freely.')}</p>
      <textarea className="t" aria-label="system prompt" style={{ minHeight: 190, fontSize: 13 }} value={pr.settings.prompt} onChange={(e) => set({ prompt: e.target.value.slice(0, 2500) })} />
      <button className="btn ghost mini" onClick={() => set({ prompt: lang === 'he' ? DEFAULT_PROMPT_HE : DEFAULT_PROMPT_EN })}>{L('איפוס לברירת מחדל', 'Reset to default')}</button>
      <label style={{ display: 'flex', gap: 8, fontSize: 13, marginTop: 10 }}><input type="checkbox" checked={pr.settings.person} onChange={(e) => { set({ person: e.target.checked }); store.addConsent('person-grouping', e.target.checked); }} />{L('זיהוי אדם (אופציונלי, הסכמה מפורשת): קיבוץ תמונות של אותו אדם לאיזון. תיוג אנונימי בלבד, ללא נתונים ביומטריים שנשמרים, רק לפרויקט הזה.', 'Person grouping (opt-in, explicit consent): groups photos of the same person for balance. Anonymous labels only, no biometric data kept, this project only.')}</label></section></div>
    <button className="btn primary mt" onClick={async () => { await runAgent(pr); setStep(3); }}>{L('הפעל את הסוכן', 'Run the agent')}</button>{busy && <Busy busy={busy} prog={prog} />}<button className="btn ghost" onClick={() => setStep(1)}>{L('חזרה', 'Back')}</button></>); }

  if (step === 3) return <Selection {...p} set={set} byId={byId} />;
  if (step === 4) return (<>{stepsBar}{lab}<Preview L={L} lang={lang} pr={pr} setPr={setPr} byId={byId} theme={theme} onNext={() => setStep(5)} onBack={() => setStep(3)} /></>);
  if (step === 5) return (<>{stepsBar}{lab}<Checkout L={L} lang={lang} pr={pr} setPr={setPr} byId={byId} theme={theme} flash={flash} done={() => setStep(6)} back={() => setStep(4)} /></>);
  return (<>{stepsBar}{lab}<Done L={L} lang={lang} pr={pr} goOrders={p.goOrders} again={() => { setPr({ ...pr, id: 'p' + uid(), approved: false }); setStep(4); }} /></>);
}

function Busy({ busy, prog }: { busy: string; prog: number }) { return (<div className="mt"><div className="status"><span className="dots"><i /><i /><i /></span>{busy}</div><div className="bar mt"><i style={{ width: prog * 100 + '%' }} /></div></div>); }

function Selection(p: { L: (a: string, b: string) => string; lang: 'he' | 'en'; pr: Project; setPr: (x: Project) => void; setStep: (n: number) => void; byId: Map<string, Photo>; aiNote: string; busy: string; prog: number; runAgent: (p: Project) => Promise<Project>; set: (k: Partial<Settings>) => void }) {
  const { L, pr, setPr, byId, aiNote } = p; const sel = pr.selected.map((i) => byId.get(i)).filter(Boolean) as Photo[]; const pool = pr.photos.filter((x) => !pr.selected.includes(x.id));
  const move = (i: number, d: number) => { const a = [...pr.selected]; const j = i + d; if (j < 0 || j >= a.length) return; [a[i], a[j]] = [a[j], a[i]]; setPr({ ...pr, selected: a }); };
  const [swap, setSwap] = useState<string | null>(null); const cv = pr.confidence;
  const stepsBar = (<div className="prog">{[1, 2, 3, 4, 5, 6].map((i) => <b key={i} className={i < 3 ? 'ok' : i === 3 ? 'on' : ''} />)}</div>);
  return (<>{stepsBar}<div className="steplabel">3/6 · {L('בחירה', 'Selection')}</div><section className="card"><h2>{L('הסוכן בחר עבורכם', 'The agent picked for you')}</h2>
    <div className="conf"><div className="meter" style={{ ['--v' as string]: cv, ['--c2' as string]: cv >= 75 ? '#2fd98a' : cv >= 55 ? '#ffb703' : '#ff5d8f' }}><span>{cv}%</span></div><div><b>{L('ציון ביטחון', 'Confidence')}</b><div className="note">{aiNote}</div></div></div>
    {pr.flags.map((f, i) => <div key={i} className={'chip ' + (f.includes('AI') ? 'warn' : /הוסרו|removed/.test(f) ? '' : 'warn')} style={{ margin: '6px 4px 0 0' }}>⚠ {f}</div>)}
    {cv < 60 && <div className="chip bad mt">{L('ביטחון נמוך: ההזמנה לא תישלח להדפסה בלי אישור מפורש ובדיקה בצוות.', 'Low confidence: the order will not go to print without explicit approval and staff review.')}</div>}
    <p className="mt">{L('נבחרו', 'Selected')} {sel.length}. {L('לחצו על ◀ ▶ לשינוי סדר, ✕ להסרה, ⭐ לקאבר, ⇄ להחלפה.', 'Use ◀ ▶ to reorder, ✕ to remove, ⭐ for cover, ⇄ to swap.')}</p>
    <div className="grid g5">{sel.map((x, i) => (<div key={x.id} className="pick sel" style={{ animationDelay: i * 40 + 'ms' }}><img className="scene" src={x.thumb} alt={x.name} /><div className="ring" style={{ ['--s' as string]: x.score }}><span>{x.score}</span></div>{pr.cover === x.id && <span className="chip ok" style={{ position: 'absolute', bottom: 40, right: 4 }}>⭐ {L('קאבר', 'Cover')}</span>}
      <div className="why">{x.caption || x.reason}{x.person ? ` · ${x.person}` : ''}</div>
      <div className="ctrl" style={{ gap: 2 }}><button className="btn sec mini" aria-label="earlier" onClick={() => move(i, -1)}>◀</button><button className="btn sec mini" aria-label="later" onClick={() => move(i, 1)}>▶</button><button className="btn sec mini" aria-label="cover" onClick={() => setPr({ ...pr, cover: x.id })}>⭐</button><button className="btn sec mini" aria-label="swap" onClick={() => setSwap(x.id)}>⇄</button><button className="btn sec mini" aria-label="remove" onClick={() => setPr({ ...pr, selected: pr.selected.filter((s) => s !== x.id) })}>✕</button></div></div>))}</div>
    {swap !== null && <div className="card mt" style={{ padding: 12 }}><b>{L('בחרו תמונה להחלפה/הוספה', 'Choose a replacement / addition')}</b><div className="grid g5">{pool.map((x) => <button key={x.id} className="pick" onClick={() => { const a = pr.selected.includes(swap) ? pr.selected.map((s) => (s === swap ? x.id : s)) : [...pr.selected, x.id]; setPr({ ...pr, selected: a }); setSwap(null); }}><img className="scene" src={x.thumb} alt={x.name} style={{ opacity: 1 }} /><div className="why">{x.score} · {x.dupOf ? L('כפולה', 'duplicate') : x.reason}</div></button>)}</div><button className="btn ghost mini" onClick={() => setSwap(null)}>{L('סגור', 'Close')}</button></div>}
    <button className="btn sec mini mt" onClick={() => setSwap('')}>+ {L('הוסף תמונה', 'Add photo')}</button>
    <details className="mt"><summary>{L('ציוני ניתוח לכל תמונה', 'Analysis scores per photo')}</summary><table className="tb"><thead><tr><th>#</th><th>{L('חדות', 'Sharp')}</th><th>{L('חשיפה', 'Expo')}</th><th>AI</th><th>{L('סטטוס', 'Status')}</th></tr></thead><tbody>{pr.photos.map((x) => <tr key={x.id}><td>{x.name.slice(0, 14)}</td><td>{x.sharp}</td><td>{x.expo}</td><td>{x.aiScore ?? '-'}</td><td>{x.dupOf ? L('כפולה', 'dup') : pr.selected.includes(x.id) ? '✓' : x.lowRes ? L('רזולוציה נמוכה', 'low-res') : ''}</td></tr>)}</tbody></table></details>
    <div className="ctrl mt"><button className="btn sec" onClick={() => p.setStep(2)}>{L('חזרה', 'Back')}</button><button className="btn sec" onClick={async () => { await p.runAgent(pr); }}>{L('הפעל שוב', 'Run again')}</button><button className="btn primary" disabled={sel.length < 4} onClick={() => p.setStep(4)}>{L('לתצוגה מקדימה', 'To preview')}</button></div>
    {p.busy && <Busy busy={p.busy} prog={p.prog} />}</section></>);
}

function Preview({ L, lang, pr, setPr, byId, theme, onNext, onBack }: { L: (a: string, b: string) => string; lang: string; pr: Project; setPr: (x: Project) => void; byId: Map<string, Photo>; theme: (id?: string) => ReturnType<typeof store.themes>[number]; onNext: () => void; onBack: () => void }) {
  const th = theme(); const pages = useMemo(() => buildPages(pr, byId), [pr.selected, pr.settings.layout, pr.captions, pr.sections, byId]);
  const [imgs, setImgs] = useState<string[]>([]); const [cover, setCover] = useState(''); const [idx, setIdx] = useState(0); const [ok, setOk] = useState(false); const [wide, setWide] = useState(true); const [dir, setDir] = useState(0); const tx = useRef(0);
  useEffect(() => { setWide(window.innerWidth > 700); }, []);
  useEffect(() => { let off = false; (async () => { await loadFonts(th); const out: string[] = []; for (let i = 0; i < pages.length; i++) { const c = await renderPage(pr, pages[i], i, pages.length, byId, th, 1.6, false); out.push(c.toDataURL('image/jpeg', 0.8)); if (off) return; } if (!off) setImgs(out); const cv = await renderCover(pr, byId, th, 1.6, pages.length, false); if (!off) setCover(cv.toDataURL('image/jpeg', 0.8)); })(); return () => { off = true; }; }, [pages, th.id, pr.settings.title, pr.settings.names, pr.settings.message, pr.settings.sizeId, pr.cover, pr.settings.paper, pr.settings.cover, pr.settings.lang]);
  const checks = useMemo(() => preflight(pr, pages, byId), [pr, pages]);
  const spreads = wide ? Math.ceil(pages.length / 2) : pages.length;
  const cur = wide ? [imgs[idx * 2], imgs[idx * 2 + 1]].filter(Boolean) : [imgs[idx]].filter(Boolean);
  const [rep, setRep] = useState<{ page: number; slot: number } | null>(null); const pool = pr.photos.filter((x) => !pr.selected.includes(x.id));
  const hasBad = checks.some((c) => !c.ok && !c.warn);
  return (<section className="card"><h2>{L('תצוגה מקדימה', 'Preview')}</h2><p>{L('אותו מנוע מרנדר את התצוגה ואת קבצי ה-PDF, כך שמה שרואים הוא מה שמודפס.', 'The same engine renders the preview and the PDFs, so what you see is what prints.')}</p>
    <div className="note">{L('כריכה (גב + שדרה + חזית)', 'Cover (back + spine + front)')}</div>{cover ? <img src={cover} alt="cover" style={{ width: '100%', borderRadius: 12, boxShadow: '0 10px 30px #0008' }} /> : <div className="status">…</div>}
    <div className={'flip' + (wide ? '' : ' one') + (dir > 0 ? ' turn-f' : dir < 0 ? ' turn-b' : '')} key={idx} dir={lang === 'he' ? 'rtl' : 'ltr'} onTouchStart={(e) => { tx.current = e.touches[0].clientX; }} onTouchEnd={(e) => { const dx = e.changedTouches[0].clientX - tx.current; if (Math.abs(dx) < 50) return; const fwd = lang === 'he' ? dx > 0 : dx < 0; if (fwd && idx < spreads - 1) { setDir(1); setIdx(idx + 1); } else if (!fwd && idx > 0) { setDir(-1); setIdx(idx - 1); } }}>{cur.length ? cur.map((s, i) => <img key={i} src={s} alt={`page ${idx + i + 1}`} />) : <div className="status"><span className="dots"><i /><i /><i /></span></div>}</div>
    <div className="ctrl"><button className="btn sec mini" disabled={idx === 0} onClick={() => { setDir(-1); setIdx(idx - 1); }}>{lang === 'he' ? '→' : '←'}</button><span className="note">{idx + 1}/{spreads}</span><button className="btn sec mini" disabled={idx >= spreads - 1} onClick={() => { setDir(1); setIdx(idx + 1); }}>{lang === 'he' ? '←' : '→'}</button></div>
    <div className="ctrl mt">{pages[wide ? idx * 2 : idx]?.items.map((it, s) => <button key={it.id} className="btn sec mini" onClick={() => setRep({ page: wide ? idx * 2 : idx, slot: s })}>⇄ {L('החלף תמונה', 'Replace image')} {s + 1}</button>)}</div>
    {rep && <div className="card mt" style={{ padding: 12 }}><div className="grid g5">{pool.map((x) => <button key={x.id} className="pick" onClick={() => { const old = pages[rep.page].items[rep.slot].id; setPr({ ...pr, selected: pr.selected.map((s) => (s === old ? x.id : s)) }); setRep(null); }}><img className="scene" src={x.thumb} alt={x.name} style={{ opacity: 1 }} /></button>)}</div><button className="btn ghost mini" onClick={() => setRep(null)}>{L('סגור', 'Close')}</button></div>}
    <h2 className="mt" style={{ fontSize: 20 }}>{L('בדיקות Preflight', 'Preflight checks')}</h2>{checks.map((c: Check) => <div key={c.id} className={'chip ' + (c.ok ? 'ok' : c.warn ? 'warn' : 'bad')} style={{ display: 'flex', margin: '4px 0' }}>{c.ok ? '✓' : c.warn ? '⚠' : '✕'} {c.msg}</div>)}
    <label style={{ display: 'flex', gap: 8, marginTop: 14 }}><input type="checkbox" checked={ok} onChange={(e) => setOk(e.target.checked)} />{L('אני מאשר/ת את התצוגה הסופית. התשלום ויצירת הקבצים יתבצעו רק אחרי האישור הזה.', 'I approve the final preview. Payment and file generation happen only after this approval.')}</label>
    <div className="ctrl mt"><button className="btn sec" onClick={onBack}>{L('חזרה', 'Back')}</button><button className="btn primary" disabled={!ok || hasBad} onClick={() => { setPr({ ...pr, approved: true }); onNext(); }}>{L('אישור והמשך להזמנה', 'Approve and continue')}</button></div>{hasBad && <div className="chip bad mt">{L('בדיקה נכשלה: ההזמנה תיכנס לתור בדיקת אדמין ולא תישלח אוטומטית.', 'A check failed: the order goes to the admin review queue, not auto-sent.')}</div>}</section>);
}

function Checkout({ L, lang, pr, setPr, byId, theme, flash, done, back }: { L: (a: string, b: string) => string; lang: string; pr: Project; setPr: (x: Project) => void; byId: Map<string, Photo>; theme: (id?: string) => ReturnType<typeof store.themes>[number]; flash: (m: string) => void; done: () => void; back: () => void }) {
  const cat = store.catalog(); const pages = buildPages(pr, byId).length;
  const [ship, setShip] = useState<'standard' | 'express' | 'pickup'>('standard'); const [coupon, setCoupon] = useState(''); const [inst, setInst] = useState(1); const [a, setA] = useState({ name: '', phone: '', city: '', street: '', zip: '', email: store.user()?.email || '' }); const [err, setErr] = useState('');
  const [work, setWork] = useState(0); const [pm, setPm] = useState('card');
  const pc = price(pr, cat, ship, coupon, pages); const set = (k: Partial<Settings>) => setPr({ ...pr, settings: { ...pr.settings, ...k } }); const cur = (n: number) => '₪' + n.toLocaleString('he-IL');
  async function pay() {
    const e: string[] = []; if (ship !== 'pickup') { if (a.name.length < 2) e.push(L('שם', 'name')); if (!/^0\d{8,9}$/.test(a.phone.replace(/-/g, ''))) e.push(L('טלפון', 'phone')); if (a.city.length < 2) e.push(L('עיר', 'city')); if (a.street.length < 3) e.push(L('רחוב ומספר', 'street')); if (!/^\d{7}$/.test(a.zip)) e.push(L('מיקוד (7 ספרות)', 'ZIP (7 digits)')); } if (!/.+@.+\..+/.test(a.email)) e.push('email');
    if (e.length) { setErr(L('חסר/לא תקין: ', 'Missing/invalid: ') + e.join(', ')); return; } setErr('');
    const id = 'SMY-' + Math.floor(1000 + Math.random() * 9000); setWork(0.02); store.addConsent('order-' + id, true);
    const th = theme(); const files = await makePdfs(pr, byId, th, id, 11.8, (x) => setWork(x)); PDFS.set(id, files);
    const checks = preflight(pr, buildPages(pr, byId), byId); const bad = checks.some((c) => !c.ok && !c.warn) || pr.confidence < 60;
    const o: Order = { id, created: Date.now(), status: bad ? 'review' : 'paid', project: { ...pr, photos: pr.photos.filter((x) => pr.selected.includes(x.id)) }, total: pc.total, email: a.email, notes: [], detail: { ...pc, ship, inst, coupon, pm, name: a.name, city: a.city, street: a.street, phone: a.phone, pages }, history: [{ ts: Date.now(), status: 'draft' }, { ts: Date.now(), status: 'awaiting_approval' }, { ts: Date.now(), status: bad ? 'review' : 'paid' }] };
    const all = store.orders(); store.saveOrders([o, ...all]); store.notify('email', a.email, L('אישור הזמנה ' + id, 'Order confirmation ' + id)); store.notify('email', a.email, L('חשבונית מס/קבלה ' + id, 'Tax invoice/receipt ' + id)); store.log(a.email, 'order ' + id);
    flash(bad ? L('ההזמנה נשמרה ונשלחה לבדיקת אדמין (ביטחון נמוך/בדיקה נכשלה)', 'Order saved and sent to admin review (low confidence / failed check)') : L('התשלום (דמו) אושר, קבצי ההדפסה נוצרו', 'Payment (demo) confirmed, print files generated')); setWork(0); sessionStorage.setItem('smy:last', id); done();
  }
  return (<div className="two"><section className="card"><h2>{L('הזמנה', 'Order')}</h2><div className="note">{L(`${pages} עמודים, ${pr.selected.length} תמונות`, `${pages} pages, ${pr.selected.length} photos`)}</div>
    <label className="f">{L('כמות', 'Quantity')}</label><input className="t" type="number" min={1} max={20} value={pr.settings.qty} onChange={(e) => set({ qty: Math.max(1, Math.min(20, +e.target.value || 1)) })} />
    <label style={{ display: 'flex', gap: 8, marginTop: 10 }}><input type="checkbox" checked={pr.settings.gift} onChange={(e) => set({ gift: e.target.checked })} />🎁 {L(`אריזת מתנה (+${cur(cat.gift)})`, `Gift wrap (+${cur(cat.gift)})`)}</label>
    <label className="f">{L('משלוח', 'Shipping')}</label><select className="t" value={ship} onChange={(e) => setShip(e.target.value as 'standard')}><option value="standard">{L('רגיל 5-7 ימים', 'Standard 5-7 days')} {cur(cat.shipping.standard)}</option><option value="express">{L('אקספרס 2-3 ימים', 'Express 2-3 days')} {cur(cat.shipping.express)}</option><option value="pickup">{L('איסוף עצמי', 'Pickup')} {cur(0)}</option></select>
    <label className="f">{L('קוד קופון (נסו SMILEY10)', 'Coupon (try SMILEY10)')}</label><input className="t" value={coupon} onChange={(e) => setCoupon(e.target.value)} />
    <h3 className="mt">{L('כתובת למשלוח', 'Shipping address')}</h3>{(['name', 'phone', 'city', 'street', 'zip', 'email'] as const).map((k) => <input key={k} className="t" style={{ marginTop: 6 }} aria-label={k} placeholder={({ name: L('שם מלא', 'Full name'), phone: L('טלפון', 'Phone'), city: L('עיר', 'City'), street: L('רחוב ומספר', 'Street and number'), zip: L('מיקוד', 'ZIP'), email: 'Email' })[k]} value={a[k]} onChange={(e) => setA({ ...a, [k]: e.target.value })} />)}</section>
    <section className="card"><h2>{L('סיכום ותשלום', 'Summary and payment')}</h2>
      <table className="tb"><tbody><tr><td>{L('מחיר ליחידה', 'Unit price')}</td><td>{cur(pc.unit)}</td></tr><tr><td>{L('סכום ביניים', 'Subtotal')}</td><td>{cur(pc.sub)}</td></tr>{pc.pct > 0 && <tr><td>{L(`קופון ${pc.pct}%`, `Coupon ${pc.pct}%`)}</td><td>-{cur(pc.disc)}</td></tr>}<tr><td>{L('משלוח', 'Shipping')}</td><td>{cur(pc.shipping)}</td></tr><tr><td><b>{L('סה״כ', 'Total')}</b></td><td><b>{cur(pc.total)}</b></td></tr><tr><td className="note">{L('מע״מ 18% כלול', 'VAT 18% included')}</td><td className="note">{cur(pc.vat)}</td></tr></tbody></table>
      <label className="f">{L('אמצעי תשלום (דמו, ללא כרטיס)', 'Payment method (demo, no card)')}</label><select className="t" value={pm} onChange={(e) => setPm(e.target.value)}><option value="card">{L('כרטיס אשראי (שדות מאובטחים של הסולק)', 'Credit card (processor-hosted fields)')}</option><option value="bit">Bit</option><option value="apple">Apple Pay</option><option value="google">Google Pay</option></select>
      <label className="f">{L('תשלומים', 'Installments')}</label><select className="t" value={inst} onChange={(e) => setInst(+e.target.value)}>{[1, 3, 6, 12].map((n) => <option key={n} value={n}>{n === 1 ? L('תשלום אחד', 'Single payment') : `${n} ${L('תשלומים', 'installments')} · ${cur(Math.ceil(pc.total / n))}`}</option>)}</select>
      <p className="note">{L('אין הזנת כרטיס בדמו, וכרטיס לא נוגע בשרת שלנו (בייצור: שדות מתארחים אצל הסולק, PCI). החשבונית תופק אוטומטית.', 'No card is entered in the demo and cards never touch our server (production: hosted fields at the processor, PCI). Invoice is issued automatically.')}</p>
      {err && <div className="chip bad">{err}</div>}{work > 0 && <Busy busy={L('מייצר קובץ כריכה וקובץ עמודים…', 'Generating cover and interior PDFs…')} prog={work} />}
      <button className="btn primary mt" disabled={work > 0} onClick={pay}>{L('שלם (דמו)', 'Pay (demo)')} {cur(pc.total)}</button><button className="btn ghost" onClick={back}>{L('חזרה', 'Back')}</button></section></div>);
}

function Done({ L, lang, pr, goOrders, again }: { L: (a: string, b: string) => string; lang: string; pr: Project; goOrders: () => void; again: () => void }) {
  const id = typeof window !== 'undefined' ? sessionStorage.getItem('smy:last') || '' : ''; const f = PDFS.get(id); const o = store.orders().find((x) => x.id === id);
  const [conf, setConf] = useState<number[]>([]); useEffect(() => setConf(Array.from({ length: 36 }, (_, i) => i)), []);
  const dl = (b: Blob, n: string) => { const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = n; a.click(); };
  void pr; void lang;
  return (<section className="card done"><div className="conf">{conf.map((i) => <i key={i} style={{ left: (i * 2.8 + (i % 3)) + '%', background: ['#ffb703', '#ff5d8f', '#7c5cff', '#2fd98a'][i % 4], animationDuration: 2 + (i % 5) * .4 + 's', animationDelay: (i % 7) * .1 + 's' }} />)}</div>
    <div className="big">🎉</div><h2>{L('ההזמנה התקבלה!', 'Order received!')}</h2><p>{o ? `${L('מספר הזמנה', 'Order')} ${o.id}` : ''} {o?.status === 'review' && L('· ממתינה לבדיקת צוות לפני הדפסה', '· awaiting staff review before print')}</p>
    <div className="chip ok">{L('נוצרו שני קבצי PDF: כריכה ועמודים פנימיים, עם בליד וסימני חיתוך', 'Two PDFs generated: cover and interior, with bleed and crop marks')}</div>
    {f && <div className="ctrl mt"><button className="btn primary mini" onClick={() => dl(f.cover, f.coverName)}>⬇ {f.coverName}</button><button className="btn primary mini" onClick={() => dl(f.interior, f.interiorName)}>⬇ {f.interiorName}</button></div>}
    <p className="note mt">{L('אישור הזמנה וחשבונית נשלחו (מדומה, ראו ״הזמנות״). מצב ההזמנה מתעדכן אוטומטית מול יצרן ההדפסה (מדומה, מתאם החלפי).', 'Confirmation and invoice sent (simulated, see Orders). Status updates arrive from the print provider (simulated, swappable adapter).')}</p>
    <div className="ctrl mt"><button className="btn sec" onClick={goOrders}>{L('להזמנות שלי', 'My orders')}</button><button className="btn sec" onClick={again}>{L('חזרה לספר', 'Back to book')}</button></div></section>);
}
void STATES;
