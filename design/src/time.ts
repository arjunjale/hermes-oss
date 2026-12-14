import type { Trip } from './types';

// The board's hours come from the trip's settings (dayStart/dayEnd). These are live bindings:
// setDayHours updates them for every module before the board renders.
export let START_HOUR = 6;
export let END_HOUR = 24;
export const SNAP = 15;
export let DAY_START = START_HOUR * 60;
export let DAY_END = END_HOUR * 60;

export function setDayHours(start: number, end: number) {
  if (!(end > start)) return;
  START_HOUR = start;
  END_HOUR = end;
  DAY_START = start * 60;
  DAY_END = end * 60;
}

// 24- or 12-hour clock for display (personal preference). Stored times are always HH:MM.
let clock12 = false;
export function setClock(twelve: boolean) {
  clock12 = twelve;
}

// First day of the week (0 Sunday, 1 Monday): the person's preference, else the trip's.
export let WEEK_STARTS_ON: 0 | 1 = 0;
export function setWeekStart(d: 0 | 1) {
  WEEK_STARTS_ON = d;
}

/** Hour height options in rem, index = zoom level. */
export const ZOOMS = [2.25, 3.25, 3.9];

export const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));
export const snap = (min: number) => Math.round(min / SNAP) * SNAP;

const utc = (d: string) => new Date(`${d}T00:00:00Z`);
const iso = (dt: Date) => dt.toISOString().slice(0, 10);

export function addDays(d: string, n: number): string {
  const dt = utc(d);
  dt.setUTCDate(dt.getUTCDate() + n);
  return iso(dt);
}

export function tripDays(trip: Trip): string[] {
  const out: string[] = [];
  for (let d = trip.startDate; d <= trip.endDate; d = addDays(d, 1)) out.push(d);
  return out;
}

export function fmtDay(d: string) {
  const dt = utc(d);
  return {
    weekday: dt.toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'UTC' }),
    date: dt.toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' }),
    long: dt.toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long', timeZone: 'UTC' }),
  };
}

/** A time for people to read, in their preferred clock. */
export function fmtTime(min: number): string {
  if (!clock12) return hhmm(min);
  const h = Math.floor(min / 60) % 24;
  const m = min % 60;
  return `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'am' : 'pm'}`;
}

/** A time as stored (bookings, inputs): always 24-hour HH:MM. */
export function hhmm(min: number): string {
  const h = Math.floor(min / 60) % 24;
  const m = min % 60;
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`;
}

export function fmtDur(min: number): string {
  const h = Math.floor(min / 60);
  const m = min % 60;
  if (!h) return `${m}m`;
  return m ? `${h}h ${m}m` : `${h}h`;
}

export function parseTime(t: string): number {
  const [h, m] = t.split(':').map(Number);
  return h * 60 + m;
}

export function remPx(): number {
  return parseFloat(getComputedStyle(document.documentElement).fontSize) || 16;
}

/** First day of the week containing d. Weeks start Monday (1) unless told Sunday (0). */
export function weekStart(d: string, startsOn: 0 | 1 = WEEK_STARTS_ON): string {
  const dow = (new Date(`${d}T00:00:00Z`).getUTCDay() - startsOn + 7) % 7;
  return addDays(d, -dow);
}

/** Mondays of every week that contains at least one trip day. Weeks with no trip days never appear. */
export function tripWeeks(trip: Trip): string[] {
  const out: string[] = [];
  for (let w = weekStart(trip.startDate); w <= trip.endDate; w = addDays(w, 7)) out.push(w);
  return out;
}

/** Month view shows this many weeks per page. */
export const WEEKS_PER_PAGE = 4;

/** Today in the viewer's local time zone, YYYY-MM-DD. */
export function today(): string {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

export const monthOf = (d: string) => d.slice(0, 7);

export function addMonths(month: string, n: number): string {
  const [y, m] = month.split('-').map(Number);
  const t = y * 12 + (m - 1) + n;
  return `${Math.floor(t / 12)}-${String((t % 12) + 1).padStart(2, '0')}`;
}

/** First days of the weeks that cover a month (YYYY-MM). */
export function monthWeeks(month: string, startsOn: 0 | 1 = WEEK_STARTS_ON): string[] {
  const out: string[] = [];
  const next = `${addMonths(month, 1)}-01`;
  for (let w = weekStart(`${month}-01`, startsOn); w < next; w = addDays(w, 7)) out.push(w);
  return out;
}

export function fmtMonth(month: string, style: 'long' | 'short' = 'long'): string {
  return new Date(`${month}-01T00:00:00Z`).toLocaleDateString('en-GB', { month: style, year: 'numeric', timeZone: 'UTC' });
}

export const inTrip = (trip: Trip, d: string) => d >= trip.startDate && d <= trip.endDate;
