// Client-side store and sync with the Hermes server.
//
// The UI dispatches the same actions as the prototype. Each action is applied locally
// (optimistic), diffed into per-entity field patches, and sent to the server as ops.
// The server applies them, appends them to its log and streams every change to every
// open client over Server-Sent Events, which resume from the last event id after a
// reconnect. Undo works on this client's own changes only (it re-applies the "before"
// of the entities it touched), so it never reverts someone else's edit wholesale.
//
// With no server (vite dev without a backend, or ?demo) the same store runs locally
// on the mock trip and saves to localStorage.
import type { Attachment, Booking, Item, Leg, Place, TripState, Fact } from './types';
import { makeMock } from './mock';
import { setFileContext } from './files';

export type Action =
  | { type: 'move'; id: string; day: string; startMin: number }
  | { type: 'unschedule'; id: string }
  | { type: 'resize'; id: string; startMin: number; durationMin: number }
  | { type: 'update'; id: string; patch: Partial<Item>; coalesce?: string }
  | { type: 'add'; item: Item; place?: Place; booking?: Booking; fact?: Fact; more?: Item[] }
  | { type: 'setFact'; item: string; member: string; rows: Record<string, string>; coalesce?: string }
  | { type: 'attach'; id: string; attachments: Attachment[] }
  | { type: 'detach'; id: string; attachmentId: string }
  | { type: 'delete'; id: string }
  | { type: 'vote'; id: string; memberId: string }
  | { type: 'setTripDates'; startDate: string; endDate: string; tz?: string }
  | { type: 'setLegs'; legs: Record<string, Leg | null> }
  | { type: 'addBooking'; itemId: string; booking: Booking }
  | { type: 'updateBooking'; id: string; patch: Partial<Booking>; coalesce?: string }
  | { type: 'updateTrip'; patch: Partial<TripState['trip']>; coalesce?: string }
  | { type: 'updateMember'; id: string; patch: Partial<TripState['members'][number]>; coalesce?: string }
  | { type: 'undo' }
  | { type: 'redo' }
  | { type: 'reset' };

function setItem(s: TripState, id: string, patch: Partial<Item>): TripState {
  const cur = s.items[id];
  if (!cur) return s;
  return { ...s, items: { ...s.items, [id]: { ...cur, ...patch } } };
}

export function applyAction(s: TripState, a: Action): TripState {
  const it = 'id' in a ? s.items[a.id] : undefined;
  switch (a.type) {
    case 'move':
      if (!it || it.locked) return s;
      if (it.day === a.day && it.startMin === a.startMin) return s;
      return setItem(s, a.id, { day: a.day, startMin: a.startMin, status: it.status === 'idea' ? 'planned' : it.status });
    case 'unschedule':
      if (!it || it.locked || it.day == null) return s;
      return setItem(s, a.id, { day: null, startMin: null, status: 'idea', orderKey: Date.now().toString(36) });
    case 'resize':
      if (!it || it.locked) return s;
      return setItem(s, a.id, { startMin: a.startMin, durationMin: a.durationMin });
    case 'update':
      if (!it) return s;
      return setItem(s, a.id, a.patch);
    case 'add':
      return {
        ...s,
        items: { ...s.items, [a.item.id]: a.item, ...Object.fromEntries((a.more ?? []).map((x) => [x.id, x])) },
        places: a.place ? { ...s.places, [a.place.id]: a.place } : s.places,
        bookings: a.booking ? { ...s.bookings, [a.booking.id]: a.booking } : s.bookings,
        facts: a.fact ? { ...(s.facts ?? {}), [`${a.fact.item}~${a.fact.member}`]: a.fact } : s.facts,
      };
    case 'setFact': {
      // Your own public rows on a plan; none left removes the record.
      const key = `${a.item}~${a.member}`;
      const facts = { ...(s.facts ?? {}) };
      if (Object.keys(a.rows).length) facts[key] = { item: a.item, member: a.member, rows: a.rows };
      else delete facts[key];
      return { ...s, facts };
    }
    case 'attach':
      if (!it) return s;
      return setItem(s, a.id, { attachments: [...(it.attachments ?? []), ...a.attachments] });
    case 'detach':
      if (!it) return s;
      return setItem(s, a.id, { attachments: (it.attachments ?? []).filter((x) => x.id !== a.attachmentId) });
    case 'delete': {
      if (!it || it.locked) return s;
      const { [a.id]: _gone, ...rest } = s.items;
      return { ...s, items: rest };
    }
    case 'setLegs': {
      const legs = { ...(s.legs ?? {}) };
      for (const [k, v] of Object.entries(a.legs)) {
        if (v) legs[k] = v;
        else delete legs[k];
      }
      return { ...s, legs };
    }
    case 'setTripDates':
      if (!a.startDate || !a.endDate || a.startDate > a.endDate) return s;
      if (a.startDate === s.trip.startDate && a.endDate === s.trip.endDate && (a.tz ?? s.trip.tz) === s.trip.tz) return s;
      return { ...s, trip: { ...s.trip, startDate: a.startDate, endDate: a.endDate, tz: a.tz ?? s.trip.tz } };
    case 'addBooking':
      if (!s.items[a.itemId]) return s;
      return setItem({ ...s, bookings: { ...s.bookings, [a.booking.id]: a.booking } }, a.itemId, { bookingId: a.booking.id, status: 'booked' });
    case 'updateBooking': {
      const b = s.bookings[a.id];
      if (!b) return s;
      return { ...s, bookings: { ...s.bookings, [a.id]: { ...b, ...a.patch } } };
    }
    case 'updateTrip':
      return { ...s, trip: { ...s.trip, ...a.patch } };
    case 'updateMember':
      return { ...s, members: s.members.map((m) => (m.id === a.id ? { ...m, ...a.patch } : m)) };
    case 'vote': {
      if (!it) return s;
      const votes = it.votes.includes(a.memberId) ? it.votes.filter((v) => v !== a.memberId) : [...it.votes, a.memberId];
      return setItem(s, a.id, { votes });
    }
    default:
      return s;
  }
}

