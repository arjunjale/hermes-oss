import { useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { motion } from 'framer-motion';
import { ArrowLeft, Lock, MapPin, PenLine, Plus, Search, Sparkles, X } from 'lucide-react';
import type { Attachment, Booking, BookingType, Item, Kind, Place, TripState, Fact } from '../types';
import { useMe, useSync } from '../store';
import { api } from '../sync';
import { tripSettings } from '../settings';
import { DAY_END, DAY_START, SNAP, fmtDay, fmtDur, fmtTime, hhmm } from '../time';
import { KINDS, iconFor } from '../kinds';
import { cityFor, hotels } from '../model';
import { hoursLabel, openFor } from '../hours';
import { DayPicker, Dropdown } from './Dropdown';
import { PUBLIC_LABELS, SecretRows } from './Secrets';
import { JourneyFields } from './Journey';
import { endMs, newSeg, placeJourney, shortName, withJourney, type End, type Picked, type Seg } from '../journey';
import { zonedToMs } from '../zones';
import { toStored } from '../money';
import { currencyOptions } from './CurrencySelect';
import { deleteFile } from '../files';
import { Attachments } from './Attachments';
import { PeoplePicker } from './People';
import { Notes } from './Notes';
import { onBoard, zoneAt, zoneOf } from '../dayzones';

export interface ComposeSeed {
  day: string | null;
  startMin?: number;
  durationMin?: number;
}

interface Props {
  seed: ComposeSeed;
  state: TripState;
  days: string[];
  onClose: () => void;
  onCreate: (item: Item, place?: Place, booking?: Booking, fact?: Fact, more?: Item[]) => void;
}

const DURATIONS = [15, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480];
const BOOKING_TYPE: Partial<Record<Kind, BookingType>> = { food: 'restaurant', transit: 'flight', stay: 'hotel' };
const BOOKING_TYPES: { id: BookingType; label: string }[] = [
  { id: 'flight', label: 'Flight' },
  { id: 'train', label: 'Train' },
  { id: 'hotel', label: 'Hotel' },
  { id: 'restaurant', label: 'Restaurant' },
  { id: 'ticket', label: 'Ticket' },
  { id: 'car', label: 'Car' },
];
type Extra = 'booking' | 'details' | 'cost' | 'link' | 'notes' | 'files';
const EXTRAS: { id: Extra; label: string }[] = [
  { id: 'booking', label: 'Booking' },
  { id: 'details', label: 'Details' },
  { id: 'cost', label: 'Cost' },
  { id: 'link', label: 'Link' },
  { id: 'notes', label: 'Notes' },
  { id: 'files', label: 'Files' },
];
const uid = (p: string) => `${p}${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`;

/** Animates its height to fit its content, so the panel grows and shrinks smoothly. */
function AutoHeight({ children, className }: { children: ReactNode; className?: string }) {
  const inner = useRef<HTMLDivElement>(null);
  const [h, setH] = useState<number | 'auto'>('auto');
  useLayoutEffect(() => {
    const el = inner.current!;
    const ro = new ResizeObserver(() => setH(el.offsetHeight));
    ro.observe(el);
    return () => ro.disconnect();
  }, []);
  return (
    <motion.div className={className} initial={false} animate={{ height: h }} transition={{ type: 'spring', stiffness: 420, damping: 40 }}>
      <div ref={inner}>{children}</div>
    </motion.div>
  );
}

/**
 * Quick add: search first (a place from Google, or just a name), then the details in the same panel. Nothing reaches the trip until you confirm, so stray clicks
 * on the board never leave junk behind. A plan goes on the schedule only when it has
 * both a date and a time; otherwise it lands in Unplanned. Booking details are always available.
 */

interface Suggestion {
  id: string;
  name: string;
  detail: string;
  kind: Kind;
  dist?: number; // metres from the origin hotel
  match?: [number, number][]; // matched parts of the name, in code points
}

/** "350 m", "1.2 km", "14 km". */
const fmtDist = (m: number) => (m < 950 ? `${Math.round(m / 10) * 10} m` : m < 9950 ? `${(m / 1000).toFixed(1)} km` : `${Math.round(m / 1000)} km`);

/** The name with the parts that matched what was typed in bold. */
function Highlight({ text, match }: { text: string; match?: [number, number][] }) {
  if (!match?.length) return <>{text}</>;
  const cps = Array.from(text);
  const out: ReactNode[] = [];
  let at = 0;
  [...match].sort((a, b) => a[0] - b[0]).forEach(([s, e], i) => {
    if (s < at) return;
    if (s > at) out.push(cps.slice(at, s).join(''));
    out.push(<b key={i}>{cps.slice(s, e).join('')}</b>);
    at = e;
  });
  if (at < cps.length) out.push(cps.slice(at).join(''));
  return <>{out}</>;
}

export function Composer({ seed, state, days, onClose, onCreate }: Props) {
  const [title, setTitle] = useState('');
  const { session: sync } = useSync();
  const suggestOn = sync.mode === 'server' && sync.can.edit;
  const [suggestions, setSuggestions] = useState<Suggestion[]>([]);
  const [active, setActive] = useState(0);
  const [picked, setPicked] = useState<Picked | null>(null);
  const [looking, setLooking] = useState(false);
  const sessionToken = useRef(crypto.randomUUID());
  const [stage, setStage] = useState<'search' | 'reading' | 'details'>('search');
  const [pasted, setPasted] = useState<string | null>(null); // the full pasted text, line breaks kept
  const [kind, setKind] = useState<Kind>('sights');
  const { me } = useMe();
  const [day, setDay] = useState(seed.day ?? '');
  const [startMin, setStartMin] = useState<number | null>(seed.startMin ?? null);
  const [durationMin, setDurationMin] = useState(seed.durationMin ?? 60);
  const [location, setLocation] = useState('');
  const [city, setCity] = useState(seed.day ? cityFor(state, seed.day) : '');
  const [link, setLink] = useState('');
  const [cost, setCost] = useState('');
  // New costs default to the trip's currency (trip settings).
  const [currency, setCurrency] = useState(() => String(tripSettings(state).currency ?? 'USD'));
  const [bookingType, setBookingType] = useState<BookingType | null>(null); // null = follow the category
  const [travelers, setTravelers] = useState<string[]>([me]);
  const [provider, setProvider] = useState('');
  const [confirmation, setConfirmation] = useState('');
  const [lockTime, setLockTime] = useState(true);
  const [notes, setNotes] = useState('');
  const [attachments, setAttachments] = useState<Attachment[]>([]);
  const saved = useRef(false);

  const places = Object.values(state.places);
  const cities = useMemo(() => [...new Set(places.map((p) => p.city).filter(Boolean))].sort(), [places]);
  const times: number[] = [];
  for (let m = DAY_START; m <= DAY_END - SNAP; m += SNAP) times.push(m);
  const scheduled = !!day && startMin != null;
  const maxDur = DAY_END - (startMin ?? DAY_START);
  const [secrets, setSecrets] = useState<Record<string, string>>({});
  const [publicRows, setPublicRows] = useState<Record<string, string>>({});
  const hasBooking = !!(provider.trim() || confirmation.trim() || Object.keys(secrets).length);
  const bType = bookingType ?? BOOKING_TYPE[kind] ?? 'ticket';
  const canSave = title.trim().length > 0;
  // Flights and trains: each end has its own place, local time and time zone.
  // Every leg of the journey (connections included); the whole thing starts at the first and ends at the last.
  const [segs, setSegs] = useState<Seg[]>(() => [newSeg(state.trip.tz)]);
  const from = segs[0].from;
  const to = segs[segs.length - 1].to;
  const journey = kind === 'transit' && bType !== 'car';
  const hasJourney = journey && segs.some((g) => endMs(g.from) != null || endMs(g.to) != null);

  // Where distances are measured from: the hotel for the chosen day, else today's (during the trip), else the first.
  const origin = useMemo(() => {
    const hs = hotels(state)
      .filter((h) => h.placeId && state.places[h.placeId]?.lat != null && state.places[h.placeId]?.lng != null)
      .sort((a, b) => a.startDate.localeCompare(b.startDate));
    const today = new Date().toLocaleDateString('en-CA');
    const d = day || (days.includes(today) ? today : '');
    const h = (d && hs.find((x) => x.startDate <= d && d < x.endDate)) || hs[0];
    if (!h) return null;
    const p = state.places[h.placeId!];
    return { lat: p.lat!, lng: p.lng!, name: p.name || h.title };
  }, [state.bookings, state.places, day, days]);

  // Suggestions as you type: debounced, the latest request wins, near the day's hotel if known.
  useEffect(() => {
    if (!suggestOn || stage !== 'search' || title.trim().length < 2 || title.trim().length > 80 || pasted != null) {
      setSuggestions([]);
      return;
    }
    const ctl = new AbortController();
    const t = window.setTimeout(async () => {
      const q = new URLSearchParams({ q: title.trim(), s: sessionToken.current });
      if (origin) q.set('near', `${origin.lat},${origin.lng}`);
      try {
        const r = await fetch(`/api/t/${sync.slug}/places/suggest?${q}`, { signal: ctl.signal, credentials: 'same-origin' });
        const body = await r.json();
        setSuggestions(body.suggestions ?? []);
      } catch {
        /* aborted or offline: no suggestions */
      }
    }, 160);
    return () => {
      ctl.abort();
      window.clearTimeout(t);
    };
  }, [title, suggestOn, stage, origin, pasted]);

  const pick = async (sg: Suggestion) => {
    setStage('details');
    setTitle(sg.name);
    setKind(sg.kind);
    setLooking(true);
    try {
      const q = new URLSearchParams({ id: sg.id, s: sessionToken.current });
      const r = await fetch(`/api/t/${sync.slug}/places/detail?${q}`, { credentials: 'same-origin' });
      if (!r.ok) throw new Error();
      const d = (await r.json()) as Picked;
      setPicked(d);
      setTitle(d.name || sg.name);
      setKind(d.kind);
      if (seed.durationMin == null) setDurationMin(d.durationMin);
      setLocation(d.name || sg.name);
      if (d.city) setCity(d.city);
      if (d.link && !link) setLink(d.link);
      sessionToken.current = crypto.randomUUID(); // the next search is a new Google session
    } catch {
      setTitle(sg.name);
      setLocation(sg.name);
      setKind(sg.kind);
    } finally {
      setLooking(false);
    }
  };
  // Paste anything (owner only): the AI on the server reads it into a draft that fills this form.
  const [readError, setReadError] = useState<string | null>(null);
  const [filledFrom, setFilledFrom] = useState(false);
  const toMin = (t?: string) => {
    if (!t) return null;
    const [h, m] = t.split(':').map(Number);
    return h * 60 + m;
  };
  const readText = async (text: string) => {
    setStage('reading');
    setReadError(null);
    try {
      const d = await api(`/api/t/${sync.slug}/parse-booking`, { method: 'POST', body: JSON.stringify({ text }) });
      const tz = state.trip.tz;
      const isJourney = d.type === 'flight' || d.type === 'train' || (d.kind === 'transit' && (d.from || d.to));
      setTitle(d.title || text.replace(/\s+/g, ' ').trim().slice(0, 80));
      setKind(isJourney ? 'transit' : d.kind || 'sights');
      if (d.isBooking || isJourney) {
        setBookingType(d.type);
        if (d.details) setSecrets(d.details);
        if (d.provider) setProvider(d.provider);
        if (d.confirmation) setConfirmation(d.confirmation);
        if (d.travelers?.length) setTravelers(d.travelers);
      }
      if (isJourney) {
        // One block per leg the AI found; a direct trip is one leg.
        type RawSeg = { number?: string; from?: string; to?: string; startDate?: string; startTime?: string; startTz?: string; endDate?: string; endTime?: string; endTz?: string };
        const raw: RawSeg[] = d.segments?.length
          ? d.segments
          : [{ from: d.from, to: d.to || d.place, startDate: d.startDate, startTime: d.startTime, startTz: d.startTz, endDate: d.endDate, endTime: d.endTime, endTz: d.endTz }];
        setSegs(
          raw.map((g) => ({
            ...newSeg(tz),
            number: g.number || '',
            from: { name: g.from || '', tz: g.startTz || tz, place: null, date: g.startDate || '', min: toMin(g.startTime) },
            to: { name: g.to || '', tz: g.endTz || g.startTz || tz, place: null, date: g.endDate || g.startDate || '', min: toMin(g.endTime) },
          })),
        );
      } else {
        // Times are local to where it happens; the board shows each day in its own zone.
        const st = toMin(d.startTime);
        const ms = d.startDate && st != null ? zonedToMs(d.startDate, st, d.startTz || zoneOf(state, d.startDate)) : null;
        const at = ms != null ? onBoard(ms, state, days) : null;
        if (at) {
          setDay(at.day);
          setStartMin(Math.round(at.min / SNAP) * SNAP);
        } else if (d.startDate && days.includes(d.startDate)) {
          setDay(d.startDate);
          if (st != null) setStartMin(Math.round(st / SNAP) * SNAP);
        }
        const et = toMin(d.endTime);
        if (d.durationMin) setDurationMin(Math.max(SNAP, Math.round(d.durationMin / SNAP) * SNAP));
        else if (st != null && et != null && (!d.endDate || d.endDate === d.startDate) && et - st >= 15) setDurationMin(Math.round((et - st) / SNAP) * SNAP);
        if (d.place) setLocation(d.place);
      }
      if (d.city) setCity(d.city);
      if (d.link) setLink(d.link);
      if (d.cost != null && d.currency) {
        setCost(String(d.cost));
        setCurrency(d.currency);
      }
      if (d.notes) setNotes(d.notes);
      setFilledFrom(true);
      setPasted(null);
      setStage('details');
    } catch (e) {
      setReadError((e as Error).message);
      setStage('search');
    }
  };
  // The form shows only what, when and where; the rest opens on request, or by itself once it has something in it.
  const [open, setOpen] = useState<Set<Extra>>(new Set());
  const filled: Record<Extra, boolean> = {
    booking: hasBooking, details: Object.keys(publicRows).length > 0, cost: cost !== '', link: link !== '', notes: notes !== '', files: attachments.length > 0,
  };
  const shown = (x: Extra) => open.has(x) || filled[x];
  const canPaste = sync.mode === 'server' && !!sync.can.readBookings;
  const openNow = picked && scheduled ? openFor(picked.hours, day, startMin!, Math.min(durationMin, maxDur)) : null;

  // Where a flight or train lands on the board, in trip time: the whole ride if it's short (up to
  // 4 hours) and on one trip day, else its landing (into the trip) or its departure (on the way home).
  // Placed as if already saved: its own landing sets the zone of the day it lands on.
  const planned = hasJourney ? withJourney(state, 'draft', bType, segs) : state;
  const slot = hasJourney ? placeJourney(segs, planned, days) : null;
  const goesOnSchedule = hasJourney ? slot != null : scheduled;
  const addLabel = !goesOnSchedule
    ? 'Add to Unplanned'
    : hasJourney
      ? `Add to ${fmtDay(slot!.day).weekday} ${fmtDay(slot!.day).date}, ${fmtTime(slot!.start)}`
      : 'Add to schedule';

  const cancel = () => {
    if (!saved.current) attachments.forEach((a) => deleteFile(a.id).catch(() => {}));
    onClose();
  };

  const save = () => {
    if (!canSave) return;
    saved.current = true;
    const loc = location.trim();
    // A picked place: reuse the same Google place if the trip has it, else save it with its details.
    const usePicked = picked && loc.toLowerCase() === picked.name.toLowerCase();
    const existing = usePicked
      ? places.find((p) => p.gid === picked!.gid) ?? places.find((p) => p.name.toLowerCase() === loc.toLowerCase())
      : loc
        ? places.find((p) => p.name.toLowerCase() === loc.toLowerCase())
        : undefined;
    const place: Place | undefined = !loc || existing
      ? undefined
      : usePicked
        ? {
            id: uid('p'), name: picked!.name, city: picked!.city || city.trim() || 'Anywhere', area: picked!.area || undefined,
            lat: picked!.lat, lng: picked!.lng, address: picked!.address, gid: picked!.gid, hours: picked!.hours, tz: picked!.tz,
          }
        : { id: uid('p'), name: loc, city: city.trim() || 'Anywhere' };
    const amount = parseFloat(cost);
    let dur = Math.min(durationMin, scheduled ? maxDur : durationMin);
    let itemDay: string | null = scheduled ? day : null;
    let itemStart: number | null = scheduled ? startMin : null;
    let itemTitle = title.trim();
    let itemPlace = existing?.id ?? place?.id;
    let newPlace = place;
    if (hasJourney) {
      const endPlace = (e: End): Place | undefined => {
        if (!e.name.trim()) return undefined;
        const known = (e.place && places.find((x) => x.gid === e.place!.gid)) || places.find((x) => x.name.toLowerCase() === e.name.trim().toLowerCase());
        if (known) return known;
        return e.place
          ? { id: uid('p'), name: e.place.name, city: e.place.city || 'Anywhere', area: e.place.area || undefined, lat: e.place.lat, lng: e.place.lng, address: e.place.address, gid: e.place.gid, tz: e.place.tz || e.tz }
          : { id: uid('p'), name: e.name.trim(), city: 'Anywhere' };
      };
      const a = shortName(from.name.trim());
      const b = shortName(to.name.trim());
      let at: Place | undefined;
      if (slot) {
        [itemDay, itemStart, dur] = [slot.day, slot.start, slot.dur];
        if (slot.how === 'ride') itemTitle = a && b ? `${itemTitle} · ${a} to ${b}` : itemTitle;
        if (slot.how === 'lands') itemTitle = b ? `${itemTitle} lands at ${b}` : itemTitle;
        if (slot.how === 'departs') itemTitle = a ? `${itemTitle} departs ${a}` : itemTitle;
        at = endPlace(slot.how === 'departs' ? from : to);
      } else {
        at = endPlace(to);
      }
      itemPlace = at?.id;
      newPlace = at && !places.some((x) => x.id === at!.id) ? at : undefined;
    }
    const journeyNote = hasJourney && from.name && to.name ? `${from.name.trim()} to ${to.name.trim()}` : '';
    const booking: Booking | undefined = hasJourney
      ? {
          id: uid('b'),
          type: bType,
          title: journeyNote ? `${title.trim()} · ${shortName(from.name.trim())} to ${shortName(to.name.trim())}` : title.trim(),
          provider: provider.trim(),
          confirmation: confirmation.trim(),
          startDate: from.date,
          startTime: from.min != null ? hhmm(from.min) : undefined,
          startTz: from.tz,
          endDate: to.date || from.date,
          endTime: to.min != null ? hhmm(to.min) : undefined,
          endTz: to.tz,
          ...(segs.length > 1 || segs[0].number.trim()
            ? {
                segments: segs.map((g) => ({
                  number: g.number.trim(),
                  from: g.from.name.trim(),
                  to: g.to.name.trim(),
                  depDate: g.from.date,
                  depTime: g.from.min != null ? hhmm(g.from.min) : '',
                  fromTz: g.from.tz,
                  arrDate: g.to.date,
                  arrTime: g.to.min != null ? hhmm(g.to.min) : '',
                  toTz: g.to.tz,
                })),
              }
            : {}),
          placeId: itemPlace,
          travelers,
          ...(Object.keys(secrets).length ? { details: secrets } : {}),
          ...(Number.isFinite(amount) ? { costCents: toStored(amount, currency), currency } : {}),
        }
      : hasBooking
      ? {
          id: uid('b'),
          type: bType,
          title: title.trim(),
          provider: provider.trim(),
          confirmation: confirmation.trim(),
          startDate: scheduled ? day : '',
          startTime: scheduled ? hhmm(startMin!) : undefined,
          startTz: picked?.tz || zoneAt(state, scheduled ? day : null, startMin),
          endDate: scheduled ? day : '',
          endTime: scheduled ? hhmm(startMin! + dur) : undefined,
          endTz: picked?.tz || zoneAt(state, scheduled ? day : null, startMin),
          placeId: itemPlace,
          travelers,
          ...(Object.keys(secrets).length ? { details: secrets } : {}),
          ...(Number.isFinite(amount) ? { costCents: toStored(amount, currency), currency } : {}),
        }
      : undefined;
    const id = uid('n');
    const main: Item = {
        id,
        kind,
        title: itemTitle,
        notes: notes.trim() || undefined,
        day: itemDay,
        startMin: itemStart,
        durationMin: dur,
        orderKey: Date.now().toString(36),
        placeId: itemPlace,
        bookingId: booking?.id,
        locked: !!booking && itemDay != null && itemStart != null && lockTime,
        status: booking ? 'booked' : itemDay != null && itemStart != null ? 'planned' : 'idea',
        city: city.trim() || existing?.city || 'Anywhere',
        votes: [me],
        createdBy: me,
        link: link.trim() || undefined,
        ...(Number.isFinite(amount) ? { costCents: toStored(amount, currency), currency } : {}),
        attachments: attachments.length ? attachments : undefined,
        ...(hasJourney && slot ? { role: slot.how } : {}),
    };
    // The journey's legs and layovers are drawn from the booking itself (dayzones.ts), so one card is enough.
    const more: Item[] = [];
    onCreate(main, newPlace, booking, Object.keys(publicRows).length ? { item: id, member: me, rows: publicRows } : undefined, more);
  };

  // Search rows: what you typed (a plan by that name), places from Google, and (for the owner) "fill in with AI".
  // Pasted text (long, or several lines) goes straight to the AI row; it's first whenever Google has nothing.
  type Row = { key: string; type: 'custom' | 'place' | 'ai'; sg?: Suggestion };
  const q = title.trim();
  const looksPasted = pasted != null || q.length > 80;
  const aiRow: Row[] = canPaste && q.length >= 3 ? [{ key: 'ai', type: 'ai' }] : [];
  const placeRows: Row[] = looksPasted ? [] : suggestions.map((sg) => ({ key: sg.id, type: 'place' as const, sg }));
  const rows: Row[] = !q
    ? []
    : looksPasted
      ? aiRow
      : placeRows.length
        ? [{ key: 'custom', type: 'custom' }, ...placeRows, ...aiRow]
        : [...aiRow, { key: 'custom', type: 'custom' }];
  const act = Math.min(active, Math.max(rows.length - 1, 0));
  const choose = (r: Row) => {
    if (r.type === 'custom') setStage('details');
    else if (r.type === 'ai') readText(pasted ?? q);
    else pick(r.sg!);
  };
  const seedLabel = scheduled ? `${fmtDay(day).weekday} ${fmtDay(day).date} · ${fmtTime(startMin!)}` : day ? `${fmtDay(day).weekday} ${fmtDay(day).date}` : null;

  return (
    <motion.div
      className="modal-scrim quick"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      transition={{ duration: 0.15 }}
      onMouseDown={(e) => e.target === e.currentTarget && cancel()}
    >
      <motion.div
        className={`composer quick-panel k-${kind}`}
        role="dialog"
        aria-modal
        aria-label="Add event"
        initial={{ opacity: 0, y: -14, scale: 0.97 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: -8, scale: 0.98, transition: { duration: 0.12 } }}
        transition={{ type: 'spring', stiffness: 520, damping: 36 }}
        onKeyDown={(e) => {
          if (e.key === 'Escape') {
            e.stopPropagation();
            cancel();
          }
          if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) {
            e.preventDefault();
            save();
          }
        }}
      >
        <AutoHeight className="qa-scroll">
          <header className="qa-head">
            {stage === 'search' ? (
              <span className="qa-icon" aria-hidden>
                <Search size="1.05rem" />
              </span>
            ) : (
              <button className="qa-icon back" onClick={() => setStage('search')} aria-label="Back to search">
                <ArrowLeft size="1.05rem" />
              </button>
            )}
            {stage === 'reading' ? (
              <span className="qa-input qa-label">
                <Sparkles size="1rem" className="spin" /> Reading it...
              </span>
            ) : (
              <input
                className="qa-input"
                autoFocus
                value={title}
                onChange={(e) => {
                  setTitle(e.target.value);
                  setPasted(null);
                  setReadError(null);
                  setActive(0);
                }}
                onPaste={(e) => {
                  // Keep the whole paste (line breaks and all) for the AI; the box shows it on one line.
                  const text = e.clipboardData.getData('text');
                  if (stage !== 'search' || !canPaste || (!text.includes('\n') && text.length <= 80)) return;
                  e.preventDefault();
                  setPasted(text);
                  setTitle(text.replace(/\s+/g, ' ').trim());
                  setActive(0);
                }}
                onKeyDown={(e) => {
                  if (stage !== 'search' || !rows.length) return;
                  if (e.key === 'ArrowDown') {
                    e.preventDefault();
                    setActive((act + 1) % rows.length);
                  } else if (e.key === 'ArrowUp') {
                    e.preventDefault();
                    setActive((act - 1 + rows.length) % rows.length);
                  } else if (e.key === 'Enter' && !e.metaKey && !e.ctrlKey) {
                    e.preventDefault();
                    choose(rows[act]);
                  }
                }}
                placeholder={stage === 'details' ? 'Name the plan' : suggestOn ? 'Search a place, or name the plan' : "What's the plan?"}
                aria-label="Title"
                aria-autocomplete={stage === 'search' ? 'list' : undefined}
                aria-expanded={stage === 'search' && rows.length > 0}
                role={stage === 'search' ? 'combobox' : undefined}
              />
            )}
            {stage === 'search' && seedLabel && <span className="qa-seed">{seedLabel}</span>}
            <button className="qa-close" onClick={cancel} aria-label="Close">
              <X size="1rem" />
            </button>
          </header>

          {stage === 'search' && (
            <>
              {rows.length > 0 && (
                <ul className="qa-results" role="listbox" aria-label="Suggestions">
                  {rows.map((r, i) => {
                    const SIcon = r.sg ? iconFor({ kind: r.sg.kind } as Item) : r.type === 'ai' ? Sparkles : PenLine;
                    return (
                      <li key={r.key} role="option" aria-selected={i === act}>
                        <button
                          className={i === act ? 'on' : ''}
                          onMouseMove={() => i !== act && setActive(i)}
                          onMouseDown={(e) => e.preventDefault()}
                          onClick={() => choose(r)}
                        >
                          <span className={`chip sm${r.sg ? ` k-${r.sg.kind}` : r.type === 'ai' ? ' ai' : ' plain'}`}>
                            <SIcon size="0.85rem" strokeWidth={2.2} />
                          </span>
                          <span className="qa-text">
                            <strong>{r.sg ? <Highlight text={r.sg.name} match={r.sg.match} /> : r.type === 'ai' ? 'Fill in with AI' : q}</strong>
                            <small>
                              {r.sg ? r.sg.detail : r.type === 'ai' ? (looksPasted ? `Reads what you pasted into a plan: "${q.slice(0, 60)}${q.length > 60 ? '...' : ''}"` : 'Reads this into a plan: flight, booking, place or note') : 'New event with this name'}
                            </small>
                          </span>
                          {r.sg?.dist != null && <span className="qa-dist">{fmtDist(r.sg.dist)}</span>}
                          {i === act && <kbd>Enter</kbd>}
                        </button>
                      </li>
                    );
                  })}
                </ul>
              )}
              <footer className="qa-foot">
                <span className={readError ? 'qa-error' : undefined}>{readError ? `Couldn't read that: ${readError}` : suggestions.length > 0 && q && !looksPasted ? (suggestions.some((x) => x.dist != null) && origin ? `Places from Google · distances from ${origin.name}` : 'Places from Google') : ''}</span>
                {q ? (
                  <span>
                    <kbd>Enter</kbd> add details <kbd>Cmd</kbd>
                    <kbd>Enter</kbd> {goesOnSchedule ? 'add to schedule' : 'add to Unplanned'}
                  </span>
                ) : (
                  <span>
                    {canPaste ? 'Type a place or a name, or paste anything' : ''} <kbd>Esc</kbd> close
                  </span>
                )}
              </footer>
            </>
          )}

          {stage === 'details' && (
            <>
              <div className="qa-body">
                {(looking || picked) && (
                  <p className="qa-place">
                    <MapPin size="1.05rem" />
                    <span>{looking ? 'Filling in the details...' : picked!.address}</span>
                  </p>
                )}
              {filledFrom && <p className="filled-note">Filled in by AI from what you pasted. Check it, then save.</p>}
              <div className="kind-picker" role="radiogroup" aria-label="Category">
                {KINDS.map(({ kind: k, label, Icon: KIcon }) => (
                  <button
                    key={k}
                    role="radio"
                    aria-checked={kind === k}
                    aria-label={label}
                    title={label}
                    className={`kind-opt k-${k}${kind === k ? ' on' : ''}`}
                    onClick={() => setKind(k)}
                  >
                    <KIcon size="0.85rem" strokeWidth={2.2} />
                    {kind === k && <span>{label}</span>}
                  </button>
                ))}
              </div>

              {journey ? (
                <>
                  <JourneyFields segs={segs} setSegs={setSegs} train={bType === 'train'} state={state} />
                  {hasJourney && !slot && (endMs(to) != null || endMs(from) != null) && (
                    <p className="hint-row journey-hint">Neither end is during the trip ({fmtDay(state.trip.startDate).date} to {fmtDay(state.trip.endDate).date}), so it goes to Unplanned.</p>
                  )}
                </>
              ) : (
              <div className="simple-rows">
                <div className="srow when">
                  <DayPicker value={day} onChange={setDay} state={state} />
                  <Dropdown label="Time" value={startMin ?? -1} onChange={(v) => setStartMin(v < 0 ? null : v)} options={[{ value: -1, label: 'Any time' }, ...times.map((m) => ({ value: m, label: fmtTime(m) }))]} />
                  <Dropdown label="Length" value={durationMin} onChange={setDurationMin} options={[...new Set([...DURATIONS.filter((d) => !scheduled || d <= maxDur), durationMin])].sort((x, y) => x - y).map((d) => ({ value: d, label: fmtDur(d) }))} />
                </div>
                {openNow === false && <p className="hint-row warn">{picked!.name} is closed then. {hoursLabel(picked!.hours, day)}.</p>}
                {!scheduled && (day || startMin != null) && <p className="hint-row">Pick a day and a time to put it on the schedule.</p>}
                <div className="srow where">
                  <input list="hermes-places" value={location} onChange={(e) => setLocation(e.target.value)} placeholder="Place or address" aria-label="Where" />
                  <input list="hermes-cities" value={city} onChange={(e) => setCity(e.target.value)} placeholder="City" aria-label="City" />
                  <datalist id="hermes-places">
                    {places.map((p) => (
                      <option key={p.id} value={p.name} />
                    ))}
                  </datalist>
                  <datalist id="hermes-cities">
                    {cities.map((c) => (
                      <option key={c} value={c} />
                    ))}
                  </datalist>
                </div>
              </div>
              )}

              {shown('booking') && (
                <section className="extra">
                  <div className="srow">
                    <Dropdown label="Booking type" value={bType} onChange={(v) => setBookingType(v as BookingType)} options={BOOKING_TYPES.map((t) => ({ value: t.id, label: t.label }))} />
                    <input value={provider} onChange={(e) => setProvider(e.target.value)} placeholder="Airline, hotel, venue" aria-label="Provider" />
                    <input className="mono" value={confirmation} onChange={(e) => setConfirmation(e.target.value.toUpperCase())} placeholder="Confirmation" aria-label="Confirmation" />
                  </div>
                  <PeoplePicker members={state.members} value={travelers} onChange={setTravelers} />
                  <SecretRows value={secrets} onChange={setSecrets} />
                  <p className="hint-row with-icon">
                    <Lock size="0.7rem" /> Only the people on it see the confirmation code and private details.
                  </p>
                  {scheduled && (
                    <label className="check">
                      <input type="checkbox" checked={lockTime} onChange={(e) => setLockTime(e.target.checked)} />
                      Lock the time so it can't be dragged
                    </label>
                  )}
                </section>
              )}
              {shown('details') && (
                <section className="extra">
                  <p className="hint-row">Details everyone on the trip sees: a meeting point, your gate, your seat.</p>
                  <SecretRows startWithRow value={publicRows} onChange={setPublicRows} addLabel="Add a detail" labels={PUBLIC_LABELS} listId="hermes-public-labels" mono={false} />
                </section>
              )}
              {shown('cost') && (
                <div className="srow extra">
                  <input inputMode="decimal" value={cost} onChange={(e) => setCost(e.target.value.replace(/[^\d.]/g, ''))} placeholder="Cost" aria-label="Cost" autoFocus={!cost} />
                  <Dropdown label="Currency" search minWidth={16} value={currency} onChange={setCurrency} options={currencyOptions} />
                </div>
              )}
              {shown('link') && (
                <input className="extra" type="url" value={link} onChange={(e) => setLink(e.target.value)} placeholder="https://" aria-label="Link" autoFocus={!link} />
              )}
              {shown('notes') && (
                <div className="notes md-notes extra">
                  <Notes value={notes} onChange={setNotes} autoFocus={!notes} placeholder="Notes, tips, who's in... (Markdown works)" />
                </div>
              )}
              {shown('files') && (
                <Attachments
                  attachments={attachments}
                  by={me}
                  onAdd={(a) => setAttachments((xs) => [...xs, ...a])}
                  onRemove={(id) => {
                    setAttachments((xs) => xs.filter((x) => x.id !== id));
                    deleteFile(id).catch(() => {});
                  }}
                />
              )}

              {EXTRAS.some((x) => !shown(x.id)) && (
                <div className="add-more">
                  {EXTRAS.filter((x) => !shown(x.id)).map((x) => (
                    <button key={x.id} onClick={() => setOpen((o) => new Set(o).add(x.id))}>
                      <Plus size="0.75rem" /> {x.label}
                    </button>
                  ))}
                </div>
              )}
              </div>
              <footer className="comp-foot">
                <button className="btn" onClick={cancel}>
                  Cancel
                </button>
                <button className="btn primary" onClick={save} disabled={!canSave}>
                  {addLabel}
                </button>
              </footer>
            </>
          )}
        </AutoHeight>
      </motion.div>
    </motion.div>
  );
}
