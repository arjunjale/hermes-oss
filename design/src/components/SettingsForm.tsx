import { useEffect, useRef, useState, type ReactNode } from 'react';
import { motion } from 'framer-motion';
import { Minus, Plus, RotateCcw, X } from 'lucide-react';
import type { SettingDef } from '../settings';
import { ZonePicker } from './NewTrip';
import { Dropdown } from './Dropdown';

type Values = Record<string, unknown>;

/** Sections in schema order, each with its settings. */
export function sectionsOf(schema: SettingDef[]): { name: string; items: SettingDef[] }[] {
  const out: { name: string; items: SettingDef[] }[] = [];
  for (const s of schema) {
    const sec = out.find((x) => x.name === s.section);
    if (sec) sec.items.push(s);
    else out.push({ name: s.section, items: [s] });
  }
  return out;
}

const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

/** One setting: label and help on the left, its control on the right, "Reset" when changed. */
export function SettingRow({ def, value, onChange, disabled }: { def: SettingDef; value: unknown; onChange: (v: unknown) => void; disabled?: boolean }) {
  const changed = !same(value, def.default);
  const wide = def.type === 'longtext' || def.type === 'zone';
  return (
    <div className={`set-row${wide ? ' wide' : ''}`}>
      <div className="set-text">
        <span className="set-label">
          {def.label}
          {changed && !disabled && (
            <button className="set-reset" onClick={() => onChange(def.default)} title={`Back to the default (${display(def, def.default)})`}>
              <RotateCcw size="0.7rem" /> Reset
            </button>
          )}
        </span>
        {def.help && <span className="set-help">{def.help}</span>}
      </div>
      <div className="set-control">
        <Control def={def} value={value} onChange={onChange} disabled={disabled} />
      </div>
    </div>
  );
}

function display(def: SettingDef, v: unknown): string {
  if (def.type === 'bool') return v ? 'on' : 'off';
  if (def.type === 'enum') return def.options?.find((o) => same(o.value, v))?.label ?? String(v);
  if (def.type === 'int') return `${v}${def.unit === ':00' ? ':00' : def.unit ? ` ${def.unit}` : ''}`;
  if (def.type === 'zone') return v ? String(v) : 'automatic';
  return v === '' ? 'empty' : String(v);
}

function Control({ def, value, onChange, disabled }: { def: SettingDef; value: unknown; onChange: (v: unknown) => void; disabled?: boolean }) {
  switch (def.type) {
    case 'bool':
      return (
        <button
          role="switch"
          aria-checked={!!value}
          aria-label={def.label}
          className={`switch${value ? ' on' : ''}`}
          disabled={disabled}
          onClick={() => onChange(!value)}
        >
          <motion.span className="switch-knob" layout transition={{ type: 'spring', stiffness: 700, damping: 40 }} />
        </button>
      );
    case 'int':
      return <Stepper def={def} value={typeof value === 'number' ? value : Number(def.default)} onChange={onChange} disabled={disabled} />;
    case 'enum': {
      const options = def.options ?? [];
      const short = options.length <= 3 && options.every((o) => o.label.length <= 14);
      if (short)
        return (
          <div className="seg sm" role="radiogroup" aria-label={def.label}>
            {options.map((o) => (
              <button key={String(o.value)} role="radio" aria-checked={same(o.value, value)} className={same(o.value, value) ? 'on' : ''} disabled={disabled} onClick={() => onChange(o.value)}>
                {o.label}
              </button>
            ))}
          </div>
        );
      const idx = options.findIndex((o) => same(o.value, value));
      return (
        <Dropdown className="set-select" minWidth={10} label={def.label} disabled={disabled} search={options.length > 30} value={idx} onChange={(i) => onChange(options[i].value)} options={options.map((o, i) => ({ value: i, label: o.label }))} />
      );
    }
    case 'text':
    case 'longtext':
      return <TextField def={def} value={String(value ?? '')} onChange={onChange} disabled={disabled} />;
    case 'zone':
      return (
        <div className="set-zone">
          {def.default === '' && (
            <label className="check">
              <input type="checkbox" checked={!value} disabled={disabled} onChange={(e) => onChange(e.target.checked ? '' : Intl.DateTimeFormat().resolvedOptions().timeZone)} />
              Use the creator's own time zone
            </label>
          )}
          {!!value && <ZonePicker value={String(value)} onChange={onChange} compact />}
        </div>
      );
  }
  return null;
}

