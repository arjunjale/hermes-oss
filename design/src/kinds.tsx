// Design system: one place that maps categories to label, icon and color token.
// Colors live in styles.css as --c-<kind>; components only set the class `k-<kind>`.
import {
  BedDouble, Camera, Car, Landmark, Martini, Plane, ShoppingBag, StickyNote, Ticket, TrainFront, TreePine,
  Utensils, type LucideIcon,
} from 'lucide-react';
import type { Booking, BookingType, Item, Kind } from './types';

export const KINDS: { kind: Kind; label: string; Icon: LucideIcon }[] = [
  { kind: 'sights', label: 'Sights', Icon: Camera },
  { kind: 'culture', label: 'Culture', Icon: Landmark },
  { kind: 'nature', label: 'Outdoors', Icon: TreePine },
  { kind: 'food', label: 'Food', Icon: Utensils },
  { kind: 'nightlife', label: 'Nightlife', Icon: Martini },
  { kind: 'shopping', label: 'Shopping', Icon: ShoppingBag },
  { kind: 'transit', label: 'Transit', Icon: TrainFront },
  { kind: 'stay', label: 'Stay', Icon: BedDouble },
  { kind: 'note', label: 'Note', Icon: StickyNote },
];

const BY_KIND = Object.fromEntries(KINDS.map((k) => [k.kind, k])) as Record<Kind, (typeof KINDS)[number]>;

const BOOKING_ICON: Record<BookingType, LucideIcon> = {
  flight: Plane,
  train: TrainFront,
  hotel: BedDouble,
  restaurant: Utensils,
  car: Car,
  ticket: Ticket,
};

/** sRGB equivalents of the light-theme --c-* tokens, for the PDF export. */
export const PDF_COLOR: Record<Kind, string> = {
  sights: '#2279dc',
  culture: '#7652cb',
  nature: '#249057',
  food: '#dc631e',
  nightlife: '#ce3871',
  shopping: '#008c99',
  transit: '#303339',
  stay: '#766653',
  note: '#a1a1aa',
};

export const kindLabel = (k: Kind) => BY_KIND[k]?.label ?? k;

/** Icon for an item: a booking's own icon (plane, train) wins over the category icon. */
export function iconFor(item: Item, booking?: Booking): LucideIcon {
  if (booking && (booking.type === 'flight' || booking.type === 'train' || booking.type === 'car')) return BOOKING_ICON[booking.type];
  return BY_KIND[item.kind]?.Icon ?? Camera;
}

export const bookingIcon = (t: BookingType) => BOOKING_ICON[t];
