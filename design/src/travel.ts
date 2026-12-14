// Prototype stand-in for AI travel times (D19). The real app calls the model from the server with a
// Google times in the prompt and structured output; here we fake a plausible answer from distance
// so the UI can be designed. Every result is marked `simulated`.
import type { Leg, TripState } from './types';
import { dayModel, distanceKm, legKey } from './model';

const AIRPORTS = new Set(['hnd', 'nrt', 'kix']);

function guess(state: TripState, fromId: string, toId: string): Leg | null {
  const a = state.items[fromId];
  const b = state.items[toId];
  const pa = a?.placeId ? state.places[a.placeId] : undefined;
  const pb = b?.placeId ? state.places[b.placeId] : undefined;
  if (!pa || !pb || pa.lat == null || pa.lng == null || pb.lat == null || pb.lng == null) return null;
  const km = distanceKm({ lat: pa.lat, lng: pa.lng }, { lat: pb.lat, lng: pb.lng });
  const airport = AIRPORTS.has(pa.id) || AIRPORTS.has(pb.id);
  const leg = (mode: Leg['mode'], minutes: number, note: string): Leg => ({ mode, minutes: Math.round(minutes), source: 'ai', note, simulated: true });
  if (km < 1.2) return leg('walk', Math.max(4, (km * 1.3 * 60) / 4.8 + 2), `About ${Math.round((km * 1.3 * 60) / 4.8 + 2)} min on foot`);
  if (km < 25 && !airport) return leg('transit', 10 + km * 2.4, `Metro from ${pa.area ?? pa.name} to ${pb.area ?? pb.name}, including the walks to and from stations`);
  if (airport && km < 90) return leg('train', 25 + km * 0.8, `Airport express train, plus the walk to the platform`);
  if (km < 120) return leg('train', 20 + km * 0.9, 'Local or limited express train, plus transfers');
  if (km < 800) return leg('train', 35 + km * 0.32, 'Shinkansen, plus getting to and from the stations');
  return leg('flight', 120 + km * 0.08, 'Flight, including airport time');
}

/** Legs the AI would fill for these pairs. Google and hand-set legs are left alone. */
export async function askAI(state: TripState, pairs: { from: string; to: string }[]): Promise<Record<string, Leg>> {
  await new Promise((r) => setTimeout(r, 1100));
  const out: Record<string, Leg> = {};
  for (const { from, to } of pairs) {
    const existing = state.legs?.[legKey(from, to)];
    if (existing && existing.source !== 'ai') continue;
    const g = guess(state, from, to);
    if (g) out[legKey(from, to)] = g;
  }
  return out;
}

/** Every leg on a day, across everyone's itineraries. */
export function dayPairs(state: TripState, day: string): { from: string; to: string }[] {
  return dayModel(state, day).gaps.map((g) => ({ from: g.fromId, to: g.toId }));
}
