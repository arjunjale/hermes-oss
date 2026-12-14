import { useEffect, useMemo, useRef, useState, type Dispatch, type SetStateAction } from 'react';
import { AnimatePresence } from 'framer-motion';
import { ArrowRight, Plus, X } from 'lucide-react';
import type { TripState } from '../types';
import { useSync } from '../store';
import { fmtDay, fmtDur, hhmm, remPx } from '../time';
import { ALL_ZONES, HOME_ZONE, zoneAbbr, zoneCity } from '../zones';
import { endMs, layovers, newSeg, shortName, type End, type Picked, type Seg } from '../journey';
import { DayPicker, Dropdown, Floating } from './Dropdown';
import { onBoard, zoneOf } from '../dayzones';

export type { End, Picked, Seg } from '../journey';
export { emptyEnd, endMs, newSeg, shortName } from '../journey';

const EVERY_5 = Array.from({ length: 288 }, (_, i) => i * 5);

interface Sug {
  id: string;
  name: string;
  detail: string;
}

/** A text field that suggests airports or stations from Google; picking one gives its time zone. */
function PlaceField({ value, onText, onPick, kind, placeholder, label }: {
  value: string;
  onText: (s: string) => void;
  onPick: (p: Picked | null) => void;
  kind: 'airport' | 'station';
  placeholder: string;
  label: string;
}) {
  const { session: sync } = useSync();
  const on = sync.mode === 'server' && sync.can.edit;
  const input = useRef<HTMLInputElement>(null);
  const [list, setList] = useState<Sug[]>([]);
  const [focused, setFocused] = useState(false);
  const [act, setAct] = useState(0);
  const token = useRef(crypto.randomUUID());
  const typed = useRef(false);

  useEffect(() => {
    if (!on || !typed.current || value.trim().length < 2) {
      setList([]);
      return;
    }
    const ctl = new AbortController();
    const t = window.setTimeout(async () => {
      const q = new URLSearchParams({ q: value.trim(), s: token.current, type: kind });
      try {
        const r = await fetch(`/api/t/${sync.slug}/places/suggest?${q}`, { signal: ctl.signal, credentials: 'same-origin' });
        const b = await r.json();
        setList(b.suggestions ?? []);
        setAct(0);
      } catch {
        /* aborted or offline */
      }
    }, 160);
    return () => {
      ctl.abort();
      window.clearTimeout(t);
    };
  }, [value, on, kind, sync.slug]);

  const pick = async (sg: Sug) => {
    typed.current = false;
    setList([]);
    onText(sg.name);
    try {
      const q = new URLSearchParams({ id: sg.id, s: token.current });
      const r = await fetch(`/api/t/${sync.slug}/places/detail?${q}`, { credentials: 'same-origin' });
      if (!r.ok) throw new Error();
      onPick((await r.json()) as Picked);
    } catch {
      onPick(null);
    }
    token.current = crypto.randomUUID();
  };
  const open = focused && list.length > 0 && input.current;

  return (
    <>
      <input
        ref={input}
        value={value}
        placeholder={placeholder}
        aria-label={label}
        onFocus={() => setFocused(true)}
        onBlur={() => setFocused(false)}
        onChange={(e) => {
          typed.current = true;
          onText(e.target.value);
          onPick(null);
        }}
        onKeyDown={(e) => {
          if (!open) return;
          if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
            e.preventDefault();
            setAct((a) => (a + (e.key === 'ArrowDown' ? 1 : -1) + list.length) % list.length);
          } else if (e.key === 'Enter' && !e.metaKey && !e.ctrlKey) {
            e.preventDefault();
            e.stopPropagation();
            pick(list[act]);
          } else if (e.key === 'Escape') {
            e.stopPropagation();
            setList([]);
          }
        }}
      />
      <AnimatePresence>
        {open && (
          <Floating anchor={input.current!} onClose={() => setList([])} minWidth={remPx() * 18}>
            <ul className="dd-list" role="listbox" aria-label={label}>
              {list.map((sg, i) => (
                <li key={sg.id} role="none">
                  <button
                    type="button"
                    role="option"
                    aria-selected={i === act}
                    className={`dd-opt place-opt${i === act ? ' on' : ''}`}
                    onMouseMove={() => i !== act && setAct(i)}
                    onMouseDown={(e) => e.preventDefault()}
                    onClick={() => pick(sg)}
                  >
                    <span>
                      <strong>{sg.name}</strong>
                      <small>{sg.detail}</small>
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          </Floating>
        )}
      </AnimatePresence>
    </>
  );
}

/** The time zone of one end, as a small chip ("PDT") that opens a searchable list. */
function ZoneChip({ value, onChange, date, trip }: { value: string; onChange: (tz: string) => void; date: string; trip: string }) {
  const options = useMemo(() => {
    const top = [...new Set([value, trip, HOME_ZONE])];
    return [
      ...top.map((z) => ({ value: z, label: `${zoneCity(z)} (${zoneAbbr(z, date || undefined)})`, group: 'Suggested' })),
      ...ALL_ZONES.filter((z) => !top.includes(z)).map((z) => ({ value: z, label: z.replace(/_/g, ' '), group: 'All time zones' })),
    ].map((o) => (o.value === value ? { ...o, short: zoneAbbr(value, date || undefined) } : o));
  }, [value, trip, date]);
  return <Dropdown className="zone-chip" label="Time zone" search minWidth={17} value={value} onChange={onChange} options={options} />;
}

/**
 * One block per flight or train (any number of connections). Each end has its own place, local
 * date and time, and zone; between legs it shows the layover, and at the end the total and when
 * it lands in trip time.
 */
export function JourneyFields({ segs, setSegs, train, state }: {
  segs: Seg[];
  setSegs: Dispatch<SetStateAction<Seg[]>>;
  train: boolean;
  state: TripState;
}) {
  const tz = state.trip.tz;
  const kind = train ? 'station' : 'airport';
  const word = train ? 'Train' : 'Flight';
  const gaps = layovers(segs);
  const first = segs[0]?.from;
  const last = segs[segs.length - 1]?.to;
  const a = first ? endMs(first) : null;
  const b = last ? endMs(last) : null;
  const mins = a != null && b != null ? Math.round((b - a) / 60000) : null;
  // Where it lands on the board: that day's own zone (a landing sets the zone, so usually the same).
  const lands = b != null ? onBoard(b, state) : null;
  const boardTz = lands ? zoneOf(state, lands.day) : tz;
  // Every 5 minutes, plus the exact time if it's in between (11:03 from a pasted ticket).
  const timeOpts = (cur: number | null) =>
    [{ value: -1, label: 'Time' }, ...[...new Set([...EVERY_5, ...(cur != null ? [cur] : [])])].sort((x, y) => x - y).map((m) => ({ value: m, label: hhmm(m) }))];
  const upd = (id: number, fn: (s: Seg) => Seg) => setSegs((ss) => ss.map((s) => (s.id === id ? fn(s) : s)));

  const row = (sg: Seg, side: 'from' | 'to') => {
    const end = sg[side];
    const set = (fn: (e: End) => End) => upd(sg.id, (s) => ({ ...s, [side]: fn(s[side]) }));
    const label = side === 'from' ? 'From' : 'To';
    return (
      <div className="leg-end">
        <span className="leg-word">{label}</span>
        <div className="leg-where">
          <PlaceField
            value={end.name}
            kind={kind}
            label={`${word} ${label.toLowerCase()}`}
            placeholder={train ? 'Station' : 'Airport or city'}
            onText={(n) => set((e) => ({ ...e, name: n }))}
            onPick={(p: Picked | null) => set((e) => ({ ...e, place: p, ...(p?.tz ? { tz: p.tz } : {}) }))}
          />
          <ZoneChip value={end.tz} onChange={(z) => set((e) => ({ ...e, tz: z }))} date={end.date} trip={tz} />
        </div>
        <div className="leg-when">
          <DayPicker compact pad={4} clearable={false} none="Date" value={end.date} onChange={(d) => set((e) => ({ ...e, date: d }))} state={state} />
          <Dropdown label={side === 'from' ? 'Departs' : 'Arrives'} value={end.min ?? -1} onChange={(v) => set((e) => ({ ...e, min: v < 0 ? null : v }))} options={timeOpts(end.min)} />
        </div>
      </div>
    );
  };

  return (
    <div className="journey">
      {segs.map((sg, i) => (
        <div key={sg.id} className="journey-part">
          <div className="leg-seg">
            <div className="seg-head">
              <span className="seg-n">{segs.length > 1 ? `${word} ${i + 1}` : word}</span>
              <input
                className="seg-number"
                value={sg.number}
                onChange={(e) => upd(sg.id, (s) => ({ ...s, number: e.target.value }))}
                placeholder={train ? 'Train number' : 'Flight number, e.g. B6 416'}
                aria-label={`${word} ${i + 1} number`}
              />
              {segs.length > 1 && (
                <button type="button" className="seg-x" aria-label={`Remove ${word.toLowerCase()} ${i + 1}`} onClick={() => setSegs((ss) => ss.filter((s) => s.id !== sg.id))}>
                  <X size="0.85rem" />
                </button>
              )}
            </div>
            {row(sg, 'from')}
            {row(sg, 'to')}
          </div>
          {i < segs.length - 1 && (
            <p className={`layover${gaps[i] != null && gaps[i]! < 45 ? ' warn' : ''}`}>
              {gaps[i] == null
                ? 'Connection'
                : gaps[i]! < 0
                  ? 'The next leg leaves before this one lands. Check the times.'
                  : `Layover ${fmtDur(gaps[i]!)}${sg.to.name ? ` in ${shortName(sg.to.name)}` : ''}${gaps[i]! < 45 ? ', tight' : ''}`}
            </p>
          )}
        </div>
      ))}
      <button type="button" className="seg-add" onClick={() => setSegs((ss) => [...ss, newSeg(tz, ss[ss.length - 1]?.to)])}>
        <Plus size="0.8rem" /> Add a connecting {word.toLowerCase()}
      </button>
      {mins != null && first && last && (
        <p className={`journey-sum${mins <= 0 ? ' warn' : ''}`}>
          {mins <= 0 ? (
            'It arrives before it leaves. Check the dates and time zones.'
          ) : (
            <>
              {fmtDur(mins)}
              {segs.length > 1 && ` · ${segs.length - 1} ${segs.length === 2 ? 'stop' : 'stops'}`}
              {first.tz !== last.tz && ` · ${zoneAbbr(first.tz, first.date)}`}
              {first.tz !== last.tz && <ArrowRight size="0.75rem" />}
              {first.tz !== last.tz && zoneAbbr(last.tz, last.date)}
              {lands && last.tz !== boardTz && ` · on the board ${fmtDay(lands.day).weekday} ${fmtDay(lands.day).date}, ${hhmm(lands.min)} (${zoneAbbr(boardTz, lands.day)})`}
              {!lands && b != null && ' · not during the trip'}
            </>
          )}
        </p>
      )}
    </div>
  );
}
