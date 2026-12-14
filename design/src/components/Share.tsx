import { useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { Check, Copy, Globe2, Link2Off, MapPin, X } from 'lucide-react';
import type { Item, TripState } from '../types';
import { api } from '../sync';
import { fmtDay, fmtTime } from '../time';
import { iconFor, kindLabel } from '../kinds';

/**
 * The public page's inspector: a plan's name, when, and where (name and address). Nothing else
 * reaches the page (server/share.go), so this is all there is to show.
 */
export function ShareCard({ item, state, onClose }: { item: Item; state: TripState; onClose: () => void }) {
  const place = item.placeId ? state.places[item.placeId] : undefined;
  const booking = item.bookingId ? state.bookings[item.bookingId] : undefined;
  const Icon = iconFor(item, booking);
  const when = item.day && item.startMin != null ? `${fmtDay(item.day).weekday} ${fmtDay(item.day).date} · ${fmtTime(item.startMin)} – ${fmtTime(item.startMin + item.durationMin)}` : '';
  const q = place ? (place.lat != null && place.lng != null ? `${place.lat},${place.lng}` : [place.name, place.address].filter(Boolean).join(', ')) : '';
  return (
    <div className={`inspector share-card k-${item.kind}`}>
      <header className="insp-head">
        <div className="insp-top">
          <span className="insp-kind">
            <Icon size="0.85rem" strokeWidth={2.2} aria-hidden />
            {kindLabel(item.kind)}
          </span>
          <button className="insp-close" onClick={onClose} aria-label="Close">
            <X size="1rem" />
          </button>
        </div>
        <h2 className="insp-title">{item.title}</h2>
        {when && <div className="insp-when">{when}</div>}
      </header>
      {place && (
        <div className="share-place">
          <MapPin size="0.95rem" aria-hidden />
          <div>
            <strong>{place.name}</strong>
            {place.address && <span>{place.address}</span>}
            <a href={`https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(q)}`} target="_blank" rel="noopener noreferrer">
              Open in Maps
            </a>
          </div>
        </div>
      )}
    </div>
  );
}

interface ShareInfo {
  page: string;
  url: string;
  expiresAt: string;
}

/** Trip admins: make, copy or turn off the trip's public read-only link. */
export function ShareDialog({ slug, onClose }: { slug: string; onClose: () => void }) {
  const [share, setShare] = useState<ShareInfo | null>(null);
  const [available, setAvailable] = useState(true);
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);
  const base = `/api/t/${slug}/share`;

  useEffect(() => {
    api(base)
      .then((r) => {
        setShare(r.share);
        setAvailable(r.available !== false);
      })
      .catch((e) => setError((e as Error).message))
      .finally(() => setLoaded(true));
  }, [base]);

  const run = async (label: string, method: 'POST' | 'DELETE') => {
    setBusy(label);
    setError(null);
    try {
      const r = await api(base, { method });
      setShare(r.share);
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(null);
    }
  };

  const copy = async () => {
    if (!share) return;
    await navigator.clipboard.writeText(share.url);
    setCopied(true);
    setTimeout(() => setCopied(false), 1600);
  };

  const expires = share?.expiresAt ? new Date(share.expiresAt).toLocaleDateString(undefined, { month: 'short', day: 'numeric', year: 'numeric' }) : '';

  return (
    <motion.div
      className="modal-scrim"
      initial={{ opacity: 0 }}
      animate={{ opacity: 1 }}
      exit={{ opacity: 0 }}
      transition={{ duration: 0.15 }}
      onMouseDown={(e) => e.target === e.currentTarget && !busy && onClose()}
    >
      <motion.div
        className="dialog share-dialog"
        role="dialog"
        aria-modal
        aria-label="Public link"
        initial={{ opacity: 0, y: 12, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: 8, scale: 0.98 }}
        transition={{ type: 'spring', stiffness: 520, damping: 38 }}
        onKeyDown={(e) => e.key === 'Escape' && !busy && onClose()}
        tabIndex={-1}
      >
        <header className="dialog-head">
          <span className="dialog-ico">
            <Globe2 size="1.1rem" />
          </span>
          <div>
            <h2>Public link</h2>
            <p>Anyone with the link sees the calendar, read-only, without signing in.</p>
          </div>
          <button className="icon-btn" onClick={onClose} disabled={!!busy} aria-label="Close">
            <X size="1rem" />
          </button>
        </header>

        <div className="dialog-body">
          <ul className="share-rules">
            <li>Shows plans on the calendar: their names, times and addresses.</li>
            <li>Hides notes, costs, bookings' details, people, unplanned ideas and travel times.</li>
            <li>Updates on its own about a minute after a change.</li>
          </ul>
          {share && (
            <div className="share-url">
              <input readOnly value={share.url} onFocus={(e) => e.currentTarget.select()} aria-label="Public link" />
              <button className="btn" onClick={copy}>
                {copied ? <Check size="0.9rem" /> : <Copy size="0.9rem" />} {copied ? 'Copied' : 'Copy'}
              </button>
            </div>
          )}
          {share && expires && <p className="dialog-note">Works until {expires} (a month after the trip). Turning it off ends it at once.</p>}
          {loaded && !available && <p className="dialog-note">Public links aren't set up on this server.</p>}
          {error && <div className="att-error">{error}</div>}
        </div>

        <footer className="comp-foot">
          <span className="kbd-hint">{busy ?? ''}</span>
          {share ? (
            <button className="btn danger" onClick={() => confirm('Turn off the public link? It stops working right away.') && run('Turning off...', 'DELETE')} disabled={!!busy}>
              <Link2Off size="0.9rem" /> Turn off
            </button>
          ) : (
            <button className="btn primary" onClick={() => run('Publishing...', 'POST')} disabled={!!busy || !loaded || !available}>
              <Globe2 size="0.9rem" /> Create public link
            </button>
          )}
        </footer>
      </motion.div>
    </motion.div>
  );
}
