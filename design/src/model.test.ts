// Connection checks: padding, travel, windows, per-person logic. Run with `pnpm test`.
import { describe, expect, it } from 'vitest';
import { bufferFor, dayModel, gapBreakdown, gapLabel, lateLabel, paddingFor, timingOf, type Gap } from './model';
import { makeMock } from './mock';
import type { Booking, BookingType, Item, Leg, TripState } from './types';
import { parseTime } from './time';

// ---------- a tiny trip builder ----------

const DAY = '2027-03-20';
const t = (hhmm: string) => parseTime(hhmm);

function trip(): TripState {
  return {
    // No buffer by default here so each case shows one rule; the buffer has its own cases.
    trip: { id: 't', name: 'Test', startDate: '2027-03-19', endDate: '2027-03-25', tz: 'Asia/Tokyo', settings: { travelBuffer: 0, travelBufferPct: 0 } },
    members: [
      { id: 'a', name: 'Ana', color: '#111' },
      { id: 'b', name: 'Ben', color: '#222' },
      { id: 'c', name: 'Cal', color: '#333' },
    ],
    places: {
      hotel: { id: 'hotel', name: 'Hotel', city: 'Tokyo', lat: 35.6655, lng: 139.7597 },
      shrine: { id: 'shrine', name: 'Shrine', city: 'Tokyo', lat: 35.6764, lng: 139.6993 },
      cafe: { id: 'cafe', name: 'Cafe', city: 'Tokyo', lat: 35.6764, lng: 139.6994 }, // next door to the shrine
      narita: { id: 'narita', name: 'Narita', city: 'Narita', lat: 35.772, lng: 140.3929 },
    },
    bookings: {},
    items: {},
    legs: {},
  };
}

let n = 0;
function plan(s: TripState, p: Partial<Item> & { start: string; dur: number }): Item {
  const id = p.id ?? `i${++n}`;
  const item: Item = {
    id, kind: p.kind ?? 'sights', title: p.title ?? id, day: p.day ?? DAY, startMin: t(p.start), durationMin: p.dur,
    orderKey: id, locked: false, status: 'planned', votes: [], createdBy: 'a',
    placeId: p.placeId, bookingId: p.bookingId, padBefore: p.padBefore, padAfter: p.padAfter,
  };
  s.items[id] = item;
  return item;
}

function booking(s: TripState, type: BookingType, travelers: string[], over: Partial<Booking> = {}): Booking {
  const id = over.id ?? `b${++n}`;
  const b: Booking = {
    id, type, title: id, provider: '', confirmation: 'X', startDate: DAY, endDate: DAY, startTz: 'Asia/Tokyo', endTz: 'Asia/Tokyo',
    travelers, ...over,
  };
  s.bookings[id] = b;
  return b;
}

function leg(s: TripState, from: Item, to: Item, minutes: number, mode: Leg['mode'] = 'train') {
  s.legs![`${from.id}>${to.id}`] = { mode, minutes, source: 'manual' };
}

/** A flight that landed today: the block is the landing (deplaning), the booking started yesterday. */
function landing(s: TripState, who: string[], start: string, dur = 45): Item {
  const b = booking(s, 'flight', who, { startDate: '2027-03-19', endDate: DAY });
  return plan(s, { kind: 'transit', title: 'lands', start, dur, bookingId: b.id, placeId: 'narita' });
}

function checkIn(s: TripState, who: string[], start: string, dur = 45): Item {
  const b = booking(s, 'hotel', who, { startDate: DAY, endDate: '2027-03-23' });
  return plan(s, { kind: 'stay', title: 'check in', start, dur, bookingId: b.id, placeId: 'hotel' });
}

const gap = (s: TripState, from: Item, to: Item, day = DAY): Gap | undefined =>
  dayModel(s, day).gaps.find((g) => g.fromId === from.id && g.toId === to.id);

// ---------- the bug that started this ----------

