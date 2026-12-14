import { useRef, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { File as FileIcon, FileText, Paperclip, Upload, X } from 'lucide-react';
import type { Attachment } from '../types';
import { fmtBytes, openFile, storeFiles, useFileUrl, acceptFor } from '../files';

interface Props {
  attachments: Attachment[];
  by: string;
  onAdd: (atts: Attachment[]) => void;
  onRemove: (id: string) => void;
}

/** Drop zone plus a tile per attachment. Used by the composer and the inspector. */
export function Attachments({ attachments, by, onAdd, onRemove }: Props) {
  const input = useRef<HTMLInputElement>(null);
  const [over, setOver] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const take = async (files: FileList | null) => {
    if (!files?.length) return;
    setBusy(true);
    setError(null);
    try {
      const { added, rejected } = await storeFiles(files, by);
      if (added.length) onAdd(added);
      if (rejected.length) setError(rejected.join('; '));
    } catch (e) {
      setError(`Could not save: ${(e as Error).message}`);
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="atts">
      {attachments.length > 0 && (
        <div className="att-grid">
          <AnimatePresence initial={false}>
            {attachments.map((a) => (
              <Tile key={a.id} a={a} onRemove={() => onRemove(a.id)} />
            ))}
          </AnimatePresence>
        </div>
      )}
      <div
        className={`dropzone${over ? ' over' : ''}`}
        onDragOver={(e) => {
          if (!e.dataTransfer.types.includes('Files')) return;
          e.preventDefault();
          setOver(true);
        }}
        onDragLeave={() => setOver(false)}
        onDrop={(e) => {
          e.preventDefault();
          setOver(false);
          take(e.dataTransfer.files);
        }}
        onClick={() => input.current?.click()}
        role="button"
        tabIndex={0}
        onKeyDown={(e) => (e.key === 'Enter' || e.key === ' ') && input.current?.click()}
      >
        {busy ? <Upload size="0.9rem" className="spin" /> : <Paperclip size="0.9rem" />}
        <span>{busy ? 'Saving...' : over ? 'Drop to attach' : 'Drop photos or PDFs, or browse'}</span>
        <input
          ref={input}
          type="file"
          accept={acceptFor()}
          multiple
          hidden
          onChange={(e) => {
            take(e.target.files);
            e.target.value = '';
          }}
        />
      </div>
      {error && <div className="att-error">{error}</div>}
    </div>
  );
}

function Tile({ a, onRemove }: { a: Attachment; onRemove: () => void }) {
  const isImg = a.mime.startsWith('image/');
  const url = useFileUrl(isImg ? a.id : undefined);
  const Icon = a.mime === 'application/pdf' ? FileText : FileIcon;
  return (
    <motion.div
      layout
      className="att"
      initial={{ opacity: 0, scale: 0.92 }}
      animate={{ opacity: 1, scale: 1 }}
      exit={{ opacity: 0, scale: 0.92 }}
      title={`${a.name} · ${fmtBytes(a.size)}`}
    >
      <button className="att-open" onClick={() => openFile(a.id, a.name)} aria-label={`Open ${a.name}`}>
        {isImg && url ? (
          <img src={url} alt="" />
        ) : (
          <span className="att-doc">
            <Icon size="1.1rem" strokeWidth={1.8} />
            <span className="att-ext">{a.name.split('.').pop()?.slice(0, 4).toUpperCase()}</span>
          </span>
        )}
      </button>
      <div className="att-name">{a.name}</div>
      <button className="att-x" onClick={onRemove} aria-label={`Remove ${a.name}`}>
        <X size="0.7rem" strokeWidth={2.6} />
      </button>
    </motion.div>
  );
}
