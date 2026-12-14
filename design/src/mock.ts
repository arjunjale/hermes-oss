// Demo trip: 16 days in Japan for four friends, Sat 20 Mar to Sun 4 Apr 2027.
// Tokyo (4 nights) → Hakone (2) → Kyoto (4, with a Nara day trip) → Osaka (5, with Hiroshima).
// It deliberately exercises the features:
//   - separate arrival and departure flights per person, with private codes (D12)
//   - padding: Leo's late Narita arrival (day 1) and a brunch that's too close to the airport (day 16) (D13)
//   - a travel squeeze between two sights (day 3)
//   - a booking for part of the group only (Universal Studios, day 14)
import type { Booking, Item, Kind, Leg, Place, TripState } from './types';
import { addDays, parseTime } from './time';

const START = '2027-03-20';
const LENGTH = 16;
const D = Array.from({ length: LENGTH }, (_, i) => addDays(START, i));
const LAST = D.length - 1;

const places: Place[] = [
  // Tokyo
  { id: 'hnd', name: 'Haneda Airport', lat: 35.5494, lng: 139.7798, city: 'Tokyo', area: 'Ota' },
  { id: 'nrt', name: 'Narita Airport', lat: 35.772, lng: 140.3929, city: 'Tokyo', area: 'Narita' },
  { id: 'parkhotel', name: 'Park Hotel Tokyo', lat: 35.6627, lng: 139.76, city: 'Tokyo', area: 'Shiodome' },
  { id: 'tsukiji', name: 'Tsukiji Outer Market', lat: 35.6655, lng: 139.7707, city: 'Tokyo', area: 'Chuo' },
  { id: 'teamlab', name: 'teamLab Planets', lat: 35.6491, lng: 139.7898, city: 'Tokyo', area: 'Toyosu' },
  { id: 'shibuya', name: 'Shibuya Crossing', lat: 35.6595, lng: 139.7005, city: 'Tokyo', area: 'Shibuya' },
  { id: 'meiji', name: 'Meiji Jingu', lat: 35.6764, lng: 139.6993, city: 'Tokyo', area: 'Harajuku' },
  { id: 'omoide', name: 'Omoide Yokocho', lat: 35.693, lng: 139.6995, city: 'Tokyo', area: 'Shinjuku' },
  { id: 'sensoji', name: 'Senso-ji', lat: 35.7148, lng: 139.7967, city: 'Tokyo', area: 'Asakusa' },
  { id: 'akiba', name: 'Akihabara', lat: 35.6984, lng: 139.7731, city: 'Tokyo', area: 'Chiyoda' },
  { id: 'goldengai', name: 'Golden Gai', lat: 35.694, lng: 139.7049, city: 'Tokyo', area: 'Shinjuku' },
  { id: 'ginza', name: 'Omakase counter, Ginza', lat: 35.6717, lng: 139.765, city: 'Tokyo', area: 'Ginza' },
  { id: 'shimokita', name: 'Shimokitazawa', lat: 35.6618, lng: 139.668, city: 'Tokyo', area: 'Setagaya' },
  { id: 'ramenst', name: 'Tokyo Ramen Street', lat: 35.6812, lng: 139.7671, city: 'Tokyo', area: 'Marunouchi' },
  { id: 'shibuyasky', name: 'Shibuya Sky', lat: 35.6584, lng: 139.7022, city: 'Tokyo', area: 'Shibuya' },
  { id: 'ghibli', name: 'Ghibli Museum', lat: 35.6962, lng: 139.5704, city: 'Tokyo', area: 'Mitaka' },
  { id: 'ebisu', name: 'Izakaya, Ebisu', lat: 35.6467, lng: 139.7101, city: 'Tokyo', area: 'Ebisu' },
  { id: 'nakameguro', name: 'Meguro River', lat: 35.6441, lng: 139.6993, city: 'Tokyo', area: 'Nakameguro' },
  // Hakone
  { id: 'yumoto', name: 'Hakone-Yumoto Station', lat: 35.2324, lng: 139.1045, city: 'Hakone', area: 'Yumoto' },
  { id: 'openair', name: 'Hakone Open-Air Museum', lat: 35.2446, lng: 139.0503, city: 'Hakone', area: 'Ninotaira' },
  { id: 'ryokan', name: 'Gora Ryokan', lat: 35.2501, lng: 139.0468, city: 'Hakone', area: 'Gora' },
  { id: 'ashi', name: 'Lake Ashi pier', lat: 35.2047, lng: 139.0246, city: 'Hakone', area: 'Motohakone' },
  { id: 'owakudani', name: 'Owakudani', lat: 35.2442, lng: 139.0198, city: 'Hakone', area: 'Owakudani' },
  // Kyoto + Nara
  { id: 'kyotostn', name: 'Kyoto Station', lat: 34.9858, lng: 135.7588, city: 'Kyoto', area: 'Shimogyo' },
  { id: 'machiya', name: 'Gion Machiya House', lat: 35.0037, lng: 135.7751, city: 'Kyoto', area: 'Gion' },
  { id: 'inari', name: 'Fushimi Inari', lat: 34.9671, lng: 135.7727, city: 'Kyoto', area: 'Fushimi' },
  { id: 'kiyomizu', name: 'Kiyomizu-dera', lat: 34.9949, lng: 135.785, city: 'Kyoto', area: 'Higashiyama' },
  { id: 'teahouse', name: 'Tea house, Higashiyama', lat: 34.9978, lng: 135.7808, city: 'Kyoto', area: 'Higashiyama' },
  { id: 'arashiyama', name: 'Arashiyama Bamboo Grove', lat: 35.017, lng: 135.6713, city: 'Kyoto', area: 'Arashiyama' },
  { id: 'tenryuji', name: 'Tenryu-ji', lat: 35.0158, lng: 135.6738, city: 'Kyoto', area: 'Arashiyama' },
  { id: 'nishiki', name: 'Nishiki Market', lat: 35.005, lng: 135.765, city: 'Kyoto', area: 'Nakagyo' },
  { id: 'kinkaku', name: 'Kinkaku-ji', lat: 35.0394, lng: 135.7292, city: 'Kyoto', area: 'Kita' },
  { id: 'philo', name: "Philosopher's Path", lat: 35.027, lng: 135.7944, city: 'Kyoto', area: 'Sakyo' },
  { id: 'pontocho', name: 'Pontocho Alley', lat: 35.005, lng: 135.771, city: 'Kyoto', area: 'Nakagyo' },
  { id: 'narastn', name: 'Kintetsu Nara Station', lat: 34.6845, lng: 135.8274, city: 'Nara', area: 'Nara' },
  { id: 'todaiji', name: 'Todai-ji', lat: 34.689, lng: 135.8398, city: 'Nara', area: 'Nara Park' },
  { id: 'narapark', name: 'Nara Park', lat: 34.6851, lng: 135.843, city: 'Nara', area: 'Nara Park' },
  // Osaka + Hiroshima
  { id: 'namba', name: 'Namba hotel', lat: 34.6694, lng: 135.5013, city: 'Osaka', area: 'Namba' },
  { id: 'dotonbori', name: 'Dotonbori', lat: 34.6687, lng: 135.5013, city: 'Osaka', area: 'Namba' },
  { id: 'castle', name: 'Osaka Castle', lat: 34.6873, lng: 135.5262, city: 'Osaka', area: 'Chuo' },
  { id: 'kuromon', name: 'Kuromon Market', lat: 34.6654, lng: 135.5066, city: 'Osaka', area: 'Nippombashi' },
  { id: 'shinsekai', name: 'Shinsekai', lat: 34.6525, lng: 135.5063, city: 'Osaka', area: 'Naniwa' },
  { id: 'usj', name: 'Universal Studios Japan', lat: 34.6654, lng: 135.4323, city: 'Osaka', area: 'Konohana' },
  { id: 'umeda', name: 'Umeda Sky Building', lat: 34.7053, lng: 135.4906, city: 'Osaka', area: 'Umeda' },
  { id: 'shinsaibashi', name: 'Shinsaibashi', lat: 34.6748, lng: 135.5012, city: 'Osaka', area: 'Chuo' },
  { id: 'kaiyukan', name: 'Kaiyukan Aquarium', lat: 34.6545, lng: 135.4289, city: 'Osaka', area: 'Minato' },
  { id: 'hiroshima', name: 'Hiroshima Station', lat: 34.3976, lng: 132.4754, city: 'Hiroshima', area: 'Minami' },
  { id: 'peace', name: 'Peace Memorial Park', lat: 34.3955, lng: 132.4536, city: 'Hiroshima', area: 'Naka' },
  { id: 'miyajima', name: 'Itsukushima Shrine', lat: 34.296, lng: 132.3198, city: 'Hiroshima', area: 'Miyajima' },
  { id: 'okonomi', name: 'Okonomimura', lat: 34.3925, lng: 132.4613, city: 'Hiroshima', area: 'Naka' },
  { id: 'kix', name: 'Kansai Airport', lat: 34.432, lng: 135.2304, city: 'Osaka', area: 'Izumisano' },
];