describe("Leo's arrival (the reported bug)", () => {
  it('landing then hotel check-in is not a warning when he gets there after check-in opens', () => {
    const s = trip();
    const lands = landing(s, ['c'], '15:50');
    const hotel = checkIn(s, ['a', 'b', 'c'], '18:00');
    leg(s, lands, hotel, 85);
    const g = gap(s, lands, hotel)!;
    expect(g.warn).toBe(false);
    expect(g.window).toBe(true);
    // Free 1h after touchdown (16:50), not 1h after the 45m landing block (17:35).
    expect(g.freeAt).toBe(t('16:50'));
    expect(g.arriveAt).toBe(t('18:15'));
    expect(g.late).toBe(15);
    expect(lateLabel(s, g)).toBe('Cal · checks in ~18:15');
  });

  it('the demo trip has no warning on day 1 for Leo', () => {
    const s = makeMock();
    const day1 = s.trip.startDate;
    const m = dayModel(s, day1);
    const leo = s.members.find((x) => x.name === 'Leo')!.id;
    expect(m.gaps.filter((g) => g.warn && (g.who.length === 0 || g.who.includes(leo)))).toEqual([]);
  });
});

// ---------- fixed plans ----------

describe('fixed plans', () => {
  it('no travel and no padding: no gap at all', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60 });
    const b = plan(s, { start: '11:00', dur: 60 });
    expect(gap(s, a, b)).toBeUndefined();
  });

  it('enough time for the travel: fine', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '12:00', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    const g = gap(s, a, b)!;
    expect(g.warn).toBe(false);
    expect(g.leaveBy).toBe(t('11:30'));
  });

  it('not enough time: short by exactly the missing minutes', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:20', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    const g = gap(s, a, b)!;
    expect(g.warn).toBe(true);
    expect(g.short).toBe(10);
  });

  it('exactly enough time is not a warning', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:30', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    expect(gap(s, a, b)!.warn).toBe(false);
  });

  it('a sightseeing plan can be cut short: the label says when to leave', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 120, placeId: 'hotel' });
    const b = plan(s, { start: '12:10', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    expect(gapLabel(s, gap(s, a, b)!)).toBe('short 20m · leave by 11:40');
  });

  it('a restaurant booking needs 10 minutes early', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const r = booking(s, 'restaurant', []);
    const b = plan(s, { kind: 'food', start: '11:35', dur: 60, placeId: 'shrine', bookingId: r.id });
    leg(s, a, b, 30);
    const g = gap(s, a, b)!;
    expect(g.padBefore).toBe(10);
    expect(g.short).toBe(5);
  });

  it('a departing flight needs 2h at the airport', () => {
    const s = trip();
    const a = plan(s, { start: '08:00', dur: 60, placeId: 'hotel' });
    const f = booking(s, 'flight', [], { startDate: DAY, endDate: '2027-03-21' });
    const b = plan(s, { kind: 'transit', start: '12:00', dur: 60, placeId: 'narita', bookingId: f.id });
    leg(s, a, b, 90);
    const g = gap(s, a, b)!;
    expect(g.padBefore).toBe(120);
    expect(g.warn).toBe(true);
    expect(g.short).toBe(30);
  });

  it('padding set by hand wins over the default', () => {
    const s = trip();
    const a = plan(s, { start: '08:00', dur: 60, placeId: 'hotel' });
    const f = booking(s, 'flight', [], { startDate: DAY, endDate: '2027-03-21' });
    const b = plan(s, { kind: 'transit', start: '12:00', dur: 60, placeId: 'narita', bookingId: f.id, padBefore: 60 });
    leg(s, a, b, 90);
    expect(gap(s, a, b)!.warn).toBe(false);
    expect(paddingFor(s, b).before).toBe(60);
  });

  it('a stored leg wins over the straight-line estimate', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:10', dur: 60, placeId: 'shrine' });
    expect(gap(s, a, b)!.travel!.source).toBe('estimate');
    leg(s, a, b, 5, 'taxi');
    const g = gap(s, a, b)!;
    expect(g.travel!.source).toBe('manual');
    expect(g.warn).toBe(false);
  });

  it('places next door need no travel', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'shrine' });
    const b = plan(s, { start: '11:00', dur: 60, placeId: 'cafe' });
    expect(gap(s, a, b)).toBeUndefined();
  });

  it('two fixed plans that overlap are a conflict, not a connection', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 90 });
    const b = plan(s, { start: '11:00', dur: 60 });
    const m = dayModel(s, DAY);
    expect(m.conflicts.has(a.id) && m.conflicts.has(b.id)).toBe(true);
    expect(gap(s, a, b)).toBeUndefined();
  });
});

