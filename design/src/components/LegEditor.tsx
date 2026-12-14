import { useState } from 'react';
import { Footprints, RotateCcw, Sparkles, X } from 'lucide-react';
import type { LegMode, TripState } from '../types';
import type { Action } from '../store';
import { MODE_LABEL, SOURCE_LABEL, dayModel, estimateTravel, gapBreakdown } from '../model';
import { Dropdown } from './Dropdown';

const MODES: LegMode[] = ['walk', 'transit', 'train', 'drive', 'taxi', 'flight'];

interface Props {
  legKey: string;
  state: TripState;
  asking: boolean;
  onAsk?: () => void; // absent when AI help is off
  onClose: () => void;
  dispatch: (a: Action) => void;
}

/**
 * How to get from one plan to the next. Shows where the number came from (Google, AI,
 * set by hand, or a straight-line estimate). Editing makes it "set by hand", which nothing overwrites.
 */
export function LegEditor({ legKey, state, asking, onAsk, onClose, dispatch }: Props) {
  const [fromId, toId] = legKey.split('>');
  const from = state.items[fromId];
  const to = state.items[toId];
  const leg = state.legs?.[legKey];
  const gap = from?.day ? dayModel(state, from.day).gaps.find((g) => g.fromId === fromId && g.toId === toId) : undefined;
  const pa = from?.placeId ? state.places[from.placeId] : undefined;
  const pb = to?.placeId ? state.places[to.placeId] : undefined;
  const est = pa && pb ? estimateTravel(pa, pb) : null;
  const current = gap?.travel ?? est;
  const [minutes, setMinutes] = useState(String(current?.minutes ?? ''));
  if (!from || !to) return null;

  const save = (patch: { mode?: LegMode; minutes?: number; note?: string }) =>
    dispatch({
      type: 'setLegs',
      legs: {
        [legKey]: {
          mode: patch.mode ?? current?.mode ?? 'walk',
          minutes: patch.minutes ?? current?.minutes ?? 15,
          note: patch.note ?? leg?.note,
          source: 'manual',
        },
      },
    });

  const source = current?.source ?? 'estimate';
  return (
    <div className="inspector leg-editor">
      <header className="leg-head">
        <div className="leg-route">
          <span>{from.title}</span>
          <span className="leg-arrow">to</span>
          <span>{to.title}</span>
        </div>
        <button className="icon-btn" onClick={onClose} aria-label="Close">
          <X size="1rem" />
        </button>
      </header>
      <div className="leg-body">
        <div className="leg-now">
          <Footprints size="0.9rem" />
          <strong>{current ? `${current.minutes} min` : 'No places to route between'}</strong>
          {current && <span>{MODE_LABEL[current.mode]}</span>}
          <span className={`src src-${source}`}>
            {SOURCE_LABEL[source]}
            {current?.simulated ? ' (demo)' : ''}
          </span>
        </div>
        {current?.note && <p className="leg-note">{current.note}</p>}
        {gap && <p className={`leg-fit${gap.warn ? ' warn' : ''}`}>{gapBreakdown(state, gap)}</p>}

        <dl className="props">
          <dt>Mode</dt>
          <dd>
            <Dropdown label="Mode" value={current?.mode ?? 'walk'} onChange={(v) => save({ mode: v as LegMode })} options={MODES.map((m) => ({ value: m, label: MODE_LABEL[m] }))} />
          </dd>
          <dt>Minutes</dt>
          <dd>
            <input
              inputMode="numeric"
              value={minutes}
              onChange={(e) => {
                const t = e.target.value.replace(/\D/g, '');
                setMinutes(t);
                const n = parseInt(t, 10);
                if (n > 0 && n <= 1440) save({ minutes: n });
              }}
            />
          </dd>
          <dt>Note</dt>
          <dd>
            <input value={leg?.note ?? ''} placeholder="e.g. take the Ginza line" onChange={(e) => save({ note: e.target.value })} />
          </dd>
        </dl>

        <div className="leg-actions">
          {onAsk && (
            <button className="btn" onClick={onAsk} disabled={asking || !pa || !pb}>
              <Sparkles size="0.85rem" className={asking ? 'spin' : ''} /> {asking ? 'Asking...' : 'Ask the AI'}
            </button>
          )}
          {leg && (
            <button className="link" onClick={() => confirm('Remove this travel time and go back to the estimate?') && dispatch({ type: 'setLegs', legs: { [legKey]: null } })}>
              <RotateCcw size="0.75rem" /> Use estimate
            </button>
          )}
        </div>
        <p className="leg-hint">
          Google fills walking and driving times automatically; the AI answers trains and anything Google can't.
        </p>
      </div>
    </div>
  );
}
