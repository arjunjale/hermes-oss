import { useState, type Dispatch, type SetStateAction } from 'react';
import { ArrowRight, EyeOff, Pencil, ExternalLink, Lock, MapPin, Plus, X } from 'lucide-react';
import { Attachments } from './Attachments';
import { PeoplePicker } from './People';
import type { Booking, BookingType, Item, Kind, Segment, TripState } from '../types';
import { useMe, useSync, type Action } from '../store';
import { DAY_END, DAY_START, SNAP, fmtDay, fmtDur, fmtTime, hhmm, parseTime, tripDays } from '../time';
import { KINDS, bookingIcon, iconFor, kindLabel } from '../kinds';
import { canSeeCode, defaultPadding, whoLabel } from '../model';
import { fmtMoney, fromStored, toStored } from '../money';
import { CurrencySelect } from './CurrencySelect';
import { DayPicker, Dropdown } from './Dropdown';
import { PlanDetails, SecretRows } from './Secrets';
import { Notes } from './Notes';
import { zonedToMs } from '../zones';
import { bookingFromSegs, journeySlots, segsFromBooking, shortName, withJourney, type Seg } from '../journey';
import { JourneyFields } from './Journey';
import { zoneAt } from '../dayzones';

const DURATIONS = [15, 30, 45, 60, 75, 90, 120, 150, 180, 240, 300, 360, 480];
const PADS = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120, 150, 180];
const BOOKING_FOR_KIND: Partial<Record<Kind, BookingType>> = { food: 'restaurant', transit: 'flight', stay: 'hotel' };

interface Props {
  item: Item;
  state: TripState;
  days: string[];
  onClose: () => void;
  dispatch: (a: Action) => void;
}

export const money = fmtMoney;

