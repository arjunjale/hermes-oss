// Opening hours from Google, stored on a place: hours[weekday] = [[openMin, closeMin], …],
// Sunday = 0, closeMin may pass 1440 (open past midnight). Missing = unknown.
import { fmtTime } from './time';

export type WeekHours = [number, number][][];

const DAY_NAMES = ['Sundays', 'Mondays', 'Tuesdays', 'Wednesdays', 'Thursdays', 'Fridays', 'Saturdays'];
const weekday = (day: string) => new Date(`${day}T00:00:00Z`).getUTCDay();

/** The open intervals that touch a date, in that date's minutes (yesterday's late hours included). */
function intervalsOn(hours: WeekHours, day: string): [number, number][] {
  const wd = weekday(day);
  const today = hours[wd] ?? [];
  const spill = (hours[(wd + 6) % 7] ?? []).filter(([, c]) => c > 1440).map(([, c]) => [0, c - 1440] as [number, number]);
  return [...spill, ...today];
}

/** Is the place open for the whole of [start, start + duration) on that date? */
export function openFor(hours: WeekHours | undefined, day: string, start: number, duration: number): boolean | null {
  if (!hours || hours.length !== 7) return null;
  const end = start + duration;
  return intervalsOn(hours, day).some(([o, c]) => o <= start && end <= c);
}

/** "10:00–02:00" or "Closed on Sundays" for a date. */
export function hoursLabel(hours: WeekHours | undefined, day: string): string {
  if (!hours || hours.length !== 7) return '';
  const today = hours[weekday(day)] ?? [];
  if (!today.length) return `Closed on ${DAY_NAMES[weekday(day)]}`;
  if (today.some(([o, c]) => o === 0 && c >= 1440)) return 'Open 24 hours';
  return `Open ${today.map(([o, c]) => `${fmtTime(o)}–${fmtTime(c % 1440)}`).join(', ')}`;
}
