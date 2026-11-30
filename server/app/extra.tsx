'use client';
import { useEffect, useState } from 'react';
import { PDFDocument } from 'pdf-lib';
import { makePdfs } from '../lib/layout';
import { PDFS } from '../lib/pdfs';
import { store, syncState } from '../lib/store';
import { Order, Photo, Project, Theme } from '../lib/types';

type LF = (a: string, b: string) => string;
export const STATES = ['draft', 'awaiting_approval', 'review', 'paid', 'generating', 'sent_to_print', 'in_production', 'shipped', 'delivered', 'cancelled', 'refunded'];
const CHAIN = ['paid', 'generating', 'sent_to_print', 'in_production', 'shipped', 'delivered'];
const HE: Record<string, string> = { draft: 'טיוטה', awaiting_approval: 'ממתין לאישור', review: 'בדיקת צוות', paid: 'שולם', generating: 'מייצר קבצים', sent_to_print: 'נשלח להדפסה', in_production: 'בייצור', shipped: 'נשלח', delivered: 'נמסר', cancelled: 'בוטל', refunded: 'הוחזר' };
const EN: Record<string, string> = { draft: 'Draft', awaiting_approval: 'Awaiting approval', review: 'Staff review', paid: 'Paid', generating: 'Generating files', sent_to_print: 'Sent to print', in_production: 'In production', shipped: 'Shipped', delivered: 'Delivered', cancelled: 'Cancelled', refunded: 'Refunded' };
const dl = (b: Blob, n: string) => { const a = document.createElement('a'); a.href = URL.createObjectURL(b); a.download = n; a.click(); };
const fmt = (ts: number, lang: string) => new Date(ts).toLocaleString(lang === 'he' ? 'he-IL' : 'en-GB');

async function invoice(o: Order, lang: string) {
  const he = lang === 'he'; const c = document.createElement('canvas'); c.width = 1240; c.height = 1754; const g = c.getContext('2d')!; g.fillStyle = '#fff'; g.fillRect(0, 0, 1240, 1754); g.direction = he ? 'rtl' : 'ltr'; g.fillStyle = '#111';
  const x = he ? 1140 : 100; g.textAlign = he ? 'right' : 'left'; let y = 140;
  const line = (t: string, px = 34, w = 400) => { g.font = `${w} ${px}px Heebo, sans-serif`; g.fillText(t, x, y); y += px * 1.7; };
  line('SmileyON', 64, 800); line((he ? 'חשבונית מס / קבלה (דמו)' : 'Tax invoice / receipt (demo)'), 40, 700); line(`${he ? 'מספר' : 'No.'} INV-${o.id.slice(4)}   ${fmt(o.created, lang)}`); y += 20;
  line(`${he ? 'הזמנה' : 'Order'}: ${o.id}`); line(`${he ? 'לקוח' : 'Customer'}: ${o.detail.name || o.email}`);
  y += 20; line(`${he ? 'ספר תמונות' : 'Photo book'} x${o.project.settings.qty}: ₪${(Number(o.detail.sub) || 0).toLocaleString('he-IL')}`);
  if (Number(o.detail.disc)) line(`${he ? 'הנחה' : 'Discount'}: -₪${o.detail.disc}`); line(`${he ? 'משלוח' : 'Shipping'}: ₪${o.detail.shipping}`);
  line(`${he ? 'מע״מ 18% (כלול)' : 'VAT 18% (included)'}: ₪${o.detail.vat}`); line(`${he ? 'סה״כ' : 'Total'}: ₪${o.total}`, 44, 800); y += 40;
  line(he ? 'מסמך הדגמה בלבד. אין תוקף מס. בייצור: הפקה אוטומטית מ-Green Invoice/iCount.' : 'Demonstration document only, no tax validity. Production: automatic issue via Green Invoice/iCount.', 26);
  const blob: Blob = await new Promise((r) => c.toBlob((b) => r(b!), 'image/jpeg', 0.9)); const d = await PDFDocument.create(); const img = await d.embedJpg(new Uint8Array(await blob.arrayBuffer())); const pg = d.addPage([595, 842]); pg.drawImage(img, { x: 0, y: 0, width: 595, height: 842 });
  dl(new Blob([await d.save() as BlobPart], { type: 'application/pdf' }), `INV-${o.id.slice(4)}.pdf`);
}

