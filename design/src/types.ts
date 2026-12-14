// State shape for the prototype. When frozen, this becomes the API contract
// (see docs/ARCHITECTURE.md, data model).

// Color = what you do; neutral = how you get there.
export type Kind = 'sights' | 'culture' | 'nature' | 'food' | 'nightlife' | 'shopping' | 'transit' | 'stay' | 'note';
export type BookingType = 'flight' | 'hotel' | 'train' | 'car' | 'ticket' | 'restaurant';

export interface Trip {
  id: string;
  name: string;
  startDate: string; // YYYY-MM-DD (local to trip)
  endDate: string;
  /** The trip's home zone: days with no hotel or setting of their own use it. */
  tz: string;
  /** A day's zone set by hand (trip admins), by date. Otherwise a day takes its hotel's zone. */
  dayZones?: Record<string, string>;
  /** Trip settings (trip admins). Every key is optional; see settings.ts for the defaults. */
  settings?: TripSettings;
}

export interface TripSettings {
  lateCheckIn?: number; // latest hotel check-in, minutes after midnight
  travelBuffer?: number; // minutes of slack on top of travel
  travelBufferPct?: number; // or this share of the travel time, whichever is larger
  [key: string]: unknown;
}

export interface Member {
  id: string;
  name: string;
  color: string;
}

export interface Place {
  id: string;
  name: string;
  lat?: number; // missing until geocoded (typed-in places)
  lng?: number;
  city: string;
  area?: string;
  address?: string;
  gid?: string; // Google place id, when it came from a suggestion
  hours?: [number, number][][]; // opening hours by weekday (see hours.ts)
  tz?: string; // the place's IANA time zone, when Google gave it
}

export interface Booking {
  id: string;
  type: BookingType;
  title: string;
  provider: string;
  confirmation: string;
  startDate: string; // YYYY-MM-DD
  startTime?: string; // HH:MM local
  startTz: string;
  endDate: string;
  endTime?: string;
  endTz: string;
  city?: string;
  placeId?: string;
  costCents?: number;
  currency?: string;
  cancelBy?: string;
  travelers: string[]; // member ids on this booking; only they see the confirmation code
  details?: Record<string, string>;
  /** Flights and trains with connections: every leg in order, local times with their own zones. */
  segments?: Segment[];
}

export interface Segment {
  number: string;
  from: string;
  to: string;
  depDate: string;
  depTime: string; // HH:MM local, '' if unknown
  fromTz: string;
  arrDate: string;
  arrTime: string;
  toTz: string;
}

export interface Attachment {
  id: string; // blob key in IndexedDB (prototype) / object key on the server (real app)
  name: string;
  mime: string;
  size: number;
  width?: number; // images only
  height?: number;
  addedBy: string;
  addedAt: string; // ISO
}

export interface Item {
  id: string;
  kind: Kind;
  title: string;
  notes?: string;
  day: string | null; // null = Unplanned
  startMin: number | null; // minutes from local midnight
  durationMin: number;
  orderKey: string; // shelf order
  placeId?: string;
  bookingId?: string;
  locked: boolean;
  status: 'idea' | 'planned' | 'booked';
  city?: string;
  votes: string[]; // member ids
  createdBy: string;
  link?: string;
  costCents?: number; // minor units; JPY has none, so yen are stored as-is
  currency?: string;
  attachments?: Attachment[];
  /** For a flight or train: which card this is (a long journey has a departs and a lands card). */
  role?: 'departs' | 'lands' | 'ride';
  padBefore?: number; // minutes; undefined = default for the category / booking type
  padAfter?: number;
}

export type LegMode = 'walk' | 'transit' | 'train' | 'drive' | 'taxi' | 'flight';

/** How to get from one plan to the next. No leg = straight-line estimate. */
export interface Leg {
  mode: LegMode;
  minutes: number;
  source: 'google' | 'ai' | 'manual';
  note?: string;
  simulated?: boolean; // prototype only: produced by the fake AI answer
}

export interface TripState {
  trip: Trip;
  members: Member[];
  places: Record<string, Place>;
  bookings: Record<string, Booking>;
  items: Record<string, Item>;
  /** Keyed `${fromItemId}>${toItemId}`. */
  legs?: Record<string, Leg>;
  /** Public rows each person keeps on a plan, keyed `${itemId}~${memberId}`. Everyone sees them; only that person edits. */
  facts?: Record<string, Fact>;
}

export interface Fact {
  item: string;
  member: string;
  rows: Record<string, string>;
}