// ---------- entities ----------

export type Kind = 'trip' | 'member' | 'place' | 'item' | 'booking' | 'leg' | 'fact';
type Ent = Record<string, unknown>;
const KINDS: Kind[] = ['trip', 'member', 'place', 'item', 'booking', 'leg', 'fact'];

function collection(s: TripState, k: Kind): Record<string, Ent> {
  switch (k) {
    case 'trip':
      return { [s.trip.id]: s.trip as unknown as Ent };
    case 'member':
      return Object.fromEntries(s.members.map((m) => [m.id, m as unknown as Ent]));
    case 'place':
      return s.places as unknown as Record<string, Ent>;
    case 'item':
      return s.items as unknown as Record<string, Ent>;
    case 'booking':
      return s.bookings as unknown as Record<string, Ent>;
    case 'leg':
      return (s.legs ?? {}) as unknown as Record<string, Ent>;
    case 'fact':
      return (s.facts ?? {}) as unknown as Record<string, Ent>;
  }
}

export function setEntity(s: TripState, k: Kind, id: string, data: Ent | null): TripState {
  switch (k) {
    case 'trip':
      return data ? { ...s, trip: data as unknown as TripState['trip'] } : s;
    case 'member': {
      const i = s.members.findIndex((m) => m.id === id);
      const members = [...s.members];
      if (!data) {
        if (i >= 0) members.splice(i, 1);
      } else if (i >= 0) members[i] = data as unknown as TripState['members'][number];
      else members.push(data as unknown as TripState['members'][number]);
      return { ...s, members };
    }
    default: {
      const field = ({ place: 'places', item: 'items', booking: 'bookings', leg: 'legs', fact: 'facts' } as const)[k];
      const rec = { ...((s[field] ?? {}) as Record<string, unknown>) };
      if (data) rec[id] = data;
      else delete rec[id];
      return { ...s, [field]: rec } as TripState;
    }
  }
}

export interface Change {
  kind: Kind;
  id: string;
  before: Ent | null;
  after: Ent | null;
}

const same = (a: unknown, b: unknown) => a === b || JSON.stringify(a) === JSON.stringify(b);

