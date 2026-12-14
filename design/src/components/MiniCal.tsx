import { useState } from 'react';
import { motion } from 'framer-motion';
import { ChevronLeft, ChevronRight, Plane } from 'lucide-react';
import type { TripState } from '../types';
import { WEEK_STARTS_ON, addDays, addMonths, fmtMonth, inTrip, monthOf, monthWeeks, today } from '../time';
import { scheduledOn } from '../model';

interface Props {
  state: TripState;
  onPick: (day: string) => void;
  onClose: () => void;
}

// Weeks start on Sunday or Monday (the person's preference, else the trip's setting).
const ALL_DOW = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
const dowOf = (col: number) => (col + WEEK_STARTS_ON) % 7;
const weekend = (col: number) => dowOf(col) === 0 || dowOf(col) === 6;

/**
 * Small calendar that pops up from the top bar (or the C key) for a quick look.
 * Trip days are highlighted as one band; dots mark days with plans. Click a trip day to open it.
 */
export function MiniCal({ state, onPick, onClose }: Props) {
  const tripStartMonth = monthOf(state.trip.startDate);
  const [month, setMonth] = useState(tripStartMonth);
  const t = today();
  const { trip } = state;

  return (
    <>
      <div className="scrim" onClick={onClose} />
      <motion.div
        className="minical"
        role="dialog"
        aria-label="Calendar"
        initial={{ opacity: 0, y: -4, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: -4, scale: 0.98 }}
        transition={{ duration: 0.14 }}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}
      >
        <header className="minical-head">
          <h3>{fmtMonth(month, 'short')}</h3>
          <div className="minical-nav">
            <button className="icon-btn" onClick={() => setMonth((m) => addMonths(m, -1))} aria-label="Previous month">
              <ChevronLeft size="1.05rem" />
            </button>
            <button className="minical-today" onClick={() => setMonth(monthOf(t))} title="Today" aria-label="Go to today" />
            <button className="icon-btn" onClick={() => setMonth(tripStartMonth)} title="Go to the trip" aria-label="Go to the trip">
              <Plane size="0.95rem" />
            </button>
            <button className="icon-btn" onClick={() => setMonth((m) => addMonths(m, 1))} aria-label="Next month">
              <ChevronRight size="1.05rem" />
            </button>
          </div>
        </header>
        <div className="minical-grid">
          {Array.from({ length: 7 }, (_, i) => ALL_DOW[dowOf(i)]).map((d, i) => (
            <span key={i} className={`minical-dow${weekend(i) ? ' we' : ''}`}>
              {d}
            </span>
          ))}
          {monthWeeks(month).flatMap((w, row, weeks) =>
            Array.from({ length: 7 }, (_, i) => {
              const d = addDays(w, i);
              const onTrip = inTrip(trip, d);
              const prevOn = inTrip(trip, addDays(d, -1)) && i > 0;
              const nextOn = inTrip(trip, addDays(d, 1)) && i < 6;
              const kinds = [...new Set(scheduledOn(state, d).map((x) => x.kind))].slice(0, 3);
              const cls = [
                'minical-day',
                monthOf(d) !== month && 'other',
                weekend(i) && 'we',
                row === 0 && 'row-first',
                row === weeks.length - 1 && 'row-last',
                onTrip && 'trip',
                onTrip && !prevOn && 'trip-start',
                onTrip && !nextOn && 'trip-end',
                d === t && 'today',
              ]
                .filter(Boolean)
                .join(' ');
              return (
                <button
                  key={d}
                  className={cls}
                  onClick={() => onTrip && onPick(d)}
                  title={onTrip ? `Open ${d} in Day view` : d}
                  aria-label={d}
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
      </motion.div>
    </>
  );
}
