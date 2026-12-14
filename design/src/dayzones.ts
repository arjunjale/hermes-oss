/**
 * Every day of a trip has a time zone: where you are that day. Plans keep local wall-clock times
 * (dinner at 20:00 in Paris is 20:00), and only things that cross zones (flights, trains) convert.
 *
 * A day's zone is, in order: one set by hand for that day; the zone a flight or train lands in
 * that day (the last landing, if several); the zone of that night's hotel; the zone a flight or
 * train leaves from that day (the first, so a day you fly out from runs on the airport's clock);
 * the zone of the day before (so everything after a landing, a checkout day, or a night with no
 * hotel stays where you are); else the trip's home zone.
 */
import type { Booking, TripState } from './types';
import { parseTime, tripDays } from './time';
import { msToZoned, offsetMin, zonedToMs } from './zones';

/**
 * Whose trip this is: zones follow your own flights, trains and hotels (other people's landings
 * don't move your clock), and only your own journeys are drawn. Unset, everything counts.
 */
let VIEWER: string | undefined;
export function setViewer(v: string | undefined) {
  VIEWER = v;
}
export const viewer = () => VIEWER;
/** A booking that's yours: you're on it, or it names no one. */
export const isMine = (b: Booking) => !VIEWER || !b.travelers?.length || b.travelers.includes(VIEWER);

const cache = new WeakMap<object, { v: string | undefined; out: Record<string, string> }>();
const splitCache = new WeakMap<object, { v: string | undefined; out: Record<string, Split> }>();

/**
 * A day split by a ride that changes zone (London 10:00 to Istanbul 16:00 local): before it leaves
 * the day is in the zone it leaves from, after it lands in the zone it lands in. Times are the
 * local clock wherever you are, so the ride shows from its local departure to its local arrival.
 */
export interface Split {
  /** 'clock': before depMin the board shows the old zone's clock, from arrMin the new one's.
   *  'shifted': the ride lands at or before it leaves on the clock (a short hop west), so the
   *  whole day runs on the new zone; depMin is the departure in the new zone, and plans before
   *  it happened on the old zone's clock (the board labels them). */
  mode: 'clock' | 'shifted';
  depMin: number;
  arrMin: number;
  from: string;
  to: string;
}

export function splits(state: TripState): Record<string, Split> {
  const key = state as object;
  const hit = splitCache.get(key);
  if (hit && hit.v === VIEWER) return hit.out;
  const out: Record<string, Split> = {};
  for (const b of Object.values(state.bookings)) {
    if (!isMine(b)) continue;
    if ((b.type !== 'flight' && b.type !== 'train') || !b.startTime || !b.endTime || !b.startTz || !b.endTz) continue;
    if (b.startDate !== b.endDate || b.startTz === b.endTz) continue;
    if (out[b.startDate]) continue;
    const depMin = parseTime(b.startTime);
    const arrMin = parseTime(b.endTime);
    // Only short rides split a day. A long flight that lands on the date it left (east over the
    // date line) leaves the day where you spent it; the new zone starts the next day.
    if (zonedToMs(b.endDate, arrMin, b.endTz) - zonedToMs(b.startDate, depMin, b.startTz) > 4 * 3600_000) continue;
    if (arrMin > depMin) out[b.startDate] = { mode: 'clock', depMin, arrMin, from: b.startTz, to: b.endTz };
    else {
      const dep = msToZoned(zonedToMs(b.startDate, depMin, b.startTz), b.endTz);
      out[b.startDate] = { mode: 'shifted', depMin: dep.date === b.startDate ? dep.min : 0, arrMin, from: b.startTz, to: b.endTz };
    }
  }
  splitCache.set(key, { v: VIEWER, out });
  return out;
}

/** The zone the board's clock shows at a time of day (the old zone before a 'clock' split). */
export function zoneAt(state: TripState, day: string | null | undefined, min: number | null | undefined): string {
  const sp = day ? splits(state)[day] : undefined;
  if (sp?.mode === 'clock' && min != null && min < sp.depMin) return sp.from;
  return zoneOf(state, day);
}

/** The zone you're actually in at a time of day (differs from the board's clock only before a 'shifted' ride). */
export function localZoneAt(state: TripState, day: string | null | undefined, min: number | null | undefined): string {
  const sp = day ? splits(state)[day] : undefined;
  if (sp && min != null && min < sp.depMin) return sp.from;
  return zoneOf(state, day);
}

