// Derived views over TripState: lane layout, travel gaps, warnings.
import type { Booking, Item, Kind, Leg, LegMode, Place, TripSettings, TripState } from './types';
import { addDays, fmtDur, fmtTime, inTrip } from './time';

export interface Placed {
  item: Item;
  lane: number;
  lanes: number;
}

export interface Travel {
  minutes: number;
  mode: LegMode;
  km: number;
  source: Leg['source'] | 'estimate';
  note?: string;
  simulated?: boolean;
}

export const legKey = (fromId: string, toId: string) => `${fromId}>${toId}`;

export const MODE_LABEL: Record<LegMode, string> = {
  walk: 'walk', transit: 'metro/bus', train: 'train', drive: 'drive', taxi: 'taxi', flight: 'flight',
};
export const SOURCE_LABEL: Record<Travel['source'], string> = {
  google: 'Google', ai: 'AI', manual: 'set by hand', estimate: 'est.',
};

/**
 * Time needed between two plans for one person (or several sharing it).
 * Padding is invisible on the board unless it makes a connection impossible.
 */
export interface Gap {
  fromId: string;
  toId: string;
  startMin: number; // end of the earlier block, as drawn
  gapMin: number; // drawn time between the blocks
  travel: Travel | null;
  padAfter: number; // wind-down after the earlier plan (e.g. clearing the airport)
  padBefore: number; // arrive-early before the later plan (e.g. airport check-in)
  need: number; // time needed between being free and the later plan's deadline
  buffer: number; // slack on top of travel (trip settings: travelBuffer, travelBufferPct)
  freeAt: number; // when they can leave the earlier plan (arrival padding counts from landing)
  arriveAt: number; // when they'd get to the later plan: freeAt + travel
  readyBy: number; // latest arrival: start - padBefore, or a window's cutoff
  window: boolean; // the later plan is a window (hotel check-in): arriving after its start is fine
  late: number; // minutes after a window's start they'd arrive (shown as a note, not a warning)
  warn: boolean;
  short: number; // minutes missing when warn
  leaveBy: number; // latest time to leave the earlier plan's place
  who: string[]; // member ids this applies to; empty = everyone
}

/**
 * How a plan's start time behaves in connection checks.
 * - fixed: you must be there by the start (flights, trains, reservations, tickets, most plans).
 * - window: the start is when it opens; arriving later is fine until the cutoff (hotel check-in).
 * - none: not a place you go (notes); skipped by connection checks.
 */
export type Timing = { kind: 'fixed' } | { kind: 'window'; cutoff: number } | { kind: 'none' };

/**
 * Slack on top of travel time: the larger of a fixed number of minutes and a share of the
 * trip (trip settings travelBuffer, default 10 min, and travelBufferPct, default 15%).
 * No travel, no buffer.
 */
export function bufferFor(state: TripState, travelMin: number): number {
  if (travelMin <= 0) return 0;
  const s = state.trip.settings ?? {};
  const fixed = typeof s.travelBuffer === 'number' ? s.travelBuffer : 10;
  const pct = typeof s.travelBufferPct === 'number' ? s.travelBufferPct : 15;
  return Math.max(fixed, Math.round((travelMin * pct) / 100));
}

/** Latest hotel check-in, in minutes after midnight; 24:00 unless the trip says otherwise. */
export const DEFAULT_LATE_CHECKIN = 24 * 60;

export function timingOf(state: TripState, item: Item): Timing {
  if (item.kind === 'note') return { kind: 'none' };
  const b = item.bookingId ? state.bookings[item.bookingId] : undefined;
  const cutoff = state.trip.settings?.lateCheckIn ?? DEFAULT_LATE_CHECKIN;
  if (b?.type === 'hotel') {
    // Checking in is a window; checking out is a deadline.
    if (item.day === b.startDate && item.day !== b.endDate) return { kind: 'window', cutoff: Math.max(cutoff, (item.startMin ?? 0) + item.durationMin) };
    return { kind: 'fixed' };
  }
  if (!b && item.kind === 'stay') return { kind: 'window', cutoff: Math.max(cutoff, (item.startMin ?? 0) + item.durationMin) };
  return { kind: 'fixed' };
}

