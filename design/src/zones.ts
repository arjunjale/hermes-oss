/**
 * Time zones without a library: wall-clock time in a zone <-> an instant, using Intl.
 * Plans sit on the board in the trip's zone; flights and trains keep their own local
 * times (depart in Los Angeles, arrive in London) and are converted for the board.
 */

const fmtCache = new Map<string, Intl.DateTimeFormat>();
function parts(ms: number, tz: string) {
  let f = fmtCache.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat('en-US', {
      timeZone: tz, hourCycle: 'h23', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit',
    });
    fmtCache.set(tz, f);
  }
  const p: Record<string, number> = {};
  for (const x of f.formatToParts(ms)) if (x.type !== 'literal') p[x.type] = Number(x.value);
  return p as { year: number; month: number; day: number; hour: number; minute: number };
}

/** Minutes the zone is ahead of UTC at that instant. */
export function offsetMin(ms: number, tz: string): number {
  const p = parts(ms, tz);
  return Math.round((Date.UTC(p.year, p.month - 1, p.day, p.hour % 24, p.minute) - Math.floor(ms / 60000) * 60000) / 60000);
}

/** The instant of a wall-clock date and time (minutes after midnight) in a zone. */
export function zonedToMs(date: string, min: number, tz: string): number {
  const [y, m, d] = date.split('-').map(Number);
  const wall = Date.UTC(y, m - 1, d, 0, min);
  let ms = wall - offsetMin(wall, tz) * 60000;
  ms = wall - offsetMin(ms, tz) * 60000; // second pass settles DST edges
  return ms;
}

/** The wall-clock date and minutes after midnight of an instant in a zone. */
export function msToZoned(ms: number, tz: string): { date: string; min: number } {
  const p = parts(ms, tz);
  const date = `${p.year}-${String(p.month).padStart(2, '0')}-${String(p.day).padStart(2, '0')}`;
  return { date, min: (p.hour % 24) * 60 + p.minute };
}

/** Move a wall-clock time from one zone to another. */
export function convert(date: string, min: number, from: string, to: string): { date: string; min: number } {
  return from === to ? { date, min } : msToZoned(zonedToMs(date, min, from), to);
}

/** Letter abbreviations for zones no built-in locale names (the browser only offers "GMT+9"). */
const ABBR: Record<string, string> = {
  'Asia/Tokyo': 'JST', 'Asia/Seoul': 'KST', 'Asia/Shanghai': 'CST', 'Asia/Hong_Kong': 'HKT', 'Asia/Taipei': 'CST',
  'Asia/Singapore': 'SGT', 'Asia/Bangkok': 'ICT', 'Asia/Ho_Chi_Minh': 'ICT', 'Asia/Jakarta': 'WIB', 'Asia/Manila': 'PHT',
  'Asia/Kuala_Lumpur': 'MYT', 'Asia/Dubai': 'GST', 'Asia/Qatar': 'AST', 'Asia/Riyadh': 'AST', 'Europe/Istanbul': 'TRT',
  'Europe/Moscow': 'MSK', 'Asia/Kathmandu': 'NPT', 'Asia/Karachi': 'PKT', 'Asia/Dhaka': 'BST', 'Pacific/Auckland': 'NZST',
  'America/Mexico_City': 'CST', 'America/Sao_Paulo': 'BRT', 'America/Argentina/Buenos_Aires': 'ART', 'America/Bogota': 'COT',
  'America/Lima': 'PET', 'Africa/Johannesburg': 'SAST', 'Africa/Cairo': 'EET', 'Africa/Nairobi': 'EAT', 'Atlantic/Reykjavik': 'GMT',
};
const LOCALES = ['en-US', 'en-GB', 'en-AU', 'en-IN', 'en-NZ', 'en-ZA'];

/** "PST", "GMT", "CET", "JST": the zone's three-letter name on that date (else "GMT+9"). */
export function zoneAbbr(tz: string, date?: string): string {
  const ms = date ? zonedToMs(date, 12 * 60, tz) : Date.now();
  let fallback = '';
  for (const loc of LOCALES) {
    const n = new Intl.DateTimeFormat(loc, { timeZone: tz, timeZoneName: 'short' }).formatToParts(ms).find((x) => x.type === 'timeZoneName')?.value ?? '';
    if (/^[A-Z]{2,5}$/.test(n)) return n === 'UTC' && tz !== 'UTC' && tz !== 'Etc/UTC' ? 'GMT' : n;
    fallback ||= n;
  }
  if (ABBR[tz]) return ABBR[tz];
  return (fallback || tz).replace(/^GMT\+0$/, 'GMT');
}

/** "Los Angeles" from "America/Los_Angeles". */
export const zoneCity = (tz: string) => (tz.split('/').pop() ?? tz).replace(/_/g, ' ');

export const validZone = (tz: string) => {
  try {
    new Intl.DateTimeFormat('en', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
};

/** Every zone the browser knows. */
export const ALL_ZONES: string[] = (() => {
  try {
    return (Intl as unknown as { supportedValuesOf(k: string): string[] }).supportedValuesOf('timeZone');
  } catch {
    return [];
  }
})();

/** This device's zone, e.g. America/Los_Angeles. */
export const HOME_ZONE = Intl.DateTimeFormat().resolvedOptions().timeZone;
