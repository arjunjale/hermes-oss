/**
 * Flights and trains, possibly with connections: each leg has its own ends (place, local date,
 * time and time zone). The whole journey shows on the board once, in trip time.
 */
import type { WeekHours } from './hours';
import type { Booking, Item, Kind, Segment, TripState } from './types';
import { onBoard } from './dayzones';
import { zonedToMs } from './zones';

/** A place picked from Google's suggestions, as the server returns it. */
export interface Picked {
  gid: string;
  name: string;
  address: string;
  lat: number;
  lng: number;
  city: string;
  area: string;
  kind: Kind;
  durationMin: number;
  link: string;
  hours?: WeekHours;
  tz?: string;
}

/** One end of a leg: where, its time zone, and the local date and time there. */
export interface End {
  name: string;
  tz: string;
  place: Picked | null;
  date: string;
  min: number | null;
}
/** One flight or train. */
export interface Seg {
  id: number;
  number: string;
  from: End;
  to: End;
}

export const emptyEnd = (tz: string): End => ({ name: '', tz, place: null, date: '', min: null });
let nextSeg = 1;
export const newSeg = (tz: string, from?: End): Seg => ({
  id: nextSeg++,
  number: '',
  // A connection leaves from where the last leg landed.
  from: from ? { ...from, min: null } : emptyEnd(tz),
  to: emptyEnd(tz),
});

/** The instant an end happens, if it has a date and time. */
export const endMs = (e: End) => (e.date && e.min != null ? zonedToMs(e.date, e.min, e.tz) : null);

/** "SFO" from "San Francisco (SFO)", "Heathrow" from "Heathrow Airport". */
export function shortName(name: string): string {
  const code = name.match(/\(([A-Z]{3})\)/)?.[1];
  if (code) return code;
  return name.replace(/\s*(International|Intl\.?)?\s*(Airport|Station|Railway Station|Terminal)\b.*$/i, '').trim() || name;
}

/** Minutes on the ground between each leg and the next (null where a time is missing). */
export function layovers(segs: Seg[]): (number | null)[] {
  return segs.slice(1).map((s, i) => {
    const a = endMs(segs[i].to);
    const b = endMs(s.from);
    return a != null && b != null ? Math.round((b - a) / 60000) : null;
  });
}

export type Slot = { day: string; start: number; dur: number; how: 'ride' | 'lands' | 'departs' };

/**
 * Where the journey goes on the board, in the local time of the day it lands on: the whole thing
 * if it's short (up to 4 hours) and on one trip day, else its final landing (into the trip) or its
 * first departure (going home).
 */
export function placeJourney(segs: Seg[], state: TripState, days: string[]): Slot | null {
  if (!segs.length) return null;
  const first = segs[0].from;
  const last = segs[segs.length - 1].to;
  const a = endMs(first);
  const b = endMs(last);
  // A short ride that leaves and lands on the same local date is one block from its local
  // departure to its local arrival; if it changes zone, it splits the day (see dayzones.ts).
  if (a != null && b != null && first.date === last.date && days.includes(first.date) && last.min! > first.min! && b - a <= 4 * 3600_000)
    return { day: first.date, start: first.min!, dur: last.min! - first.min!, how: 'ride' };
  const dep = a != null ? onBoard(a, state, days) : null;
  const arr = b != null ? onBoard(b, state, days) : null;
  if (arr) return { day: arr.day, start: arr.min, dur: 45, how: 'lands' };
  if (dep) return { day: dep.day, start: dep.min, dur: 60, how: 'departs' };
  return null;
}

/**
 * Every card a journey puts on the board: the main one (above), plus a "departs" card when a long
 * journey leaves on one trip day and lands on another (fly out Friday, land Saturday).
 */
export function journeySlots(segs: Seg[], state: TripState, days: string[]): Slot[] {
  const main = placeJourney(segs, state, days);
  if (!main) return [];
  if (main.how !== 'lands') return [main];
  const a = endMs(segs[0].from);
  const dep = a != null ? onBoard(a, state, days) : null;
  return dep && dep.day !== main.day ? [{ day: dep.day, start: dep.min, dur: 45, how: 'departs' }, main] : [main];
}

const toMin = (t?: string) => {
  if (!t) return null;
  const [h, m] = t.split(':').map(Number);
  return Number.isFinite(h) && Number.isFinite(m) ? h * 60 + m : null;
};
const hm = (m: number | null) => (m == null ? '' : `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`);

/** A saved booking as editable legs: its segments, or one leg from its start and end. */
export function segsFromBooking(b: Booking): Seg[] {
  const list: Segment[] = b.segments?.length
    ? b.segments
    : [{ number: '', from: '', to: '', depDate: b.startDate, depTime: b.startTime ?? '', fromTz: b.startTz, arrDate: b.endDate, arrTime: b.endTime ?? '', toTz: b.endTz }];
  return list.map((g) => ({
    id: nextSeg++,
    number: g.number,
    from: { name: g.from, tz: g.fromTz, place: null, date: g.depDate, min: toMin(g.depTime) },
    to: { name: g.to, tz: g.toTz, place: null, date: g.arrDate, min: toMin(g.arrTime) },
  }));
}