function Timeline({ o, L, lang }: { o: Order; L: LF; lang: string }) {
  const T = lang === 'he' ? HE : EN; const idx = CHAIN.indexOf(o.status);
  if (['review', 'cancelled', 'refunded'].includes(o.status)) return <div className="tl"><span className="c">{T[o.status]}</span></div>;
  return <div className="tl" aria-label={L('מצב הזמנה', 'Order status')}>{CHAIN.map((s, i) => <span key={s} className={i < idx ? 'd' : i === idx ? 'c' : ''}>{T[s]}</span>)}</div>;
}

export function OrdersView({ L, lang, reorder }: { L: LF; lang: string; reorder: (o: Order) => void }) {
  const [orders, setOrders] = useState<Order[]>([]);
  useEffect(() => { setOrders(store.orders()); const t = setInterval(() => { // simulated print-provider adapter: status webhooks
    const all = store.orders(); let ch = false;
    all.forEach((o) => { const i = CHAIN.indexOf(o.status); if (i >= 0 && i < CHAIN.length - 1 && Date.now() - (o.history[o.history.length - 1]?.ts || 0) > 6000) { o.status = CHAIN[i + 1]; o.history.push({ ts: Date.now(), status: o.status }); if (o.status === 'shipped') o.tracking = 'IL' + Math.floor(1e8 + Math.random() * 9e8) + 'DEMO'; store.notify('email', o.email, `${o.id}: ${EN[o.status]}`); ch = true; } });
    if (ch) { store.saveOrders(all); setOrders([...all]); } }, 3000); return () => clearInterval(t); }, []);
  const T = lang === 'he' ? HE : EN;
  return (<section className="card"><h2>{L('ההזמנות שלי', 'My orders')}</h2><p className="note">{L('העדכונים מגיעים ממתאם יצרן הדפסה מדומה (ניתן להחלפה ביצרן אמיתי). בדמו הסטטוס מתקדם כל כמה שניות.', 'Updates come from a simulated print provider adapter (swappable for a real provider). Status advances every few seconds in the demo.')}</p>
    {orders.length === 0 && <p>{L('אין הזמנות עדיין.', 'No orders yet.')}</p>}
    {orders.map((o) => (<div key={o.id} className="card mt" style={{ padding: 12 }}><div className="sp"><b>{o.id}</b><span className="chip">{T[o.status]}</span></div><div className="note">{fmt(o.created, lang)} · ₪{o.total} · {o.project.settings.title}</div><Timeline o={o} L={L} lang={lang} />
      {o.tracking && <div className="chip ok">{L('מספר מעקב', 'Tracking')}: {o.tracking}</div>}
      <div className="ctrl mt" style={{ justifyContent: 'start' }}>{PDFS.get(o.id) && <><button className="btn sec mini" onClick={() => dl(PDFS.get(o.id)!.cover, PDFS.get(o.id)!.coverName)}>⬇ cover.pdf</button><button className="btn sec mini" onClick={() => dl(PDFS.get(o.id)!.interior, PDFS.get(o.id)!.interiorName)}>⬇ interior.pdf</button></>}
        <button className="btn sec mini" onClick={() => invoice(o, lang)}>{L('חשבונית', 'Invoice')}</button><button className="btn sec mini" onClick={() => reorder(o)}>{L('הזמנה חוזרת', 'Reorder')}</button></div></div>))}
    <h3 className="mt">{L('התראות שנשלחו (מדומה)', 'Notifications sent (simulated)')}</h3><table className="tb"><tbody>{store.notifs().slice(0, 8).map((n, i) => <tr key={i}><td>{fmt(n.ts, lang)}</td><td>{n.ch}</td><td>{n.subject}</td></tr>)}</tbody></table></section>);
}

