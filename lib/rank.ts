// Photo ranking. The demo uses a deterministic mock so it never shows blank data.
// Production: replace `rankPhotos` with a call to AWS Bedrock (a vision model) that returns the same shape.
export type Photo = { id: number; label: string; hue: number; sharp: number; faces: number; smile: number; group: number; date: string };
export type Ranked = Photo & { score: number; reason: string; duplicateOf?: number };

export const DEMO_PHOTOS: Photo[] = Array.from({ length: 18 }, (_, i) => {
  const labels = ['יום הולדת','גן שעשועים','חוף הים','משפחה','ארוחת ערב','טיול','חיבוק','פארק','גלידה','בריכה','סבתא','אופניים','קניון','גן חיות','חג','ליל שישי','בוקר','פורטרט'];
  return { id: i + 1, label: labels[i], hue: (i * 37) % 360, sharp: [95,40,88,92,55,90,85,30,93,80,97,60,86,91,78,89,45,96][i],
    faces: [3,1,2,4,2,1,2,0,2,3,2,1,2,3,4,3,1,1][i], smile: [90,50,70,95,60,80,98,0,85,75,92,40,70,88,90,85,30,97][i],
    group: [1,2,3,4,5,6,7,2,8,9,10,11,12,13,14,15,16,17][i], date: `2026-0${1 + Math.floor(i / 3)}-${String(5 + i).padStart(2, '0')}` };
});

export async function rankPhotos(photos: Photo[], target: number): Promise<Ranked[]> {
  const ranked = photos.map((p) => {
    const score = Math.round(p.sharp * 0.45 + p.smile * 0.35 + Math.min(p.faces, 3) * 6.67);
    const reason = p.sharp < 50 ? 'מטושטשת' : p.faces === 0 ? 'אין פנים' : p.smile > 85 ? 'חיוך מצוין, חדה' : 'איכות טובה';
    return { ...p, score, reason } as Ranked;
  });
  ranked.sort((a, b) => b.score - a.score);
  return ranked.slice(0, Math.max(target, 1)).concat(ranked.slice(target));
}
