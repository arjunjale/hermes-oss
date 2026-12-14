import { describe, expect, it } from 'vitest';
import type { Booking, TripState } from './types';
import { dayZones, journeyPieces, localZoneAt, manyZones, onBoard, setViewer, splits, zoneAt, zoneMarks, zoneOf } from './dayzones';
import { zonedToMs } from './zones';

const hotel = (id: string, start: string, end: string, tz: string, placeId?: string): Booking => ({
  id, type: 'hotel', title: id, provider: '', confirmation: '', startDate: start, startTz: tz, endDate: end, endTz: tz, travelers: [], placeId,
});
// London 6-8 Feb, Paris 8-10 Feb (its place knows the zone), Tokyo from 10 Feb, home zone London.
const trip = (dayZonesSet?: Record<string, string>): TripState => ({
  trip: { id: 't', name: 'Europe and Japan', startDate: '2027-02-06', endDate: '2027-02-12', tz: 'Europe/London', dayZones: dayZonesSet },
  members: [],
  places: { pp: { id: 'pp', name: 'Hotel Paris', city: 'Paris', tz: 'Europe/Paris' } },
  bookings: {
    l: hotel('l', '2027-02-06', '2027-02-08', 'Europe/London'),
    p: hotel('p', '2027-02-08', '2027-02-10', 'Europe/London', 'pp'), // booked from London: the place's zone wins
    t: hotel('t', '2027-02-10', '2027-02-12', 'Asia/Tokyo'),
  },
  items: {},
});

describe('day zones', () => {
  it('follows where you sleep, and stays put on the last day', () => {
    expect(dayZones(trip())).toEqual({
      '2027-02-06': 'Europe/London', '2027-02-07': 'Europe/London',
      '2027-02-08': 'Europe/Paris', '2027-02-09': 'Europe/Paris',
      '2027-02-10': 'Asia/Tokyo', '2027-02-11': 'Asia/Tokyo', '2027-02-12': 'Asia/Tokyo',
    });
    expect(manyZones(trip())).toBe(true);
  });
  it('lets a day be set by hand, and later days without a hotel carry it', () => {
    const s = trip({ '2027-02-09': 'Europe/Brussels' });
    expect(zoneOf(s, '2027-02-09')).toBe('Europe/Brussels');
    expect(zoneOf(s, '2027-02-10')).toBe('Asia/Tokyo');
  });
  it('puts an instant on the day whose local time it falls in', () => {
    // 09:30 in Tokyo on 11 Feb is on the Tokyo day at 09:30, not at 00:30 London time.
    expect(onBoard(zonedToMs('2027-02-11', 9 * 60 + 30, 'Asia/Tokyo'), trip())).toEqual({ day: '2027-02-11', min: 9 * 60 + 30 });
    // Dinner at 20:00 in Paris on 9 Feb.
    expect(onBoard(zonedToMs('2027-02-09', 20 * 60, 'Europe/Paris'), trip())).toEqual({ day: '2027-02-09', min: 20 * 60 });
  });
  it('is one zone for a one-country trip', () => {
    const one: TripState = { ...trip(), bookings: { l: hotel('l', '2027-02-06', '2027-02-12', 'Europe/London') } };
    expect(manyZones(one)).toBe(false);
  });
});

describe('landings set the zone', () => {
  it('switches on the day you land and stays until something else changes it', () => {
    // London from 6 Feb with no hotels booked; a flight lands in Tokyo on 9 Feb.
    const s: TripState = {
      trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-12', tz: 'Europe/London' },
      members: [], places: {}, items: {},
      bookings: {
        f: { id: 'f', type: 'flight', title: 'BA 7', provider: '', confirmation: '', travelers: [],
          startDate: '2027-02-08', startTime: '19:00', startTz: 'Europe/London', endDate: '2027-02-09', endTime: '15:30', endTz: 'Asia/Tokyo' },
      },
    };
    const z = dayZones(s);
    expect([z['2027-02-08'], z['2027-02-09'], z['2027-02-12']]).toEqual(['Europe/London', 'Asia/Tokyo', 'Asia/Tokyo']);
  });
});

