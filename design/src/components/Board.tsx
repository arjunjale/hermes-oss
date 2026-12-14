import { useLayoutEffect, useMemo, useRef, useState } from 'react';
import { useDroppable } from '@dnd-kit/core';
import { AnimatePresence, motion } from 'framer-motion';
import { ArrowRight, ArrowUp, BedDouble, Clock, Footprints, Globe2, Plane, Sparkles, TrainFront, TriangleAlert } from 'lucide-react';
import type { TripState } from '../types';
import type { Action } from '../store';
import { DAY_END, DAY_START, END_HOUR, START_HOUR, clamp, fmtDay, fmtDur, fmtTime, remPx, snap } from '../time';
import { SOURCE_LABEL, cityFor, dayModel, gapBreakdown, gapLabel, lateLabel, hotels, isEveryone, lastNight, legKey, travelersOf, type Gap, type Placed, scheduledOn } from '../model';
import { Block, laneStyle } from './Block';
import { dayZones, journeyPieces, localNote, manyZones, splits, viewer, zoneMarks, zoneOf } from '../dayzones';
import { mergeLandings, shortName } from '../journey';
import { ALL_ZONES, msToZoned, zoneAbbr, zoneCity } from '../zones';
import { Dropdown } from './Dropdown';
import { useSync } from '../store';

export interface Preview {
  day: string;
  startMin: number;
}

interface Props {
  state: TripState;
  /** Days on screen (the current view's window). */
  days: string[];
  /** All trip days, for "Day N" numbering. */
  allDays: string[];
  hourRem: number;
  selected: string | null;
  hovered: string | null;
  /** A tight connection hovered in the side panel: lifts both plans and tilts its warning. */
  tight?: { key: string; from: string; to: string } | null;
  dragId: string | null;
  preview: Preview | null;
  settling: string | null;
  onSelect: (id: string | null) => void;
  onHover: (id: string | null) => void;
  /** Open the composer for a slot. Never creates anything by itself. */
  onCompose: (day: string, startMin: number, durationMin: number) => void;
  /** Open the travel editor for a leg (`from>to`). */
  onOpenLeg: (key: string) => void;
  /** "Ask AI" for every leg on a day. */
  onAskDay?: (day: string) => void; // absent when AI help is off
  askingDay: string | null;
  /** The public page: no travel times, connection warnings or clashes, just the plans. */
  quiet?: boolean;
  dispatch: (a: Action) => void;
  /** Days that fit across the screen (1, 3 or 7): the strip scrolls sideways and snaps to whole days. */
  span?: number;
  /** The first day on screen; changing it from outside scrolls there. */
  cursor?: string;
  onCursor?: (day: string) => void;
}

