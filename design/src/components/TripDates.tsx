import { useState } from 'react';
import { motion } from 'framer-motion';
import type { TripState } from '../types';
import type { Action } from '../store';
import { tripDays } from '../time';
import { ZonePicker } from './NewTrip';
import { tzCity } from '../trips';

/**
 * Change the trip's start and end. Nothing is deleted: plans that fall outside the new
 * dates keep their date and move to the "Not in trip" card until they're rescheduled.
 */
export function TripDates({ state, onClose, dispatch }: { state: TripState; onClose: () => void; dispatch: (a: Action) => void }) {
  const [start, setStart] = useState(state.trip.startDate);
  const [end, setEnd] = useState(state.trip.endDate);
  const [tz, setTz] = useState(state.trip.tz || 'UTC');
  const tzChanged = tz !== (state.trip.tz || 'UTC');
  const valid = !!start && !!end && start <= end;
  const len = valid ? tripDays({ ...state.trip, startDate: start, endDate: end }).length : 0;
  const outside = Object.values(state.items).filter((i) => i.day != null && (i.day < start || i.day > end));
  const nowOutside = outside.filter((i) => i.day! >= state.trip.startDate && i.day! <= state.trip.endDate);

  return (
    <>
      <div className="scrim" onClick={onClose} />
      <motion.div
        className="tripdates"
        role="dialog"
        aria-label="Trip dates and time zone"
        initial={{ opacity: 0, y: -4, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: -4, scale: 0.98 }}
        transition={{ duration: 0.14 }}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}
      >
        <h3>Trip dates and time zone</h3>
        <div className="tripdates-fields">
          <label>
            Starts
            <input type="date" value={start} onChange={(e) => setStart(e.target.value)} max={end || undefined} />
          </label>
          <label>
            Ends
            <input type="date" value={end} onChange={(e) => setEnd(e.target.value)} min={start || undefined} />
          </label>
        </div>
        <p className={`tripdates-note${nowOutside.length ? ' warn' : ''}`}>
          {!valid
            ? 'The end date must be on or after the start.'
            : nowOutside.length
              ? `${len} days. ${nowOutside.length} ${nowOutside.length === 1 ? 'plan' : 'plans'} would fall outside the trip and move to Not in trip: ${nowOutside
                  .slice(0, 3)
                  .map((i) => i.title)
                  .join(', ')}${nowOutside.length > 3 ? '...' : ''}`
              : `${len} days. Every plan stays inside the trip.`}
        </p>
        <ZonePicker value={tz} onChange={setTz} compact />
        {tzChanged && (
          <p className="tripdates-note">
            Plans keep their times as written; they'll be read as {tzCity(tz)} time from now on.
          </p>
        )}
        <footer>
          <button className="btn" onClick={onClose}>
            Cancel
          </button>
          <button
            className="btn primary"
            disabled={!valid}
            onClick={() => {
              dispatch({ type: 'setTripDates', startDate: start, endDate: end, tz });
              onClose();
            }}
          >
            Save
          </button>
        </footer>
      </motion.div>
    </>
  );
}