export function Account({ L, user, setUser, onDelete }: { L: LF; user: ReturnType<typeof store.user>; setUser: (u: NonNullable<ReturnType<typeof store.user>>) => void; onDelete: () => void }) {
  const [cons, setCons] = useState<{ ts: number; type: string; ok: boolean }[]>([]); useEffect(() => setCons(store.consent()), []);
  const prefs = user?.prefs || {}; const [sy, setSy] = useState(syncState()); useEffect(() => { const f = () => setSy(syncState()); window.addEventListener('smy-sync', f); return () => window.removeEventListener('smy-sync', f); }, []);
  return (<div className="two"><section className="card"><h2>{L('חשבון', 'Account')}</h2>{user ? <><p>{user.name} · {user.email} · <span className="chip">{user.role}</span></p>
    <p className="note">{(user as { real?: boolean }).real ? L('סנכרון בין מכשירים (הגדרות, בחירות, הזמנות; התמונות נשארות במכשיר): ', 'Cross-device sync (settings, selections, orders; photos stay on device): ') + (sy === 'ok' ? '✓' : sy === 'busy' ? '…' : sy === 'err' ? L('שגיאה', 'error') : '') : L('סנכרון זמין רק בכניסה עם Google אמיתי', 'Sync needs the real Google sign-in')}</p>
    <label style={{ display: 'flex', gap: 8 }}><input type="checkbox" checked={!!prefs.email} onChange={(e) => setUser({ ...user, prefs: { ...prefs, email: e.target.checked } })} />{L('התראות במייל', 'Email notifications')}</label>
    <label style={{ display: 'flex', gap: 8, marginTop: 6 }}><input type="checkbox" checked={!!prefs.push} onChange={(e) => setUser({ ...user, prefs: { ...prefs, push: e.target.checked } })} />{L('התראות Push (באפליקציה)', 'Push (in app)')}</label>
    <label style={{ display: 'flex', gap: 8, marginTop: 6 }}><input type="checkbox" checked={!!prefs.reminders} onChange={(e) => setUser({ ...user, prefs: { ...prefs, reminders: e.target.checked } })} />{L('תזכורות לטיוטות ועגלות נטושות', 'Abandoned draft/cart reminders')}</label>
    <p className="note mt">{L('תשלום שמור: ללא (בדמו אין כרטיסים). בייצור: אסימון בלבד מהסולק.', 'Saved payment: none (no cards in demo). Production: processor token only.')}</p></> : <p>{L('לא מחובר. התחברו מהדף הראשי.', 'Not signed in. Sign in from Home.')}</p>}</section>
    <section className="card"><h2>{L('פרטיות ונתונים', 'Privacy and data')}</h2><p>{L('התמונות נשארות במכשיר, GPS מוסר מהתצוגות, והתמונות לא משמשות לפרסום או לאימון AI. ל-AI נשלחות רק תמונות מוקטנות לשם בחירה.', 'Photos stay on device, GPS is stripped from previews, and photos are never used for ads or AI training. Only small thumbnails go to the AI for selection.')}</p>
      <div className="ctrl" style={{ justifyContent: 'start' }}><button className="btn sec mini" onClick={() => dl(new Blob([JSON.stringify(store.exportAll())], { type: 'application/json' }), 'smileyon-my-data.json')}>{L('ייצוא הנתונים שלי', 'Export my data')}</button><button className="btn sec mini" onClick={() => { if (confirm(L('למחוק את החשבון וכל התמונות והקבצים?', 'Delete account and all images and files?'))) onDelete(); }}>{L('מחיקת חשבון ונתונים', 'Delete account and data')}</button></div>
      <h3 className="mt">{L('יומן הסכמות', 'Consent log')}</h3><table className="tb"><tbody>{cons.slice(0, 10).map((c, i) => <tr key={i}><td>{new Date(c.ts).toLocaleString()}</td><td>{c.type}</td><td>{c.ok ? '✓' : '✕'}</td></tr>)}</tbody></table></section></div>);
}