export function Board(props: Props) {
  const { state, days, hourRem, span } = props;
  // Columns sized so exactly `span` days fit beside the hour rail (never narrower than readable).
  const scroller = useRef<HTMLDivElement | null>(null);
  const [width, setWidth] = useState(0);
  useLayoutEffect(() => {
    const el = scroller.current;
    if (!el) return;
    const ro = new ResizeObserver(() => setWidth(el.clientWidth));
    ro.observe(el);
    setWidth(el.clientWidth);
    return () => ro.disconnect();
  }, []);
  const rem = remPx();
  const colPx = span && width ? Math.max(rem * (span >= 7 ? 6.5 : span >= 3 ? 9 : 12), (width - rem * 3.25) / span) : 0;
  // Follow the cursor: scroll to it when it changes from outside (calendar, a jump, a new view);
  // report the first whole day on screen when scrolling settles.
  const reported = useRef<string | undefined>(undefined);
  const placed = useRef('');
  useLayoutEffect(() => {
    const el = scroller.current;
    if (!el || !colPx || !props.cursor) return;
    const key = `${span}:${Math.round(colPx)}`;
    if (props.cursor === reported.current && placed.current === key) return;
    const i = Math.max(0, days.indexOf(props.cursor));
    el.scrollTo({ left: i * colPx, behavior: placed.current === key ? 'smooth' : 'auto' });
    reported.current = props.cursor;
    placed.current = key;
  }, [props.cursor, colPx, span, days]);
  // Synced mode (browsers with scroll-driven animations): the scroller is masked over the hour
  // rail and the header, and the day headers and hour labels sit on their own layers that the
  // browser moves in step with the scroll. Nothing can show through them mid-scroll, unlike
  // clipping in a scroll handler, which runs a frame or two behind.
  const synced = SYNCED && colPx > 0;
  const head = useRef<HTMLDivElement | null>(null);
  const [headH, setHeadH] = useState(0);
  const [maxX, setMaxX] = useState(0);
  const [maxY, setMaxY] = useState(0);
  // The scroll ranges the layers map onto. Re-measured on any size change, for a moment after
  // (layout settles over a few frames while panels animate), and whenever a scroll settles.
  const measure = () => {
    const el = scroller.current;
    if (!el) return;
    setHeadH(head.current?.offsetHeight ?? 0);
    setMaxX(Math.max(0, el.scrollWidth - el.clientWidth));
    setMaxY(Math.max(0, el.scrollHeight - el.clientHeight));
  };
  useLayoutEffect(() => {
    const el = scroller.current;
    if (!synced || !el) return;
    let raf = 0;
    const until = performance.now() + 1200;
    const settleMeasure = () => {
      measure();
      if (performance.now() < until) raf = requestAnimationFrame(settleMeasure);
    };
    const ro = new ResizeObserver(() => {
      cancelAnimationFrame(raf);
      settleMeasure();
    });
    ro.observe(el);
    if (el.firstElementChild) ro.observe(el.firstElementChild);
    if (head.current) ro.observe(head.current);
    settleMeasure();
    return () => {
      ro.disconnect();
      cancelAnimationFrame(raf);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [synced, days.length, colPx, hourRem, width]);
  const settle = useRef(0);
  const onSettled = (el: HTMLElement) => {
    if (!colPx || !props.onCursor) return;
    const i = Math.min(days.length - 1, Math.max(0, Math.round(el.scrollLeft / colPx)));
    const d = days[i];
    if (d && d !== reported.current) {
      reported.current = d;
      props.onCursor(d);
    }
  };
  const hours = Array.from({ length: END_HOUR - START_HOUR }, (_, i) => START_HOUR + i);
  const colHeight = (END_HOUR - START_HOUR) * hourRem;

  // Clip each hotel's nights to the visible window.
  const first = days[0];
  const last = days[days.length - 1];
  const stays = hotels(state)
    .map((h) => {
      const fromDay = h.startDate > first ? h.startDate : first;
      const toDay = lastNight(h) < last ? lastNight(h) : last;
      if (!h.startDate || fromDay > toDay) return null;
      const from = days.indexOf(fromDay);
      const to = days.indexOf(toDay);
      return { h, from, to, nights: to - from + 1 };
    })
    .filter((x) => x != null);

  const headCells = (
    <>
      {days.map((d, i) => {
        const f = fmtDay(d);
        return (
          <div key={d} className="day-head" style={{ gridRow: 1, gridColumn: i + 2 }}>
            {props.onAskDay && (
              <button
                className={`ask-day${props.askingDay === d ? ' busy' : ''}`}
                onClick={() => props.onAskDay?.(d)}
                disabled={props.askingDay === d}
                title="Ask the AI for the travel times on this day"
                aria-label="Ask the AI for travel times"
              >
                <Sparkles size="0.8rem" className={props.askingDay === d ? 'spin' : ''} />
              </button>
            )}
            <div className="day-kicker">
              {f.weekday} <span>· Day {props.allDays.indexOf(d) + 1}</span>
              <DayZone state={state} day={d} dispatch={props.dispatch} />
            </div>
            <div className="day-title">
              <span className="day-date">{f.date}</span>
              <span className="day-city">{cityFor(state, d)}</span>
            </div>
          </div>
        );
      })}
      <div className="stay-lane" style={{ gridRow: 2, gridColumn: `2 / ${days.length + 2}` }} />
      {stays.map(({ h, from, to, nights }) => (
        <div
          key={h.id}
          className="stay"
          style={{ gridRow: 2, gridColumn: `${from + 2} / ${to + 3}` }}
          title={`${h.title}: in ${h.startTime ?? ''}, out ${h.endDate} ${h.endTime ?? ''}`}
        >
          <BedDouble size="0.8rem" aria-hidden />
          <span className="t">{h.title}</span>
          <span className="n">{nights}n</span>
        </div>
      ))}
    </>
  );
  const hourLabels = hours.slice(1).map((h) => (
    <div key={h} className="hour-label" style={{ top: `${(h - START_HOUR) * hourRem}rem` }}>
      {String(h).padStart(2, '0')}:00
    </div>
  ));
  const columns = colPx ? `3.25rem repeat(${days.length}, ${colPx}px)` : `3.25rem repeat(${days.length}, minmax(${days.length > 3 ? 12.5 : 16}rem, 1fr))`;

  return (
    <div
      className={`board-frame${synced ? ' synced' : ''}`}
      style={
        synced
          ? ({ '--head-h': `${headH}px`, '--max-x': `${maxX}px`, '--max-y': `${maxY}px` } as React.CSSProperties)
          : undefined
      }
    >
    <div
      className={`board-scroll${span ? ` strip span-${span}` : ''}`}
      ref={(el) => {
        scroller.current = el;
        keepScroll(el, synced);
      }}
      onScroll={(e) => {
        const el = e.currentTarget;
        lastScrollTop = el.scrollTop;
        el.classList.toggle('scrolled-x', el.scrollLeft > 0);
        if (!synced) clipUnderRail(el);
        window.clearTimeout(settle.current);
        settle.current = window.setTimeout(() => {
          onSettled(el);
          if (synced) measure();
        }, 140);
      }}
      onClick={() => props.onSelect(null)}
    >
      <div
        className={`board${props.dragId ? ' is-dragging' : ''}`}
        style={{ gridTemplateColumns: columns, ['--hour' as string]: `${hourRem}rem` }}
      >
        {synced ? (
          <div className="head-spacer" style={{ gridRow: '1 / 3', gridColumn: '1 / -1', height: `${headH}px` }} />
        ) : (
          <>
            <div className="corner" style={{ gridRow: '1 / 3', gridColumn: 1 }} />
            {headCells}
          </>
        )}

        <div className="gutter" style={{ gridRow: 3, gridColumn: 1, height: `${colHeight}rem` }}>
          {!synced && hourLabels}
        </div>
        {days.map((d, i) => (
          <DayColumn key={d} day={d} col={i + 2} height={colHeight} {...props} />
        ))}
      </div>
    </div>
    {synced && (
      <>
        <div className="head-clip">
          <div ref={head} className="board head-track" style={{ gridTemplateColumns: columns }}>
            <div className="corner-space" style={{ gridRow: '1 / 3', gridColumn: 1 }} />
            {headCells}
          </div>
        </div>
        <div className="rail-clip">
          <div className="rail-track" style={{ height: `${colHeight}rem` }}>
            {hourLabels}
          </div>
        </div>
      </>
    )}
    </div>
  );
}

function DayColumn({
  day, col, height, state, hourRem, selected, hovered, tight, dragId, preview, settling, onSelect, onHover, onCompose, onOpenLeg, quiet, dispatch,
}: Props & { day: string; col: number; height: number }) {
  const { setNodeRef, isOver } = useDroppable({ id: `day:${day}`, data: { day } });
  // People on the same flight: one landing card ("Sam & Noor land at LHR").
  const merged = useMemo(() => mergeLandings(state, scheduledOn(state, day)), [state, day]);
  const model = useMemo(() => dayModel(state, day, merged.hidden), [state, day, merged]);
  const dragItem = dragId ? state.items[dragId] : null;
  const ghost = preview?.day === day && dragItem ? preview : null;
  const [draft, setDraft] = useState<{ a: number; b: number } | null>(null);
  // Where the time zone changes in this day, and plans whose own clock differs from the board's.
  const who = viewer();
  const marks = useMemo(() => zoneMarks(state, day, DAY_START), [state, day, who]);
  // Flights and trains drawn whole: every leg and layover that falls on this day.
  const pieces = useMemo(() => journeyPieces(state, day), [state, day, who]);
  const noteFor = (min: number | null) => {
    if (min == null) return undefined;
    const n = localNote(state, day, min);
    return n ? `${fmtTime(n.min)} ${n.city}` : undefined;
  };

  // Press and drag on empty time to sketch a slot; release opens the composer.
  // A plain click does nothing, so stray clicks can't create plans.
  const onPointerDown = (e: React.PointerEvent<HTMLDivElement>) => {
    if (e.button !== 0 || e.pointerType !== 'mouse') return;
    if ((e.target as HTMLElement).closest('.block, .travel, .pad-label')) return;
    e.preventDefault();
    const top = e.currentTarget.getBoundingClientRect().top;
    const px = remPx() * hourRem;
    const toMin = (y: number) => DAY_START + ((y - top) / px) * 60;
    const m0 = clamp(Math.floor(toMin(e.clientY) / 15) * 15, DAY_START, DAY_END - 15);
    const y0 = e.clientY;
    let cur: { a: number; b: number } | null = null;
    const move = (ev: PointerEvent) => {
      if (!cur && Math.abs(ev.clientY - y0) < 6) return;
      const m1 = clamp(snap(toMin(ev.clientY)), DAY_START, DAY_END);
      cur = m1 >= m0 ? { a: m0, b: Math.max(m0 + 15, m1) } : { a: m1, b: m0 + 15 };
      setDraft(cur);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      setDraft(null);
      if (cur) onCompose(day, cur.a, cur.b - cur.a);
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
  };

  return (
    <div
      ref={setNodeRef}
      data-col={day}
      className={`day-col${isOver ? ' over' : ''}`}
      style={{ gridRow: 3, gridColumn: col, height: `${height}rem` }}
      onPointerDown={onPointerDown}
      onDoubleClick={(e) => {
        if ((e.target as HTMLElement).closest('.block, .travel, .pad-label')) return;
        const rect = e.currentTarget.getBoundingClientRect();
        const min = DAY_START + ((e.clientY - rect.top) / (remPx() * hourRem)) * 60;
        onCompose(day, clamp(snap(min - 30), DAY_START, DAY_END - 60), 60);
      }}
    >
      {draft && (
        <div
          className="draft"
          style={{
            top: `${((draft.a - DAY_START) / 60) * hourRem}rem`,
            height: `${((draft.b - draft.a) / 60) * hourRem - 0.125}rem`,
          }}
        >
          <span>
            {fmtTime(draft.a)} – {fmtTime(draft.b)}
          </span>
        </div>
      )}
      {model.placed.map(({ item, lane, lanes }) => (
        <Block
          key={item.id}
          item={item}
          place={item.placeId ? state.places[item.placeId] : undefined}
          booking={item.bookingId ? state.bookings[item.bookingId] : undefined}
          travelers={subset(state, item)}
          lane={lane}
          lanes={lanes}
          hourRem={hourRem}
          selected={selected === item.id}
          linked={hovered === item.id || tight?.from === item.id || tight?.to === item.id}
          still={tight?.from === item.id || tight?.to === item.id}
          onHover={onHover}
          settling={settling === item.id}
          conflict={!quiet && model.conflicts.has(item.id)}
          onSelect={onSelect}
          dispatch={dispatch}
          zoneNote={noteFor(item.startMin)}
          landing={quiet ? null : merged.labels.get(item.id) ?? null}
        />
      ))}

      {pieces.map((p, i) => {
        const a = clamp(p.start, DAY_START, DAY_END);
        const b = clamp(p.end, DAY_START, DAY_END);
        if (b - a < 1) return null;
        const zone = zoneOf(state, day);
        const local = (ms: number, tz: string) => `${fmtTime(msToZoned(ms, tz).min)}${tz !== zone ? ` ${zoneAbbr(tz, day)}` : ''}`;
        const train = state.bookings[p.bookingId]?.type === 'train';
        const tall = ((b - a) / 60) * hourRem >= 2.4;
        return (
          <div
            key={`${p.bookingId}-${i}`}
            className={`journey-piece ${p.kind}${p.before ? ' from-before' : ''}${p.after ? ' to-after' : ''}${tall ? '' : ' short'}`}
            style={{ top: `${((a - DAY_START) / 60) * hourRem}rem`, height: `${((b - a) / 60) * hourRem - 0.125}rem` }}
            onClick={(e) => {
              e.stopPropagation();
              if (p.itemId) onSelect(p.itemId);
            }}
            title={p.kind === 'leg' ? `${p.number}: ${p.from} ${local(p.depMs, p.fromTz)} to ${p.to} ${local(p.arrMs, p.toTz)}` : `Layover in ${p.from}`}
          >
            {p.kind === 'leg' ? (
              <>
                <span className="jp-title">
                  {train ? <TrainFront size="0.75rem" strokeWidth={2.4} /> : <Plane size="0.75rem" strokeWidth={2.4} />}
                  {p.number}
                </span>
                <span className="jp-route">
                  {shortName(p.from)} {local(p.depMs, p.fromTz)} <ArrowRight size="0.65rem" /> {shortName(p.to)} {local(p.arrMs, p.toTz)}
                </span>
                {p.before && <span className="jp-cont">continued from the day before</span>}
                {p.after && <span className="jp-cont end">continues next day</span>}
              </>
            ) : (
              <span className="jp-title">
                <Clock size="0.7rem" strokeWidth={2.4} /> Layover {fmtDur(Math.round((p.arrMs - p.depMs) / 60000))} · {shortName(p.from)}
              </span>
            )}
          </div>
        );
      })}

      {marks.map((m) => (
        <div
          key={`${m.kind}${m.min}`}
          className={`zone-mark zm-${m.kind}${m.top ? ' zm-top' : ''}`}
          style={{ top: `${((clamp(m.min, DAY_START, DAY_END) - DAY_START) / 60) * hourRem}rem` }}
          title={m.kind === 'switch' ? `From here, times are ${m.label}${m.jump ? ` (${m.jump})` : ''}` : `Plans above this line happened on ${m.label.replace(' above', '')}; their own clock is shown on them`}
        >
          <span>
            {m.kind === 'switch' ? <Globe2 size="0.7rem" strokeWidth={2.4} /> : <ArrowUp size="0.7rem" strokeWidth={2.4} />}
            {m.label}
            {m.jump && <b>{m.jump}</b>}
          </span>
        </div>
      ))}

      {!dragId &&
        !quiet &&
        model.gaps.map((g) => (
          <Travel key={`${g.fromId}-${g.toId}`} gap={g} hot={tight?.key === legKey(g.fromId, g.toId)} hourRem={hourRem} state={state} placed={model.placed} onOpen={onOpenLeg} />
        ))}

      <AnimatePresence>
        {ghost && dragItem && (
          <motion.div
            className={`ghost k-${dragItem.kind}`}
            initial={{ opacity: 0 }}
            animate={{ opacity: 1, top: `${((ghost.startMin - DAY_START) / 60) * hourRem}rem` }}
            exit={{ opacity: 0 }}
            transition={{ type: 'spring', stiffness: 700, damping: 45 }}
            style={{ height: `${(dragItem.durationMin / 60) * hourRem - 0.125}rem` }}
          >
            <span>{fmtTime(ghost.startMin)}</span>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}

function subset(state: TripState, item: TripState['items'][string]) {
  const ids = travelersOf(state, item);
  return isEveryone(state, ids) ? undefined : state.members.filter((m) => ids.includes(m.id));
}

// The vertical scroll survives the calendar card being swapped (moving between weeks).
let lastScrollTop: number | null = null;
const keepScroll = (el: HTMLDivElement | null, synced = false) => {
  if (!el) return;
  if (lastScrollTop != null && el.dataset.restored !== '1') {
    el.scrollTop = lastScrollTop;
    el.dataset.restored = '1';
  }
  if (!synced) requestAnimationFrame(() => clipUnderRail(el));
};

/** Scroll-driven animations (Chrome, Edge, Safari 26): layers that move with a scroller on the compositor. */
const SYNCED = typeof CSS !== 'undefined' && CSS.supports('animation-timeline: scroll()') && CSS.supports('timeline-scope: --a');

/**
 * The hour rail and the day header are clear (the card's glass shows through), so nothing may
 * pass under them: while scrolling, each day column is trimmed where it meets the rail or the
 * header, and each day header and hotel bar where it meets the corner. Outside those edges the
 * clip stays loose so hover lift and shadows aren't cut.
 */
function clipUnderRail(scroller: HTMLElement) {
  const corner = scroller.querySelector<HTMLElement>('.corner')?.getBoundingClientRect();
  if (!corner) return;
  const loose = -200;
  scroller.querySelectorAll<HTMLElement>('.day-col').forEach((c) => {
    const r = c.getBoundingClientRect();
    const left = corner.right - r.left;
    const top = corner.bottom - r.top;
    c.style.clipPath = left > 0 || top > 0 ? `inset(${top > 0 ? top : loose}px ${loose}px ${loose}px ${left > 0 ? left : loose}px)` : '';
  });
  scroller.querySelectorAll<HTMLElement>('.day-head, .stay').forEach((c) => {
    const left = corner.right - c.getBoundingClientRect().left;
    c.style.clipPath = left > 0 ? `inset(${loose}px ${loose}px ${loose}px ${left}px)` : '';
  });
}

const top = (min: number, hourRem: number) => ((min - DAY_START) / 60) * hourRem;

/**
 * Time between two blocks. Travel time is revealed on hover. Padding (airport time, arriving
 * early) stays invisible until a connection doesn't fit; then the bands show where time runs out.
 */
function Travel({
  gap, hot, hourRem, state, placed, onOpen,
}: { gap: Gap; hot?: boolean; hourRem: number; state: TripState; placed: Placed[]; onOpen: (key: string) => void }) {
  const lane = (id: string) => {
    const p = placed.find((x) => x.item.id === id);
    return laneStyle(p?.lane ?? 0, p?.lanes ?? 1);
  };
  const key = legKey(gap.fromId, gap.toId);
  const open = (e: React.MouseEvent) => {
    e.stopPropagation();
    onOpen(key);
  };
  // Clicks on travel labels must not start a drag or sketch a new plan.
  const stop = { onPointerDown: (e: React.PointerEvent) => e.stopPropagation(), onMouseDown: (e: React.MouseEvent) => e.stopPropagation() };
  if (!gap.warn && gap.late > 0) {
    // Getting to a window (hotel check-in) after it opens is fine: a quiet note, not a warning.
    const to = state.items[gap.toId];
    return (
      <>
        {gap.travel && <TravelChip gap={gap} hourRem={hourRem} state={state} legKeyStr={key} open={open} stop={stop} />}
        {to?.startMin != null && (
          <button
            data-leg={key}
            className="late-note"
            style={{ top: `${top(to.startMin, hourRem) + 0.2}rem`, ...lane(gap.toId) }}
            title={gapBreakdown(state, gap)}
            onClick={open}
            {...stop}
          >
            <Clock size="0.62rem" strokeWidth={2.4} aria-hidden /> {lateLabel(state, gap)}
          </button>
        )}
      </>
    );
  }
  if (!gap.warn) {
    if (!gap.travel) return null;
    return <TravelChip gap={gap} hourRem={hourRem} state={state} legKeyStr={key} open={open} stop={stop} />;
  }
  const after = Math.max(0, gap.freeAt - gap.startMin);
  const before = gap.window ? 0 : gap.padBefore + (gap.travel?.minutes ?? 0);
  const to = state.items[gap.toId];
  const thin = (min: number) => (min / 60) * hourRem < 1.3;
  // The warning text rides on the "leave by" band; a separate pill only when there is no band.
  return (
    <>
      {after > 0 && (
        <div
          className={`pad-band${thin(after) ? ' thin' : ''}`}
          style={{ top: `${top(gap.startMin, hourRem)}rem`, height: `${(after / 60) * hourRem}rem`, ...lane(gap.fromId) }}
          title={gapBreakdown(state, gap)}
        >
          <span>+{fmtDur(after)}</span>
        </div>
      )}
      {before > 0 && to?.startMin != null ? (
        <div
          className={`pad-band before${thin(before) ? ' thin' : ''}`}
          style={{ top: `${top(to.startMin - before, hourRem)}rem`, height: `${(before / 60) * hourRem}rem`, ...lane(gap.toId) }}
          title={gapBreakdown(state, gap)}
        >
          <button data-leg={key} className={`pad-label${hot ? ' hot' : ''}`} onClick={open} {...stop}>
            <TriangleAlert size="0.62rem" strokeWidth={2.6} aria-hidden /> {gapLabel(state, gap)}
          </button>
        </div>
      ) : (
        <button
          data-leg={key}
          className={`travel warn${hot ? ' hot' : ''}`}
          style={{ top: `${top(gap.startMin + Math.max(gap.gapMin, 0) / 2, hourRem)}rem` }}
          title={gapBreakdown(state, gap)}
          onClick={open}
          {...stop}
        >
          <TriangleAlert size="0.72rem" strokeWidth={2.2} aria-hidden />
          <span>{gapLabel(state, gap)}</span>
        </button>
      )}
    </>
  );
}

function TravelChip({
  gap, hourRem, state, legKeyStr, open, stop,
}: {
  gap: Gap;
  hourRem: number;
  state: TripState;
  legKeyStr: string;
  open: (e: React.MouseEvent) => void;
  stop: { onPointerDown: (e: React.PointerEvent) => void; onMouseDown: (e: React.MouseEvent) => void };
}) {
  if (!gap.travel) return null;
  const Icon = gap.travel.mode === 'walk' ? Footprints : TrainFront;
  const src = gap.travel.source;
  return (
    <button
      data-leg={legKeyStr}
      className={`travel src-${src}`}
      style={{ top: `${top(gap.startMin + Math.max(0, gap.gapMin) / 2, hourRem)}rem` }}
      title={gapBreakdown(state, gap)}
      onClick={open}
      {...stop}
    >
      <Icon size="0.72rem" strokeWidth={2.2} aria-hidden />
      <span>
        {src === 'estimate' ? '~' : ''}
        {gap.travel.minutes} min
      </span>
      <span className="travel-src">{SOURCE_LABEL[src]}</span>
    </button>
  );
}

const ZONE_OPTIONS = ALL_ZONES.map((z) => ({ value: z, label: z.replace(/_/g, ' '), group: 'Set this day to' }));

/**
 * The day's time zone in its header ("GMT", or "GMT → TRT" when a ride changes it mid-day).
 * Trip admins can set a day by hand; "Automatic" follows landings and hotels.
 */
function DayZone({ state, day, dispatch }: { state: TripState; day: string; dispatch: (a: Action) => void }) {
  const { session } = useSync();
  const admin = !!session.can?.manageTrip;
  const show = admin || manyZones(state);
  const sp = splits(state)[day];
  const zone = zoneOf(state, day);
  const label = sp ? `${zoneAbbr(sp.from, day)} \u2192 ${zoneAbbr(sp.to, day)}` : zoneAbbr(zone, day);
  const set = state.trip.dayZones?.[day] ?? '';
  const options = useMemo(() => {
    if (!admin) return [];
    const others = { ...(state.trip.dayZones ?? {}) };
    delete others[day];
    const auto = dayZones({ ...state, trip: { ...state.trip, dayZones: others } })[day];
    return [
      { value: '', label: `Automatic: ${zoneCity(auto)} (from landings and hotels)`, short: label, group: 'This day' },
      ...ZONE_OPTIONS.map((o) => (o.value === set ? { ...o, short: label } : o)),
    ];
  }, [admin, state, day, set, label, viewer()]);
  if (!show) return null;
  const title = sp ? `Changes time zone during the day: ${zoneCity(sp.from)} until the ride, then ${zoneCity(sp.to)}` : `Times on this day are ${zoneCity(zone)} time`;
  if (!admin) return <span className="day-zone" title={title}>{label}</span>;
  return (
    <span className={`day-zone-pick${set ? ' set' : ''}`} title={title}>
      <Dropdown
        label="Time zone for this day"
        search
        minWidth={17}
        value={set}
        options={options}
        onChange={(v) => {
          const next = { ...(state.trip.dayZones ?? {}) };
          if (v) next[day] = v;
          else delete next[day];
          dispatch({ type: 'updateTrip', patch: { dayZones: next } });
        }}
      />
    </span>
  );
}
