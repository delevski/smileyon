export type Photo = {
  id: string; name: string; thumb: string; w: number; h: number; dateMs: number; demo: boolean;
  sharp: number; expo: number; hash: string; obj?: string; dupOf?: string; lowRes?: boolean;
  // AI fields
  ai?: boolean; aiScore?: number; faces?: number; smile?: number; eyes?: number; aesthetic?: number;
  scene?: string; person?: string; caption?: string; reason?: string;
  score?: number; tech?: number;
};
export type Settings = {
  title: string; names: string; message: string; sizeId: string; pages: number; themeId: string;
  layout: 'auto' | 'grid4' | 'story1' | 'collage3'; paper: 'matte' | 'premium'; cover: 'soft' | 'hard';
  qty: number; gift: boolean; person: boolean; prompt: string; lang: 'he' | 'en';
};
export type Project = {
  id: string; created: number; updated: number; photos: Photo[]; selected: string[]; cover: string;
  settings: Settings; confidence: number; flags: string[]; captions: Record<string, string>; sections: Record<string, string>;
  approved?: boolean;
};
export type Theme = { id: string; name: string; nameEn: string; bg: string; ink: string; accent: string; font: string; frame: number; radius: number; coverBg: [string, string] };
export type Order = {
  id: string; created: number; status: string; project: Project; total: number; detail: Record<string, number | string>;
  notes: string[]; tracking?: string; email: string; history: { ts: number; status: string }[];
};
