import { useState } from 'react';
import { useDraggable } from '@dnd-kit/core';
import { motion } from 'framer-motion';
import { Lock, Paperclip, PlaneLanding, TrainFront } from 'lucide-react';
import type { Booking, Item, Member, Place } from '../types';
import { DAY_END, DAY_START, SNAP, clamp, fmtDur, fmtTime, remPx, snap } from '../time';
import type { Action } from '../store';
import { iconFor } from '../kinds';

interface Props {
  item: Item;
  place?: Place;
  booking?: Booking;
  /** Set only when the plan is not for everyone (e.g. one person's flight). */
  travelers?: Member[];
  lane: number;
  lanes: number;
  hourRem: number;
  selected: boolean;
  linked: boolean;
  /** Lifted without the circling tilt (both ends of a hovered tight connection). */
  still?: boolean;
  onHover: (id: string | null) => void;
  settling: boolean;
  conflict: boolean;
  /** Its own local time when that differs from the board's clock (before a hop west): "09:00 Paris". */
  zoneNote?: string;
  /** A landing card: "Sam lands at LHR" (journey.ts). */
  landing?: { who: string; verb: string; where: string; train: boolean } | null;
  onSelect: (id: string) => void;
  dispatch: (a: Action) => void;
}

export const spring = { type: 'spring', stiffness: 520, damping: 42, mass: 0.8 } as const;

// dnd-kit's Mouse/Touch sensors listen on mousedown/touchstart; resize handles must not start a drag.
const stopSensors = {
  onMouseDown: (e: React.MouseEvent) => e.stopPropagation(),
  onTouchStart: (e: React.TouchEvent) => e.stopPropagation(),
};

/** Vertical breathing room between back-to-back blocks. */
const GAP_REM = 0.125;
/** Horizontal inset of blocks inside a day column. */
const INSET = 0.3;

