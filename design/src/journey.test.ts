import { describe, expect, it } from 'vitest';
import type { TripState } from './types';
import { bookingFromSegs, journeySlots, landingOf, mergeLandings, withJourney, layovers, placeJourney, segsFromBooking, shortName, type End, type Seg } from './journey';

const end = (name: string, tz: string, date: string, hhmm: string): End => {
  const [h, m] = hhmm.split(':').map(Number);
  return { name, tz, place: null, date, min: h * 60 + m };
};
const LA = 'America/Los_Angeles', NY = 'America/New_York', LDN = 'Europe/London';
// SFO 11:03 -> JFK 19:39, then JFK 21:10 -> LHR 09:30 next day (the JetBlue / Expedia email).
const sfoLhr: Seg[] = [
  { id: 1, number: 'B6 416', from: end('San Francisco (SFO)', LA, '2027-02-05', '11:03'), to: end('New York (JFK)', NY, '2027-02-05', '19:39') },
  { id: 2, number: 'B6 7', from: end('New York (JFK)', NY, '2027-02-05', '21:10'), to: end('London Heathrow (LHR)', LDN, '2027-02-06', '09:30') },
];
const londonDays = ['2027-02-06', '2027-02-07', '2027-02-08'];
const london = (dayZones?: Record<string, string>): TripState => ({
  trip: { id: 't', name: 'London', startDate: '2027-02-06', endDate: '2027-02-08', tz: LDN, dayZones },
  members: [], places: {}, bookings: {}, items: {},
});

describe('journeys with connections', () => {
  it('lands once, at the final airport, in trip time', () => {
    expect(placeJourney(sfoLhr, london(), londonDays)).toEqual({ day: '2027-02-06', start: 9 * 60 + 30, dur: 45, how: 'lands' });
  });
  it('works out the layover across zones', () => {
    expect(layovers(sfoLhr)).toEqual([91]);
  });
  it('goes home as a departure', () => {
    const home: Seg[] = [{ id: 3, number: 'BA 287', from: end('London Heathrow (LHR)', LDN, '2027-02-08', '14:00'), to: end('San Francisco (SFO)', LA, '2027-02-08', '17:00') }];
    expect(placeJourney(home, london(), londonDays)).toEqual({ day: '2027-02-08', start: 14 * 60, dur: 60, how: 'departs' });
  });
  it('shows a short ride as one block', () => {
    const eurostar: Seg[] = [{ id: 4, number: '9014', from: end('London St Pancras', LDN, '2027-02-07', '08:01'), to: end('Paris Nord', 'Europe/Paris', '2027-02-07', '11:20') }];
    // Local clocks: leaves London 08:01, lands in Paris 11:20; the block spans the two.
    expect(placeJourney(eurostar, london(), londonDays)).toEqual({ day: '2027-02-07', start: 8 * 60 + 1, dur: 199, how: 'ride' });
  });
  it('is unplanned when neither end is in the trip', () => {
    expect(placeJourney(sfoLhr, london(), ['2027-03-01'])).toBeNull();
  });
  it('shortens names to codes', () => {
    expect(shortName('London Heathrow (LHR)')).toBe('LHR');
    expect(shortName('Heathrow Airport')).toBe('Heathrow');
  });
});

describe('editing a saved journey', () => {
  it('round-trips legs through a booking', () => {
    const b = { id: 'b1', type: 'flight' as const, title: 'x', provider: '', confirmation: '', travelers: [], ...bookingFromSegs(sfoLhr) };
    expect(b.startTime).toBe('11:03');
    expect(b.endDate).toBe('2027-02-06');
    expect(b.endTz).toBe(LDN);
    const back = segsFromBooking(b);
    expect(back.map((g) => [g.number, g.from.name, g.from.min, g.to.tz])).toEqual([
      ['B6 416', 'San Francisco (SFO)', 11 * 60 + 3, NY],
      ['B6 7', 'New York (JFK)', 21 * 60 + 10, LDN],
    ]);
  });
  it('reads an old booking without legs as one leg', () => {
    const old = { id: 'b2', type: 'flight' as const, title: 'JL 1', provider: '', confirmation: '', travelers: [], startDate: '2027-03-19', startTime: '09:20', startTz: LA, endDate: '2027-03-20', endTime: '13:05', endTz: 'Asia/Tokyo' };
    const [g] = segsFromBooking(old);
    expect([g.from.date, g.from.min, g.to.tz, g.to.min]).toEqual(['2027-03-19', 9 * 60 + 20, 'Asia/Tokyo', 13 * 60 + 5]);
  });
});

describe('flying out on one trip day and landing on the next', () => {
  // The London trip starts Friday 5 Feb: the SFO departure is on the board too.
  const trip: TripState = {
    trip: { id: 't', name: 'London', startDate: '2027-02-05', endDate: '2027-02-11', tz: LDN },
    members: [], places: {}, items: {},
    bookings: { b: { id: 'b', type: 'flight', title: 'JetBlue', provider: '', confirmation: '', travelers: [], ...bookingFromSegs(sfoLhr) } },
  };
  const days = ['2027-02-05', '2027-02-06', '2027-02-07'];
  it('shows a departs card in Pacific time and a lands card in London time', () => {
    expect(journeySlots(sfoLhr, trip, days)).toEqual([
      { day: '2027-02-05', start: 11 * 60 + 3, dur: 45, how: 'departs' },
      { day: '2027-02-06', start: 9 * 60 + 30, dur: 45, how: 'lands' },
    ]);
  });
});