// ---------- flights ----------

describe('flight arrivals', () => {
  it('arrival padding counts from touchdown and overlaps the landing block', () => {
    const s = trip();
    const lands = landing(s, ['a'], '15:00', 45);
    const b = plan(s, { start: '18:00', dur: 60, placeId: 'hotel' }); // fixed, e.g. a dinner
    leg(s, lands, b, 60);
    const g = gap(s, lands, b)!;
    expect(g.freeAt).toBe(t('16:00')); // 15:00 + 1h, not 15:45 + 1h
    expect(g.arriveAt).toBe(t('17:00'));
    expect(g.warn).toBe(false);
  });

  it('a landing block longer than the padding: free when the block ends', () => {
    const s = trip();
    const lands = landing(s, ['a'], '15:00', 90);
    const b = plan(s, { start: '18:00', dur: 60, placeId: 'hotel' });
    leg(s, lands, b, 30);
    expect(gap(s, lands, b)!.freeAt).toBe(t('16:30'));
  });

  it("late after a flight: the label says when they'd get there, not a 'leave by' in the past", () => {
    const s = trip();
    const lands = landing(s, ['a'], '15:00');
    const b = plan(s, { start: '16:30', dur: 60, placeId: 'hotel' });
    leg(s, lands, b, 60);
    const g = gap(s, lands, b)!;
    expect(g.warn).toBe(true);
    expect(gapLabel(s, g)).toBe('Ana · 30m late · gets there 17:00');
  });

  it('a same-day flight block (departure to landing) pads after its end', () => {
    const s = trip();
    const f = booking(s, 'flight', ['a'], { startDate: DAY, endDate: DAY });
    const fl = plan(s, { kind: 'transit', start: '09:00', dur: 120, placeId: 'narita', bookingId: f.id });
    const b = plan(s, { start: '13:00', dur: 60, placeId: 'hotel' });
    leg(s, fl, b, 60);
    const g = gap(s, fl, b)!;
    expect(g.freeAt).toBe(t('12:00')); // lands 11:00 + 1h
    expect(g.warn).toBe(false);
  });
});

// ---------- windows (hotel check-in) ----------