const JST = 'Asia/Tokyo';
const PT = 'America/Los_Angeles';
const ALL = ['m1', 'm2', 'm3', 'm4'];

/** A booking on one day in Japan. */
const local = (
  id: string, type: Booking['type'], title: string, provider: string, confirmation: string,
  day: number, start: string, end: string, extra: Partial<Booking> = {},
): Booking => ({
  id, type, title, provider, confirmation, startDate: D[day], startTime: start, startTz: JST,
  endDate: D[day], endTime: end, endTz: JST, travelers: ALL, ...extra,
});

/** A hotel from check-in day to check-out day. */
const hotel = (
  id: string, title: string, provider: string, confirmation: string, from: number, to: number, city: string, placeId: string,
  extra: Partial<Booking> = {},
): Booking => ({
  id, type: 'hotel', title, provider, confirmation, startDate: D[from], startTime: '15:00', startTz: JST,
  endDate: D[to], endTime: '11:00', endTz: JST, city, placeId, travelers: ALL, ...extra,
});

const bookings: Booking[] = [
  // Arrivals: three flights, four people
  {
    id: 'b-nh7', type: 'flight', title: 'NH 7 · SFO to HND', provider: 'ANA', confirmation: 'K7QX2P',
    startDate: addDays(START, -1), startTime: '11:05', startTz: PT, endDate: D[0], endTime: '15:20', endTz: JST,
    placeId: 'hnd', costCents: 148000, currency: 'USD', travelers: ['m1', 'm2'], details: { Seats: '31A, 31B', Terminal: 'Arrives T3' },
  },
  {
    id: 'b-jl1', type: 'flight', title: 'JL 1 · SFO to HND', provider: 'JAL', confirmation: 'JL4H2Q',
    startDate: addDays(START, -1), startTime: '09:20', startTz: PT, endDate: D[0], endTime: '13:05', endTz: JST,
    placeId: 'hnd', costCents: 81200, currency: 'USD', travelers: ['m4'], details: { Seat: '44K', Terminal: 'Arrives T3' },
  },
  {
    id: 'b-ua837', type: 'flight', title: 'UA 837 · SFO to NRT', provider: 'United', confirmation: 'LQ7RTE',
    startDate: addDays(START, -1), startTime: '11:40', startTz: PT, endDate: D[0], endTime: '15:50', endTz: JST,
    placeId: 'nrt', costCents: 69800, currency: 'USD', travelers: ['m3'], details: { Seat: '38C', Terminal: 'Arrives T1' },
  },
  // Hotels
  hotel('b-park', 'Park Hotel Tokyo', 'Direct', '88213-PH', 0, 4, 'Tokyo', 'parkhotel', {
    costCents: 168000, currency: 'USD', cancelBy: '2027-03-13', details: { Rooms: '2 x Twin, Artist floor' },
  }),
  hotel('b-ryokan', 'Gora Ryokan', 'Japanican', 'JPN-77410', 4, 6, 'Hakone', 'ryokan', {
    endTime: '10:00', costCents: 264000, currency: 'JPY', cancelBy: '2027-03-17',
    details: { Rooms: '2 x Japanese-style, private onsen', Meals: 'Kaiseki dinner + breakfast' },
  }),
  hotel('b-machiya', 'Gion Machiya House', 'Airbnb', 'HMXK4Z2', 6, 10, 'Kyoto', 'machiya', {
    startTime: '16:00', endTime: '10:00', costCents: 164000, currency: 'USD', cancelBy: '2027-03-16',
  }),
  hotel('b-namba', 'Namba hotel', 'Booking.com', '4419028377', 10, 15, 'Osaka', 'namba', {
    costCents: 132000, currency: 'USD', cancelBy: '2027-03-28', details: { Rooms: '2 x Twin' },
  }),
  // Tickets, tables and trains
  local('b-omakase', 'restaurant', 'Omakase counter', 'Omakase.in', 'OM-55190', 1, '19:00', '21:00', { placeId: 'ginza', costCents: 112000, currency: 'JPY', cancelBy: '2027-03-14' }),
  local('b-teamlab', 'ticket', 'teamLab Planets', 'teamLab', 'TLP-9931', 2, '10:00', '12:00', { placeId: 'teamlab', costCents: 15200, currency: 'JPY' }),
  local('b-ghibli', 'ticket', 'Ghibli Museum', 'Lawson Ticket', 'GB-20837', 3, '10:00', '12:30', { placeId: 'ghibli', costCents: 4000, currency: 'JPY' }),
  local('b-sky', 'ticket', 'Shibuya Sky', 'Shibuya Sky', 'SS-51833', 3, '17:30', '19:00', { placeId: 'shibuyasky', costCents: 10000, currency: 'JPY' }),
  local('b-romance', 'train', 'Romancecar · Shinjuku to Hakone-Yumoto', 'Odakyu', 'OD-3307', 4, '10:00', '11:30', { placeId: 'yumoto', costCents: 9520, currency: 'JPY', details: { Car: '3', Seats: '7A-7D' } }),
  local('b-hikari', 'train', 'Hikari 637 · Odawara to Kyoto', 'JR Central', 'EX-40218', 6, '10:30', '12:30', { placeId: 'kyotostn', costCents: 47200, currency: 'JPY', details: { Car: '7', Seats: '12A-12D' } }),
  local('b-tea', 'ticket', 'Tea ceremony', 'Camellia', 'CM-1182', 7, '15:00', '16:00', { placeId: 'teahouse', costCents: 16000, currency: 'JPY' }),
  local('b-hiroshima', 'train', 'Nozomi 21 · Shin-Osaka to Hiroshima', 'JR West', 'EX-55120', 12, '08:00', '09:30', { placeId: 'hiroshima', costCents: 41040, currency: 'JPY' }),
  local('b-usj', 'ticket', 'Universal Studios Japan', 'USJ', 'USJ-88412', 13, '09:00', '19:00', {
    placeId: 'usj', costCents: 21800, currency: 'JPY', travelers: ['m3', 'm4'], details: { Pass: 'Express Pass 4' },
  }),
  // Departures
  {
    id: 'b-nh8', type: 'flight', title: 'NH 8 · KIX to SFO', provider: 'ANA', confirmation: 'K7QX2P',
    startDate: D[LAST], startTime: '17:30', startTz: JST, endDate: D[LAST], endTime: '10:40', endTz: PT,
    placeId: 'kix', travelers: ['m1', 'm2', 'm4'], details: { Note: 'Arrives same calendar day (date line)' },
  },
  {
    id: 'b-ua34', type: 'flight', title: 'UA 34 · KIX to SFO', provider: 'United', confirmation: 'LQ7RTE',
    startDate: D[LAST], startTime: '19:10', startTz: JST, endDate: D[LAST], endTime: '12:15', endTz: PT, placeId: 'kix', travelers: ['m3'],
  },
];

