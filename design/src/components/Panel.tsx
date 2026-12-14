import { useEffect, type ReactNode } from 'react';
import { useDroppable } from '@dnd-kit/core';
import { AnimatePresence, motion } from 'framer-motion';
import { ArrowRight, CalendarDays, Clock, Globe2, Lock, Paperclip, Plane, PlaneLanding, Plus, TrainFront, TriangleAlert, type LucideIcon } from 'lucide-react';
import type { Item, TripState } from '../types';
import type { Action } from '../store';
import { cityFor, dayModel, gapBreakdown, gapLabel, isEveryone, lateLabel, scheduledOn, travelersOf } from '../model';
import { DAY_START, fmtDay, fmtDur, fmtTime } from '../time';
import { journeyPieces, zoneMarks, zoneOf } from '../dayzones';
import { mergeLandings, shortName, type Landing } from '../journey';
import { msToZoned, zoneAbbr } from '../zones';
import { iconFor } from '../kinds';
import { NotInTrip, TightConnections, Unplanned, type Tight } from './Shelf';

export type PanelView = 'itinerary';

interface Props {
  view: PanelView;
  onView: (v: PanelView) => void;
  /** Panel width in rem; wide panels show more per row. */
  width: number;
  state: TripState;
  days: string[];
  selected: string | null;
  hovered: string | null;
  dragFromBoard: boolean;
  onSelect: (id: string) => void;
  onFocus: (id: string) => void;
  onHover: (id: string | null) => void;
  onNew: () => void;
  /** Hover and click on a tight connection (lifts and jumps to it on the board). */
  onHoverTight: (t: Tight | null) => void;
  onOpenTight: (t: Tight) => void;
  /** Show the New plan button (people who can edit). */
  canAdd?: boolean;
  dispatch: (a: Action) => void;
}

/**
 * The left panel: one column, several views of the same trip.
 * Add a view by adding an entry here and a component below.
 */
const VIEWS: { id: PanelView; label: string; Icon: LucideIcon }[] = [
  { id: 'itinerary', label: 'Itinerary', Icon: CalendarDays },
];

export function Panel(p: Props) {
  // The whole panel is a drop target: drop a board block here to unschedule it, whatever view is open.
  const { setNodeRef, isOver } = useDroppable({ id: 'shelf' });
  const dropping = isOver && p.dragFromBoard;
  const view = VIEWS.some((v) => v.id === p.view) ? p.view : VIEWS[0].id;
  const counts: Record<PanelView, number> = {
    itinerary: Object.values(p.state.items).filter((i) => i.day != null).length,
  };

  let body: ReactNode;
  switch (view) {
    default:
      body = <ItineraryView {...p} />;
  }

  return (
    <aside ref={setNodeRef} className={`shelf${dropping ? ' drop' : ''}${p.width >= 22 ? ' wide' : ''}${p.width <= 15.5 ? ' compact' : ''}`}>
      {p.canAdd && (
        <div className="shelf-top">
          <button className="btn primary shelf-new" onClick={p.onNew} title="Add event (N)">
            <Plus size="0.95rem" strokeWidth={2.4} /> Add event
            <kbd>N</kbd>
          </button>
        </div>
      )}
      {VIEWS.length > 1 && (
      <div className="panel-tabs" role="tablist" aria-label="Panel view">
        {VIEWS.map(({ id, label, Icon }) => (
          <button key={id} role="tab" aria-selected={view === id} className={view === id ? 'on' : ''} onClick={() => p.onView(id)}>
            <Icon size="0.85rem" />
            <span>{label}</span>
            <span className="tab-count">{counts[id]}</span>
            {view === id && <motion.span layoutId="panel-tab" className="tab-ink" transition={{ type: 'spring', stiffness: 600, damping: 45 }} />}
          </button>
        ))}
      </div>
      )}
      <AnimatePresence mode="wait" initial={false}>
        <motion.div
          key={view}
          className="panel-body"
          initial={{ opacity: 0, x: -6 }}
          animate={{ opacity: 1, x: 0 }}
          exit={{ opacity: 0, x: 6 }}
          transition={{ duration: 0.12 }}
        >
          {body}
        </motion.div>
      </AnimatePresence>
      <AnimatePresence>
        {dropping && (
          <motion.div className="shelf-drop" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
            Drop to move to Unplanned
          </motion.div>
        )}
      </AnimatePresence>
    </aside>
  );
}