export function Help({ L }: { L: LF }) {
  const [sent, setSent] = useState(false); const [m, setM] = useState('');
  const faq: [string, string, string, string][] = [['איך הסוכן בוחר תמונות?', 'How does the agent pick photos?', 'בודקים חדות, חשיפה ורזולוציה, מסירים כפילויות, ואז מודל Gemini בוחן פנים, חיוכים ואיכות לפי ה-System Prompt שאפשר לערוך. הבחירה מאוזנת בזמן, סצנות ואנשים.', 'We measure sharpness, exposure and resolution, remove duplicates, then Gemini reviews faces, smiles and quality using the editable system prompt. Selection is balanced across time, scenes and people.'], ['האם התמונות שלי בטוחות?', 'Are my photos safe?', 'הן נשארות בדפדפן. רק תמונות קטנות נשלחות לניתוח, ללא שמירה וללא אימון מודלים.', 'They stay in your browser. Only small thumbnails are sent for analysis, not stored or used for training.'], ['האם הדפסה אמיתית כלולה?', 'Is real printing included?', 'לא בדמו. נוצרים שני קבצי PDF מוכנים להדפסה, והחיבור ליצרן הוא מתאם מדומה.', 'Not in the demo. Two print-ready PDFs are created and the provider link is a simulated adapter.']];
  return (<div className="two"><section className="card"><h2>{L('שאלות נפוצות', 'FAQ')}</h2>{faq.map((f, i) => <details key={i} className="mt"><summary><b>{L(f[0], f[1])}</b></summary><p>{L(f[2], f[3])}</p></details>)}
    <h3 className="mt">{L('משפטי', 'Legal')}</h3><details><summary>{L('מדיניות פרטיות (תבנית)', 'Privacy policy (template)')}</summary><p>{L('טקסט תבנית להדגמה. הנוסח המשפטי המלא יסופק על ידי הלקוח/עורך הדין (חוק הגנת הפרטיות כולל תיקון 13, GDPR).', 'Template text for demonstration. Final legal text to be supplied by the client or their lawyer (Israeli privacy law incl. Amendment 13, GDPR).')}</p></details></section>
    <section className="card"><h2>{L('צור קשר', 'Contact support')}</h2>{sent ? <div className="chip ok">{L('נשלח (מדומה). נחזור אליכם במייל.', 'Sent (simulated). We will reply by email.')}</div> : <><textarea className="t" aria-label="message" value={m} onChange={(e) => setM(e.target.value)} /><button className="btn primary mt" disabled={m.length < 5} onClick={() => { store.notify('support', 'support@smileyon.demo', m.slice(0, 40)); setSent(true); }}>{L('שלח', 'Send')}</button></>}</section></div>);
}