let seq = 0;
function item(
  kind: Kind, title: string, opts: Partial<Item> & { at?: [number, string]; dur?: number } = {},
): Item {
  const { at, dur, ...rest } = opts;
  seq++;
  return {
    id: `i${seq}`,
    kind,
    title,
    day: at ? D[at[0]] : null,
    startMin: at ? parseTime(at[1]) : null,
    durationMin: dur ?? 90,
    orderKey: String(seq).padStart(4, '0'),
    locked: false,
    status: at ? 'planned' : 'idea',
    votes: [],
    createdBy: 'm1',
    ...rest,
  };
}

const booked = (bookingId: string) => ({ bookingId, locked: true, status: 'booked' as const });

function items(): Item[] {
  seq = 0;
  return [
    // Day 1 · Sat 20 Mar · arrive Tokyo (three flights; Leo lands at Narita, too late for check-in)
    item('transit', 'JL 1 lands at Haneda', { at: [0, '13:05'], dur: 45, placeId: 'hnd', ...booked('b-jl1'), createdBy: 'm4' }),
    item('transit', 'NH 7 lands at Haneda', { at: [0, '15:20'], dur: 45, placeId: 'hnd', ...booked('b-nh7') }),
    item('transit', 'UA 837 lands at Narita', { at: [0, '15:50'], dur: 45, placeId: 'nrt', ...booked('b-ua837'), createdBy: 'm3' }),
    item('stay', 'Check in, Park Hotel', { at: [0, '18:00'], dur: 45, placeId: 'parkhotel' }),
    item('food', 'Yakitori alley crawl', { at: [0, '19:30'], dur: 120, placeId: 'omoide', notes: 'Cash only at most stalls.' }),
    // Day 2 · Sun 21 Mar · Tokyo east
    item('food', 'Breakfast at Tsukiji', { at: [1, '08:00'], dur: 90, placeId: 'tsukiji', votes: ['m1', 'm2'] }),
    item('culture', 'Senso-ji and Nakamise', { at: [1, '10:30'], dur: 120, placeId: 'sensoji' }),
    item('shopping', 'Akihabara arcades', { at: [1, '13:30'], dur: 150, placeId: 'akiba', createdBy: 'm3' }),
    item('food', 'Omakase dinner', { at: [1, '19:00'], dur: 120, placeId: 'ginza', ...booked('b-omakase') }),
    // Day 3 · Mon 22 Mar · Tokyo west (Shibuya to Meiji Jingu is too tight)
    item('culture', 'teamLab Planets', { at: [2, '10:00'], dur: 120, placeId: 'teamlab', ...booked('b-teamlab') }),
    item('sights', 'Shibuya Crossing', { at: [2, '14:00'], dur: 60, placeId: 'shibuya' }),
    item('nature', 'Meiji Jingu forest walk', { at: [2, '15:05'], dur: 75, placeId: 'meiji', createdBy: 'm2' }),
    item('nightlife', 'Golden Gai bars', { at: [2, '21:00'], dur: 150, placeId: 'goldengai', createdBy: 'm4' }),
    // Day 4 · Tue 23 Mar · Ghibli, thrifting, sunset
    item('culture', 'Ghibli Museum', { at: [3, '10:00'], dur: 150, placeId: 'ghibli', ...booked('b-ghibli'), notes: 'Tickets drop on the 10th of the prior month.' }),
    item('shopping', 'Shimokitazawa thrifting', { at: [3, '13:45'], dur: 150, placeId: 'shimokita', createdBy: 'm3' }),
    item('sights', 'Shibuya Sky sunset', { at: [3, '17:30'], dur: 90, placeId: 'shibuyasky', ...booked('b-sky'), createdBy: 'm2' }),
    item('food', 'Izakaya dinner, Ebisu', { at: [3, '19:45'], dur: 120, placeId: 'ebisu' }),
    // Day 5 · Wed 24 Mar · to Hakone
    item('transit', 'Romancecar to Hakone', { at: [4, '10:00'], dur: 90, placeId: 'yumoto', ...booked('b-romance') }),
    item('culture', 'Hakone Open-Air Museum', { at: [4, '13:00'], dur: 150, placeId: 'openair' }),
    item('stay', 'Check in, Gora Ryokan', { at: [4, '16:00'], dur: 30, placeId: 'ryokan' }),
    item('food', 'Kaiseki dinner at the ryokan', { at: [4, '19:00'], dur: 120, placeId: 'ryokan', notes: 'Included. Yukata are fine at dinner.' }),
    // Day 6 · Thu 25 Mar · Hakone loop
    item('nature', 'Lake Ashi pirate ship', { at: [5, '09:30'], dur: 60, placeId: 'ashi' }),
    item('nature', 'Owakudani by ropeway', { at: [5, '11:15'], dur: 90, placeId: 'owakudani', notes: 'Black eggs. The ropeway closes in high wind.' }),
    item('nature', 'Onsen afternoon', { at: [5, '14:30'], dur: 180, placeId: 'ryokan' }),
    // Day 7 · Fri 26 Mar · to Kyoto
    item('transit', 'Hikari to Kyoto', { at: [6, '10:30'], dur: 120, placeId: 'kyotostn', ...booked('b-hikari') }),
    item('nature', 'Fushimi Inari hike', { at: [6, '14:00'], dur: 150, placeId: 'inari', notes: 'Go past the first crowd; the summit is about 2 h round trip.' }),
    item('stay', 'Check in, Machiya', { at: [6, '17:00'], dur: 30, placeId: 'machiya' }),
    item('food', 'Pontocho dinner', { at: [6, '19:00'], dur: 120, placeId: 'pontocho' }),
    // Day 8 · Sat 27 Mar · Higashiyama
    item('culture', 'Kiyomizu-dera early', { at: [7, '08:00'], dur: 90, placeId: 'kiyomizu', votes: ['m1', 'm4'] }),
    item('food', 'Nishiki Market lunch', { at: [7, '12:00'], dur: 75, placeId: 'nishiki' }),
    item('culture', 'Tea ceremony', { at: [7, '15:00'], dur: 60, placeId: 'teahouse', ...booked('b-tea') }),
    // Day 9 · Sun 28 Mar · Arashiyama and the Golden Pavilion
    item('nature', 'Arashiyama at sunrise', { at: [8, '07:30'], dur: 120, placeId: 'arashiyama' }),
    item('culture', 'Tenryu-ji garden', { at: [8, '10:00'], dur: 75, placeId: 'tenryuji' }),
    item('culture', 'Kinkaku-ji', { at: [8, '14:00'], dur: 90, placeId: 'kinkaku', votes: ['m1', 'm2', 'm3'] }),
    // Day 10 · Mon 29 Mar · Nara day trip
    item('transit', 'Train to Nara', { at: [9, '09:00'], dur: 45, placeId: 'narastn' }),
    item('culture', 'Todai-ji', { at: [9, '10:15'], dur: 90, placeId: 'todaiji' }),
    item('nature', 'Deer in Nara Park', { at: [9, '12:00'], dur: 90, placeId: 'narapark' }),
    // Day 11 · Tue 30 Mar · to Osaka
    item('nature', "Philosopher's Path walk", { at: [10, '09:00'], dur: 90, placeId: 'philo', votes: ['m2'] }),
    item('transit', 'Train to Osaka', { at: [10, '13:00'], dur: 45, placeId: 'namba' }),
    item('stay', 'Check in, Namba', { at: [10, '15:00'], dur: 30, placeId: 'namba' }),
    item('food', 'Dotonbori street food', { at: [10, '19:00'], dur: 120, placeId: 'dotonbori' }),
    // Day 12 · Wed 31 Mar · Osaka
    item('culture', 'Osaka Castle', { at: [11, '10:00'], dur: 120, placeId: 'castle' }),
    item('food', 'Kuromon Market lunch', { at: [11, '13:00'], dur: 75, placeId: 'kuromon' }),
    item('nightlife', 'Shinsekai at night', { at: [11, '19:00'], dur: 150, placeId: 'shinsekai' }),
    // Day 13 · Thu 1 Apr · Hiroshima day trip
    item('transit', 'Nozomi to Hiroshima', { at: [12, '08:00'], dur: 90, placeId: 'hiroshima', ...booked('b-hiroshima') }),
    item('culture', 'Peace Memorial Park', { at: [12, '10:30'], dur: 120, placeId: 'peace' }),
    item('culture', 'Miyajima and the floating torii', { at: [12, '13:30'], dur: 180, placeId: 'miyajima' }),
    item('food', 'Okonomiyaki dinner', { at: [12, '18:00'], dur: 75, placeId: 'okonomi' }),
    // Day 14 · Fri 2 Apr · split day: Leo and Priya at Universal, everyone at Umeda after
    item('sights', 'Universal Studios Japan', { at: [13, '09:00'], dur: 480, placeId: 'usj', ...booked('b-usj'), createdBy: 'm3' }),
    item('sights', 'Umeda Sky Building at dusk', { at: [13, '18:00'], dur: 90, placeId: 'umeda', createdBy: 'm2' }),
    // Day 15 · Sat 3 Apr · last full day
    item('shopping', 'Shinsaibashi shopping', { at: [14, '11:00'], dur: 180, placeId: 'shinsaibashi' }),
    item('food', 'Farewell dinner', { at: [14, '19:00'], dur: 150, placeId: 'dotonbori' }),
    // Day 16 · Sun 4 Apr · home (brunch runs into the 2-hour airport window)
    item('food', 'Kuromon brunch', { at: [LAST, '13:30'], dur: 75, placeId: 'kuromon' }),
    item('transit', 'NH 8 departs Kansai', { at: [LAST, '17:30'], dur: 45, placeId: 'kix', ...booked('b-nh8') }),
    item('transit', 'UA 34 departs Kansai', { at: [LAST, '19:10'], dur: 45, placeId: 'kix', ...booked('b-ua34'), createdBy: 'm3' }),
    // Unplanned
    item('food', 'Ramen Street', { placeId: 'ramenst', city: 'Tokyo', votes: ['m1', 'm2', 'm3', 'm4'], dur: 60 }),
    item('nature', 'Meguro River cherry blossoms', { placeId: 'nakameguro', city: 'Tokyo', votes: ['m2', 'm4'], dur: 90, notes: 'Peak bloom is usually late March.' }),
    item('food', 'Kobe beef day trip', { city: 'Osaka', votes: ['m1', 'm3'], dur: 300, createdBy: 'm3' }),
    item('sights', 'Kaiyukan Aquarium', { placeId: 'kaiyukan', city: 'Osaka', votes: ['m4'], dur: 150, createdBy: 'm4' }),
    item('shopping', 'Pokemon Center', { city: 'Tokyo', votes: ['m3'], dur: 60, createdBy: 'm3' }),
    item('food', 'Fushimi sake district', { city: 'Kyoto', votes: [], dur: 120 }),
    item('note', 'Buy Suica cards', { city: 'Anywhere', votes: [], dur: 15 }),
  ];
}