/** A flight's arrival block starts at touchdown; its "after" time (immigration, bags) runs from then. */
export const isArrival = (state: TripState, item: Item) => {
  const b = item.bookingId ? state.bookings[item.bookingId] : undefined;
  return b?.type === 'flight' && item.day != null && item.day === b.endDate && item.day !== b.startDate;
};

export interface DayModel {
  placed: Placed[];
  gaps: Gap[];
  conflicts: Set<string>;
}

export interface Padding {
  before: number;
  after: number;
  source: string; // why: "flight departure", "restaurant", ...
}

// [before, after] in minutes. Booking type wins over category.
const KIND_PAD: Record<Kind, [number, number]> = {
  sights: [0, 0], culture: [0, 0], nature: [0, 0], food: [0, 0], nightlife: [0, 0],
  shopping: [0, 0], transit: [10, 0], stay: [0, 0], note: [0, 0],
};

/** Padding from the trip's settings (Connections), falling back to the built-in amounts. */
function padSetting(settings: TripSettings | undefined, key: string, fallback: number): number {
  const v = settings?.[key];
  return typeof v === 'number' ? v : fallback;
}

export function defaultPadding(item: Item, booking?: Booking, settings?: TripSettings): Padding {
  const fb = padSetting(settings, 'flightBefore', 120);
  const fa = padSetting(settings, 'flightAfter', 60);
  if (booking?.type === 'flight' && booking.startDate === booking.endDate) {
    // One block from departure to landing: airport time before, clearing the airport after.
    return { before: fb, after: fa, source: 'flight' };
  }
  if (booking?.type === 'flight') {
    const arrival = item.day != null && item.day === booking.endDate && item.day !== booking.startDate;
    return arrival ? { before: 0, after: fa, source: 'flight arrival' } : { before: fb, after: 0, source: 'flight departure' };
  }
  if (booking?.type === 'train') return { before: padSetting(settings, 'trainBefore', 15), after: padSetting(settings, 'trainAfter', 10), source: 'train' };
  if (booking?.type === 'restaurant') return { before: padSetting(settings, 'restaurantBefore', 10), after: 0, source: 'restaurant' };
  if (booking?.type === 'ticket') return { before: padSetting(settings, 'ticketBefore', 15), after: 0, source: 'ticket' };
  if (booking?.type === 'car') return { before: padSetting(settings, 'carBefore', 15), after: padSetting(settings, 'carAfter', 15), source: 'car' };
  if (booking?.type === 'hotel') {
    // Check-in and check-out need no arrive-early time of their own.
    return { before: 0, after: 0, source: 'hotel' };
  }
  const [before, after] = KIND_PAD[item.kind];
  return { before, after, source: item.kind };
}

export function paddingFor(state: TripState, item: Item): Padding {
  const d = defaultPadding(item, item.bookingId ? state.bookings[item.bookingId] : undefined, state.trip.settings);
  return { before: item.padBefore ?? d.before, after: item.padAfter ?? d.after, source: d.source };
}

/** Who a plan applies to: a booking's travelers, otherwise everyone. */
export function travelersOf(state: TripState, item: Item): string[] {
  const b = item.bookingId ? state.bookings[item.bookingId] : undefined;
  return b && b.travelers.length ? b.travelers : state.members.map((m) => m.id);
}

export const isEveryone = (state: TripState, ids: string[]) => state.members.every((m) => ids.includes(m.id));

/** Booking codes are private to the people on the booking. The server enforces this; the UI mirrors it. */
export const canSeeCode = (b: Booking, me: string) => b.travelers.length === 0 || b.travelers.includes(me);

const rad = (d: number) => (d * Math.PI) / 180;

export function distanceKm(a: Required<Pick<Place, 'lat' | 'lng'>>, b: Required<Pick<Place, 'lat' | 'lng'>>): number {
  const dLat = rad(b.lat - a.lat);
  const dLng = rad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * 6371 * Math.asin(Math.sqrt(h));
}

