'use client';
import { useState } from 'react';
import { DEMO_PHOTOS, rankPhotos, Ranked } from '../lib/rank';

const thumb = (p: { hue: number; label: string; id: number }) => (
  <div className="thumb" style={{ background: `linear-gradient(135deg,hsl(${p.hue} 70% 72%),hsl(${(p.hue + 50) % 360} 70% 55%))` }}>
    <span className="face">😊</span><small>{p.label} · #{p.id}</small>
  </div>
);

export default function Home() {
  const [step, setStep] = useState(0);
  const [target, setTarget] = useState(8);
  const [ranked, setRanked] = useState<Ranked[]>([]);
  const [busy, setBusy] = useState(false);
  const [tpl, setTpl] = useState<'grid' | 'story'>('grid');
  const [picked, setPicked] = useState<number[]>([]);
  const [done, setDone] = useState(false);

  async function analyze() {
    setBusy(true);
    await new Promise((r) => setTimeout(r, 1200));
    const r = await rankPhotos(DEMO_PHOTOS, target);
    setRanked(r); setPicked(r.slice(0, target).map((p) => p.id)); setBusy(false); setStep(2);
  }
  const toggle = (id: number) => setPicked((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]));
  const chosen = ranked.filter((p) => picked.includes(p.id));

  return (
    <main>
      <header><h1>SmileyON 😊</h1><span className="badge">דמו · נתוני דוגמה בדויים</span></header>
      <ol className="steps">{['התחברות', 'העלאה', 'בחירה אוטומטית', 'תבנית', 'אישור'].map((s, i) => (<li key={s} className={i === step ? 'on' : i < step ? 'ok' : ''}>{s}</li>))}</ol>

      {step === 0 && (<section className="card center"><h2>ברוכים הבאים</h2><p>הפכו תמונות לספר מודפס בכמה לחיצות.</p>
        <button className="google" onClick={() => setStep(1)}><b>G</b> המשך עם Google</button>
        <small>במסך הדמו ההתחברות מדומה. בגרסה האמיתית: Google OAuth.</small></section>)}

      {step === 1 && (<section className="card"><h2>העלאת תמונות</h2>
        <p>18 תמונות דוגמה (מסומנות, לא אמיתיות). בגרסה האמיתית: העלאה מהטלפון.</p>
        <div className="grid">{DEMO_PHOTOS.map((p) => <div key={p.id}>{thumb(p)}</div>)}</div>
        <label className="row">כמה תמונות לספר? <input type="number" min={4} max={16} value={target} onChange={(e) => setTarget(+e.target.value)} /></label>
        <button className="primary" disabled={busy} onClick={analyze}>{busy ? 'מנתח עם AI…' : 'בחר אוטומטית את הטובות ביותר'}</button></section>)}

      {step === 2 && (<section className="card"><h2>הבחירה האוטומטית</h2><p>ציון לכל תמונה (חדות, חיוך, פנים). אפשר להחליף לפני אישור.</p>
        <div className="grid">{ranked.map((p) => (
          <button key={p.id} className={'pick ' + (picked.includes(p.id) ? 'sel' : '')} onClick={() => toggle(p.id)}>
            {thumb(p)}<div className="meta"><b>{p.score}</b> · {p.reason}</div></button>))}</div>
        <p>נבחרו {picked.length} תמונות</p>
        <button className="primary" disabled={!picked.length} onClick={() => setStep(3)}>המשך לתבנית</button></section>)}

      {step === 3 && (<section className="card"><h2>בחירת תבנית</h2>
        <div className="tpls">
          {(['grid', 'story'] as const).map((t) => (<button key={t} className={'tpl ' + (tpl === t ? 'sel' : '')} onClick={() => setTpl(t)}>
            <div className={'page ' + t}>{chosen.slice(0, t === 'grid' ? 4 : 1).map((p) => <div key={p.id}>{thumb(p)}</div>)}</div>
            <b>{t === 'grid' ? 'קלאסית – ארבע תמונות בעמוד' : 'סיפור – תמונה מלאה לעמוד'}</b></button>))}
        </div>
        <button className="primary" onClick={() => setStep(4)}>תצוגה מקדימה</button></section>)}

      {step === 4 && (<section className="card"><h2>אישור</h2>
        <div className="book">{Array.from({ length: Math.ceil(chosen.length / (tpl === 'grid' ? 4 : 1)) }).slice(0, 6).map((_, i) => {
          const n = tpl === 'grid' ? 4 : 1; return (<div key={i} className={'page ' + tpl}>{chosen.slice(i * n, i * n + n).map((p) => <div key={p.id}>{thumb(p)}</div>)}<small>עמוד {i + 1}</small></div>); })}</div>
        {!done ? <button className="primary" onClick={() => setDone(true)}>אשר ויצר PDF להדפסה</button>
          : <p className="okmsg">✅ הדמו: קובץ PDF להדפסה נוצר (דמה). בהמשך: Bedrock + הזמנה אוטומטית.</p>}</section>)}
    </main>
  );
}