describe('hotel check-in is a window', () => {
  it('timing: check-in is a window, check-out is fixed', () => {
    const s = trip();
    const ci = checkIn(s, ['a'], '15:00');
    expect(timingOf(s, ci).kind).toBe('window');
    const hb = s.bookings[ci.bookingId!];
    const co = plan(s, { kind: 'stay', day: hb.endDate, start: '11:00', dur: 30, bookingId: hb.id, placeId: 'hotel' });
    expect(timingOf(s, co).kind).toBe('fixed');
  });

  it('arriving before check-in opens: fine, no note', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'shrine' });
    const ci = checkIn(s, ['a', 'b', 'c'], '15:00');
    leg(s, a, ci, 30);
    const g = gap(s, a, ci)!;
    expect(g.warn).toBe(false);
    expect(g.late).toBe(0);
  });

  it('arriving after the late check-in cutoff is a warning', () => {
    const s = trip();
    const lands = landing(s, ['a', 'b', 'c'], '22:30');
    const ci = checkIn(s, ['a', 'b', 'c'], '15:00');
    leg(s, lands, ci, 90);
    const g = gap(s, lands, ci)!;
    expect(g.warn).toBe(true); // free 23:30 + 90m = 01:00, after midnight
    expect(g.short).toBe(60);
  });

  it('the trip can set a later cutoff', () => {
    const s = trip();
    s.trip.settings = { ...s.trip.settings, lateCheckIn: 26 * 60 }; // 02:00
    const lands = landing(s, ['a', 'b', 'c'], '22:30');
    const ci = checkIn(s, ['a', 'b', 'c'], '15:00');
    leg(s, lands, ci, 90);
    expect(gap(s, lands, ci)!.warn).toBe(false);
  });

  it('a late check-in pushes the next connection: checked from when they actually get there', () => {
    const s = trip();
    const lands = landing(s, ['a', 'b', 'c'], '15:50');
    const ci = checkIn(s, ['a', 'b', 'c'], '16:00', 30);
    const r = booking(s, 'restaurant', []);
    const dinner = plan(s, { kind: 'food', start: '19:30', dur: 90, placeId: 'shrine', bookingId: r.id });
    leg(s, lands, ci, 85); // at the hotel 18:15, checked in by 18:45 (not 16:30 as planned)
    leg(s, ci, dinner, 30);
    const g = gap(s, ci, dinner)!;
    expect(g.freeAt).toBe(t('18:45'));
    expect(g.arriveAt).toBe(t('19:15'));
    expect(g.warn).toBe(false); // 19:15 is in time for a 19:30 table (10m early)
  });

  it('the planned order is kept: checking in first makes the dinner late, and says so', () => {
    const s = trip();
    const lands = landing(s, ['a', 'b', 'c'], '15:50');
    const ci = checkIn(s, ['a', 'b', 'c'], '16:00', 30);
    const r = booking(s, 'restaurant', []);
    const dinner = plan(s, { kind: 'food', start: '19:00', dur: 90, placeId: 'shrine', bookingId: r.id });
    leg(s, lands, ci, 85); // at the hotel 18:15, checked in 18:45
    leg(s, ci, dinner, 30); // at dinner 19:15 for a 19:00 table (10m early): 25m short
    const g = gap(s, ci, dinner)!;
    expect(g.warn).toBe(true);
    expect(g.short).toBe(25);
    expect(gap(s, lands, dinner)).toBeUndefined(); // nobody skips the hotel with their bags
  });

  it('check-in placed when it opens, but the flight lands later: check-in still comes after landing', () => {
    const s = trip();
    const ci = checkIn(s, ['a'], '15:00');
    const lands = landing(s, ['a'], '21:00');
    leg(s, lands, ci, 60);
    const g = gap(s, lands, ci)!;
    expect(g).toBeDefined();
    expect(g.warn).toBe(false);
    expect(g.arriveAt).toBe(t('23:00'));
    expect(gap(s, ci, lands)).toBeUndefined();
  });

  it('a window overlapping a fixed plan is not a conflict (check in later)', () => {
    const s = trip();
    const ci = checkIn(s, ['a', 'b', 'c'], '15:00', 60);
    const tea = plan(s, { start: '15:30', dur: 60 });
    expect(dayModel(s, DAY).conflicts.size).toBe(0);
    expect(gap(s, ci, tea)).toBeUndefined();
    expect(gap(s, tea, ci)!.warn).toBe(false);
  });

  it('a window that fits before the next plan is done then', () => {
    const s = trip();
    const ci = checkIn(s, ['a', 'b', 'c'], '15:00', 30);
    const tea = plan(s, { start: '16:00', dur: 60, placeId: 'shrine' });
    leg(s, ci, tea, 20);
    expect(gap(s, ci, tea)!.warn).toBe(false);
    expect(gap(s, tea, ci)).toBeUndefined();
  });

  it('breakdown explains a late window arrival in words', () => {
    const s = trip();
    const lands = landing(s, ['c'], '15:50');
    const ci = checkIn(s, ['a', 'b', 'c'], '16:00');
    leg(s, lands, ci, 85);
    expect(gapBreakdown(s, gap(s, lands, ci)!)).toContain('so arriving later is fine');
  });
});

// ---------- people ----------