describe('a short flight splits the day', () => {
  // London, then a 3-hour flight to Istanbul on 8 Feb: leaves 10:00 London, lands 16:00 Istanbul.
  const s: TripState = {
    trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-10', tz: 'Europe/London' },
    members: [], places: {}, items: {},
    bookings: {
      f: { id: 'f', type: 'flight', title: 'TK 1980', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-08', startTime: '10:00', startTz: 'Europe/London', endDate: '2027-02-08', endTime: '16:00', endTz: 'Europe/Istanbul' },
    },
  };
  it('is London before the flight and Istanbul after', () => {
    expect(splits(s)['2027-02-08']).toEqual({ mode: 'clock', depMin: 600, arrMin: 960, from: 'Europe/London', to: 'Europe/Istanbul' });
    expect(zoneAt(s, '2027-02-08', 8 * 60)).toBe('Europe/London');
    expect(zoneAt(s, '2027-02-08', 19 * 60)).toBe('Europe/Istanbul');
    expect(zoneOf(s, '2027-02-09')).toBe('Europe/Istanbul');
  });
  it('puts breakfast in London and dinner in Istanbul at their own clocks', () => {
    expect(onBoard(zonedToMs('2027-02-08', 8 * 60, 'Europe/London'), s)).toEqual({ day: '2027-02-08', min: 8 * 60 });
    expect(onBoard(zonedToMs('2027-02-08', 20 * 60, 'Europe/Istanbul'), s)).toEqual({ day: '2027-02-08', min: 20 * 60 });
  });
});

describe('a hop west that lands before it leaves on the clock', () => {
  // Leaves Paris 10:00, lands in London 09:50 local (a 50-minute hop, an hour back).
  const s: TripState = {
    trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-08', tz: 'Europe/Paris' },
    members: [], places: {}, items: {},
    bookings: {
      f: { id: 'f', type: 'flight', title: 'AF 1', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-07', startTime: '10:00', startTz: 'Europe/Paris', endDate: '2027-02-07', endTime: '09:50', endTz: 'Europe/London' },
    },
  };
  it('runs the day on London time and knows what happened in Paris', () => {
    expect(splits(s)['2027-02-07']).toEqual({ mode: 'shifted', depMin: 9 * 60, arrMin: 9 * 60 + 50, from: 'Europe/Paris', to: 'Europe/London' });
    // An 08:00 London-clock slot before the flight was 09:00 in Paris, where you were.
    expect(zoneAt(s, '2027-02-07', 8 * 60)).toBe('Europe/London');
    expect(localZoneAt(s, '2027-02-07', 8 * 60)).toBe('Europe/Paris');
    expect(localZoneAt(s, '2027-02-07', 12 * 60)).toBe('Europe/London');
    // Breakfast at 08:30 in Paris shows at 07:30 on the London-time day.
    expect(onBoard(zonedToMs('2027-02-07', 8 * 60 + 30, 'Europe/Paris'), s)).toEqual({ day: '2027-02-07', min: 7 * 60 + 30 });
  });
});

describe('zone markers', () => {
  const s: TripState = {
    trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-10', tz: 'Europe/London' },
    members: [], places: {}, items: {},
    bookings: {
      f: { id: 'f', type: 'flight', title: 'TK', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-08', startTime: '10:00', startTz: 'Europe/London', endDate: '2027-02-08', endTime: '16:00', endTz: 'Europe/Istanbul' },
      g: { id: 'g', type: 'flight', title: 'TK2', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-09', startTime: '22:00', startTz: 'Europe/Istanbul', endDate: '2027-02-10', endTime: '07:00', endTz: 'Asia/Dubai' },
    },
  };
  it('marks the landing on a split day and the top of a day after an overnight change', () => {
    expect(zoneMarks(s, '2027-02-08', 360)).toEqual([{ min: 960, kind: 'switch', label: 'Istanbul time', jump: '+3h' }]);
    expect(zoneMarks(s, '2027-02-09', 360)).toEqual([]);
    // The overnight flight lands in Dubai at 07:00: the switch is drawn there.
    expect(zoneMarks(s, '2027-02-10', 360)).toEqual([{ min: 420, kind: 'switch', label: 'Dubai time', jump: '+1h', top: false }]);
  });
});

describe('flying home over the date line', () => {
  // Last day in Osaka; the flight leaves Osaka 17:00 on 4 Apr and lands in LA 10:00 on 4 Apr.
  const s: TripState = {
    trip: { id: 't', name: 'Japan', startDate: '2027-04-02', endDate: '2027-04-05', tz: 'Asia/Tokyo' },
    members: [], places: {}, items: {},
    bookings: {
      h: { id: 'h', type: 'hotel', title: 'Osaka', provider: '', confirmation: '', travelers: [], startDate: '2027-04-02', startTz: 'Asia/Tokyo', endDate: '2027-04-04', endTz: 'Asia/Tokyo' },
      f: { id: 'f', type: 'flight', title: 'JL 60', provider: '', confirmation: '', travelers: [],
        startDate: '2027-04-04', startTime: '17:00', startTz: 'Asia/Tokyo', endDate: '2027-04-04', endTime: '10:00', endTz: 'America/Los_Angeles' },
    },
  };
  it('keeps the last day in Japan, with no split and no line in the afternoon', () => {
    expect(splits(s)['2027-04-04']).toBeUndefined();
    expect(zoneOf(s, '2027-04-04')).toBe('Asia/Tokyo');
    expect(zoneMarks(s, '2027-04-04', 360)).toEqual([]);
    expect(zoneOf(s, '2027-04-05')).toBe('America/Los_Angeles');
  });
});

describe('a journey drawn whole', () => {
  // The London trip: Fri 5 Feb to Thu 11 Feb, JetBlue SFO 11:03 -> JFK 19:39, JFK 21:10 -> LHR 09:30 Sat.
  const s: TripState = {
    trip: { id: 't', name: 'London', startDate: '2027-02-05', endDate: '2027-02-11', tz: 'Europe/London' },
    members: [], places: {},
    items: { i: { id: 'i', kind: 'transit', title: 'JetBlue lands at LHR', day: '2027-02-06', startMin: 570, durationMin: 45, orderKey: 'a', locked: true, status: 'booked', votes: [], createdBy: 'm1', bookingId: 'b', role: 'lands' } },
    bookings: {
      b: { id: 'b', type: 'flight', title: 'JetBlue', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-05', startTime: '11:03', startTz: 'America/Los_Angeles', endDate: '2027-02-06', endTime: '09:30', endTz: 'Europe/London',
        segments: [
          { number: 'B6 416', from: 'San Francisco (SFO)', to: 'New York (JFK)', depDate: '2027-02-05', depTime: '11:03', fromTz: 'America/Los_Angeles', arrDate: '2027-02-05', arrTime: '19:39', toTz: 'America/New_York' },
          { number: 'B6 7', from: 'New York (JFK)', to: 'London Heathrow (LHR)', depDate: '2027-02-05', depTime: '21:10', fromTz: 'America/New_York', arrDate: '2027-02-06', arrTime: '09:30', toTz: 'Europe/London' },
        ] },
    },
  };
  const brief = (p: { kind: string; number: string; start: number; end: number; before: boolean; after: boolean }) => [p.kind, p.number, p.start, p.end, p.before, p.after];
  it('Friday (Pacific): the first flight, the layover, and the second flight until midnight', () => {
    expect(zoneOf(s, '2027-02-05')).toBe('America/Los_Angeles');
    expect(journeyPieces(s, '2027-02-05').map(brief)).toEqual([
      ['leg', 'B6 416', 11 * 60 + 3, 16 * 60 + 39, false, false],
      ['layover', '', 16 * 60 + 39, 18 * 60 + 10, false, false],
      ['leg', 'B6 7', 18 * 60 + 10, 24 * 60, false, true],
    ]);
  });
  it('Saturday (London): the rest of the second flight, from where Friday ended, to landing', () => {
    expect(zoneOf(s, '2027-02-06')).toBe('Europe/London');
    // Friday on Pacific time ends at 08:00 London: those hours aren't drawn twice.
    expect(journeyPieces(s, '2027-02-06').map(brief)).toEqual([['leg', 'B6 7', 8 * 60, 9 * 60 + 30, true, false]]);
    expect(journeyPieces(s, '2027-02-07')).toEqual([]);
  });
});

describe('the London switch', () => {
  it('is drawn at the landing on Saturday, 9:30', () => {
    const s: TripState = {
      trip: { id: 't', name: 'London', startDate: '2027-02-05', endDate: '2027-02-08', tz: 'Europe/London' },
      members: [], places: {}, items: {},
      bookings: { b: { id: 'b', type: 'flight', title: 'JetBlue', provider: '', confirmation: '', travelers: [],
        startDate: '2027-02-05', startTime: '11:03', startTz: 'America/Los_Angeles', endDate: '2027-02-06', endTime: '09:30', endTz: 'Europe/London' } },
    };
    expect(zoneMarks(s, '2027-02-06', 480)).toEqual([{ min: 570, kind: 'switch', label: 'London time', jump: '+8h', top: false }]);
  });
});

describe('your own flights', () => {
  // Leo flies London -> Paris on 7 Feb; Maya stays in London.
  const s: TripState = {
    trip: { id: 't', name: 'x', startDate: '2027-02-06', endDate: '2027-02-09', tz: 'Europe/London' },
    members: [], places: {}, items: {},
    bookings: {
      f: { id: 'f', type: 'flight', title: 'BA 304', provider: '', confirmation: '', travelers: ['leo'],
        startDate: '2027-02-07', startTime: '18:00', startTz: 'Europe/London', endDate: '2027-02-07', endTime: '20:15', endTz: 'Europe/Paris' },
    },
  };
  it("are drawn for you, and move your clock; other people's don't", () => {
    setViewer('leo');
    expect(zoneOf(s, '2027-02-08')).toBe('Europe/Paris');
    expect(journeyPieces(s, '2027-02-07').length).toBe(1);
    setViewer('maya');
    expect(zoneOf(s, '2027-02-08')).toBe('Europe/London');
    expect(journeyPieces(s, '2027-02-07')).toEqual([]);
    expect(zoneMarks(s, '2027-02-07', 360)).toEqual([]);
    setViewer(undefined);
  });
});