export function DetailPanel({ item, state, onClose, dispatch }: Props) {
  const { me } = useMe();
  const { session } = useSync();
  const can = session.can;
  const place = item.placeId ? state.places[item.placeId] : undefined;
  const booking = item.bookingId ? state.bookings[item.bookingId] : undefined;
  const upd = (patch: Partial<Item>, coalesce?: string) => dispatch({ type: 'update', id: item.id, patch, coalesce });
  const ro = item.locked;
  const Icon = iconFor(item, booking);
  const creator = state.members.find((m) => m.id === item.createdBy);
  const pad = defaultPadding(item, booking, state.trip.settings);
  const times: number[] = [];
  for (let m = DAY_START; m <= DAY_END - SNAP; m += SNAP) times.push(m);
  // Booked times (e.g. a 15:20 landing) needn't sit on the 15-minute grid.
  if (item.startMin != null && !times.includes(item.startMin)) times.push(item.startMin);
  times.sort((a, b) => a - b);
  const when =
    item.day && item.startMin != null
      ? `${fmtDay(item.day).weekday} ${fmtDay(item.day).date} · ${fmtTime(item.startMin)} – ${fmtTime(item.startMin + item.durationMin)}`
      : `Unplanned · ${fmtDur(item.durationMin)}`;

  // A plan is on the schedule only with both a day and a time.
  const setWhen = (day: string, start: number | null) => {
    if (!day || start == null) {
      if (item.day != null) dispatch({ type: 'unschedule', id: item.id });
      return;
    }
    dispatch({ type: 'move', id: item.id, day, startMin: start });
  };

  const addBooking = () =>
    dispatch({
      type: 'addBooking',
      itemId: item.id,
      booking: {
        id: `b${Date.now().toString(36)}`,
        type: BOOKING_FOR_KIND[item.kind] ?? 'ticket',
        title: item.title,
        provider: '',
        confirmation: '',
        startDate: item.day ?? '',
        startTime: item.startMin != null ? hhmm(item.startMin) : undefined,
        startTz: zoneAt(state, item.day, item.startMin),
        endDate: item.day ?? '',
        endTime: item.startMin != null ? hhmm(item.startMin + item.durationMin) : undefined,
        endTz: zoneAt(state, item.day, item.startMin),
        placeId: item.placeId,
        travelers: [me],
      },
    });

  return (
    <div className={`inspector k-${item.kind}`}>
      <header className="insp-head">
        <div className="insp-top">
          <span className="insp-kind">
            <Icon size="0.85rem" strokeWidth={2.2} aria-hidden />
            {booking ? `${kindLabel(item.kind)} · booked` : kindLabel(item.kind)}
          </span>
          <button className="insp-close" onClick={onClose} aria-label="Close">
            <X size="1rem" />
          </button>
        </div>
        <input
          className="insp-title"
          value={item.title}
          onChange={(e) => upd({ title: e.target.value }, `title:${item.id}`)}
          aria-label="Title"
        />
        <div className="insp-when">{when}</div>
      </header>

      {/* Read-only roles see everything but can't change it; the server enforces the same. */}
      <fieldset className="insp-body" disabled={!can.edit}>
        <div className="swatches" role="radiogroup" aria-label="Category">
          {KINDS.map(({ kind, label, Icon: KIcon }) => (
            <button
              key={kind}
              role="radio"
              aria-checked={item.kind === kind}
              className={`swatch k-${kind}${item.kind === kind ? ' on' : ''}`}
              onClick={() => upd({ kind })}
              title={label}
              aria-label={label}
            >
              <KIcon size="0.85rem" strokeWidth={2.2} />
            </button>
          ))}
        </div>

        {ro && (
          <div className="locked-note">
            <Lock size="0.8rem" /> Time is fixed by the booking.
          </div>
        )}

        <dl className="props">
          <dt>Date</dt>
          <dd className="pair">
            <DayPicker compact none="No date" value={item.day ?? ''} disabled={ro} state={state} onChange={(d) => setWhen(d, item.startMin ?? (d ? 10 * 60 : null))} />
            <Dropdown label="Time" className="narrow" value={item.startMin ?? -1} disabled={ro || item.day == null} onChange={(v) => setWhen(item.day ?? '', v < 0 ? null : v)} options={[{ value: -1, label: 'No time' }, ...times.map((m) => ({ value: m, label: fmtTime(m) }))]} />
          </dd>
          <dt>Duration</dt>
          <dd>
            <Dropdown label="Duration" value={item.durationMin} disabled={ro} onChange={(v) => upd({ durationMin: v })} options={[...new Set([...DURATIONS, item.durationMin])].sort((a, b) => a - b).map((d) => ({ value: d, label: fmtDur(d) }))} />
          </dd>
          <dt title="Time to be there before it starts (airport check-in, finding the restaurant). Shown on the board only when a connection doesn't fit.">
            Arrive early
          </dt>
          <dd>
            <PadSelect value={item.padBefore} fallback={pad.before} onChange={(v) => upd({ padBefore: v })} />
          </dd>
          <dt title="Time needed after it ends (clearing the airport, checking out). Shown on the board only when a connection doesn't fit.">
            Time after
          </dt>
          <dd>
            <PadSelect value={item.padAfter} fallback={pad.after} onChange={(v) => upd({ padAfter: v })} />
          </dd>
          <dt>Link</dt>
          <dd className="pair">
            <input
              type="url"
              value={item.link ?? ''}
              placeholder="https://"
              onChange={(e) => upd({ link: e.target.value || undefined }, `link:${item.id}`)}
            />
            {item.link && /^https?:\/\//.test(item.link) && (
              <a className="icon-btn" href={item.link} target="_blank" rel="noopener noreferrer" aria-label="Open link">
                <ExternalLink size="0.85rem" />
              </a>
            )}
          </dd>
          <dt>Cost</dt>
          <dd>
            <CostField item={item} onChange={(patch) => upd(patch, `cost:${item.id}`)} />
          </dd>
          {place && (
            <>
              <dt>Place</dt>
              <dd className="place">
                <MapPin size="0.8rem" aria-hidden /> {place.name}
                <small>{[place.area, place.city].filter(Boolean).join(', ')}</small>
              </dd>
            </>
          )}
        </dl>

        <div className="notes md-notes">
          <Notes
            key={item.id}
            value={item.notes ?? ''}
            placeholder="Add notes, links, who's in... (Markdown works)"
            editable={!!session.can?.edit}
            onChange={(md) => upd({ notes: md || undefined }, `notes:${item.id}`)}
          />
        </div>

        <PlanDetails item={item} state={state} me={me} canEdit={!!session.can?.edit} dispatch={dispatch} />

        {booking ? (
          <Ticket booking={booking} item={item} state={state} me={me} dispatch={dispatch} />
        ) : (
          <button className="add-booking" onClick={addBooking}>
            <Plus size="0.85rem" /> Add booking details
          </button>
        )}

        {can.seeAttachments && (
        <section className="insp-section">
          <h4>Attachments</h4>
          <Attachments
            attachments={item.attachments ?? []}
            by={me}
            onAdd={(attachments) => dispatch({ type: 'attach', id: item.id, attachments })}
            onRemove={(attachmentId) => {
              const name = item.attachments?.find((a) => a.id === attachmentId)?.name ?? 'this attachment';
              if (confirm(`Remove ${name} from "${item.title}"?`)) dispatch({ type: 'detach', id: item.id, attachmentId });
            }}
          />
        </section>
        )}

        <footer className="insp-foot">
          <span>{creator ? `Added by ${creator.name}` : ''}</span>
          <div>
            {item.day != null && !ro && (
              <button className="link" onClick={() => dispatch({ type: 'unschedule', id: item.id })}>
                Unplan
              </button>
            )}
            {!ro && (can.deleteOthers || !item.createdBy || item.createdBy === me) && (
              <button
                className="link danger"
                onClick={() => {
                  if (!confirm(`Delete "${item.title}"? You can undo it right after.`)) return;
                  dispatch({ type: 'delete', id: item.id });
                  onClose();
                }}
              >
                Delete
              </button>
            )}
          </div>
        </footer>
      </fieldset>
    </div>
  );
}

