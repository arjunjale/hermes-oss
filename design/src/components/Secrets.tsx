import { useEffect, useRef, useState } from 'react';
import type { Item, TripState } from '../types';
import type { Action } from '../store';
import { Plus, X } from 'lucide-react';

/** Labels people often keep private on a booking; offered as you type a label. */
export const PRIVATE_LABELS = [
  'Itinerary code', 'Booking reference', 'Ticket number', 'PIN', 'Door code', 'Check-in code', 'Locker code',
  'Seat', 'Terminal', 'Gate', 'Wi-Fi password', 'Membership number', 'Phone', 'Room', 'Parking code',
];
/** Labels for details everyone can see. */
export const PUBLIC_LABELS = [
  'Meeting point', 'Arrive by', 'Gate', 'Terminal', 'Platform', 'Seat', 'Car', 'Phone', 'Address', 'Dress code', 'What to bring', 'Tickets',
];

interface Row {
  id: number;
  k: string;
  v: string;
}
const toRows = (d: Record<string, string> | undefined, start = 0): Row[] => Object.entries(d ?? {}).map(([k, v], i) => ({ id: start + i, k, v }));
const toMap = (rows: Row[]) => {
  const out: Record<string, string> = {};
  for (const r of rows) if (r.k.trim() && !(r.k.trim() in out)) out[r.k.trim()] = r.v;
  return out;
};

/**
 * Private details as label and value rows (itinerary code, PIN, seat...). Only the people on the
 * booking ever receive them from the server. Rows without a label aren't saved.
 */
export function SecretRows({ value, onChange, startWithRow, autoFocusNew = true, addLabel = 'Add a private detail', labels = PRIVATE_LABELS, listId = 'hermes-secret-labels', mono = true }: {
  value: Record<string, string> | undefined;
  onChange: (next: Record<string, string>) => void;
  autoFocusNew?: boolean;
  addLabel?: string;
  labels?: string[];
  listId?: string;
  /** Values in a fixed-width font (codes); off for ordinary text. */
  mono?: boolean;
  /** Open with one empty row ready to type in. */
  startWithRow?: boolean;
}) {
  const [rows, setRows] = useState<Row[]>(() => {
    const r = toRows(value);
    return r.length || !startWithRow ? r : [{ id: 1000, k: '', v: '' }];
  });
  const nextId = useRef(rows.length + 1);
  const focusId = useRef<number | null>(null);
  const sent = useRef(JSON.stringify(value ?? {}));
  // Changes from elsewhere (another device, the AI) replace the rows; our own echoes don't.
  useEffect(() => {
    const json = JSON.stringify(value ?? {});
    if (json !== sent.current) {
      sent.current = json;
      setRows(toRows(value, nextId.current));
      nextId.current += Object.keys(value ?? {}).length + 1;
    }
  }, [value]);
  const update = (next: Row[]) => {
    setRows(next);
    const m = toMap(next);
    const json = JSON.stringify(m);
    if (json !== sent.current) {
      sent.current = json;
      onChange(m);
    }
  };
  const taken = (id: number) => new Set(rows.filter((r) => r.id !== id).map((r) => r.k.trim().toLowerCase()));

  return (
    <div className="secrets">
      {rows.map((r) => {
        const dup = r.k.trim() !== '' && taken(r.id).has(r.k.trim().toLowerCase());
        return (
          <div key={r.id} className={`secret-row${dup ? ' dup' : ''}`}>
            <input
              className="secret-k"
              list={listId}
              value={r.k}
              placeholder="Label"
              aria-label="Label"
              title={dup ? 'Another row already has this label' : undefined}
              autoFocus={focusId.current === r.id || r.id === 1000}
              onChange={(e) => update(rows.map((x) => (x.id === r.id ? { ...x, k: e.target.value } : x)))}
            />
            <input
              className={`secret-v${mono ? ' mono' : ''}`}
              value={r.v}
              placeholder="Value"
              aria-label={`${r.k || 'Detail'} value`}
              onChange={(e) => update(rows.map((x) => (x.id === r.id ? { ...x, v: e.target.value } : x)))}
            />
            <button type="button" className="secret-x" aria-label={`Remove ${r.k || 'this detail'}`} onClick={() => update(rows.filter((x) => x.id !== r.id))}>
              <X size="0.8rem" />
            </button>
          </div>
        );
      })}
      <button
        type="button"
        className="secret-add"
        onClick={() => {
          const id = nextId.current++;
          if (autoFocusNew) focusId.current = id;
          setRows((rs) => [...rs, { id, k: '', v: '' }]);
        }}
      >
        <Plus size="0.75rem" /> {addLabel}
      </button>
      <datalist id={listId}>
        {labels.map((c) => (
          <option key={c} value={c} />
        ))}
      </datalist>
    </div>
  );
}

/**
 * Public details on a plan: everyone on the trip sees every person's rows (meeting point, their
 * gate, their seat); each person adds and edits only their own.
 */
export function PlanDetails({ item, state, me, canEdit, dispatch }: {
  item: Item;
  state: TripState;
  me: string;
  canEdit: boolean;
  dispatch: (a: Action) => void;
}) {
  const facts = Object.values(state.facts ?? {}).filter((f) => f.item === item.id && Object.keys(f.rows).length > 0);
  const mine = (state.facts ?? {})[`${item.id}~${me}`];
  const others = facts.filter((f) => f.member !== me);
  if (!canEdit && !facts.length) return null;
  return (
    <section className="insp-section plan-details">
      <h4>
        Details <span>everyone on the trip sees these</span>
      </h4>
      {others.map((f) => {
        const m = state.members.find((x) => x.id === f.member);
        return (
          <div className="fact-group" key={f.member}>
            <span className="fact-who">
              <i className="fact-dot" style={{ background: m?.color }}>
                {m?.name?.[0] ?? '?'}
              </i>
              {m?.name ?? 'Someone'}
            </span>
            <dl className="fact-rows">
              {Object.entries(f.rows).map(([k, v]) => (
                <div key={k}>
                  <dt>{k}</dt>
                  <dd>{v}</dd>
                </div>
              ))}
            </dl>
          </div>
        );
      })}
      {canEdit && (
        <div className="fact-group mine">
          {others.length > 0 && <span className="fact-who">Yours</span>}
          <SecretRows
            value={mine?.rows}
            onChange={(rows) => dispatch({ type: 'setFact', item: item.id, member: me, rows, coalesce: `fact:${item.id}` })}
            addLabel="Add a detail"
            labels={PUBLIC_LABELS}
            listId="hermes-public-labels"
            mono={false}
          />
        </div>
      )}
    </section>
  );
}