/** Rough estimate until real routing lands (v1). */
export function estimateTravel(a: Place, b: Place): Travel | null {
  if (a.lat == null || a.lng == null || b.lat == null || b.lng == null) return null;
  const km = distanceKm({ lat: a.lat, lng: a.lng }, { lat: b.lat, lng: b.lng });
  if (km < 0.25) return null;
  const source = 'estimate' as const;
  if (km <= 1.5) return { km, source, mode: 'walk', minutes: Math.max(5, Math.round(((km * 1.3) / 4.8) * 60)) };
  if (km <= 25) return { km, source, mode: 'transit', minutes: Math.round(8 + ((km * 1.25) / 28) * 60) };
  return { km, source, mode: 'train', minutes: Math.round(15 + km * 1.1) };
}

const end = (i: Item) => (i.startMin ?? 0) + i.durationMin;

export function scheduledOn(state: TripState, day: string): Item[] {
  return Object.values(state.items)
    .filter((i) => i.day === day && i.startMin != null)
    .sort((a, b) => a.startMin! - b.startMin! || b.durationMin - a.durationMin);
}

/** Travel between two plans: a stored leg (Google, AI, by hand) wins over the estimate. */
export function travelBetween(state: TripState, a: Item, b: Item): Travel | null {
  // A plan that is itself the getting-there ("Heathrow to the hotel") needs no travel before it:
  // it starts where the last plan ended, and its place is where it ends up.
  if (b.kind === 'transit' && !b.bookingId) return null;
  const pa = a.placeId ? state.places[a.placeId] : undefined;
  const pb = b.placeId ? state.places[b.placeId] : undefined;
  const leg = state.legs?.[legKey(a.id, b.id)];
  const est = pa && pb ? estimateTravel(pa, pb) : null;
  return leg ? { minutes: leg.minutes, mode: leg.mode, km: est?.km ?? 0, source: leg.source, note: leg.note, simulated: leg.simulated } : est;
}

/** When someone can leave a plan that started at `start`. Arrival padding runs from touchdown. */
export function freeAtOf(state: TripState, a: Item, start: number): number {
  const pad = paddingFor(state, a).after;
  const aEnd = start + a.durationMin;
  return isArrival(state, a) ? Math.max(aEnd, start + pad) : aEnd + pad;
}

/** Getting somewhere: flights, trains and car hire. Nobody checks in just before one of these. */
const isTransport = (state: TripState, i: Item) => {
  const b = i.bookingId ? state.bookings[i.bookingId] : undefined;
  return b ? b.type === 'flight' || b.type === 'train' || b.type === 'car' : i.kind === 'transit';
};

/**
 * The order one person does their day: the order you planned it, with two exceptions for
 * what's physically impossible. A window (hotel check-in) placed before a flight or train that
 * gets them there moves after it (you can't check in before you arrive), and a window that
 * overlaps the next fixed plan moves after that plan (you check in later).
 */
export function sequence(state: TripState, mine: Item[]): Item[] {
  const seq = [...mine];
  const windows = seq.filter((i) => timingOf(state, i).kind === 'window');
  for (const w of windows) {
    const t = timingOf(state, w) as { kind: 'window'; cutoff: number };
    let at = seq.indexOf(w);
    seq.splice(at, 1);
    // After any arrival (flight, train, car) that lands before the cutoff.
    let lastArrival = -1;
    seq.forEach((f, k) => {
      if (k >= at && isTransport(state, f) && f.startMin! < t.cutoff) lastArrival = k;
    });
    if (lastArrival >= 0) at = lastArrival + 1;
    // Past fixed plans it would overlap.
    while (at < seq.length && timingOf(state, seq[at]).kind === 'fixed' && Math.max(w.startMin!, at > 0 ? seq[at - 1].startMin! + seq[at - 1].durationMin : 0) + w.durationMin > seq[at].startMin!) at++;
    seq.splice(at, 0, w);
  }
  return seq;
}