function PadSelect({ value, fallback, onChange }: { value: number | undefined; fallback: number; onChange: (v: number | undefined) => void }) {
  return (
    <Dropdown label="Arrive early" value={value ?? -1} onChange={(v) => onChange(v < 0 ? undefined : v)} options={[{ value: -1, label: fallback ? `${fmtDur(fallback)} (default)` : 'None (default)' }, ...PADS.map((p) => ({ value: p, label: p ? fmtDur(p) : 'None' }))]} />
  );
}


function CostField({ item, onChange }: { item: Item; onChange: (p: Partial<Item>) => void }) {
  const cur = item.currency ?? 'USD';
  const [text, setText] = useState(item.costCents == null ? '' : String(fromStored(item.costCents, cur)));
  const commit = (t: string, c: string) => {
    const v = parseFloat(t);
    onChange(Number.isFinite(v) ? { costCents: toStored(v, c), currency: c } : { costCents: undefined, currency: c });
  };
  return (
    <div className="pair">
      <input
        inputMode="decimal"
        value={text}
        placeholder="0"
        onChange={(e) => {
          const t = e.target.value.replace(/[^\d.]/g, '');
          setText(t);
          commit(t, cur);
        }}
      />
      <CurrencySelect className="narrow" value={cur} onChange={(c) => commit(text, c)} />
    </div>
  );
}

const LEG_LABELS: Partial<Record<BookingType, [string, string]>> = {
  flight: ['Departs', 'Arrives'],
  train: ['Departs', 'Arrives'],
  car: ['Pick up', 'Drop off'],
  hotel: ['Check in', 'Check out'],
};

function leg(date: string, time: string | undefined, tz: string) {
  if (!date) return { time: '–', where: 'Not scheduled yet' };
  const city = tz.split('/')[1]?.replace('_', ' ') ?? tz;
  return { time: time ?? '–', where: `${fmtDay(date).weekday} ${fmtDay(date).date} · ${city}` };
}

/**
 * Booking card. Everyone sees the booking; the confirmation code is private to the
 * people on it (the server never sends it to anyone else). Travelers can edit it.
 */
