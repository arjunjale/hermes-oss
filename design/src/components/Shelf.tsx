import { useEffect, useState } from 'react';
import { useDraggable } from '@dnd-kit/core';
import { AnimatePresence, motion } from 'framer-motion';
import { ArrowUp, CalendarX2, ChevronDown, Paperclip, Plus, TriangleAlert } from 'lucide-react';
import type { Item, TripState } from '../types';
import { useMe, type Action } from '../store';
import { fmtDay, fmtDur, fmtTime } from '../time';
import { dayModel, legKey, outsideTrip, whoLabel } from '../model';
import { iconFor } from '../kinds';
import { getPrefs } from '../settings';
import { spring } from './Block';

interface Props {
  state: TripState;
  selected: string | null;
  onSelect: (id: string) => void;
  onNew: () => void;
  dispatch: (a: Action) => void;
}

export const unplannedOf = (state: TripState) => Object.values(state.items).filter((i) => i.day == null);


/**
 * Plans without a day yet, pinned above the itinerary. Ranked by votes.
 * Drag one onto the board to schedule it; drop a block on the panel to send it back here.
 */
export function Unplanned({ state, selected, onSelect, onNew, dispatch }: Props) {
  // Collapsed on every page load unless the person's preference says otherwise.
  const [open, setOpen] = useState(() => getPrefs().unplannedOpen === true);
  const items = unplannedOf(state).sort((a, b) => b.votes.length - a.votes.length || a.orderKey.localeCompare(b.orderKey));
  const toggle = () => setOpen((o) => !o);
  // A plan opened from elsewhere (e.g. just created) shows its row, so its details can sit beside it.
  useEffect(() => {
    if (selected && items.some((i) => i.id === selected)) setOpen(true);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selected]);

  return (
    <section className={`unplanned${open ? ' open' : ''}`}>
      <header className="unplanned-head">
        <button className="unplanned-toggle" onClick={toggle} aria-expanded={open}>
          <ChevronDown size="0.85rem" className="chev" />
          Unplanned
          <span className="tab-count">{items.length}</span>
        </button>
        <button className="icon-btn sm add-plan" onClick={onNew} title="Add a plan (N)" aria-label="Add a plan">
          <Plus size="0.95rem" />
        </button>
      </header>
      <AnimatePresence initial={false}>
        {open && (
          <motion.div
            className="unplanned-body"
            initial={{ height: 0, opacity: 0 }}
            animate={{ height: 'auto', opacity: 1 }}
            exit={{ height: 0, opacity: 0 }}
            transition={{ type: 'spring', stiffness: 500, damping: 42 }}
          >
            <AnimatePresence initial={false}>
              {items.map((i) => (
                <Idea key={i.id} item={i} state={state} selected={selected === i.id} onSelect={onSelect} dispatch={dispatch} />
              ))}
            </AnimatePresence>
            {!items.length && <p className="empty">Everything has a day. Drag a block here to unplan it.</p>}
          </motion.div>
        )}
      </AnimatePresence>
    </section>
  );
}

/**
 * Plans whose date is outside the trip (the trip dates changed). They keep their date and
 * details; drag one onto a day to bring it back, or onto the panel to unplan it.
 */
export function NotInTrip({ state, selected, onSelect, dispatch }: Omit<Props, 'onNew'>) {
  const items = outsideTrip(state);
  if (!items.length) return null;
  return (
    <section className="unplanned open outside-card">
      <header className="unplanned-head">
        <span className="unplanned-toggle">
          <CalendarX2 size="0.85rem" className="outside-ico" />
          Not in trip
          <span className="tab-count">{items.length}</span>
        </span>
      </header>
      <div className="unplanned-body">
        <AnimatePresence initial={false}>
          {items.map((i) => (
            <Idea
              key={i.id}
              item={i}
              state={state}
              selected={selected === i.id}
              onSelect={onSelect}
              dispatch={dispatch}
              when={`${fmtDay(i.day!).weekday} ${fmtDay(i.day!).date}${i.startMin != null ? ` · ${fmtTime(i.startMin)}` : ''}`}
            />
          ))}
        </AnimatePresence>
      </div>
    </section>
  );
}

function Idea({
  item, state, selected, onSelect, dispatch, when,
}: { item: Item; state: TripState; selected: boolean; onSelect: (id: string) => void; dispatch: (a: Action) => void; when?: string }) {
  const { setNodeRef, listeners, attributes, isDragging } = useDraggable({ id: `item:${item.id}`, data: { itemId: item.id }, disabled: item.locked });
  const place = item.placeId ? state.places[item.placeId] : undefined;
  const { me } = useMe();
  const voted = item.votes.includes(me);
  const voters = item.votes.map((v) => state.members.find((m) => m.id === v)?.name).filter(Boolean).join(', ');
  const where = place?.area ?? (item.city && item.city !== 'Anywhere' ? item.city : undefined);
  return (
    <motion.div
      ref={setNodeRef}
      layout
      transition={spring}
      initial={{ opacity: 0, height: 0 }}
      animate={{ opacity: isDragging ? 0.3 : 1, height: 'auto' }}
      exit={{ opacity: 0, height: 0 }}
      data-idea={item.id}
      className={`idea${selected ? ' selected' : ''}`}
      onClick={() => onSelect(item.id)}
      {...listeners}
      {...attributes}
    >
      <IdeaFace item={item} placeName={where} when={when} />
      <button
        className={`vote${voted ? ' on' : ''}`}
        onClick={(e) => {
          e.stopPropagation();
          dispatch({ type: 'vote', id: item.id, memberId: me });
        }}
        onMouseDown={(e) => e.stopPropagation()}
        onTouchStart={(e) => e.stopPropagation()}
        title={voters ? `Votes: ${voters}` : 'Vote'}
        aria-label={voted ? 'Remove vote' : 'Vote'}
      >
        <ArrowUp size="0.75rem" strokeWidth={2.4} />
        {item.votes.length > 0 && <span>{item.votes.length}</span>}
      </button>
    </motion.div>
  );
}

