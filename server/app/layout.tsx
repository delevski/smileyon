import './globals.css';
export const metadata = {
  title: 'SmileyON – ספרי תמונות אוטומטיים | Automatic photo books',
  description: 'העלו תמונות, והסוכן החכם בוחר את הטובות ביותר, מעמד ומכין קבצי הדפסה. Upload photos and get a print-ready book automatically.',
  manifest: '/manifest.webmanifest', openGraph: { title: 'SmileyON', description: 'Photo books, automatically.' },
};
export const viewport = { width: 'device-width', initialScale: 1, themeColor: '#120d2e' };
export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (<html lang="he" dir="rtl"><body><div className="bg" aria-hidden><i /><i /><i /></div>{children}</body></html>);
}