function Ticket({
  booking, item, state, me, dispatch,
}: { booking: Booking; item: Item; state: TripState; me: string; dispatch: (a: Action) => void }) {
  const BIcon = bookingIcon(booking.type);
  const mine = canSeeCode(booking, me);
  const ub = (patch: Partial<Booking>, coalesce?: string) => dispatch({ type: 'updateBooking', id: booking.id, patch, coalesce });
  const labels = LEG_LABELS[booking.type];
  // Restaurants, tickets etc. follow the plan's own time; flights, trains and hotels keep theirs.
  const from = labels
    ? leg(booking.startDate, booking.startTime, booking.startTz)
    : leg(item.day ?? '', item.startMin != null ? fmtTime(item.startMin) : undefined, zoneAt(state, item.day, item.startMin));
  const to = labels
    ? leg(booking.endDate, booking.endTime, booking.endTz)
    : leg(item.day ?? '', item.startMin != null ? fmtTime(item.startMin + item.durationMin) : undefined, zoneAt(state, item.day, item.startMin));
  const cost = money(booking.costCents, booking.currency);
  // Flights and trains: edit every leg (places, local times, zones), then save; the plan moves to match.
  const { session } = useSync();
  const isJourney = booking.type === 'flight' || booking.type === 'train';
  const canEditLegs = isJourney && !!session.can?.editBookings && mine;
  const [editing, setEditing] = useState<Seg[] | null>(null);
  const setSegs: Dispatch<SetStateAction<Seg[]>> = (u) => setEditing((cur) => (cur ? (typeof u === 'function' ? u(cur) : u) : cur));
  const saveLegs = () => {
    if (!editing?.length) return;
    dispatch({ type: 'updateBooking', id: booking.id, patch: bookingFromSegs(editing) });
    // The journey's cards: the main one (lands, or the whole ride) and, for a long journey that
    // leaves on one trip day and lands on another, a departs card. Move, add or remove to match.
    const slots = journeySlots(editing, withJourney(state, booking.id, booking.type, editing), tripDays(state.trip));
    const mainSlot = slots.find((x) => x.how !== 'departs') ?? slots[0] ?? null;
    const cards = Object.values(state.items).filter((x) => x.bookingId === booking.id);
    const main = cards.find((x) => x.role !== 'departs') ?? item;
    const depCard = cards.find((x) => x.role === 'departs' && x.id !== main.id);
    dispatch({
      type: 'update',
      id: main.id,
      patch: mainSlot ? { day: mainSlot.day, startMin: mainSlot.start, durationMin: mainSlot.dur, role: mainSlot.how } : { day: null, startMin: null },
    });
    // Legs and layovers are drawn from the booking; an older separate departs card is no longer needed.
    if (depCard) {
      dispatch({ type: 'update', id: depCard.id, patch: { locked: false } });
      dispatch({ type: 'delete', id: depCard.id });
    }
    setEditing(null);
  };

  return (
    <section className="ticket">
      <div className="ticket-top">
        <span className="ticket-ico">
          <BIcon size="0.95rem" strokeWidth={2} aria-hidden />
        </span>
        <div className="ticket-main">
          <div className="ticket-title">{booking.title}</div>
          {mine ? (
            <input
              className="ticket-provider"
              value={booking.provider}
              placeholder="Provider"
              onChange={(e) => ub({ provider: e.target.value }, `prov:${booking.id}`)}
            />
          ) : (
            <div className="ticket-sub">{booking.provider}</div>
          )}
        </div>
        <div className="ticket-conf">
          <small>Confirmation</small>
          {mine ? (
            <input
              className="mono"
              value={booking.confirmation}
              placeholder="ABC123"
              onChange={(e) => ub({ confirmation: e.target.value.toUpperCase() }, `conf:${booking.id}`)}
              aria-label="Confirmation code"
            />
          ) : (
            <span className="private" title={`Only ${whoLabel(state, booking.travelers)} can see this`}>
              <EyeOff size="0.75rem" /> Private
            </span>
          )}
        </div>
      </div>
      <div className="ticket-legs">
        <div>
          <small>{labels?.[0] ?? 'Starts'}</small>
          <strong>{from.time}</strong>
          <span>{from.where}</span>
        </div>
        <div>
          <small>{labels?.[1] ?? 'Ends'}</small>
          <strong>{to.time}</strong>
          <span>{to.where}</span>
        </div>
      </div>
      {editing ? (
        <div className="ticket-editor">
          <JourneyFields segs={editing} setSegs={setSegs} train={booking.type === 'train'} state={state} />
          <div className="ticket-editor-actions">
            <button type="button" className="btn" onClick={() => setEditing(null)}>
              Cancel
            </button>
            <button type="button" className="btn primary" onClick={saveLegs} disabled={!editing.length}>
              Save
            </button>
          </div>
        </div>
      ) : (
        <>
          {mine && (booking.segments?.length ?? 0) > 1 && <Legs segs={booking.segments!} />}
          {canEditLegs && (
            <button type="button" className="ticket-edit" onClick={() => setEditing(segsFromBooking(booking))}>
              <Pencil size="0.75rem" /> Edit {booking.type === 'train' ? 'trains' : 'flights'}
            </button>
          )}
        </>
      )}
      {(cost || booking.cancelBy) && (
        <dl className="ticket-extra">
          {cost && (
            <>
              <dt>Cost</dt>
              <dd>{cost}</dd>
            </>
          )}
          {booking.cancelBy && (
            <>
              <dt>Free cancel</dt>
              <dd>
                until {fmtDay(booking.cancelBy).weekday} {fmtDay(booking.cancelBy).date}
              </dd>
            </>
          )}
        </dl>
      )}
      {mine && (
        <div className="ticket-secrets">
          <small>
            <Lock size="0.7rem" /> Private ·{' '}
            {booking.travelers.length === 0
              ? 'anyone on the trip can see these (add people to the booking to limit it)'
              : booking.travelers.length === 1 && booking.travelers[0] === me
                ? 'only you can see these'
                : `only ${whoLabel(state, booking.travelers)} can see these`}
          </small>
          <SecretRows value={booking.details} onChange={(details) => ub({ details }, `det:${booking.id}`)} />
        </div>
      )}
      <div className="ticket-people">
        {mine ? (
          <PeoplePicker members={state.members} value={booking.travelers} onChange={(travelers) => ub({ travelers })} />
        ) : (
          <span className="ticket-who">For {whoLabel(state, booking.travelers)}</span>
        )}
      </div>
    </section>
  );
}