/** Day-by-day list of the schedule. Hover links to the board; click jumps to the block. */
function ItineraryView({ state, days, selected, hovered, onSelect, onFocus, onHover, onNew, onHoverTight, onOpenTight, dispatch }: Props) {
  useEffect(() => {
    if (selected) document.querySelector(`[data-row="${selected}"]`)?.scrollIntoView({ block: 'nearest', behavior: 'smooth' });
  }, [selected]);

  return (
    <div className="shelf-list itin">
      <Unplanned state={state} selected={selected} onSelect={onSelect} onNew={onNew} dispatch={dispatch} />
      <NotInTrip state={state} selected={selected} onSelect={onSelect} dispatch={dispatch} />
      <TightConnections state={state} days={days} onHover={onHoverTight} onOpen={onOpenTight} />
      {days.map((d, n) => {
        const merged = mergeLandings(state, scheduledOn(state, d));
        const m = dayModel(state, d, merged.hidden);
        const f = fmtDay(d);
        const city = cityFor(state, d);
        return (
          <section key={d} className="itin-day">
            <h3>
              <span>
                {f.weekday} {f.date}
              </span>
              <span className="itin-sub">
                Day {n + 1}
                {city ? ` · ${city}` : ''}
              </span>
            </h3>
            {(() => {
              // Flights and trains (legs, layovers) and time zone switches, in time order with the plans.
              const zone = zoneOf(state, d);
              const local = (ms: number, tz: string) => `${fmtTime(msToZoned(ms, tz).min)}${tz !== zone ? ` ${zoneAbbr(tz, d)}` : ''}`;
              const extras: { at: number; key: string; node: ReactNode }[] = [
                ...journeyPieces(state, d).map((p, i) => ({
                  at: p.start,
                  key: `j${i}`,
                  node:
                    p.kind === 'leg' ? (
                      <button className="itin-leg" onClick={() => p.itemId && onFocus(p.itemId)}>
                        <span className="itin-time">
                          {fmtTime(p.before ? p.end : p.start)}
                          <small>{p.before ? 'lands' : p.after ? 'departs' : fmtDur(p.end - p.start)}</small>
                        </span>
                        <span className="leg-ico">
                          {state.bookings[p.bookingId]?.type === 'train' ? <TrainFront size="0.75rem" strokeWidth={2.3} /> : <Plane size="0.75rem" strokeWidth={2.3} />}
                        </span>
                        <span className="itin-what">
                          <span className="itin-title">{p.number}</span>
                          <small className="leg-route">
                            {shortName(p.from)} {local(p.depMs, p.fromTz)} <ArrowRight size="0.6rem" /> {shortName(p.to)} {local(p.arrMs, p.toTz)}
                          </small>
                          {(p.before || p.after) && <small>{p.before ? 'from the day before' : 'continues next day'}</small>}
                        </span>
                      </button>
                    ) : (
                      <div className="itin-layover">
                        <Clock size="0.7rem" strokeWidth={2.4} /> Layover {fmtDur(Math.round((p.arrMs - p.depMs) / 60000))} in {shortName(p.from)}
                      </div>
                    ),
                })),
                ...zoneMarks(state, d, DAY_START)
                  .filter((z) => z.kind === 'switch')
                  .map((z, i) => ({
                    at: z.min - 0.5, // just before a landing card at the same time
                    key: `z${i}`,
                    node: (
                      <div className="itin-zone">
                        <Globe2 size="0.75rem" strokeWidth={2.3} /> {z.label}
                        {z.jump && <b>{z.jump}</b>}
                      </div>
                    ),
                  })),
              ].sort((a, b) => a.at - b.at);
              const rows: ReactNode[] = [];
              let k = 0;
              const flush = (until: number) => {
                while (k < extras.length && extras[k].at <= until) {
                  rows.push(<div key={extras[k].key}>{extras[k].node}</div>);
                  k++;
                }
              };
              m.placed.forEach(({ item }) => {
                flush(item.startMin ?? 0);
                rows.push(renderRow(item, m, merged.labels.get(item.id) ?? null));
              });
              flush(Infinity);
              return rows.length ? rows : <p className="empty">Nothing planned yet</p>;
            })()}
          </section>
        );
      })}
    </div>
  );

  function renderRow(item: Item, m: ReturnType<typeof dayModel>, landing: Landing | null) {
              const booking = item.bookingId ? state.bookings[item.bookingId] : undefined;
              const place = item.placeId ? state.places[item.placeId] : undefined;
              const gaps = m.gaps.filter((g) => g.toId === item.id && g.warn);
              const notes = m.gaps.filter((g) => g.toId === item.id && !g.warn && g.late > 0);
              const who = travelersOf(state, item);
              const people = isEveryone(state, who) ? [] : state.members.filter((x) => who.includes(x.id));
              const Icon = landing ? (landing.train ? TrainFront : PlaneLanding) : iconFor(item, booking);
              return (
                <div key={item.id}>
                  {gaps.map((g) => (
                    <div key={g.fromId} className="itin-warn" title={gapBreakdown(state, g)}>
                      <TriangleAlert size="0.7rem" strokeWidth={2.4} /> {gapLabel(state, g)}
                    </div>
                  ))}
                  {notes.map((g) => (
                    <div key={g.fromId} className="itin-note" title={gapBreakdown(state, g)}>
                      <Clock size="0.7rem" strokeWidth={2.4} /> {lateLabel(state, g)}
                    </div>
                  ))}
                  <button
                    data-row={item.id}
                    className={`itin-row${selected === item.id ? ' selected' : ''}${hovered === item.id ? ' linked' : ''}${m.conflicts.has(item.id) ? ' conflict' : ''}`}
                    onClick={() => onFocus(item.id)}
                    onMouseEnter={() => onHover(item.id)}
                    onMouseLeave={() => onHover(null)}
                  >
                    <span className="itin-time">
                      {fmtTime(item.startMin!)}
                      <small>{fmtDur(item.durationMin)}</small>
                    </span>
                    <span className={`chip sm k-${item.kind}`}>
                      <Icon size="0.75rem" strokeWidth={2.3} aria-hidden />
                    </span>
                    <span className="itin-what">
                      <span className="itin-title">
                        {landing ? (
                          <>
                            {landing.who} {landing.verb} {landing.where}
                          </>
                        ) : (
                          item.title
                        )}
                      </span>
                      {place && (
                        <small>
                          <span className="narrow-only">{place.area ?? place.name}</span>
                          <span className="wide-only">{place.area && !place.name.includes(place.area) ? `${place.name}, ${place.area}` : place.name}</span>
                        </small>
                      )}
                    </span>
                    <span className="itin-flags">
                      {people.length > 0 && (
                        <span className="mini-avatars" title={people.map((x) => x.name).join(', ')}>
                          {people.map((x) => (
                            <span key={x.id} style={{ background: x.color }}>
                              {x.name[0]}
                            </span>
                          ))}
                        </span>
                      )}
                      {item.attachments?.length ? <Paperclip size="0.7rem" aria-label="Has attachments" /> : null}
                      {item.locked && <Lock size="0.7rem" aria-label="Booked" />}
                    </span>
                  </button>
                </div>
              );
  }
}