function Stepper({ def, value, onChange, disabled }: { def: SettingDef; value: number; onChange: (v: unknown) => void; disabled?: boolean }) {
  const step = def.step || 1;
  const min = def.min ?? 0;
  const max = def.max ?? 9999;
  const [text, setText] = useState(String(value));
  useEffect(() => setText(String(value)), [value]);
  const commit = (v: number) => {
    const n = Math.min(max, Math.max(min, Math.round(v)));
    setText(String(n));
    if (n !== value) onChange(n);
  };
  return (
    <div className={`stepper${disabled ? ' disabled' : ''}`}>
      <button aria-label="Less" disabled={disabled || value <= min} onClick={() => commit(value - step)}>
        <Minus size="0.8rem" />
      </button>
      <input
        inputMode="numeric"
        value={text}
        disabled={disabled}
        aria-label={def.label}
        onChange={(e) => setText(e.target.value.replace(/[^0-9]/g, ''))}
        onBlur={() => commit(Number(text || min))}
        onKeyDown={(e) => e.key === 'Enter' && commit(Number(text || min))}
      />
      {def.unit && <span className="stepper-unit">{def.unit}</span>}
      <button aria-label="More" disabled={disabled || value >= max} onClick={() => commit(value + step)}>
        <Plus size="0.8rem" />
      </button>
    </div>
  );
}

/** Text saves when you leave the field or pause typing. */
function TextField({ def, value, onChange, disabled }: { def: SettingDef; value: string; onChange: (v: unknown) => void; disabled?: boolean }) {
  const [text, setText] = useState(value);
  const timer = useRef<number | null>(null);
  useEffect(() => setText(value), [value]);
  const save = (t: string) => {
    if (timer.current) window.clearTimeout(timer.current);
    if (t !== value) onChange(t);
  };
  const props = {
    value: text,
    disabled,
    'aria-label': def.label,
    maxLength: def.type === 'longtext' ? 1000 : 80,
    onChange: (e: { target: { value: string } }) => {
      setText(e.target.value);
      if (timer.current) window.clearTimeout(timer.current);
      timer.current = window.setTimeout(() => save(e.target.value), 700);
    },
    onBlur: () => save(text),
  };
  return def.type === 'longtext' ? <textarea className="set-input" rows={3} {...props} /> : <input className="set-input" {...props} />;
}

/** A settings form: sections down the side, settings on the right. */
export function SettingsBody({
  schema, values, onChange, disabled, intro, extra,
}: {
  schema: SettingDef[];
  values: Values;
  onChange: (key: string, v: unknown) => void;
  disabled?: boolean;
  intro?: ReactNode;
  /** Extra sections before the schema's (e.g. trip basics): name and content. */
  extra?: { name: string; body: ReactNode }[];
}) {
  const secs = sectionsOf(schema);
  const names = [...(extra ?? []).map((e) => e.name), ...secs.map((s) => s.name)];
  const [active, setActive] = useState(names[0]);
  const scroller = useRef<HTMLDivElement>(null);
  const go = (name: string) => {
    setActive(name);
    scroller.current?.querySelector(`[data-sec="${CSS.escape(name)}"]`)?.scrollIntoView({ behavior: 'smooth', block: 'start' });
  };
  // Highlight the section in view.
  useEffect(() => {
    const el = scroller.current;
    if (!el) return;
    const onScroll = () => {
      const top = el.getBoundingClientRect().top;
      let cur = names[0];
      el.querySelectorAll<HTMLElement>('[data-sec]').forEach((s) => {
        if (s.getBoundingClientRect().top - top < 80) cur = s.dataset.sec!;
      });
      setActive(cur);
    };
    el.addEventListener('scroll', onScroll, { passive: true });
    return () => el.removeEventListener('scroll', onScroll);
  });
  return (
    <div className="set-body">
      <nav className="set-nav" aria-label="Sections">
        {names.map((n) => (
          <button key={n} className={active === n ? 'on' : ''} onClick={() => go(n)}>
            {n.replace('New trip defaults · ', 'New trips · ')}
          </button>
        ))}
      </nav>
      <div className="set-scroll" ref={scroller}>
        {intro}
        {(extra ?? []).map((e) => (
          <section key={e.name} className="set-sec" data-sec={e.name}>
            <h3>{e.name}</h3>
            {e.body}
          </section>
        ))}
        {secs.map((sec) => (
          <section key={sec.name} className="set-sec" data-sec={sec.name}>
            <h3>{sec.name}</h3>
            {sec.items.map((def) => (
              <SettingRow key={def.key} def={def} value={values[def.key] ?? def.default} disabled={disabled} onChange={(v) => onChange(def.key, v)} />
            ))}
          </section>
        ))}
      </div>
    </div>
  );
}

/** A big modal for settings. */
export function SettingsDialog({ title, subtitle, onClose, children, footer }: { title: string; subtitle?: string; onClose: () => void; children: ReactNode; footer?: ReactNode }) {
  return (
    <motion.div className="modal-scrim" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <motion.div
        className="dialog set-dialog"
        role="dialog"
        aria-modal
        aria-label={title}
        initial={{ opacity: 0, y: 16, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        exit={{ opacity: 0, y: 8, scale: 0.98 }}
        transition={{ type: 'spring', stiffness: 380, damping: 34 }}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}
      >
        <header className="dialog-head">
          <div>
            <h2>{title}</h2>
            {subtitle && <p>{subtitle}</p>}
          </div>
          <button className="icon-btn" onClick={onClose} aria-label="Close">
            <X size="1rem" />
          </button>
        </header>
        {children}
        {footer && <footer className="comp-foot">{footer}</footer>}
      </motion.div>
    </motion.div>
  );
}