export function diff(prev: TripState, next: TripState): Change[] {
  const out: Change[] = [];
  for (const k of KINDS) {
    const a = collection(prev, k);
    const b = collection(next, k);
    if (a === b) continue;
    for (const id of new Set([...Object.keys(a), ...Object.keys(b)])) {
      const ea = a[id] ?? null;
      const eb = b[id] ?? null;
      if (ea === eb || (ea && eb && same(ea, eb))) continue;
      out.push({ kind: k, id, before: ea, after: eb });
    }
  }
  return out;
}

export interface Op {
  id: string;
  kind: Kind;
  entity: string;
  patch?: Record<string, unknown>;
  delete?: boolean;
}

function toOp(c: Change): Op | null {
  const id = 'o' + Math.random().toString(36).slice(2, 10);
  if (!c.after) return { id, kind: c.kind, entity: c.id, delete: true };
  const patch: Record<string, unknown> = {};
  const keys = new Set([...Object.keys(c.before ?? {}), ...Object.keys(c.after)]);
  for (const k of keys) {
    if (k === 'id') continue;
    const was = c.before?.[k];
    const now = c.after[k];
    if (!same(was, now)) patch[k] = now === undefined ? null : now;
  }
  return Object.keys(patch).length || !c.before ? { id, kind: c.kind, entity: c.id, patch } : null;
}

// ---------- session ----------

/** What this person may do on this trip right now (server: settings.go Caps). */
export interface Can {
  edit: boolean;
  vote: boolean;
  manageTrip: boolean;
  managePeople: boolean;
  invite: boolean;
  seeAttachments: boolean;
  download: boolean;
  seeCosts: boolean;
  askAI: boolean;
  deleteOthers: boolean;
  editBookings: boolean;
  readBookings?: boolean;
  readOnlyReason?: 'paused' | 'locked';
}

export interface Session {
  /** share: the public read-only page on pages.example.com (share.tsx); no network, nothing saved. */
  mode: 'demo' | 'server' | 'share';
  slug?: string;
  email?: string;
  memberId: string;
  role: string;
  can: Can;
}

export const DEMO_CAN: Can = {
  edit: true, vote: true, manageTrip: true, managePeople: false, invite: false, seeAttachments: true, download: true,
  seeCosts: true, askAI: true, deleteOthers: true, editBookings: true,
};

/** The public page: look, never touch. */
export const SHARE_CAN: Can = {
  edit: false, vote: false, manageTrip: false, managePeople: false, invite: false, seeAttachments: false, download: false,
  seeCosts: false, askAI: false, deleteOthers: false, editBookings: false,
};

export type Conn = 'live' | 'connecting' | 'offline';

interface Snapshot {
  state: TripState;
  canUndo: boolean;
  canRedo: boolean;
  online: string[];
  conn: Conn;
  toast: string | null;
  session: Session;
}

const DEMO_KEY = 'hermes.design.v5';
const MAX_HISTORY = 200;

export class SyncStore {
  private snap: Snapshot;
  private listeners = new Set<() => void>();
  private past: Change[][] = [];
  private future: Change[][] = [];
  private coalesce: { key: string; at: number } | null = null;
  private queue: Op[] = [];
  private flushTimer: number | null = null;
  private pending = new Map<string, number>();
  private es: EventSource | null = null;
  readonly clientId = 'c' + Math.random().toString(36).slice(2, 10);

  constructor(state: TripState, session: Session) {
    this.snap = { state, canUndo: false, canRedo: false, online: [], conn: session.mode === 'demo' ? 'live' : 'connecting', toast: null, session };
  }

  // useSyncExternalStore plumbing
  getSnapshot = () => this.snap;
  subscribe = (fn: () => void) => {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  };
  private set(patch: Partial<Snapshot>) {
    this.snap = { ...this.snap, ...patch };
    if (this.snap.session.mode === 'demo' && patch.state) localStorage.setItem(DEMO_KEY, JSON.stringify(this.snap.state));
    this.listeners.forEach((l) => l());
  }

  toast(msg: string | null) {
    this.set({ toast: msg });
    if (msg) window.setTimeout(() => this.snap.toast === msg && this.set({ toast: null }), 4000);
  }