describe('per person', () => {
  it("two people's flights at the same time don't conflict", () => {
    const s = trip();
    landing(s, ['a', 'b'], '15:20');
    landing(s, ['c'], '15:50');
    expect(dayModel(s, DAY).conflicts.size).toBe(0);
  });

  it("a short connection for one person names them and doesn't count for others", () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const bk = booking(s, 'ticket', ['b']);
    const b = plan(s, { start: '11:10', dur: 60, placeId: 'shrine', bookingId: bk.id });
    leg(s, a, b, 30);
    const g = gap(s, a, b)!;
    expect(g.who).toEqual(['b']);
    expect(gapLabel(s, g).startsWith('Ben · ')).toBe(true);
  });

  it('a connection everyone shares is labelled without names', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:10', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    expect(gap(s, a, b)!.who).toEqual([]);
  });

  it('each person is checked against their own previous plan', () => {
    const s = trip();
    // Ana goes to the shrine, Ben stays at the hotel; both meet at the cafe at 12:00.
    const ab = booking(s, 'ticket', ['a']);
    const bb = booking(s, 'ticket', ['b']);
    const ana = plan(s, { start: '10:00', dur: 60, placeId: 'shrine', bookingId: ab.id });
    const ben = plan(s, { start: '10:00', dur: 60, placeId: 'hotel', bookingId: bb.id });
    const meet = plan(s, { start: '11:20', dur: 60, placeId: 'cafe' });
    leg(s, ben, meet, 40);
    expect(gap(s, ana, meet)).toBeUndefined(); // next door
    const g = gap(s, ben, meet)!;
    expect(g.who).toEqual(['b']);
    expect(g.short).toBe(20); // free 11:00 + 40m = 11:40 for an 11:20 meet
  });
});

// ---------- notes and edge cases ----------