export function dayZones(state: TripState): Record<string, string> {
  const key = state as object;
  const hit = cache.get(key);
  if (hit && hit.v === VIEWER) return hit.out;
  const set = state.trip.dayZones ?? {};
  const mine = Object.values(state.bookings).filter(isMine);
  const hotels = mine.filter((b) => b.type === 'hotel');
  const hotelZone = (d: string) => {
    const h = hotels.find((b) => b.startDate <= d && d < b.endDate);
    if (!h) return null;
    return (h.placeId && state.places[h.placeId]?.tz) || h.startTz || null;
  };
  // Landings by local arrival date: the latest one that day wins. A long journey that lands on
  // the same date it left (over the date line) instead switches the zone from the next day.
  const landed: Record<string, { tz: string; at: number }> = {};
  const after: Record<string, string> = {};
  for (const b of mine) {
    if ((b.type !== 'flight' && b.type !== 'train') || !b.endDate || !b.endTz) continue;
    const at = b.endTime ? zonedToMs(b.endDate, parseTime(b.endTime), b.endTz) : 0;
    const left = b.startTime && b.startTz ? zonedToMs(b.startDate, parseTime(b.startTime), b.startTz) : at;
    if (b.startDate === b.endDate && b.startTz !== b.endTz && at - left > 4 * 3600_000) {
      after[b.endDate] = b.endTz;
      continue;
    }
    if (!landed[b.endDate] || at > landed[b.endDate].at) landed[b.endDate] = { tz: b.endTz, at };
  }
  // Departures by local departure date: the earliest one that day.
  const left: Record<string, { tz: string; at: number }> = {};
  for (const b of mine) {
    if ((b.type !== 'flight' && b.type !== 'train') || !b.startDate || !b.startTz) continue;
    const at = b.startTime ? zonedToMs(b.startDate, parseTime(b.startTime), b.startTz) : Infinity;
    if (!left[b.startDate] || at < left[b.startDate].at) left[b.startDate] = { tz: b.startTz, at };
  }
  const out: Record<string, string> = {};
  let prev = state.trip.tz || 'UTC';
  for (const d of tripDays(state.trip)) {
    const z = set[d] || landed[d]?.tz || hotelZone(d) || left[d]?.tz || prev;
    out[d] = z;
    prev = after[d] ?? z;
  }
  cache.set(key, { v: VIEWER, out });
  return out;
}

/** The zone of one day (the home zone for days outside the trip). */
export const zoneOf = (state: TripState, day: string | null | undefined): string =>
  (day && dayZones(state)[day]) || state.trip.tz || 'UTC';

/** True when the trip's days aren't all in one zone (then the board labels each day's zone). */
export const manyZones = (state: TripState) => new Set(Object.values(dayZones(state))).size > 1;

/** Where an instant falls on the board: the trip day whose own zone puts it on that day. */
export function onBoard(ms: number, state: TripState, days: string[] = tripDays(state.trip)): { day: string; min: number } | null {
  const sp = splits(state);
  for (const d of days) {
    const split = sp[d];
    if (split?.mode === 'clock') {
      // Before (or during) the ride: the clock where it left from.
      const a = msToZoned(ms, split.from);
      const b = msToZoned(ms, zoneOf(state, d));
      if (b.date === d && b.min >= split.arrMin) return { day: d, min: b.min };
      if (a.date === d && a.min < split.arrMin) return { day: d, min: a.min };
      continue;
    }
    const at = msToZoned(ms, zoneOf(state, d));
    if (at.date === d) return { day: d, min: at.min };
  }
  return null;
}

/** "+2h", "−1h", "+5h 30m": how far the clock jumps going from one zone to another on a day. */
export function jump(from: string, to: string, day: string): string {
  const ms = zonedToMs(day, 12 * 60, to);
  const d = offsetMin(ms, to) - offsetMin(ms, from);
  if (!d) return '';
  const a = Math.abs(d);
  const h = Math.floor(a / 60);
  const m = a % 60;
  return `${d > 0 ? '+' : '−'}${h ? `${h}h` : ''}${h && m ? ' ' : ''}${m ? `${m}m` : ''}`;
}

export interface ZoneMark {
  min: number; // board minute
  kind: 'switch' | 'before';
  label: string;
  jump: string;
  /** At the very top of the day: the label sits below the line, clear of the header. */
  top?: boolean;
}

/** Lines to draw in a day's column where the time zone changes. */
export function zoneMarks(state: TripState, day: string, dayStart: number): ZoneMark[] {
  const sp = splits(state)[day];
  const city = (tz: string) => (tz.split('/').pop() ?? tz).replace(/_/g, ' ');
  if (sp) {
    const out: ZoneMark[] = [];
    if (sp.mode === 'shifted') out.push({ min: sp.depMin, kind: 'before', label: `${city(sp.from)} time above`, jump: '' });
    out.push({ min: sp.arrMin, kind: 'switch', label: `${city(sp.to)} time`, jump: jump(sp.from, sp.to, day) });
    return out;
  }
  const days = tripDays(state.trip);
  const i = days.indexOf(day);
  if (i > 0) {
    const prev = splits(state)[days[i - 1]]?.to ?? zoneOf(state, days[i - 1]);
    const now = zoneOf(state, day);
    if (prev !== now) {
      // At the landing that changed it (you switch clocks when you arrive), else at the top.
      const land = journeyPieces(state, day).filter((p) => p.kind === 'leg' && !p.after && p.toTz === now).pop();
      return [{ min: land ? land.end : dayStart, kind: 'switch', label: `${city(now)} time`, jump: jump(prev, now, day), top: !land }];
    }
  }
  return [];
}