export function IdeaFace({ item, placeName, when }: { item: Item; placeName?: string; when?: string }) {
  const Icon = iconFor(item);
  return (
    <div className="idea-face">
      <span className={`chip sm k-${item.kind}`}>
        <Icon size="0.75rem" strokeWidth={2.3} aria-hidden />
      </span>
      <div className="idea-text">
        <div className="idea-title">{item.title}</div>
        <div className="idea-meta">
          {when ? <span className="idea-when">{when}</span> : fmtDur(item.durationMin)}
          {placeName ? ` · ${placeName}` : ''}
          {item.attachments?.length ? (
            <span className="clip">
              <Paperclip size="0.62rem" strokeWidth={2.4} />
              {item.attachments.length}
            </span>
          ) : null}
        </div>
      </div>
    </div>
  );
}

/** One tight connection (or overlap) for the side panel card. */
export interface Tight {
  key: string; // `from>to` for a connection (its leg), `a~b` for an overlap
  day: string;
  from: string;
  to: string;
  short?: number; // minutes missing; absent for an overlap
  who: string; // names when it's only some people
}

export function tightConnections(state: TripState, days: string[]): Tight[] {
  const out: Tight[] = [];
  for (const day of days) {
    const m = dayModel(state, day);
    for (const g of m.gaps.filter((x) => x.warn)) {
      out.push({ key: legKey(g.fromId, g.toId), day, from: g.fromId, to: g.toId, short: g.short, who: g.who.length ? whoLabel(state, g.who) : '' });
    }
    // Overlaps: pair up the clashing plans in time order.
    const clash = [...m.conflicts].map((id) => state.items[id]).filter(Boolean).sort((a, b) => a.startMin! - b.startMin!);
    for (let i = 1; i < clash.length; i++) {
      const a = clash[i - 1];
      const b = clash[i];
      if (b.startMin! < a.startMin! + a.durationMin) out.push({ key: `${a.id}~${b.id}`, day, from: a.id, to: b.id, who: '' });
    }
  }
  return out;
}

const SHOWN = 5;

/**
 * "Tight connections": every connection that doesn't fit, and every overlap, across the trip.
 * Hovering a row lifts both plans on the board (and tilts the warning between them); clicking
 * jumps to it.
 */
export function TightConnections({
  state, days, onHover, onOpen,
}: { state: TripState; days: string[]; onHover: (t: Tight | null) => void; onOpen: (t: Tight) => void }) {
  const [all, setAll] = useState(false);
  const [open, setOpen] = useState(() => getPrefs().tightOpen === true);
  const rows = tightConnections(state, days);
  if (!rows.length) return null;
  const shown = all ? rows : rows.slice(0, SHOWN);
  const title = (id: string) => state.items[id]?.title ?? 'a plan';
  return (
    <section className={`unplanned tight-card${open ? ' open' : ''}`}>
      <header className="unplanned-head">
        <button className="unplanned-toggle" onClick={() => setOpen((v) => !v)} aria-expanded={open}>
          <ChevronDown size="0.85rem" className="chev" />
          <TriangleAlert size="0.8rem" className="tight-ico" />
          Tight connections
          <span className="tab-count">{rows.length}</span>
        </button>
      </header>
      {open && (
        <div className="unplanned-body tight-list">
          {shown.map((t) => (
            <button
              key={t.key}
              className="tight-row"
              onMouseEnter={() => onHover(t)}
              onMouseLeave={() => onHover(null)}
              onFocus={() => onHover(t)}
              onBlur={() => onHover(null)}
              onClick={() => onOpen(t)}
            >
              <span className="tight-text">
                <strong>{title(t.from)}</strong>
                {t.short != null ? <em> {fmtDur(t.short)} too close to </em> : <em> overlaps </em>}
                <strong>{title(t.to)}</strong>
              </span>
              <span className="tight-meta">
                {fmtDay(t.day).weekday} {fmtDay(t.day).date}
                {t.who && ` · ${t.who}`}
              </span>
            </button>
          ))}
          {rows.length > SHOWN && (
            <button className="tight-more" onClick={() => setAll((v) => !v)}>
              {all ? 'Show fewer' : `Show ${rows.length - SHOWN} more`}
            </button>
          )}
        </div>
      )}
    </section>
  );
}