export function dayModel(state: TripState, day: string, hide?: Set<string>): DayModel {
  const items = scheduledOn(state, day);
  // Cards folded into another (one landing card for people on the same flight) take no lane.
  const shown = hide?.size ? items.filter((i) => !hide.has(i.id)) : items;

  // Calendar-style lanes: overlapping blocks sit side by side.
  const placed: Placed[] = [];
  let cluster: Placed[] = [];
  let laneEnds: number[] = [];
  let clusterEnd = -1;
  const flush = () => {
    for (const p of cluster) p.lanes = laneEnds.length;
    cluster = [];
    laneEnds = [];
  };
  for (const item of shown) {
    if (item.startMin! >= clusterEnd) flush();
    let lane = laneEnds.findIndex((e) => e <= item.startMin!);
    if (lane === -1) {
      lane = laneEnds.length;
      laneEnds.push(end(item));
    } else laneEnds[lane] = end(item);
    const p = { item, lane, lanes: 1 };
    cluster.push(p);
    placed.push(p);
    clusterEnd = Math.max(clusterEnd, end(item));
  }
  flush();

  // Checks run per person: Leo's flight can't conflict with Maya's.
  const gaps = new Map<string, Gap>();
  const realConflicts = new Set<string>();
  for (const m of state.members) {
    const mine = items.filter((i) => travelersOf(state, i).includes(m.id) && timingOf(state, i).kind !== 'none');
    const seq = sequence(state, mine);
    // When each plan really starts for this person: reaching a window late pushes it back,
    // and whatever comes next is checked from there.
    const actual = new Map<string, number>();
    const startOf = (i: Item) => actual.get(i.id) ?? i.startMin!;
    for (let k = 1; k < seq.length; k++) {
      const a = seq[k - 1];
      const b = seq[k];
      const ta = timingOf(state, a);
      const tb = timingOf(state, b);
      const aEnd = startOf(a) + a.durationMin;
      // Two fixed plans that overlap can't both happen. A window can always move.
      if (b.startMin! < aEnd && ta.kind === 'fixed' && tb.kind === 'fixed') {
        realConflicts.add(a.id).add(b.id);
        continue;
      }
      const travel = travelBetween(state, a, b);
      const padAfter = paddingFor(state, a).after;
      const padBefore = tb.kind === 'window' ? 0 : paddingFor(state, b).before;
      const travelMin = travel?.minutes ?? 0;
      const freeAt = freeAtOf(state, a, startOf(a));
      const arriveAt = freeAt + travelMin;
      const readyBy = tb.kind === 'window' ? tb.cutoff : b.startMin! - padBefore;
      const buffer = bufferFor(state, travelMin);
      const short = Math.max(0, arriveAt + buffer - readyBy);
      const late = tb.kind === 'window' ? Math.max(0, arriveAt - b.startMin!) : 0;
      if (tb.kind === 'window') actual.set(b.id, Math.max(b.startMin!, arriveAt));

      const key = `${a.id}>${b.id}`;
      const existing = gaps.get(key);
      if (existing) {
        existing.who.push(m.id);
        continue;
      }
      const need = freeAt - aEnd + travelMin + buffer + padBefore;
      if (need <= 0 && late === 0 && short === 0) continue;
      gaps.set(key, {
        fromId: a.id, toId: b.id, startMin: end(a), gapMin: b.startMin! - end(a), travel, padAfter, padBefore, need, buffer,
        freeAt, arriveAt, readyBy, window: tb.kind === 'window', late,
        warn: short > 0, short,
        leaveBy: readyBy - travelMin - buffer, who: [m.id],
      });
    }
  }
  const out = [...gaps.values()]
    .filter((g) => !hide?.has(g.fromId) && !hide?.has(g.toId))
    .map((g) => (isEveryone(state, g.who) ? { ...g, who: [] } : g));
  return { placed, gaps: out, conflicts: realConflicts };
}

export function hotels(state: TripState): Booking[] {
  return Object.values(state.bookings).filter((b) => b.type === 'hotel');
}

/** City for a day: the hotel you sleep in that night, else the one you check out of. */
export function cityFor(state: TripState, day: string): string {
  const hs = hotels(state);
  const night = hs.find((h) => h.startDate <= day && day < h.endDate);
  if (night?.city) return night.city;
  const out = hs.find((h) => h.endDate === day);
  return out?.city ?? '';
}