describe('placing a journey before it is saved', () => {
  it('lets its own landing set the zone of the day it lands on', () => {
    // A Tokyo trip with no bookings: Tokyo 22:00 on 22 Mar to London 05:00 on 23 Mar.
    const tokyo: TripState = { trip: { id: 't', name: 'x', startDate: '2027-03-20', endDate: '2027-03-25', tz: 'Asia/Tokyo' }, members: [], places: {}, items: {}, bookings: {} };
    const ba: Seg[] = [{ id: 9, number: 'BA 6', from: end('Tokyo Haneda (HND)', 'Asia/Tokyo', '2027-03-22', '22:00'), to: end('London Heathrow (LHR)', LDN, '2027-03-23', '05:00') }];
    const days = ['2027-03-20', '2027-03-21', '2027-03-22', '2027-03-23', '2027-03-24', '2027-03-25'];
    expect(journeySlots(ba, withJourney(tokyo, 'draft', 'flight', ba), days)).toEqual([
      { day: '2027-03-22', start: 22 * 60, dur: 45, how: 'departs' },
      { day: '2027-03-23', start: 5 * 60, dur: 45, how: 'lands' },
    ]);
  });
});

describe('landing cards', () => {
  const base = { id: 'b', type: 'flight' as const, title: 'JetBlue', provider: '', confirmation: '', startDate: '', startTz: '', endDate: '', endTz: '' };
  const st = (travelers: string[], extra = {}): TripState => ({
    trip: { id: 't', name: 'x', startDate: '2027-02-05', endDate: '2027-02-11', tz: LDN },
    members: [{ id: 'm1', name: 'Sam Lee', color: '#000' }, { id: 'm2', name: 'Maya', color: '#000' }, { id: 'm3', name: 'Leo', color: '#000' }],
    places: {}, items: {},
    bookings: { b: { ...base, travelers, segments: [{ number: 'B6 7', from: 'New York (JFK)', to: 'London Heathrow (LHR)', depDate: '', depTime: '', fromTz: NY, arrDate: '', arrTime: '', toTz: LDN }], ...extra } },
  });
  it('says who lands where', () => {
    expect(landingOf(st(['m1']), { bookingId: 'b', role: 'lands', title: 'x' })).toEqual({ who: 'Sam', verb: 'lands at', where: 'LHR', train: false });
    expect(landingOf(st(['m1', 'm2']), { bookingId: 'b', role: 'lands', title: 'x' })?.who).toBe('Sam & Maya');
    expect(landingOf(st([]), { bookingId: 'b', role: 'lands', title: 'x' })).toMatchObject({ who: 'Everyone', verb: 'land at' });
  });
  it('recognises older cards by their title, and ignores everything else', () => {
    expect(landingOf(st(['m3'], { segments: undefined }), { bookingId: 'b', title: 'UA 837 lands at Narita' })).toMatchObject({ who: 'Leo', where: 'Narita' });
    expect(landingOf(st(['m3']), { bookingId: 'b', role: 'departs', title: 'BA 6 departs HND' })).toBeNull();
    expect(landingOf(st(['m3']), { title: 'Dinner' })).toBeNull();
  });
});

describe('one card for one landing', () => {
  it('merges people on the same flight, booked separately', () => {
    const flight = (id: string, who: string, title: string, segs?: boolean) => ({
      id, type: 'flight' as const, title, provider: '', confirmation: '', travelers: [who],
      startDate: '2027-02-05', startTz: NY, endDate: '2027-02-06', endTime: '09:30', endTz: LDN,
      ...(segs ? { segments: [{ number: 'B6 7', from: 'New York (JFK)', to: 'London Heathrow (LHR)', depDate: '', depTime: '', fromTz: NY, arrDate: '', arrTime: '', toTz: LDN }] } : {}),
    });
    const card = (id: string, bookingId: string) => ({ id, kind: 'transit' as const, title: 'x lands at LHR', day: '2027-02-06', startMin: 570, durationMin: 45, orderKey: id, locked: true, status: 'booked' as const, votes: [], createdBy: 'm1', bookingId, role: 'lands' as const });
    const s: TripState = {
      trip: { id: 't', name: 'London', startDate: '2027-02-05', endDate: '2027-02-11', tz: LDN },
      members: [{ id: 'm1', name: 'Sam', color: '' }, { id: 'm2', name: 'Noor', color: '' }, { id: 'm3', name: 'Eric', color: '' }],
      places: {},
      // Sam sees his own legs; Noor's come without them (private), and land at the same minute.
      bookings: { a: flight('a', 'm1', 'JetBlue', true), r: flight('r', 'm2', 'B6 7') },
      items: { c1: card('c1', 'a'), c2: card('c2', 'r') },
    };
    const { labels, hidden } = mergeLandings(s, Object.values(s.items));
    expect([...hidden]).toEqual(['c2']);
    expect(labels.get('c1')).toEqual({ who: 'Sam & Noor', verb: 'land at', where: 'LHR', train: false });
  });
});