  dispatch = (a: Action) => {
    if (a.type === 'undo') return this.undo();
    if (a.type === 'redo') return this.redo();
    if (a.type === 'reset') {
      if (this.snap.session.mode !== 'demo') return;
      this.past = [];
      this.future = [];
      return this.set({ state: makeMock(), canUndo: false, canRedo: false });
    }
    const can = this.snap.session.can;
    const own = a.type === 'updateMember' && a.id === this.snap.session.memberId;
    const allowed = can.edit || (a.type === 'vote' && can.vote) || (a.type === 'updateTrip' && can.manageTrip) || own;
    if (!allowed) {
      return this.toast(
        can.readOnlyReason === 'paused' ? 'Editing is paused for now.' : can.readOnlyReason === 'locked' ? 'This trip is locked; only trip admins can change it.' : 'You have view-only access to this trip.',
      );
    }
    const prev = this.snap.state;
    const next = applyAction(prev, a);
    if (next === prev) return;
    const changes = diff(prev, next);
    if (!changes.length) return;
    const now = Date.now();
    const key = (a.type === 'update' || a.type === 'updateBooking' || a.type === 'updateTrip' || a.type === 'updateMember' || a.type === 'setFact') && a.coalesce ? a.coalesce : null;
    if (key && this.coalesce?.key === key && now - this.coalesce.at < 1500 && this.past.length) {
      // Typing in a field: one undo step for the whole burst.
      const last = this.past[this.past.length - 1];
      for (const c of changes) {
        const hit = last.find((x) => x.kind === c.kind && x.id === c.id);
        if (hit) hit.after = c.after;
        else last.push(c);
      }
    } else {
      this.past = [...this.past, changes].slice(-MAX_HISTORY);
    }
    this.coalesce = key ? { key, at: now } : null;
    this.future = [];
    this.send(changes);
    this.set({ state: next, canUndo: true, canRedo: false });
  };

  private applyChanges(changes: Change[], dir: 'before' | 'after') {
    let s = this.snap.state;
    const list = dir === 'before' ? [...changes].reverse() : changes;
    const applied: Change[] = [];
    for (const c of list) {
      const cur = collection(s, c.kind)[c.id] ?? null;
      const target = c[dir];
      s = setEntity(s, c.kind, c.id, target);
      applied.push({ kind: c.kind, id: c.id, before: cur, after: target });
    }
    this.send(applied);
    return s;
  }

  undo() {
    const entry = this.past.pop();
    if (!entry) return;
    const state = this.applyChanges(entry, 'before');
    this.future.push(entry);
    this.set({ state, canUndo: this.past.length > 0, canRedo: true });
  }

  redo() {
    const entry = this.future.pop();
    if (!entry) return;
    const state = this.applyChanges(entry, 'after');
    this.past.push(entry);
    this.set({ state, canUndo: true, canRedo: this.future.length > 0 });
  }

  // ---------- server ----------

  private send(changes: Change[]) {
    if (this.snap.session.mode !== 'server') return;
    for (const c of changes) {
      const op = toOp(c);
      if (!op) continue;
      this.queue.push(op);
      const k = `${op.kind}:${op.entity}`;
      this.pending.set(k, (this.pending.get(k) ?? 0) + 1);
    }
    if (this.flushTimer == null) this.flushTimer = window.setTimeout(() => this.flush(), 40);
  }

  private settle(kind: string, entity: string) {
    const k = `${kind}:${entity}`;
    const n = (this.pending.get(k) ?? 1) - 1;
    if (n > 0) this.pending.set(k, n);
    else this.pending.delete(k);
    return n;
  }

  private async flush(attempt = 0) {
    this.flushTimer = null;
    const batch = this.queue.splice(0, 100);
    if (!batch.length) return;
    try {
      const res = await api(`/api/t/${this.snap.session.slug}/ops`, { method: 'POST', body: JSON.stringify({ client: this.clientId, ops: batch }) });
      const byId = new Map(batch.map((o) => [o.id, o]));
      let rejected = 0;
      for (const r of res.results as { id: string; error?: string; dup?: boolean }[]) {
        const op = byId.get(r.id);
        if (!op) continue;
        if (r.error || r.dup) this.settle(op.kind, op.entity); // no event will come for these
        if (r.error) {
          rejected++;
          this.toast(`Not saved: ${r.error}`);
        }
      }
      if (rejected) await this.reload();
      if (this.snap.conn === 'offline') this.set({ conn: 'connecting' });
    } catch (e) {
      if (e instanceof HttpError && e.status < 500 && e.status !== 429) {
        batch.forEach((o) => this.settle(o.kind, o.entity));
        this.toast(e.message);
        await this.reload();
        return;
      }
      // Network trouble: keep the ops (same ids, so retries are safe) and try again.
      this.queue.unshift(...batch);
      this.set({ conn: 'offline' });
      window.setTimeout(() => this.flush(attempt + 1), Math.min(15000, 1000 * 2 ** attempt));
    }
    if (this.queue.length && this.flushTimer == null) this.flushTimer = window.setTimeout(() => this.flush(), 40);
  }

