import { useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { AnimatePresence, motion } from 'framer-motion';
import { Check, ChevronDown, ChevronLeft, ChevronRight, Search } from 'lucide-react';
import type { TripState } from '../types';
import { WEEK_STARTS_ON, addDays, addMonths, fmtDay, fmtMonth, inTrip, monthOf, monthWeeks, remPx, today } from '../time';
import { scheduledOn } from '../model';

/**
 * Custom dropdowns for forms: a field-shaped button that opens a glass list (or a calendar)
 * floating above everything, so a scrolling panel never clips it. Keyboard: arrows, Enter,
 * Esc, Home/End, and typing jumps to a match (or filters, for long lists).
 */

export interface Option<T extends string | number> {
  value: T;
  label: string;
  /** Shown on the button instead of the label (e.g. just "JPY"). */
  short?: string;
  group?: string;
}

/** A box floating under (or above) its anchor, in a portal; follows scrolling. */
export function Floating({ anchor, onClose, children, className, minWidth = 0 }: {
  anchor: HTMLElement;
  onClose: () => void;
  children: ReactNode;
  className?: string;
  minWidth?: number;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number; width: number; up: boolean; maxH: number } | null>(null);
  useLayoutEffect(() => {
    const place = () => {
      const r = anchor.getBoundingClientRect();
      const m = remPx() * 0.5;
      const width = Math.min(Math.max(r.width, minWidth), window.innerWidth - m * 2);
      const left = Math.min(Math.max(r.left, m), window.innerWidth - width - m);
      const below = window.innerHeight - r.bottom - m * 2;
      const above = r.top - m * 2;
      const h = ref.current?.scrollHeight ?? 0;
      const up = below < Math.min(h, remPx() * 16) && above > below;
      const next = { left, width, up, top: up ? r.top - remPx() * 0.3 : r.bottom + remPx() * 0.3, maxH: Math.max(up ? above : below, remPx() * 8) };
      setPos((p) => (p && Math.abs(p.left - next.left) < 0.5 && Math.abs(p.top - next.top) < 0.5 && p.width === next.width && p.up === next.up ? p : next));
    };
    // Follow the button every frame while open: it may still be animating in, or move with its panel.
    let raf = 0;
    const loop = () => {
      place();
      raf = requestAnimationFrame(loop);
    };
    loop();
    return () => cancelAnimationFrame(raf);
  }, [anchor, minWidth]);
  useEffect(() => {
    const down = (e: MouseEvent) => {
      const t = e.target as Node;
      if (!ref.current?.contains(t) && !anchor.contains(t)) onClose();
    };
    document.addEventListener('mousedown', down, true);
    return () => document.removeEventListener('mousedown', down, true);
  }, [anchor, onClose]);
  return createPortal(
    <motion.div
      ref={ref}
      className={`dd-pop${className ? ` ${className}` : ''}`}
      style={{
        left: pos?.left ?? -9999,
        top: pos?.top ?? 0,
        width: pos?.width,
        maxHeight: pos?.maxH,
        translateY: pos?.up ? '-100%' : 0,
        transformOrigin: pos?.up ? '50% 100%' : '50% 0',
        visibility: pos ? 'visible' : 'hidden',
      }}
      initial={{ opacity: 0, scale: 0.97 }}
      animate={{ opacity: 1, scale: 1 }}
      exit={{ opacity: 0, scale: 0.98, transition: { duration: 0.1 } }}
      transition={{ type: 'spring', stiffness: 600, damping: 38 }}
    >
      {children}
    </motion.div>,
    document.body,
  );
}

export function Dropdown<T extends string | number>({ value, options, onChange, label, className, search, minWidth, disabled }: {
  value: T;
  options: Option<T>[];
  onChange: (v: T) => void;
  label: string; // for screen readers
  className?: string;
  /** Long lists: a filter box on top (matches the label or the value). */
  search?: boolean;
  /** Wider list than the button, in rem. */
  minWidth?: number;
  disabled?: boolean;
}) {
  const btn = useRef<HTMLButtonElement>(null);
  const list = useRef<HTMLUListElement>(null);
  const [open, setOpen] = useState(false);
  const [q, setQ] = useState('');
  const shown = useMemo(() => {
    const s = q.trim().toLowerCase();
    return s ? options.filter((o) => o.label.toLowerCase().includes(s) || String(o.value).toLowerCase().includes(s)) : options;
  }, [options, q]);
  const [active, setActive] = useState(0);
  const typed = useRef({ text: '', at: 0 });
  const current = options.find((o) => o.value === value);

  const openList = () => {
    setQ('');
    setActive(Math.max(0, options.findIndex((o) => o.value === value)));
    setOpen(true);
  };
  const close = (focus = true) => {
    setOpen(false);
    if (focus) btn.current?.focus();
  };
  const choose = (o: Option<T> | undefined) => {
    if (o) onChange(o.value);
    close();
  };
  // Keep the active option in view.
  useEffect(() => {
    if (!open) return;
    // After the list has been placed and sized (it's measured a frame after opening).
    const r = requestAnimationFrame(() =>
      requestAnimationFrame(() => list.current?.querySelector(`[data-i="${active}"]`)?.scrollIntoView({ block: 'nearest' })),
    );
    return () => cancelAnimationFrame(r);
  }, [open, active]);

  const onKey = (e: React.KeyboardEvent) => {
    const n = shown.length;
    if (e.key === 'Escape') {
      e.preventDefault();
      e.stopPropagation(); // don't close the form too
      close();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (n) setActive((a) => (a + (e.key === 'ArrowDown' ? 1 : -1) + n) % n);
    } else if (e.key === 'Home' || e.key === 'End') {
      e.preventDefault();
      setActive(e.key === 'Home' ? 0 : n - 1);
    } else if (e.key === 'Enter' && !e.metaKey && !e.ctrlKey) {
      e.preventDefault();
      e.stopPropagation();
      choose(shown[active]);
    } else if (e.key === 'Tab') {
      close(false);
    } else if (!search && e.key.length === 1 && !e.metaKey && !e.ctrlKey) {
      // Type to jump: "1" then "4" finds 14:00; letters find labels.
      const now = performance.now();
      typed.current = { text: (now - typed.current.at < 700 ? typed.current.text : '') + e.key.toLowerCase(), at: now };
      const i = shown.findIndex((o) => o.label.toLowerCase().startsWith(typed.current.text));
      if (i >= 0) setActive(i);
    }
  };

  let lastGroup: string | undefined;
  return (
    <>
      <button
        ref={btn}
        type="button"
        className={`dd-btn${open ? ' open' : ''}${className ? ` ${className}` : ''}`}
        aria-haspopup="listbox"
        aria-expanded={open}
        disabled={disabled}
        aria-label={`${label}: ${current?.label ?? ''}`}
        title={current?.label}
        onClick={() => (open ? close() : openList())}
        onKeyDown={(e) => {
          if (!open && (e.key === 'ArrowDown' || e.key === 'ArrowUp' || e.key === ' ' || (e.key === 'Enter' && !e.metaKey && !e.ctrlKey))) {
            e.preventDefault();
            e.stopPropagation();
            openList();
          } else if (open) onKey(e);
        }}
      >
        <span>{current?.short ?? current?.label ?? String(value)}</span>
        <ChevronDown size="0.85rem" className="dd-chev" />
      </button>
      <AnimatePresence>
        {open && btn.current && (
          <Floating anchor={btn.current} onClose={() => close(false)} minWidth={(minWidth ?? 0) * remPx()}>
            {search && (
              <label className="dd-search">
                <Search size="0.85rem" />
                <input
                  autoFocus
                  value={q}
                  onChange={(e) => {
                    setQ(e.target.value);
                    setActive(0);
                  }}
                  onKeyDown={onKey}
                  placeholder="Search"
                  aria-label={`Search ${label.toLowerCase()}`}
                />
              </label>
            )}
            <ul ref={list} className="dd-list" role="listbox" aria-label={label} tabIndex={-1} onKeyDown={onKey}>
              {shown.map((o, i) => {
                const head = o.group && o.group !== lastGroup && !q ? o.group : null;
                lastGroup = o.group;
                return (
                  <li key={String(o.value)} role="none">
                    {head && <div className="dd-group">{head}</div>}
                    <button
                      type="button"
                      role="option"
                      data-i={i}
                      aria-selected={o.value === value}
                      className={`dd-opt${i === active ? ' on' : ''}`}
                      onMouseMove={() => i !== active && setActive(i)}
                      onClick={() => choose(o)}
                    >
                      <span>{o.label}</span>
                      {o.value === value && <Check size="0.85rem" />}
                    </button>
                  </li>
                );
              })}
              {!shown.length && <li className="dd-empty">No matches</li>}
            </ul>
          </Floating>
        )}
      </AnimatePresence>
    </>
  );
}

const ALL_DOW = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
const dowOf = (col: number) => (col + WEEK_STARTS_ON) % 7;

/** A day of the trip, picked on a calendar. Days outside the trip can't be picked; dots show busy days. */
export function DayPicker({ value, onChange, state, className, disabled, none = 'Any day', compact, pad = 0, clearable = true }: {
  value: string;
  onChange: (d: string) => void;
  state: TripState;
  className?: string;
  disabled?: boolean;
  /** What no day is called. */
  none?: string;
  /** Just the date on the button (no "Day 3"), for narrow spots. */
  compact?: boolean;
  /** Also allow this many days before and after the trip (flights out and home). */
  pad?: number;
  /** Offer "no day" at the bottom. */
  clearable?: boolean;
}) {
  const btn = useRef<HTMLButtonElement>(null);
  const [open, setOpen] = useState(false);
  const { trip } = state;
  const lo = addDays(trip.startDate, -pad);
  const hi = addDays(trip.endDate, pad);
  const allowed = (d: string) => d >= lo && d <= hi;
  const first = monthOf(lo);
  const last = monthOf(hi);
  const [month, setMonth] = useState(monthOf(value || trip.startDate));
  const t = today();
  const dayNo = (d: string) => Math.round((Date.parse(d) - Date.parse(trip.startDate)) / 864e5) + 1;
  const close = () => {
    setOpen(false);
    btn.current?.focus();
  };
  const pick = (d: string) => {
    onChange(d);
    close();
  };
  const label = !value
    ? none
    : `${fmtDay(value).weekday} ${fmtDay(value).date}${compact && inTrip(trip, value) ? '' : inTrip(trip, value) ? ` · Day ${dayNo(value)}` : pad ? '' : ' · not in trip'}`;

  return (
    <>
      <button
        ref={btn}
        type="button"
        className={`dd-btn${open ? ' open' : ''}${className ? ` ${className}` : ''}`}
        aria-haspopup="dialog"
        aria-expanded={open}
        disabled={disabled}
        aria-label={`Day: ${label}`}
        onClick={() => {
          setMonth(monthOf(value || trip.startDate));
          setOpen((o) => !o);
        }}
      >
        <span>{label}</span>
        <ChevronDown size="0.85rem" className="dd-chev" />
      </button>
      <AnimatePresence>
        {open && btn.current && (
          <Floating anchor={btn.current} onClose={() => setOpen(false)} className="dd-cal" minWidth={remPx() * 18}>
            <div
              role="dialog"
              aria-label="Pick a day"
              onKeyDown={(e) => {
                if (e.key === 'Escape') {
                  e.preventDefault();
                  e.stopPropagation();
                  close();
                }
              }}
            >
              <header className="dd-cal-head">
                <strong>{fmtMonth(month)}</strong>
                {first !== last && (
                  <span>
                    <button type="button" className="icon-btn" disabled={month <= first} onClick={() => setMonth((m) => addMonths(m, -1))} aria-label="Previous month">
                      <ChevronLeft size="1rem" />
                    </button>
                    <button type="button" className="icon-btn" disabled={month >= last} onClick={() => setMonth((m) => addMonths(m, 1))} aria-label="Next month">
                      <ChevronRight size="1rem" />
                    </button>
                  </span>
                )}
              </header>
              <div className="minical-grid dd-cal-grid">
                {Array.from({ length: 7 }, (_, i) => ALL_DOW[dowOf(i)]).map((d, i) => (
                  <span key={i} className="minical-dow">
                    {d}
                  </span>
                ))}
                {monthWeeks(month).filter((w) => Array.from({ length: 7 }, (_, i) => addDays(w, i)).some(allowed)).flatMap((w) =>
                  Array.from({ length: 7 }, (_, i) => {
                    const d = addDays(w, i);
                    const onTrip = inTrip(trip, d);
                    const prevOn = inTrip(trip, addDays(d, -1)) && i > 0;
                    const nextOn = inTrip(trip, addDays(d, 1)) && i < 6;
                    const kinds = onTrip ? [...new Set(scheduledOn(state, d).map((x) => x.kind))].slice(0, 3) : [];
                    const cls = [
                      'minical-day',
                      monthOf(d) !== month && 'other',
                      onTrip && 'trip',
                      onTrip && !prevOn && 'trip-start',
                      onTrip && !nextOn && 'trip-end',
                      d === t && 'today',
                      d === value && 'sel',
                    ]
                      .filter(Boolean)
                      .join(' ');
                    return (
                      <button
                        key={d}
                        type="button"
                        className={cls}
                        disabled={!allowed(d)}
                        onClick={() => pick(d)}
                        aria-label={onTrip ? `${fmtDay(d).weekday} ${fmtDay(d).date}, day ${dayNo(d)}` : d}
                        aria-pressed={d === value}
                        autoFocus={d === value || (!value && d === trip.startDate)}
                      >
                        {onTrip && <span className="band" />}
                        <span className="n">{Number(d.slice(8))}</span>
                        <span className="dots">
                          {kinds.map((k) => (
                            <i key={k} className={`k-${k}`} />
                          ))}
                        </span>
                      </button>
                    );
                  }),
                )}
              </div>
              {clearable && <footer className="dd-cal-foot">
                <button type="button" className={`link${!value ? ' on' : ''}`} onClick={() => pick('')}>
                  {none} (goes to Unplanned)
                </button>
              </footer>}
            </div>
          </Floating>
        )}
      </AnimatePresence>
    </>
  );
}