/** For a plan whose own clock differs from the board's (before a 'shifted' ride): "09:00 Paris" pieces. */
export function localNote(state: TripState, day: string, min: number): { min: number; city: string } | null {
  const board = zoneAt(state, day, min);
  const local = localZoneAt(state, day, min);
  if (board === local) return null;
  const at = msToZoned(zonedToMs(day, min, board), local);
  return { min: at.min, city: (local.split('/').pop() ?? local).replace(/_/g, ' ') };
}

/**
 * The instants each trip day shows. A day runs midnight to midnight on its own clock, but days
 * in different zones overlap (Friday on Pacific time runs until 08:00 Saturday in London) or
 * leave gaps; each moment belongs to one day only, the earlier one, so nothing is drawn twice.
 */
export function dayWindows(state: TripState): Record<string, { from: number; to: number; midnight: number; zone: string }> {
  const out: Record<string, { from: number; to: number; midnight: number; zone: string }> = {};
  let prevEnd = -Infinity;
  for (const d of tripDays(state.trip)) {
    const zone = zoneOf(state, d);
    const sp = splits(state)[d];
    // A split day starts on the clock it leaves from.
    const midnight = zonedToMs(d, 0, sp?.mode === 'clock' ? sp.from : zone);
    const end = zonedToMs(d, 24 * 60, zone);
    const from = Math.max(midnight, prevEnd);
    out[d] = { from, to: Math.max(end, from), midnight, zone };
    prevEnd = Math.max(end, from);
  }
  return out;
}

/** A leg in the air (or on the rails), or a layover between two, as drawn on one day. */
export interface Piece {
  kind: 'leg' | 'layover';
  bookingId: string;
  itemId?: string;
  /** Board minutes on this day (on its clock). */
  start: number;
  end: number;
  /** It began on an earlier day / carries on into the next. */
  before: boolean;
  after: boolean;
  number: string;
  from: string;
  to: string;
  depMs: number;
  arrMs: number;
  fromTz: string;
  toTz: string;
}

/**
 * Every flight and train leg and layover that falls on a day, from the bookings themselves:
 * a journey is drawn whole (SFO to JFK, the layover, JFK to LHR across midnight), not just
 * where its card sits. Short rides that are one block on the board are left to that block.
 */
export function journeyPieces(state: TripState, day: string): Piece[] {
  const w = dayWindows(state)[day];
  if (!w) return [];
  const out: Piece[] = [];
  for (const b of Object.values(state.bookings)) {
    // Only your own journeys are drawn whole; for everyone else you see their landing card.
    if ((b.type !== 'flight' && b.type !== 'train') || !isMine(b)) continue;
    const item = Object.values(state.items).find((i) => i.bookingId === b.id && i.role !== 'departs');
    if (item?.role === 'ride') continue;
    const segs = b.segments?.length
      ? b.segments
      : [{ number: '', from: '', to: '', depDate: b.startDate, depTime: b.startTime ?? '', fromTz: b.startTz, arrDate: b.endDate, arrTime: b.endTime ?? '', toTz: b.endTz }];
    const at = (date: string, time: string, tz: string) => (date && time && tz ? zonedToMs(date, parseTime(time), tz) : null);
    const legs = segs.map((g) => ({ g, a: at(g.depDate, g.depTime, g.fromTz), z: at(g.arrDate, g.arrTime, g.toTz) }));
    const add = (kind: Piece['kind'], a: number, z: number, g: (typeof segs)[number], next?: (typeof segs)[number]) => {
      const lo = Math.max(a, w.from);
      const hi = Math.min(z, w.to);
      if (hi <= lo) return;
      out.push({
        kind, bookingId: b.id, itemId: item?.id,
        start: Math.round((lo - w.midnight) / 60000), end: Math.round((hi - w.midnight) / 60000),
        before: a < w.from, after: z > w.to,
        number: kind === 'leg' ? g.number || b.title : '',
        from: kind === 'leg' ? g.from : g.to, to: kind === 'leg' ? g.to : next?.from ?? g.to,
        depMs: a, arrMs: z, fromTz: kind === 'leg' ? g.fromTz : g.toTz, toTz: kind === 'leg' ? g.toTz : next?.fromTz ?? g.toTz,
      });
    };
    legs.forEach(({ g, a, z }, i) => {
      if (a != null && z != null && z > a) add('leg', a, z, g);
      const nx = legs[i + 1];
      if (nx && z != null && nx.a != null && nx.a > z) add('layover', z, nx.a, g, nx.g);
    });
  }
  return out.sort((x, y) => x.start - y.start);
}