export function Admin({ L, lang, role, setRole, byIdOf, themeOf }: { L: LF; lang: string; role: string; setRole: (r: string) => void; byIdOf: (p: Project) => Map<string, Photo>; themeOf: (id?: string) => Theme }) {
  const [tab, setTab] = useState('dash'); const [orders, setOrders] = useState<Order[]>([]); const [q, setQ] = useState(''); const [sel, setSel] = useState<string | null>(null); const [note, setNote] = useState(''); const [json, setJson] = useState(''); const [cat, setCat] = useState('');
  useEffect(() => { setOrders(store.orders()); setJson(JSON.stringify(store.themes(), null, 1)); setCat(JSON.stringify(store.catalog(), null, 1)); }, []);
  const T = lang === 'he' ? HE : EN; const can = (a: string) => (role === 'admin') || (role === 'support' && ['note', 'resend'].includes(a)) || (role === 'print' && ['resend', 'status'].includes(a));
  const upd = (id: string, f: (o: Order) => void, act: string) => { const all = store.orders(); const o = all.find((x) => x.id === id); if (!o) return; f(o); o.history.push({ ts: Date.now(), status: o.status }); store.saveOrders(all); setOrders([...all]); store.log(role, `${act} ${id}`); };
  const list = orders.filter((o) => (o.id + o.email + o.status + (o.project.settings.title || '')).toLowerCase().includes(q.toLowerCase())); const cur = orders.find((o) => o.id === sel);
  const rev = orders.filter((o) => !['cancelled', 'refunded'].includes(o.status)).reduce((s, o) => s + o.total, 0); const fails = orders.filter((o) => o.status === 'review').length;
  const csv = () => { const rows = [['id', 'created', 'status', 'total', 'email'], ...orders.map((o) => [o.id, new Date(o.created).toISOString(), o.status, String(o.total), o.email])]; dl(new Blob([rows.map((r) => r.join(',')).join('\n')], { type: 'text/csv' }), 'orders.csv'); store.log(role, 'csv export'); };
  const tabs: [string, string][] = [['dash', L('דשבורד', 'Dashboard')], ['orders', L('הזמנות', 'Orders')], ['themes', L('ערכות נושא', 'Themes')], ['catalog', L('מחירים וקופונים', 'Prices & coupons')], ['users', L('משתמשים', 'Users')], ['audit', L('יומן ביקורת', 'Audit log')]];
  return (<section className="card"><div className="sp"><h2>{L('פאנל ניהול', 'Admin panel')}</h2><select className="t" style={{ width: 'auto' }} aria-label="role" value={role} onChange={(e) => setRole(e.target.value)}><option value="admin">admin</option><option value="support">support agent</option><option value="print">print operations</option><option value="customer">customer</option></select></div>
    <p className="note">{L('דמו: החלפת תפקיד מדמה הרשאות לפי תפקיד. בייצור: אימות אמיתי ו-RBAC. פעולות נרשמות ביומן.', 'Demo: the role switch simulates role permissions. Production: real auth and RBAC. Actions are audit-logged.')}</p>
    <div className="nav">{tabs.map(([k, l]) => <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{l}</button>)}</div>
    {tab === 'dash' && <><div className="kpis"><div><b>{orders.length}</b><small>{L('הזמנות', 'Orders')}</small></div><div><b>₪{rev}</b><small>{L('הכנסות', 'Revenue')}</small></div><div><b>{fails}</b><small>{L('בתור בדיקה', 'In review queue')}</small></div><div><b>{orders.length ? Math.round(100 * orders.filter((o) => o.project.approved).length / orders.length) : 0}%</b><small>{L('אושרו בלי שינוי', 'Approved as is')}</small></div></div>
      <h3 className="mt">{L('משפך', 'Funnel')}</h3>{[L('פרויקטים', 'Projects') + ': ' + store.projects().length, L('הזמנות', 'Orders') + ': ' + orders.length, L('נמסרו', 'Delivered') + ': ' + orders.filter((o) => o.status === 'delivered').length].map((x) => <div key={x} className="chip" style={{ margin: 3 }}>{x}</div>)}
      <div className="mt"><button className="btn sec mini" onClick={csv}>CSV</button></div><p className="note">{L('זמני עיבוד: נמדדים בדפדפן בזמן הדמו ולא נשמרים (בייצור: Cloud Monitoring).', 'Processing times are measured in the browser during the demo and not stored (production: Cloud Monitoring).')}</p></>}
    {tab === 'orders' && <><input className="t" aria-label="search" placeholder={L('חיפוש', 'Search')} value={q} onChange={(e) => setQ(e.target.value)} />
      <table className="tb mt"><thead><tr><th>ID</th><th>{L('סטטוס', 'Status')}</th><th>₪</th><th /></tr></thead><tbody>{list.map((o) => <tr key={o.id}><td>{o.id}</td><td>{T[o.status]}</td><td>{o.total}</td><td><button className="btn sec mini" onClick={() => setSel(o.id)}>{L('פתח', 'Open')}</button></td></tr>)}</tbody></table>
      {cur && <div className="card mt"><div className="sp"><b>{cur.id}</b><span className="chip">{T[cur.status]}</span></div><div className="note">{cur.email} · {String(cur.detail.name || '')} · {String(cur.detail.city || '')}</div><Timeline o={cur} L={L} lang={lang} />
        <div className="ctrl" style={{ justifyContent: 'start' }}>{PDFS.get(cur.id) && <><button className="btn sec mini" onClick={() => { dl(PDFS.get(cur.id)!.cover, PDFS.get(cur.id)!.coverName); store.log(role, 'download ' + cur.id); }}>⬇ cover</button><button className="btn sec mini" onClick={() => dl(PDFS.get(cur.id)!.interior, PDFS.get(cur.id)!.interiorName)}>⬇ interior</button></>}
          <button className="btn sec mini" disabled={!can('regen')} onClick={async () => { const f = await makePdfs(cur.project, byIdOf(cur.project), themeOf(cur.project.settings.themeId), cur.id); PDFS.set(cur.id, f); store.log(role, 'regenerate ' + cur.id); alert(L('הקבצים נוצרו מחדש', 'Files regenerated')); }}>{L('צור קבצים מחדש', 'Regenerate')}</button>
          <button className="btn sec mini" disabled={!can('resend')} onClick={() => upd(cur.id, (o) => { o.status = 'sent_to_print'; }, 'resend to printer')}>{L('שלח שוב ליצרן', 'Resend to printer')}</button>
          <button className="btn sec mini" disabled={!can('cancel')} onClick={() => upd(cur.id, (o) => { o.status = 'cancelled'; }, 'cancel')}>{L('בטל', 'Cancel')}</button>
          <button className="btn sec mini" disabled={!can('refund')} onClick={() => upd(cur.id, (o) => { o.status = 'refunded'; }, 'refund')}>{L('החזר כספי', 'Refund')}</button>
          <select className="t" style={{ width: 'auto' }} disabled={!can('status')} value={cur.status} onChange={(e) => upd(cur.id, (o) => { o.status = e.target.value; }, 'status override')}>{STATES.map((s) => <option key={s} value={s}>{T[s]}</option>)}</select></div>
        <h4>{L('הערות פנימיות', 'Internal notes')}</h4>{cur.notes.map((n, i) => <div key={i} className="note">• {n}</div>)}<div className="ctrl"><input className="t" aria-label="note" value={note} onChange={(e) => setNote(e.target.value)} /><button className="btn sec mini" disabled={!can('note') || !note} onClick={() => { upd(cur.id, (o) => { o.notes.push(note); }, 'note'); setNote(''); }}>+</button></div></div>}</>}
    {tab === 'themes' && <><p className="note">{L('ערכות נושא הן JSON. אפשר להוסיף ערכה בלי מפתח. השינוי חל מיד על הספרים.', 'Themes are JSON. Add a theme without a developer. Changes apply to books immediately.')}</p><textarea className="t" style={{ minHeight: 260, fontFamily: 'monospace', fontSize: 12 }} dir="ltr" value={json} onChange={(e) => setJson(e.target.value)} /><button className="btn primary mini mt" disabled={!can('theme')} onClick={() => { try { const v = JSON.parse(json); if (!Array.isArray(v) || !v.every((t) => t.id && t.bg && t.coverBg)) throw new Error(); store.saveThemes(v); store.log(role, 'themes updated'); alert(L('נשמר', 'Saved')); } catch { alert(L('JSON לא תקין', 'Invalid JSON')); } }}>{L('שמור', 'Save')}</button></>}
    {tab === 'catalog' && <><p className="note">{L('מחירי מוצרים, קופונים ומשלוח.', 'Product prices, coupons and shipping.')}</p><textarea className="t" style={{ minHeight: 260, fontFamily: 'monospace', fontSize: 12 }} dir="ltr" value={cat} onChange={(e) => setCat(e.target.value)} /><button className="btn primary mini mt" disabled={!can('catalog')} onClick={() => { try { store.saveCatalog(JSON.parse(cat)); store.log(role, 'catalog updated'); alert(L('נשמר', 'Saved')); } catch { alert(L('JSON לא תקין', 'Invalid JSON')); } }}>{L('שמור', 'Save')}</button></>}
    {tab === 'users' && <table className="tb"><thead><tr><th>User</th><th>Role</th></tr></thead><tbody>{[['admin@demo.local', 'admin'], ['support@demo.local', 'support agent'], ['print@demo.local', 'print operations'], [store.user()?.email || 'dana.demo@example.com', 'customer']].map((u) => <tr key={u[0]}><td>{u[0]}</td><td>{u[1]}</td></tr>)}</tbody></table>}
    {tab === 'audit' && <table className="tb"><tbody>{store.audit().slice(0, 40).map((a, i) => <tr key={i}><td>{fmt(a.ts, lang)}</td><td>{a.who}</td><td>{a.act}</td></tr>)}</tbody></table>}
  </section>);
}