export function warningCount(state: TripState, days: string[]): number {
  let n = 0;
  for (const d of days) {
    const m = dayModel(state, d);
    n += m.gaps.filter((g) => g.warn).length + (m.conflicts.size ? 1 : 0);
  }
  return n;
}

export const lastNight = (h: Booking) => addDays(h.endDate, -1);

export function whoLabel(state: TripState, who: string[]): string {
  return who.map((id) => state.members.find((m) => m.id === id)?.name ?? '?').join(', ');
}

/**
 * Short label for a connection that doesn't fit. When leaving earlier is still possible it says
 * when to leave ("Maya · short 20m · leave by 14:10"); when it isn't, it says when they'd get there
 * ("Leo · 1h late · gets there 19:00").
 */
export function gapLabel(state: TripState, g: Gap): string {
  const who = g.who.length ? `${whoLabel(state, g.who)} · ` : '';
  // Cutting the earlier plan short only helps if it's something you can leave (not a flight or train).
  const from = state.items[g.fromId];
  const fb = from?.bookingId ? state.bookings[from.bookingId] : undefined;
  const leavable = from && !(fb && (fb.type === 'flight' || fb.type === 'train' || fb.type === 'car')) && g.leaveBy >= (from.startMin ?? 0);
  if (leavable && !g.window) return `${who}short ${fmtDur(g.short)} · leave by ${fmtTime(Math.max(0, g.leaveBy))}`;
  return `${who}${fmtDur(g.short)} late · gets there ${fmtTime(g.arriveAt)}`;
}

/** Quiet note for arriving after a window opens, e.g. "Leo · checks in ~19:00". */
export function lateLabel(state: TripState, g: Gap): string {
  const who = g.who.length ? `${whoLabel(state, g.who)} · ` : '';
  const verb = state.items[g.toId]?.kind === 'stay' ? 'checks in' : 'gets there';
  return `${who}${verb} ~${fmtTime(g.arriveAt)}`;
}

/** Breakdown for tooltips: "1h after landing + 42 min transit + 2h before departure". */
export function gapBreakdown(state: TripState, g: Gap): string {
  const parts: string[] = [];
  if (g.padAfter) parts.push(`${fmtDur(g.padAfter)} after ${state.items[g.fromId]?.title ?? 'the previous plan'}${g.freeAt - g.startMin < g.padAfter ? ' (counted from landing)' : ''}`);
  if (g.travel) parts.push(`${g.travel.minutes} min ${MODE_LABEL[g.travel.mode]} (${SOURCE_LABEL[g.travel.source]}${g.travel.note ? `: ${g.travel.note}` : ''})`);
  if (g.buffer) parts.push(`${g.buffer} min buffer`);
  if (g.padBefore) parts.push(`${fmtDur(g.padBefore)} before ${state.items[g.toId]?.title ?? 'the next plan'}`);
  const to = state.items[g.toId]?.title ?? 'the next plan';
  if (g.window) {
    const head = `Free at ${fmtTime(g.freeAt)}, gets to ${to} at ${fmtTime(g.arriveAt)}`;
    const why = parts.length ? ` (${parts.join(' + ')})` : '';
    return g.warn
      ? `${head}${why}: after the ${fmtTime(g.readyBy)} cutoff.`
      : `${head}${why}. ${g.late ? `It opens at ${fmtTime(state.items[g.toId]?.startMin ?? 0)}, so arriving later is fine (until ${fmtTime(g.readyBy)}).` : 'In time.'}`;
  }
  return `Needs ${fmtDur(g.need)}: ${parts.join(' + ')}. ${fmtDur(g.gapMin) || 'No time'} free.`;
}

/** Plans that have a date outside the trip (after the trip dates changed). Shown in "Not in trip". */
export function outsideTrip(state: TripState): Item[] {
  return Object.values(state.items)
    .filter((i) => i.day != null && !inTrip(state.trip, i.day))
    .sort((a, b) => a.day!.localeCompare(b.day!) || (a.startMin ?? 0) - (b.startMin ?? 0));
}