describe('edge cases', () => {
  it('notes are not places: they never break or create connections', () => {
    const s = trip();
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    plan(s, { kind: 'note', start: '11:00', dur: 30 });
    const b = plan(s, { start: '12:00', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    expect(gap(s, a, b)).toBeDefined();
    expect(dayModel(s, DAY).conflicts.size).toBe(0);
  });

  it('unscheduled plans are ignored', () => {
    const s = trip();
    plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const idea = plan(s, { start: '10:30', dur: 60 });
    idea.day = null;
    idea.startMin = null;
    expect(dayModel(s, DAY).conflicts.size).toBe(0);
  });

  it('the demo trip warns about exactly these connections (with the default buffer)', () => {
    const s = makeMock();
    const found: string[] = [];
    for (let d = s.trip.startDate; d <= s.trip.endDate; d = new Date(Date.parse(d) + 864e5).toISOString().slice(0, 10)) {
      for (const g of dayModel(s, d).gaps.filter((x) => x.warn)) found.push(`${s.items[g.fromId].title} -> ${s.items[g.toId].title}: ${g.short}`);
    }
    expect(found).toEqual([
      'Shibuya Crossing -> Meiji Jingu forest walk: 37',
      'Todai-ji -> Deer in Nara Park: 4',
      'Peace Memorial Park -> Miyajima and the floating torii: 2',
      'Kuromon brunch -> NH 8 departs Kansai: 15',
    ]);
  });
});

// ---------- buffer on top of travel ----------

describe('travel buffer', () => {
  const withBuffer = (fixed?: number, pct?: number) => {
    const s = trip();
    s.trip.settings = { travelBuffer: fixed, travelBufferPct: pct };
    return s;
  };

  it('defaults: 10 minutes, or 15% of long trips', () => {
    const s = trip();
    s.trip.settings = {};
    expect(bufferFor(s, 0)).toBe(0);
    expect(bufferFor(s, 20)).toBe(10);
    expect(bufferFor(s, 120)).toBe(18);
  });

  it('exactly the travel time is now short by the buffer', () => {
    const s = withBuffer(10, 0);
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:30', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    const g = gap(s, a, b)!;
    expect(g.buffer).toBe(10);
    expect(g.need).toBe(40);
    expect(g.warn).toBe(true);
    expect(g.short).toBe(10);
    expect(g.leaveBy).toBe(t('10:50'));
    expect(gapBreakdown(s, g)).toContain('10 min buffer');
  });

  it('travel plus buffer fits: fine', () => {
    const s = withBuffer(10, 0);
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:40', dur: 60, placeId: 'shrine' });
    leg(s, a, b, 30);
    expect(gap(s, a, b)!.warn).toBe(false);
  });

  it('the percentage wins on long journeys', () => {
    const s = withBuffer(10, 20);
    const a = plan(s, { start: '08:00', dur: 60, placeId: 'hotel' });
    const b = plan(s, { start: '11:50', dur: 60, placeId: 'narita' });
    leg(s, a, b, 150);
    expect(gap(s, a, b)!.buffer).toBe(30); // 20% of 150 beats 10
    expect(gap(s, a, b)!.short).toBe(10); // free 09:00 + 150 + 30 = 12:00 for 11:50
  });

  it('no travel, no buffer', () => {
    const s = withBuffer(15, 50);
    const a = plan(s, { start: '10:00', dur: 60, placeId: 'shrine' });
    const b = plan(s, { start: '11:00', dur: 60, placeId: 'cafe' });
    expect(gap(s, a, b)).toBeUndefined();
  });

  it('the buffer is added on top of airport time', () => {
    const s = withBuffer(10, 0);
    const a = plan(s, { start: '08:00', dur: 60, placeId: 'hotel' });
    const f = booking(s, 'flight', [], { startDate: DAY, endDate: '2027-03-21' });
    const b = plan(s, { kind: 'transit', start: '12:00', dur: 60, placeId: 'narita', bookingId: f.id });
    leg(s, a, b, 60);
    const g = gap(s, a, b)!;
    expect(g.need).toBe(60 + 10 + 120);
    expect(g.short).toBe(10);
  });
});

describe('padding from trip settings', () => {
  it('airport time before a flight follows the trip setting', () => {
    const s = trip();
    s.trip.settings = { ...s.trip.settings, flightBefore: 60 };
    const a = plan(s, { start: '08:00', dur: 60, placeId: 'hotel' });
    const f = booking(s, 'flight', [], { startDate: DAY, endDate: '2027-03-21' });
    const b = plan(s, { kind: 'transit', start: '11:00', dur: 60, placeId: 'narita', bookingId: f.id });
    leg(s, a, b, 60);
    const g = gap(s, a, b)!;
    expect(g.padBefore).toBe(60);
    expect(g.warn).toBe(false);
  });

  it('clearing the airport follows the trip setting, still from touchdown', () => {
    const s = trip();
    s.trip.settings = { ...s.trip.settings, flightAfter: 90 };
    const lands = landing(s, ['a'], '15:00');
    const b = plan(s, { start: '18:00', dur: 60, placeId: 'hotel' });
    leg(s, lands, b, 30);
    expect(gap(s, lands, b)!.freeAt).toBe(t('16:30'));
  });

  it('train, restaurant, ticket and car times follow the trip settings', () => {
    const s = trip();
    s.trip.settings = { ...s.trip.settings, trainBefore: 30, restaurantBefore: 0, ticketBefore: 5, carBefore: 45 };
    const kinds: [BookingType, number][] = [['train', 30], ['restaurant', 0], ['ticket', 5], ['car', 45]];
    for (const [type, before] of kinds) {
      const bk = booking(s, type, []);
      const it = plan(s, { start: '12:00', dur: 30, bookingId: bk.id });
      expect(paddingFor(s, it).before).toBe(before);
    }
  });
});

describe('travel plans', () => {
  it('need no travel time before them', async () => {
    const { travelBetween } = await import('./model');
    const state = {
      trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-06', tz: 'Europe/London' },
      members: [], bookings: {}, legs: {},
      places: { lhr: { id: 'lhr', name: 'Heathrow', city: 'London', lat: 51.47, lng: -0.4543 }, h: { id: 'h', name: 'Hotel', city: 'London', lat: 51.513, lng: -0.126 } },
      items: {},
    } as unknown as Parameters<typeof travelBetween>[0];
    const land = { id: 'a', kind: 'transit', title: 'lands', placeId: 'lhr', bookingId: 'b1' } as never;
    const ride = { id: 'b', kind: 'transit', title: 'Heathrow to the hotel', placeId: 'h' } as never;
    const lunch = { id: 'c', kind: 'food', title: 'Lunch', placeId: 'h' } as never;
    expect(travelBetween(state, land, ride)).toBeNull();
    expect(travelBetween(state, land, lunch)).not.toBeNull();
  });
});