type SOrder = { u: string; email: string; id: string; status: string; total: number; created: number; title: string; notes: string[]; history: { ts: number; status: string }[] };
export function AdminServer({ L, lang, serverRole }: { L: LF; lang: string; serverRole: string }) {
  const [d, setD] = useState<{ role: string; orders: SOrder[]; users: { email: string; role: string; projects: number; orders: number }[]; audit: { ts: number; who: string; role: string; act: string }[] } | null>(null);
  const [err, setErr] = useState(''); const [tab, setTab] = useState('orders'); const [q, setQ] = useState(''); const [em, setEm] = useState(''); const [rl, setRl] = useState('support');
  const T = lang === 'he' ? HE : EN;
  const load = async () => { try { const r = await fetch('/api/admin/overview'); if (r.status === 403) { setErr(L('אין לך הרשאת צוות. ההרשאה נבדקת בשרת.', 'You have no staff role. Permissions are enforced on the server.')); return; } if (!r.ok) throw new Error('x'); setD(await r.json()); setErr(''); } catch { setErr(L('שגיאת טעינה', 'Load error')); } };
  useEffect(() => { void load(); }, []);
  const post = async (path: string, body: object) => { const r = await fetch(path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }); if (r.status === 403) alert(L('הפעולה נדחתה בשרת: אין הרשאה לתפקיד שלך', 'Rejected by the server: your role is not allowed')); else if (!r.ok) alert(L('שגיאה', 'Error')); await load(); };
  if (err) return <section className="card"><h2>{L('פאנל ניהול', 'Admin panel')}</h2><p>{err}</p></section>;
  if (!d) return <section className="card"><div className="status">…</div></section>;
  const role = d.role, can = (a: string) => ({ status: ['admin', 'print'], cancel: ['admin'], refund: ['admin'], note: ['admin', 'support'] } as Record<string, string[]>)[a].includes(role);
  const list = d.orders.filter((o) => (o.id + o.email + o.status + o.title).toLowerCase().includes(q.toLowerCase()));
  const rev = d.orders.filter((o) => !['cancelled', 'refunded'].includes(o.status)).reduce((s, o) => s + o.total, 0);
  const csv = () => { const rows = [['id', 'created', 'status', 'total', 'email'], ...d.orders.map((o) => [o.id, new Date(o.created).toISOString(), o.status, String(o.total), o.email])]; dl(new Blob([rows.map((r) => r.join(',')).join('\n')], { type: 'text/csv' }), 'orders.csv'); };
  const tabs: [string, string][] = [['orders', L('הזמנות', 'Orders')], ['users', L('משתמשים ותפקידים', 'Users and roles')], ['audit', L('יומן ביקורת', 'Audit log')]];
  return (<section className="card"><div className="sp"><h2>{L('פאנל ניהול (שרת)', 'Admin panel (server)')}</h2><span className="chip">{role}</span></div>
    <p className="note">{L('התפקיד נקבע ונאכף בשרת לפי חשבון Google. כל פעולה נרשמת ביומן ב-Firestore.', 'Your role is set and enforced on the server from your Google account. Every action is logged in Firestore.')}</p>
    <div className="kpis"><div><b>{d.orders.length}</b><small>{L('הזמנות', 'Orders')}</small></div><div><b>₪{rev}</b><small>{L('הכנסות', 'Revenue')}</small></div><div><b>{d.users.length}</b><small>{L('משתמשים', 'Users')}</small></div><div><b>{d.orders.filter((o) => o.status === 'review').length}</b><small>{L('בתור בדיקה', 'In review queue')}</small></div></div>
    <div className="nav">{tabs.map(([k, l]) => <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{l}</button>)}<button onClick={() => void load()}>↻</button></div>
    {tab === 'orders' && <><div className="ctrl"><input className="t" aria-label="search" placeholder={L('חיפוש', 'Search')} value={q} onChange={(e) => setQ(e.target.value)} /><button className="btn sec mini" onClick={csv}>CSV</button></div>
      <table className="tb mt"><thead><tr><th>ID</th><th>{L('לקוח', 'Customer')}</th><th>₪</th><th>{L('סטטוס', 'Status')}</th><th /></tr></thead><tbody>{list.map((o) => <tr key={o.u + o.id}><td>{o.id}</td><td>{o.email}</td><td>{o.total}</td>
        <td><select className="t" style={{ width: 'auto' }} disabled={!can('status')} value={o.status} onChange={(e) => void post('/api/admin/order', { u: o.u, id: o.id, action: 'status', status: e.target.value })}>{STATES.map((s) => <option key={s} value={s}>{T[s]}</option>)}</select></td>
        <td><button className="btn sec mini" disabled={!can('cancel')} onClick={() => void post('/api/admin/order', { u: o.u, id: o.id, action: 'cancel' })}>{L('בטל', 'Cancel')}</button> <button className="btn sec mini" disabled={!can('refund')} onClick={() => void post('/api/admin/order', { u: o.u, id: o.id, action: 'refund' })}>{L('החזר', 'Refund')}</button> <button className="btn sec mini" disabled={!can('note')} onClick={() => { const n = prompt(L('הערה פנימית', 'Internal note')) || ''; if (n) void post('/api/admin/order', { u: o.u, id: o.id, action: 'note', note: n }); }}>{L('הערה', 'Note')}</button></td></tr>)}</tbody></table>
      {!list.length && <p className="note">{L('אין הזמנות עדיין. הזמנות של משתמשים אמיתיים מופיעות כאן אחרי סנכרון.', 'No orders yet. Orders from real users appear here after sync.')}</p>}</>}
    {tab === 'users' && <><table className="tb"><thead><tr><th>Email</th><th>Role</th><th>{L('פרויקטים', 'Projects')}</th><th>{L('הזמנות', 'Orders')}</th></tr></thead><tbody>{d.users.map((u) => <tr key={u.email}><td>{u.email}</td><td>{u.role}</td><td>{u.projects}</td><td>{u.orders}</td></tr>)}</tbody></table>
      {role === 'admin' && <div className="ctrl mt"><input className="t" aria-label="email" placeholder="email" value={em} onChange={(e) => setEm(e.target.value)} /><select className="t" style={{ width: 'auto' }} value={rl} onChange={(e) => setRl(e.target.value)}><option>support</option><option>print</option><option>admin</option><option>customer</option></select><button className="btn sec mini" disabled={!em} onClick={() => { void post('/api/admin/role', { email: em, role: rl }); setEm(''); }}>{L('הגדר תפקיד', 'Set role')}</button></div>}</>}
    {tab === 'audit' && <table className="tb"><tbody>{d.audit.map((a, i) => <tr key={i}><td>{fmt(a.ts, lang)}</td><td>{a.who} ({a.role})</td><td>{a.act}</td></tr>)}</tbody></table>}
  </section>);
}
