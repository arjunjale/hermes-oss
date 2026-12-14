import { useState } from 'react';
import { motion } from 'framer-motion';
import { Download, FileText, X } from 'lucide-react';
import type { TripState } from '../types';
import { buildItineraryPdf, pdfFileName, type ExportOptions } from '../pdf';
import { fmtBytes } from '../files';
import { useMe } from '../store';

export function ExportDialog({ state, onClose }: { state: TripState; onClose: () => void }) {
  const { me } = useMe();
  const [opts, setOpts] = useState<ExportOptions>({ notes: true, ideas: false, attachments: true });
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  const items = Object.values(state.items);
  const scheduled = items.filter((i) => i.day != null);
  const attCount = items
    .filter((i) => i.day != null || opts.ideas)
    .reduce((n, i) => n + (i.attachments?.length ?? 0), 0);

  const run = async () => {
    setError(null);
    setDone(null);
    try {
      const bytes = await buildItineraryPdf(state, opts, me, setBusy);
      const url = URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'application/pdf' }));
      const a = document.createElement('a');
      a.href = url;
      a.download = pdfFileName(state);
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 60_000);
      setDone(`${pdfFileName(state)} · ${fmtBytes(bytes.length)}`);
    } catch (e) {
      setError((e as Error).message || 'Export failed');
    } finally {
      setBusy(null);
    }
  };

  const toggle = (k: keyof ExportOptions) => setOpts((o) => ({ ...o, [k]: !o[k] }));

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
        className="dialog"
        role="dialog"
        aria-modal
        aria-label="Export itinerary"
        initial={{ opacity: 0, y: 12, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: 8, scale: 0.98 }}
        transition={{ type: 'spring', stiffness: 520, damping: 38 }}
        onKeyDown={(e) => e.key === 'Escape' && !busy && onClose()}
        tabIndex={-1}
      >
        <header className="dialog-head">
          <span className="dialog-ico">
            <FileText size="1.1rem" />
          </span>
          <div>
            <h2>Itinerary PDF</h2>
            <p>
              Cover with bookings, a page per day, then the attachments. {scheduled.length} plans. Confirmation codes appear only for bookings you're on.
            </p>
          </div>
          <button className="icon-btn" onClick={onClose} disabled={!!busy} aria-label="Close">
            <X size="1rem" />
          </button>
        </header>

        <div className="dialog-body">
          <label className="opt">
            <input type="checkbox" checked={opts.notes} onChange={() => toggle('notes')} />
            <span>
              <strong>Notes</strong>
              <small>Include each plan's notes in the timeline</small>
            </span>
          </label>
          <label className="opt">
            <input type="checkbox" checked={opts.ideas} onChange={() => toggle('ideas')} />
            <span>
              <strong>Unplanned</strong>
              <small>Add a section listing plans that don't have a day yet</small>
            </span>
          </label>
          <label className="opt">
            <input type="checkbox" checked={opts.attachments} onChange={() => toggle('attachments')} />
            <span>
              <strong>Attachments ({attCount})</strong>
              <small>Photos become pages; PDFs are merged in. Other files are listed.</small>
            </span>
          </label>
          <p className="dialog-note">Characters outside Latin script (for example Japanese) show as ? for now.</p>
          {error && <div className="att-error">{error}</div>}
          {done && <div className="dialog-done">Downloaded {done}</div>}
        </div>

        <footer className="comp-foot">
          <span className="kbd-hint">{busy ?? ''}</span>
          <button className="btn" onClick={onClose} disabled={!!busy}>
            Close
          </button>
          <button className="btn primary" onClick={run} disabled={!!busy}>
            <Download size="0.9rem" /> {busy ? 'Building...' : 'Download PDF'}
          </button>
        </footer>
      </motion.div>
    </motion.div>
  );
}