const byId = <T extends { id: string }>(xs: T[]) => Object.fromEntries(xs.map((x) => [x.id, x]));

/** A few legs already filled in, to show where travel times come from (D19). */
function legs(all: Item[]): Record<string, Leg> {
  const id = (title: string) => all.find((i) => i.title === title)!.id;
  const k = (a: string, b: string) => `${id(a)}>${id(b)}`;
  return {
    // Real answer from Google (Google routing), 2026-12-12.
    [k('Shibuya Crossing', 'Meiji Jingu forest walk')]: { mode: 'walk', minutes: 32, source: 'google', note: '2.3 km on foot' },
    // Google has no Japanese transit, so these stand in for the AI's answers.
    [k('UA 837 lands at Narita', 'Check in, Park Hotel')]: {
      mode: 'train', minutes: 85, source: 'ai', note: 'Narita Express to Tokyo (53 min), then a 15 min taxi to Shiodome', simulated: true,
    },
    [k('Kuromon brunch', 'NH 8 departs Kansai')]: {
      mode: 'train', minutes: 50, source: 'ai', note: 'Nankai Rapi:t from Namba (about 40 min) plus the walk', simulated: true,
    },
  };
}

export function makeMock(): TripState {
  const all = items();
  return {
    trip: { id: 't1', name: 'Japan, spring break', startDate: D[0], endDate: D[LAST], tz: JST },
    members: [
      { id: 'm1', name: 'Sam', color: '#3b6cf6' },
      { id: 'm2', name: 'Maya', color: '#d9622b' },
      { id: 'm3', name: 'Leo', color: '#1f9d6b' },
      { id: 'm4', name: 'Priya', color: '#a43fd1' },
    ],
    places: byId(places),
    bookings: byId(bookings),
    items: byId(all),
    legs: legs(all),
  };
}