/** Legs back into a booking: every segment, and the whole journey's start and end. */
export function bookingFromSegs(segs: Seg[]): Pick<Booking, 'segments' | 'startDate' | 'startTime' | 'startTz' | 'endDate' | 'endTime' | 'endTz'> {
  const first = segs[0].from;
  const last = segs[segs.length - 1].to;
  return {
    segments: segs.map((g) => ({
      number: g.number.trim(),
      from: g.from.name.trim(),
      to: g.to.name.trim(),
      depDate: g.from.date,
      depTime: hm(g.from.min),
      fromTz: g.from.tz,
      arrDate: g.to.date,
      arrTime: hm(g.to.min),
      toTz: g.to.tz,
    })),
    startDate: first.date,
    startTime: first.min != null ? hm(first.min) : undefined,
    startTz: first.tz,
    endDate: last.date || first.date,
    endTime: last.min != null ? hm(last.min) : undefined,
    endTz: last.tz,
  };
}

/** The trip as it will be once this journey is saved, so its own landing sets its day's zone. */
export function withJourney(state: TripState, id: string, type: Booking['type'], segs: Seg[]): TripState {
  const prev = state.bookings[id];
  const base: Booking = prev ?? { id, type, title: '', provider: '', confirmation: '', travelers: [], startDate: '', startTz: '', endDate: '', endTz: '' };
  const b: Booking = { ...base, type, ...bookingFromSegs(segs) };
  return { ...state, bookings: { ...state.bookings, [id]: b } };
}

export interface Landing {
  who: string;
  verb: string;
  where: string;
  train: boolean;
}

/** "Sam", "Sam & Maya", "Sam, Maya & Leo", "Everyone". */
function namesOf(state: TripState, ids: string[]): { who: string; one: boolean } {
  const names = state.members.filter((m) => ids.includes(m.id)).map((m) => m.name.split(' ')[0]);
  const everyone = names.length > 1 && names.length === state.members.length;
  const who = everyone
    ? 'Everyone'
    : names.length <= 1
      ? names[0] ?? 'Someone'
      : names.length === 2
        ? `${names[0]} & ${names[1]}`
        : `${names.slice(0, -1).join(', ')} & ${names[names.length - 1]}`;
  return { who, one: !everyone && names.length <= 1 };
}

const verbFor = (train: boolean, one: boolean) => (train ? (one ? 'arrives at' : 'arrive at') : one ? 'lands at' : 'land at');

/**
 * A landing card ("Sam lands at LHR"): a flight or train plan that marks its arrival.
 * New ones carry role 'lands'; older ones are recognised by their "... lands at X" title.
 */
export function landingOf(state: TripState, item: { bookingId?: string; role?: string; title: string; placeId?: string }): Landing | null {
  const b = item.bookingId ? state.bookings[item.bookingId] : undefined;
  if (!b || (b.type !== 'flight' && b.type !== 'train')) return null;
  const byTitle = item.title.match(/ lands at (.+)$/)?.[1];
  if (item.role !== 'lands' && !byTitle) return null;
  const to = b.segments?.length ? b.segments[b.segments.length - 1].to : '';
  const place = item.placeId ? state.places[item.placeId]?.name : '';
  const where = shortName(to || place || byTitle || '') || 'arrival';
  const ids = b.travelers?.length ? b.travelers : state.members.map((m) => m.id);
  const { who, one } = namesOf(state, ids);
  const train = b.type === 'train';
  return { who, verb: verbFor(train, one), where, train };
}

/**
 * Landing cards for the same arrival (same minute, same zone: people on one flight, booked
 * separately) shown as one: "Sam & Noor land at LHR". Each person's flight details stay
 * private, so cards are matched by when they land, not by flight number. Returns the label for
 * each card that's shown and the ids of the cards folded into it.
 */
export function mergeLandings(state: TripState, items: Item[]): { labels: Map<string, Landing>; hidden: Set<string> } {
  const labels = new Map<string, Landing>();
  const hidden = new Set<string>();
  const groups = new Map<string, Item[]>();
  for (const it of items) {
    const l = landingOf(state, it);
    if (!l) continue;
    labels.set(it.id, l);
    const b = state.bookings[it.bookingId!];
    if (!b?.endDate || !b.endTime || !b.endTz) continue;
    const key = `${it.day}|${b.endDate} ${b.endTime} ${b.endTz}|${b.type}`;
    groups.set(key, [...(groups.get(key) ?? []), it]);
  }
  for (const group of groups.values()) {
    if (group.length < 2) continue;
    const [first, ...rest] = group;
    const ids = new Set<string>();
    for (const it of group) {
      const b = state.bookings[it.bookingId!];
      for (const id of b.travelers?.length ? b.travelers : state.members.map((m) => m.id)) ids.add(id);
    }
    const wheres = group.map((it) => labels.get(it.id)!.where);
    const where = wheres.find((w) => /^[A-Z]{3}$/.test(w)) ?? wheres[0];
    const { who, one } = namesOf(state, [...ids]);
    const train = labels.get(first.id)!.train;
    labels.set(first.id, { who, verb: verbFor(train, one), where, train });
    for (const it of rest) hidden.add(it.id);
  }
  return { labels, hidden };
}
