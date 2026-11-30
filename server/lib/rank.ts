// Photo ranking. The demo uses a deterministic mock so it never shows blank data.
// Ranking is done server side by Gemini (see server.js); this mock is the fallback so the demo is never blank.
export type Photo = { id: number; label: string; hue: number; sharp: number; faces: number; smile: number; group: number; date: string };
export type Ranked = Photo & { score: number; reason: string; duplicateOf?: number };

export const DEMO_PHOTOS: Photo[] = Array.from({ length: 18 }, (_, i) => {
  const labels = ['יום הולדת','גן שעשועים','חוף הים','משפחה','ארוחת ערב','טיול','חיבוק','פארק','גלידה','בריכה','סבתא','אופניים','קניון','גן חיות','חג','ליל שישי','בוקר','פורטרט'];
  return { id: i + 1, label: labels[i], hue: (i * 37) % 360, sharp: [95,40,88,92,55,90,85,30,93,80,97,60,86,91,78,89,45,96][i],
    faces: [3,1,2,4,2,1,2,0,2,3,2,1,2,3,4,3,1,1][i], smile: [90,50,70,95,60,80,98,0,85,75,92,40,70,88,90,85,30,97][i],
    group: [1,2,3,4,5,6,7,2,8,9,10,11,12,13,14,15,16,17][i], date: `2026-0${1 + Math.floor(i / 3)}-${String(5 + i).padStart(2, '0')}` };
});

function mockRank(photos: Photo[]): Ranked[] {
  const ranked = photos.map((p) => {
    const score = Math.round(p.sharp * 0.45 + p.smile * 0.35 + Math.min(p.faces, 3) * 6.67);
    const reason = p.sharp < 50 ? 'מטושטשת' : p.faces === 0 ? 'אין פנים' : p.smile > 85 ? 'חיוך מצוין, חדה' : 'איכות טובה';
    return { ...p, score, reason } as Ranked;
  });
  return ranked.sort((a, b) => b.score - a.score);
}

// Draws a small fictional picture for a demo photo (no real photos are ever used).
export function renderDemoJpeg(p: Photo): string {
  const c = document.createElement('canvas'); c.width = 192; c.height = 192;
  const g = c.getContext('2d')!;
  const gr = g.createLinearGradient(0, 0, 192, 192);
  gr.addColorStop(0, `hsl(${p.hue} 70% 72%)`); gr.addColorStop(1, `hsl(${(p.hue + 50) % 360} 70% 55%)`);
  g.fillStyle = gr; g.fillRect(0, 0, 192, 192);
  g.fillStyle = 'rgba(60,150,60,.9)'; g.beginPath(); g.ellipse(96, 200, 150, 60, 0, 0, 7); g.fill();
  const n = Math.min(p.faces, 4);
  for (let i = 0; i < n; i++) {
    const cx = 96 + (i - (n - 1) / 2) * 44, cy = 100;
    g.fillStyle = '#fad2aa'; g.strokeStyle = '#000'; g.lineWidth = 2; g.beginPath(); g.arc(cx, cy, 18, 0, 7); g.fill(); g.stroke();
    g.fillStyle = '#000'; g.fillRect(cx - 8, cy - 6, 4, 4); g.fillRect(cx + 4, cy - 6, 4, 4);
    g.beginPath(); if (p.smile > 50) g.arc(cx, cy + 2, 9, 0.2, Math.PI - 0.2); else { g.moveTo(cx - 7, cy + 9); g.lineTo(cx + 7, cy + 9); }
    g.strokeStyle = '#900'; g.stroke();
    g.fillStyle = '#c33'; g.fillRect(cx - 14, cy + 20, 28, 40);
  }
  const out = document.createElement('canvas'); out.width = 192; out.height = 192;
  const o = out.getContext('2d')!; o.filter = `blur(${Math.max(0, (90 - p.sharp) / 8)}px)`; o.drawImage(c, 0, 0);
  return out.toDataURL('image/jpeg', 0.7).split(',')[1];
}

export async function rankPhotos(photos: Photo[], target: number): Promise<{ list: Ranked[]; source: 'gemini' | 'mock' }> {
  const mock = mockRank(photos);
  try {
    const r = await fetch('/api/rank', { method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ images: photos.map(renderDemoJpeg) }) });
    if (!r.ok) throw new Error(String(r.status));
    const d = await r.json() as { results: { i: number; score: number; reason: string }[] };
    if (!d.results || d.results.length !== photos.length) throw new Error('shape');
    const list = d.results.map((x) => ({ ...photos[x.i], score: Math.round(x.score), reason: String(x.reason).slice(0, 40) } as Ranked)).sort((a, b) => b.score - a.score);
    return { list, source: 'gemini' };
  } catch { void target; return { list: mock, source: 'mock' }; }
}
