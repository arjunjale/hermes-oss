import { fmtTime } from './time';
import { msToZoned } from './zones';
// Trip summaries, as the trip list and the admin site show them.
import { addDays, fmtDay } from './time';

export interface TripSummary {
  id?: string;
  slug: string;
  name: string;
  startDate: string;
  endDate: string;
  tz?: string;
  role?: string;
  archived?: boolean;
  /** The owner's demo trip: a Demo button on the home screen, not a card. */
  demo?: boolean;
  url?: string;
  signIns?: number;
  people: { name: string; color: string }[];
  plans: number;
  unplanned: number;
  kinds: Record<string, number>;
  days: Record<string, Record<string, number>>;
  route: string[];
}

/** Today's date (YYYY-MM-DD) where the trip is. */
export function todayIn(tz?: string): string {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone: tz || undefined, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  } catch {
    return new Intl.DateTimeFormat('en-CA').format(new Date());
  }
}

const DAY_MS = 86_400_000;
export const daysBetween = (a: string, b: string) => Math.round((Date.parse(b + 'T00:00:00Z') - Date.parse(a + 'T00:00:00Z')) / DAY_MS);

export type Phase = { kind: 'upcoming'; days: number } | { kind: 'now'; day: number; of: number } | { kind: 'past'; ago: number };

export function phaseOf(t: Pick<TripSummary, 'startDate' | 'endDate' | 'tz'>): Phase {
  const today = todayIn(t.tz);
  const of = daysBetween(t.startDate, t.endDate) + 1;
  if (today < t.startDate) return { kind: 'upcoming', days: daysBetween(today, t.startDate) };
  if (today > t.endDate) return { kind: 'past', ago: daysBetween(t.endDate, today) };
  return { kind: 'now', day: daysBetween(t.startDate, today) + 1, of };
}

export function phaseLabel(p: Phase): string {
  if (p.kind === 'upcoming') return p.days === 0 ? 'Starts today' : p.days === 1 ? 'Tomorrow' : `In ${p.days} days`;
  if (p.kind === 'now') return `Day ${p.day} of ${p.of}`;
  return p.ago < 2 ? 'Just ended' : p.ago < 60 ? `${p.ago} days ago` : `${Math.round(p.ago / 30)} months ago`;
}

export function fmtRange(start: string, end: string): string {
  const a = fmtDay(start);
  const b = fmtDay(end);
  const y1 = start.slice(0, 4);
  const y2 = end.slice(0, 4);
  return `${a.weekday} ${a.date}${y1 !== y2 ? ` ${y1}` : ''} – ${b.weekday} ${b.date} ${y2}`;
}

export const tripLength = (t: Pick<TripSummary, 'startDate' | 'endDate'>) => daysBetween(t.startDate, t.endDate) + 1;

export function datesOf(t: Pick<TripSummary, 'startDate' | 'endDate'>): string[] {
  const out: string[] = [];
  for (let d = t.startDate; d <= t.endDate && out.length < 120; d = addDays(d, 1)) out.push(d);
  return out;
}

/** "Asia/Tokyo" -> "Tokyo". */
export const tzCity = (tz?: string) => (tz && tz.includes('/') ? tz.split('/').pop()!.replace(/_/g, ' ') : tz || '');

export function timeIn(tz?: string): string {
  try {
    // Follows the person's clock setting (12-hour or 24-hour).
    return fmtTime(msToZoned(Date.now(), tz || Intl.DateTimeFormat().resolvedOptions().timeZone).min);
  } catch {
    return '';
  }
}

/** Order trips for a list: happening now, then upcoming (soonest first), then past (latest first). */
export function sortTrips(list: TripSummary[]): { now: TripSummary[]; next: TripSummary[]; past: TripSummary[] } {
  const now: TripSummary[] = [];
  const next: TripSummary[] = [];
  const past: TripSummary[] = [];
  for (const t of list) {
    const p = phaseOf(t);
    (p.kind === 'now' ? now : p.kind === 'upcoming' ? next : past).push(t);
  }
  next.sort((a, b) => a.startDate.localeCompare(b.startDate));
  past.sort((a, b) => b.endDate.localeCompare(a.endDate));
  return { now, next, past };
}

// The order categories stack in a day bar: experiences first, logistics last.
export const KIND_ORDER = ['sights', 'culture', 'nature', 'food', 'nightlife', 'shopping', 'stay', 'transit', 'note'];

export const POPULAR_ZONES: { label: string; tz: string }[] = [
  { label: 'Tokyo', tz: 'Asia/Tokyo' },
  { label: 'Seoul', tz: 'Asia/Seoul' },
  { label: 'Shanghai', tz: 'Asia/Shanghai' },
  { label: 'Bangkok', tz: 'Asia/Bangkok' },
  { label: 'Bali', tz: 'Asia/Makassar' },
  { label: 'Delhi', tz: 'Asia/Kolkata' },
  { label: 'Dubai', tz: 'Asia/Dubai' },
  { label: 'London', tz: 'Europe/London' },
  { label: 'Paris', tz: 'Europe/Paris' },
  { label: 'Rome', tz: 'Europe/Rome' },
  { label: 'Mexico City', tz: 'America/Mexico_City' },
  { label: 'New York', tz: 'America/New_York' },
  { label: 'Los Angeles', tz: 'America/Los_Angeles' },
  { label: 'Honolulu', tz: 'Pacific/Honolulu' },
];

export function allZones(): string[] {
  try {
    return (Intl as unknown as { supportedValuesOf(k: string): string[] }).supportedValuesOf('timeZone');
  } catch {
    return POPULAR_ZONES.map((z) => z.tz);
  }
}

export const localZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone;

/** Fill in fields an older server may not send, so lists never crash on a missing array. */
export const normalizeTrip = (t: Partial<TripSummary> & { slug: string }): TripSummary => ({
  name: t.slug,
  startDate: '',
  endDate: '',
  ...t,
  people: t.people ?? [],
  plans: t.plans ?? 0,
  unplanned: t.unplanned ?? 0,
  kinds: t.kinds ?? {},
  days: t.days ?? {},
  route: t.route ?? [],
});