export function Block({ item, place, booking, travelers, lane, lanes, hourRem, selected, linked, still, onHover, settling, conflict, onSelect, dispatch, zoneNote, landing }: Props) {
  const { setNodeRef, listeners, attributes, isDragging } = useDraggable({
    id: `item:${item.id}`,
    data: { itemId: item.id },
    disabled: item.locked,
  });
  const [live, setLive] = useState<{ startMin: number; durationMin: number } | null>(null);

  const startMin = live?.startMin ?? item.startMin!;
  const durationMin = live?.durationMin ?? item.durationMin;
  const top = ((startMin - DAY_START) / 60) * hourRem;
  const height = (durationMin / 60) * hourRem - GAP_REM;

  const beginResize = (edge: 'top' | 'bottom') => (e: React.PointerEvent) => {
    e.stopPropagation();
    e.preventDefault();
    const y0 = e.clientY;
    const s0 = item.startMin!;
    const d0 = item.durationMin;
    const px = remPx() * hourRem;
    let cur = { startMin: s0, durationMin: d0 };
    const move = (ev: PointerEvent) => {
      const dm = snap(((ev.clientY - y0) / px) * 60);
      if (edge === 'bottom') cur = { startMin: s0, durationMin: clamp(d0 + dm, SNAP, DAY_END - s0) };
      else {
        const ns = clamp(s0 + dm, DAY_START, s0 + d0 - SNAP);
        cur = { startMin: ns, durationMin: s0 + d0 - ns };
      }
      setLive(cur);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      setLive(null);
      if (cur.startMin !== s0 || cur.durationMin !== d0) dispatch({ type: 'resize', id: item.id, ...cur });
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
  };

  const cls = [
    'block',
    `k-${item.kind}`,
    item.locked && 'locked',
    selected && 'selected',
    linked && 'linked',
    still && 'still',
    isDragging && 'dragging',
    live && 'resizing',
    conflict && 'conflict',
    landing && 'landing',
  ].filter(Boolean).join(' ');

  return (
    <motion.div
      ref={setNodeRef}
      data-item={item.id}
      layout={!settling && !live && !isDragging ? 'position' : false}
      transition={spring}
      className={cls}
      style={{
        top: `${top}rem`,
        height: `${height}rem`,
        ...laneStyle(lane, lanes),
      }}
      onClick={(e) => {
        e.stopPropagation();
        onSelect(item.id);
      }}
      onDoubleClick={(e) => e.stopPropagation()}
      onMouseEnter={() => onHover(item.id)}
      onMouseLeave={(e) => {
        onHover(null);
        untilt(e.currentTarget);
      }}
      onPointerMove={(e) => (e.pointerType === 'mouse' && !isDragging && !live ? tilt(e.currentTarget, e.clientX, e.clientY) : undefined)}
      {...listeners}
      {...attributes}
      aria-label={`${item.title}, ${fmtTime(startMin)} for ${fmtDur(durationMin)}`}
    >
      {!item.locked && <div className="handle top" onPointerDown={beginResize('top')} {...stopSensors} />}
      {landing ? (
        <div className="landing-face" title={`${landing.who} ${landing.verb} ${landing.where}`}>
          <span className="landing-ico">{landing.train ? <TrainFront size="0.85rem" strokeWidth={2.2} /> : <PlaneLanding size="0.85rem" strokeWidth={2.2} />}</span>
          <span className="landing-text">
            <b>{landing.who}</b> {landing.verb} <b>{landing.where}</b>
          </span>
        </div>
      ) : (
        <BlockFace item={item} place={place} booking={booking} travelers={travelers} startMin={startMin} durationMin={durationMin} heightRem={height} zoneNote={zoneNote} />
      )}
      {!item.locked && <div className="handle bottom" onPointerDown={beginResize('bottom')} {...stopSensors} />}
    </motion.div>
  );
}

// Hover: the block tilts toward the pointer (3D, a few degrees) with a light following it, like
// cards on the Apple TV home screen. Uses the separate `rotate` property so it doesn't fight the
// layout animation's `transform`; the column's perspective is centred on the block.
const MAX_TILT = 7; // degrees
function tilt(el: HTMLElement, x: number, y: number) {
  if (document.documentElement.classList.contains('reduce-motion') || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const r = el.getBoundingClientRect();
  const px = (x - r.left) / r.width;
  const py = (y - r.top) / r.height;
  const dx = px - 0.5;
  const dy = py - 0.5;
  const mag = Math.min(1, Math.hypot(dx, dy) * 2);
  el.style.setProperty('--mx', `${(px * 100).toFixed(1)}%`);
  el.style.setProperty('--my', `${(py * 100).toFixed(1)}%`);
  el.style.rotate = mag < 0.02 ? '' : `${(-dy).toFixed(3)} ${dx.toFixed(3)} 0 ${(mag * MAX_TILT).toFixed(2)}deg`;
  const col = el.parentElement;
  if (col) col.style.perspectiveOrigin = `${el.offsetLeft + el.offsetWidth / 2}px ${el.offsetTop + el.offsetHeight / 2}px`;
}
function untilt(el: HTMLElement) {
  el.style.rotate = '';
}

/** Horizontal placement of a block (or its padding band) in its lane. */
export function laneStyle(lane: number, lanes: number) {
  const pad = 0.25; // rem between side-by-side lanes
  return {
    left: `calc(${INSET}rem + (100% - ${2 * INSET}rem) * ${lane / lanes} + ${lane ? pad / 2 : 0}rem)`,
    width: `calc((100% - ${2 * INSET}rem) / ${lanes} - ${lanes > 1 ? pad / 2 : 0}rem)`,
  };
}

/** The visual of a block, shared by the board, drag overlay and list. */
export function BlockFace({
  item, place, booking, travelers, startMin, durationMin, heightRem, zoneNote,
}: {
  item: Item; place?: Place; booking?: Booking; travelers?: Member[]; startMin: number | null; durationMin: number; heightRem: number; zoneNote?: string;
}) {
  const Icon = iconFor(item, booking);
  const time = startMin != null ? `${fmtTime(startMin)} – ${fmtTime(startMin + durationMin)}` : fmtDur(durationMin);
  const size = heightRem < 2.7 ? 'xs' : heightRem < 3.8 ? 'sm' : 'md';
  const who = travelers?.length ? (
    <span className="face-who" title={travelers.map((t) => t.name).join(', ')}>
      {travelers.map((t) => (
        <span key={t.id} style={{ background: t.color }}>
          {t.name[0]}
        </span>
      ))}
      {size === 'md' && <em>{travelers.map((t) => t.name).join(', ')}</em>}
    </span>
  ) : null;
  return (
    <div className={`face ${size}`}>
      <div className="face-row">
        <Icon className="face-ico" size="0.875rem" strokeWidth={2.2} aria-hidden />
        <span className="face-title">{item.title}</span>
        {size === 'xs' && (
          <span className="face-time" title={zoneNote ? `${zoneNote} local time` : undefined}>
            {fmtTime(startMin ?? 0)}
            {zoneNote && <span className="zone-note">{zoneNote}</span>}
          </span>
        )}
        {size === 'xs' && who}
        {item.attachments?.length ? (
          <span className="face-clip" title={`${item.attachments.length} attached`}>
            <Paperclip size="0.68rem" strokeWidth={2.4} />
            {size !== 'xs' && item.attachments.length}
          </span>
        ) : null}
        {item.locked && <Lock className="face-lock" size="0.75rem" strokeWidth={2.4} aria-label="Booked" />}
      </div>
      {size !== 'xs' && who}
      {size !== 'xs' && (
        <div className="face-time">
          {time}
          {zoneNote && <span className="zone-note" title="Local time where you were">{zoneNote}</span>}
        </div>
      )}
      {size === 'md' && place && <div className="face-place">{place.area ?? place.name}</div>}
    </div>
  );
}
