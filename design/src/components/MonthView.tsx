import { useLayoutEffect, useRef } from 'react';
import { useDraggable, useDroppable } from '@dnd-kit/core';
import { Lock } from 'lucide-react';
import type { Item, TripState } from '../types';
import { WEEK_STARTS_ON, addDays, addMonths, fmtMonth, fmtTime, inTrip, monthOf, monthWeeks, today } from '../time';
import { cityFor, dayModel, isEveryone, travelersOf } from '../model';

interface Common {
  state: TripState;
  allDays: string[];
  selected: string | null;
  hovered: string | null;
  onSelect: (id: string) => void;
  onHover: (id: string | null) => void;
  onOpenDay: (day: string) => void;
}

const ALL_WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MAX_PILLS = 5;

/**
 * Overview: the trip's weeks only (empty weeks dropped), a page of 4 at a time,
 * running straight across month boundaries.
 */
export function OverviewView(p: Common & { weeks: string[] }) {
  return (
    <div className="month-scroll" onClick={() => p.onSelect('')}>
      <div className="month overview">
        <Weekdays />
        {p.weeks.flatMap((w, wi) =>
          Array.from({ length: 7 }, (_, i) => addDays(w, i)).map((d, i) => (
            <Cell key={d} day={d} first={wi === 0 && i === 0} {...p} />
          )),
        )}
      </div>
    </div>
  );
}

/** Month: real calendar months for the trip's year(s), scrolled continuously. Opens at the trip. */
export function MonthsView(p: Common & { focusMonth: string }) {
  const ref = useRef<HTMLDivElement>(null);
  const firstMonth = `${p.state.trip.startDate.slice(0, 4)}-01`;
  const lastMonth = `${p.state.trip.endDate.slice(0, 4)}-12`;
  const months: string[] = [];
  for (let m = firstMonth; m <= lastMonth; m = addMonths(m, 1)) months.push(m);

  // Jump to the focused month: instantly on open (the trip's month), smoothly when the arrows move it.
  const opened = useRef(false);
  useLayoutEffect(() => {
    const box = ref.current;
    const el = box?.querySelector<HTMLElement>(`[data-month="${p.focusMonth}"]`);
    if (!box || !el) return;
    const top = el.getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop - 8;
    box.scrollTo({ top, behavior: opened.current ? 'smooth' : 'auto' });
    opened.current = true;
  }, [p.focusMonth]);

  return (
    <div className="month-scroll months" ref={ref} onClick={() => p.onSelect('')}>
      {months.map((m) => (
        <section key={m} data-month={m} className="month-block">
          <h2 className={m === monthOf(p.state.trip.startDate) || m === monthOf(p.state.trip.endDate) ? 'has-trip' : ''}>{fmtMonth(m)}</h2>
          <div className="month">
            <Weekdays />
            {monthWeeks(m).flatMap((w) =>
              Array.from({ length: 7 }, (_, i) => addDays(w, i)).map((d) =>
                monthOf(d) === m ? <Cell key={d} day={d} first={false} labelMonth={false} {...p} /> : <div key={d} className="mcell blank" />,
              ),
            )}
          </div>
        </section>
      ))}
    </div>
  );
}

function Weekdays() {
  return (
    <>
      {Array.from({ length: 7 }, (_, i) => ALL_WEEKDAYS[(i + WEEK_STARTS_ON) % 7]).map((w) => (
        <div key={w} className="month-dow">
          {w}
        </div>
      ))}
    </>
  );
}

function Cell({
  day, first, labelMonth = true, state, allDays, selected, hovered, onSelect, onHover, onOpenDay,
}: Common & { day: string; first: boolean; labelMonth?: boolean }) {
  const idx = allDays.indexOf(day);
  const trip = inTrip(state.trip, day);
  const { setNodeRef, isOver } = useDroppable({ id: `day:${day}`, data: { day, month: true }, disabled: !trip });
  const m = dayModel(state, day);
  const items = m.placed.map((x) => x.item);
  const warn = trip && (m.gaps.some((g) => g.warn) || m.conflicts.size > 0);
  const cls = ['mcell', trip ? 'trip' : '', isOver ? 'over' : '', day === today() ? 'today' : ''].filter(Boolean).join(' ');
  // Name the month where it changes (and in the first cell), since Overview pages run across months.
  const showMonth = labelMonth && (first || day.endsWith('-01'));
  const monthName = new Date(`${day}T00:00:00Z`).toLocaleDateString('en-GB', { month: 'short', timeZone: 'UTC' });

  return (
    <div ref={setNodeRef} className={cls}>
      <button
        className="mcell-head"
        onClick={(e) => {
          e.stopPropagation();
          if (trip) onOpenDay(day);
        }}
        disabled={!trip}
      >
        <span className="mcell-num">
          {Number(day.slice(8))}
          {showMonth && <span className="mcell-month"> {monthName}</span>}
        </span>
        {trip && (
          <span className="mcell-sub">
            Day {idx + 1}
            {cityFor(state, day) ? ` · ${cityFor(state, day)}` : ''}
          </span>
        )}
        {warn && <span className="mcell-warn" title="Something here needs checking" />}
      </button>
      {items.slice(0, MAX_PILLS).map((it) => (
        <Pill
          key={it.id}
          item={it}
          state={state}
          outside={!trip}
          selected={selected === it.id}
          linked={hovered === it.id}
          onSelect={onSelect}
          onHover={onHover}
        />
      ))}
      {items.length > MAX_PILLS && (
        <button
          className="mcell-more"
          onClick={(e) => {
            e.stopPropagation();
            onOpenDay(day);
          }}
        >
          +{items.length - MAX_PILLS} more
        </button>
      )}
    </div>
  );
}

function Pill({
  item, state, outside, selected, linked, onSelect, onHover,
}: {
  item: Item; state: TripState; outside: boolean; selected: boolean; linked: boolean;
  onSelect: (id: string) => void; onHover: (id: string | null) => void;
}) {
  const { setNodeRef, listeners, attributes, isDragging } = useDraggable({ id: `item:${item.id}`, data: { itemId: item.id }, disabled: item.locked });
  const who = travelersOf(state, item);
  const names = isEveryone(state, who) ? null : state.members.filter((m) => who.includes(m.id)).map((m) => m.name[0]).join('');
  return (
    <div
      ref={setNodeRef}
      data-pill={item.id}
      className={`mpill k-${item.kind}${selected ? ' selected' : ''}${linked ? ' linked' : ''}${isDragging ? ' dragging' : ''}${outside ? ' outside' : ''}`}
      title={outside ? 'Outside the trip dates' : undefined}
      onClick={(e) => {
        e.stopPropagation();
        onSelect(item.id);
      }}
      onMouseEnter={() => onHover(item.id)}
      onMouseLeave={() => onHover(null)}
      {...listeners}
      {...attributes}
    >
      <span className="mpill-dot" />
      <span className="mpill-time">{fmtTime(item.startMin!)}</span>
      <span className="mpill-title">{item.title}</span>
      {names && <span className="mpill-who">{names}</span>}
      {item.locked && <Lock size="0.6rem" strokeWidth={2.6} />}
    </div>
  );
}
