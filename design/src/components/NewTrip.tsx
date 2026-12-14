import { useMemo, useState } from 'react';
import { motion } from 'framer-motion';
import { CalendarPlus, Globe2, X } from 'lucide-react';
import { api } from '../sync';
import { getSite } from '../settings';
import { POPULAR_ZONES, allZones, fmtRange, localZone, timeIn, tripLength, tzCity } from '../trips';
import { Dropdown } from './Dropdown';

/**
 * Start a trip: name, dates, where (its time zone), and your name on it. Whoever creates
 * it becomes its trip admin. `endpoint` is the trip app's or the admin site's create URL.
 */
export function NewTrip({
  endpoint, myName, onClose, onCreated,
}: { endpoint: string; myName: string; onClose: () => void; onCreated: (r: { slug: string }) => void }) {
  const [name, setName] = useState('');
  const [start, setStart] = useState('');
  const [end, setEnd] = useState('');
  // The site's default zone for new trips, else the creator's own.
  const [tz, setTz] = useState(() => String(getSite().defaultTimeZone || '') || localZone());
  const [me, setMe] = useState(myName);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const valid = name.trim() !== '' && !!start && !!end && start <= end;
  const len = start && end && start <= end ? tripLength({ startDate: start, endDate: end }) : 0;

  const submit = async () => {
    if (!valid || busy) return;
    setBusy(true);
    setError(null);
    try {
      const r = await api(endpoint, { method: 'POST', body: JSON.stringify({ name: name.trim(), startDate: start, endDate: end, tz, myName: me.trim() }) });
      onCreated(r);
    } catch (e) {
      setError((e as Error).message);
      setBusy(false);
    }
  };

  return (
    <motion.div className="modal-scrim" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <motion.form
        className="dialog newtrip"
        role="dialog"
        aria-modal
        aria-label="New trip"
        initial={{ opacity: 0, y: 16, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: 8, scale: 0.98 }}
        transition={{ type: 'spring', stiffness: 380, damping: 32 }}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}
        onSubmit={(e) => {
          e.preventDefault();
          submit();
        }}
      >
        <header className="nt-head">
          <span className="dialog-ico">
            <CalendarPlus size="1.1rem" />
          </span>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="Close">
            <X size="1rem" />
          </button>
          <input
            className="nt-title"
            autoFocus
            placeholder="Where to?"
            value={name}
            maxLength={80}
            onChange={(e) => setName(e.target.value)}
            aria-label="Trip name"
          />
          <p className="nt-sub">{len ? `${len} ${len === 1 ? 'day' : 'days'} · ${fmtRange(start, end)}` : 'Name it, pick the dates, and you can start planning.'}</p>
        </header>
        <div className="nt-body">
          <div className="nt-dates">
            <label>
              <span>Starts</span>
              <input
                type="date"
                required
                value={start}
                onChange={(e) => {
                  setStart(e.target.value);
                  if (!end || end < e.target.value) setEnd(e.target.value);
                }}
              />
            </label>
            <label>
              <span>Ends</span>
              <input type="date" required value={end} min={start || undefined} onChange={(e) => setEnd(e.target.value)} />
            </label>
          </div>

          <ZonePicker value={tz} onChange={setTz} />

          <label className="nt-field">
            <span className="nt-label">Your name on this trip</span>
            <input className="nt-input" value={me} maxLength={40} onChange={(e) => setMe(e.target.value)} />
          </label>
          {error && <div className="att-error">{error}</div>}
        </div>
        <footer className="comp-foot">
          <span className="kbd-hint">You'll be its trip admin. Add people from inside the trip.</span>
          <button type="button" className="btn" onClick={onClose}>
            Cancel
          </button>
          <button type="submit" className="btn primary" disabled={!valid || busy}>
            {busy ? 'Creating...' : 'Create trip'}
          </button>
        </footer>
      </motion.form>
    </motion.div>
  );
}

/** Pick the time zone a trip's board uses: quick picks for common places, or any IANA zone. */
export function ZonePicker({ value, onChange, compact = false }: { value: string; onChange: (tz: string) => void; compact?: boolean }) {
  const zones = useMemo(allZones, []);
  return (
    <div className="nt-field">
      <span className="nt-label">
        <Globe2 size="0.8rem" /> Times on the board are in
      </span>
      {!compact && (
        <div className="nt-zones">
          {POPULAR_ZONES.map((z) => (
            <button type="button" key={z.tz} className={`zchip${value === z.tz ? ' on' : ''}`} onClick={() => onChange(z.tz)}>
              {z.label}
            </button>
          ))}
        </div>
      )}
      <div className="nt-zone-row">
        <Dropdown
          label="Time zone"
          search
          minWidth={16}
          value={value}
          onChange={onChange}
          options={[...(zones.includes(value) ? [] : [value]), ...zones].map((z) => ({ value: z, label: z.replace(/_/g, ' ') }))}
        />
        {!compact && (
          <span className="nt-now">
            {timeIn(value)} in {tzCity(value)} now
          </span>
        )}
      </div>
      {compact && (
        <span className="nt-now">
          {timeIn(value)} in {tzCity(value)} now
        </span>
      )}
    </div>
  );
}