  connect(after: number) {
    const slug = this.snap.session.slug;
    if (!slug) return;
    this.es?.close();
    const es = new EventSource(`/api/t/${slug}/events?client=${this.clientId}&after=${after}`);
    this.es = es;
    es.onopen = () => this.set({ conn: 'live' });
    es.onerror = () => this.set({ conn: es.readyState === EventSource.CLOSED ? 'offline' : 'connecting' });
    const onChange = (ev: MessageEvent, deleted: boolean) => {
      const d = JSON.parse(ev.data) as { kind: Kind; id: string; data?: Ent; client?: string };
      if (d.client === this.clientId && this.settle(d.kind, d.id) > 0) return; // newer local edits in flight
      this.set({ state: setEntity(this.snap.state, d.kind, d.id, deleted ? null : (d.data ?? null)) });
    };
    es.addEventListener('put', (ev) => onChange(ev as MessageEvent, false));
    es.addEventListener('del', (ev) => onChange(ev as MessageEvent, true));
    es.addEventListener('presence', (ev) => this.set({ online: JSON.parse((ev as MessageEvent).data).online }));
    es.addEventListener('reset', () => void this.reload());
  }

  /** Re-read the whole trip (after a rejected change, a role change, or a long absence). */
  async reload() {
    const slug = this.snap.session.slug;
    if (!slug) return;
    try {
      const { state, session, seq } = await loadTrip(slug);
      setFileContext(session.slug!);
      this.pending.clear();
      this.set({ state, session });
      this.connect(seq);
    } catch (e) {
      this.toast((e as Error).message);
    }
  }
}

// ---------- HTTP ----------

export class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

export async function api(path: string, init: RequestInit = {}) {
  const res = await fetch(path, {
    ...init,
    credentials: 'same-origin',
    headers: { ...(init.body && typeof init.body === 'string' ? { 'Content-Type': 'application/json' } : {}), ...(init.headers ?? {}) },
  });
  const text = await res.text();
  let body: any = null;
  try {
    body = text ? JSON.parse(text) : null;
  } catch {
    body = null;
  }
  if (!res.ok) throw new HttpError(res.status, body?.error ?? (res.status === 403 ? 'Not signed in' : `${res.status} ${res.statusText}`));
  return body;
}

export async function loadTrip(slug: string): Promise<{ state: TripState; session: Session; seq: number }> {
  const s = await api(`/api/t/${slug}/state`);
  const state: TripState = {
    trip: s.trip,
    members: s.members ?? [],
    places: s.places ?? {},
    items: s.items ?? {},
    bookings: s.bookings ?? {},
    legs: s.legs ?? {},
    facts: s.facts ?? {},
  };
  // The server answers old URLs too; it always says the trip's current one.
  const session: Session = { mode: 'server', slug: s.slug ?? slug, email: s.me.email, memberId: s.me.memberId, role: s.me.role, can: s.me.can };
  showCanonicalUrl(session.slug!);
  return { state, session, seq: s.seq };
}

/** Put the trip's current URL in the address bar (after a rename, or when an old link was used). */
export function showCanonicalUrl(slug: string) {
  const want = `/t/${slug}`;
  if (location.pathname !== want && location.pathname.startsWith('/t/')) history.replaceState(null, '', want + location.search + location.hash);
}

export function loadDemo(): TripState {
  try {
    const raw = localStorage.getItem(DEMO_KEY);
    if (raw) return JSON.parse(raw) as TripState;
  } catch {
    /* fall through */
  }
  return makeMock();
}