/** Every leg of a journey with connections, in local times, with the layovers between. */
function Legs({ segs }: { segs: Segment[] }) {
  const at = (date: string, time: string, tz: string) => (date && time ? zonedToMs(date, parseTime(time), tz) : null);
  return (
    <ol className="ticket-segs">
      {segs.map((g, i) => {
        const next = segs[i + 1];
        const a = at(g.arrDate, g.arrTime, g.toTz);
        const b = next ? at(next.depDate, next.depTime, next.fromTz) : null;
        const lay = a != null && b != null ? Math.round((b - a) / 60000) : null;
        return (
          <li key={i}>
            <div className="seg-line">
              <strong>{g.number || `Leg ${i + 1}`}</strong>
              <span>
                {shortName(g.from)} {g.depTime && fmtTime(parseTime(g.depTime))}
                <ArrowRight size="0.7rem" />
                {shortName(g.to)} {g.arrTime && fmtTime(parseTime(g.arrTime))}
              </span>
              {g.depDate && <small>{fmtDay(g.depDate).weekday} {fmtDay(g.depDate).date}</small>}
            </div>
            {next && <div className={`seg-lay${lay != null && lay < 45 ? ' warn' : ''}`}>{lay != null ? `Layover ${fmtDur(lay)} in ${shortName(g.to)}` : 'Connection'}</div>}
          </li>
        );
      })}
    </ol>
  );
}
