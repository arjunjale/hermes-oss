import { useEffect, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { Archive, ArchiveRestore, ChevronDown, Cloud, Database, Download, ExternalLink, MapPinned, Plus, Sparkles, Upload } from 'lucide-react';
import { api } from '../sync';
import { SettingsBody } from '../components/SettingsForm';
import type { SettingDef } from '../settings';
import { DayStrip, Avatars } from '../components/DayStrip';
import { NewTrip } from '../components/NewTrip';
import { PeopleManager } from '../components/People';
import { Stats, nameFromEmail, setTripOrder, tripColors, useTick } from '../components/Home';
import { fmtRange, normalizeTrip, phaseLabel, phaseOf, sortTrips, tripLength, type TripSummary } from '../trips';

interface Who {
  email: string;
  publicUrl: string;
  cloudflare: boolean;
  google: boolean;
  ai: string; // "local:<model>", "gemini:<model>" or "" (llm.go)
}
interface Snapshot {
  kind: string;
  name: string;
  size: number;
  at: string;
}

function ago(iso: string): string {
  const s = Math.max(0, (Date.now() - Date.parse(iso)) / 1000);
  if (s < 90) return 'just now';
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400 * 2) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} days ago`;
}
const kb = (n: number) => (n > 1 << 20 ? `${(n / (1 << 20)).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);

/** admin.trips.example.com: every trip, who can get in, and the backups. */
export function Admin() {
  useTick();
  const [who, setWho] = useState<Who | null>(null);
  const [trips, setTrips] = useState<TripSummary[] | null>(null);
  if (trips) setTripOrder(trips);
  const [snaps, setSnaps] = useState<Snapshot[]>([]);
  const [open, setOpen] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [showArchived, setShowArchived] = useState(false);
  const [showSnaps, setShowSnaps] = useState(false);
  const [tab, setTab] = useState<'trips' | 'settings'>(() => (location.hash === '#settings' ? 'settings' : 'trips'));
  const [siteName, setSiteName] = useState('Hermes');
  useEffect(() => {
    history.replaceState(null, '', tab === 'settings' ? '#settings' : location.pathname);
  }, [tab]);
  const [error, setError] = useState<string | null>(null);
  const [fatal, setFatal] = useState<string | null>(null);
  const file = useRef<HTMLInputElement>(null);

  const load = async () => {
    try {
      const [w, t, s] = await Promise.all([api('/admin/api/whoami'), api('/admin/api/trips'), api('/admin/api/snapshots')]);
      setWho(w);
      setTrips((t.trips ?? []).map(normalizeTrip));
      setSnaps(s.snapshots ?? []);
    } catch (e) {
      setFatal((e as Error).message);
    }
  };
  useEffect(() => {
    load();
  }, []);

  const act = async (fn: () => Promise<unknown>) => {
    setError(null);
    try {
      await fn();
      await load();
    } catch (e) {
      setError((e as Error).message);
    }
  };

  if (fatal)
    return (
      <div className="home-page">
        <div className="notice">
          <span className="wm-mark big" aria-hidden />
          <h1>Admin is unavailable</h1>
          <p>{fatal}</p>
        </div>
      </div>
    );

  const active = (trips ?? []).filter((t) => !t.archived);
  const archived = (trips ?? []).filter((t) => t.archived);
  const { now, next, past } = sortTrips(active);
  const ordered = [...now, ...next, ...past];
  const signIns = active.reduce((a, t) => a + (t.signIns ?? 0), 0);
  const plans = active.reduce((a, t) => a + t.plans, 0);
  const lastSnap = snaps[0];

  return (
    <div className="home-page admin">
      <header className="home-bar">
        <a href="/" className="wordmark" aria-label="Hermes admin">
          <span className="wm-mark" aria-hidden />
          {siteName} <span className="wm-tag">Admin</span>
        </a>
        <div className="seg adm-tabs" role="tablist" aria-label="Admin">
          {(['trips', 'settings'] as const).map((t) => (
            <button key={t} role="tab" aria-selected={tab === t} className={tab === t ? 'on' : ''} onClick={() => setTab(t)}>
              {t === 'trips' ? 'Trips' : 'Settings'}
            </button>
          ))}
        </div>
        <span className="home-email">{who?.email}</span>
        {who && (
          <a className="btn" href={who.publicUrl} target="_blank" rel="noopener">
            Trip app <ExternalLink size="0.8rem" />
          </a>
        )}
      </header>

      {tab === 'settings' ? (
        <SiteSettings onSiteName={setSiteName} />
      ) : (
      <main className="home-main">
        <div className="home-greet">
          <div>
            <h1>Trips</h1>
            <p>Everything on trips.example.com, who can sign in, and the backups.</p>
          </div>
          <div className="adm-actions">
            <input
              ref={file}
              type="file"
              accept="application/json,.json"
              hidden
              onChange={async (e) => {
                const f = e.target.files?.[0];
                e.target.value = '';
                if (f) act(async () => api('/admin/api/trips/import', { method: 'POST', body: await f.text() }));
              }}
            />
            <button className="btn" onClick={() => file.current?.click()} title="Import a trip exported as JSON">
              <Upload size="0.85rem" /> Import
            </button>
            <button className="btn primary" onClick={() => setCreating(true)}>
              <Plus size="0.9rem" strokeWidth={2.4} /> New trip
            </button>
          </div>
        </div>

        <div className="tiles">
          <Tile label="Active trips" value={trips ? active.length : '–'} sub={archived.length ? `${archived.length} archived` : 'none archived'} />
          <Tile label="Sign-ins" value={trips ? signIns : '–'} sub="people with access" />
          <Tile label="Plans" value={trips ? plans : '–'} sub="across active trips" />
          <Tile label="Last backup" value={lastSnap ? ago(lastSnap.at) : 'none yet'} sub={lastSnap ? `${lastSnap.kind}, ${snaps.length} kept` : 'hourly snapshots to the backed-up disk'} small />
        </div>

        {who && (
          <div className="integrations">
            <Integration on={who.cloudflare} Icon={Cloud} label="Cloudflare group sync" off="add new emails to hermes-travelers by hand" />
            <Integration on={who.google} Icon={MapPinned} label="Google travel times" off="no Maps key" />
            <Integration on={!!who.ai} Icon={Sparkles} label={who.ai.startsWith('local:') ? 'AI (GPU)' : who.ai ? 'AI (Gemini)' : 'AI'} off="set HERMES_LLM_URL for a local model" />
          </div>
        )}

        {error && <div className="adm-error">{error}</div>}

        {trips && ordered.length === 0 && (
          <div className="home-empty">
            <span className="wm-mark big" aria-hidden />
            <h2>No trips yet</h2>
            <p>Create one, or import a trip exported as JSON.</p>
          </div>
        )}

        <motion.div className="adm-list" layout>
          {ordered.map((t) => (
            <TripRow key={t.id} t={t} open={open === t.id} onToggle={() => setOpen(open === t.id ? null : t.id!)} act={act} />
          ))}
        </motion.div>

        {archived.length > 0 && (
          <section className="home-section">
            <button className="adm-disclose" onClick={() => setShowArchived((v) => !v)}>
              <ChevronDown size="0.9rem" className={showArchived ? 'open' : ''} /> Archived ({archived.length})
            </button>
            <AnimatePresence initial={false}>
              {showArchived && (
                <motion.div className="adm-list" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}>
                  {archived.map((t) => (
                    <TripRow key={t.id} t={t} open={open === t.id} onToggle={() => setOpen(open === t.id ? null : t.id!)} act={act} />
                  ))}
                </motion.div>
              )}
            </AnimatePresence>
          </section>
        )}

        <section className="home-section">
          <button className="adm-disclose" onClick={() => setShowSnaps((v) => !v)}>
            <ChevronDown size="0.9rem" className={showSnaps ? 'open' : ''} /> <Database size="0.85rem" /> Backups ({snaps.length})
          </button>
          <AnimatePresence initial={false}>
            {showSnaps && (
              <motion.div className="snaps" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }}>
                <p className="snaps-note">Hourly (48 kept) and daily (30 kept) copies of the database on the backed-up disk, which the nightly Drive backup covers.</p>
                <div className="snaps-table">
                  {snaps.slice(0, 60).map((s) => (
                    <div key={s.kind + s.name} className="snap">
                      <span className={`phase ${s.kind === 'daily' ? 'phase-now' : 'phase-upcoming'}`}>{s.kind}</span>
                      <span className="snap-name">{s.name}</span>
                      <span className="snap-size">{kb(s.size)}</span>
                      <span className="snap-at" title={new Date(s.at).toLocaleString()}>
                        {ago(s.at)}
                      </span>
                    </div>
                  ))}
                </div>
              </motion.div>
            )}
          </AnimatePresence>
        </section>
      </main>
      )}

      <AnimatePresence>
        {creating && who && (
          <NewTrip
            endpoint="/admin/api/trips"
            myName={nameFromEmail(who.email)}
            onClose={() => setCreating(false)}
            onCreated={async (r) => {
              setCreating(false);
              await load();
              setOpen((r as TripSummary).id ?? null);
            }}
          />
        )}
      </AnimatePresence>
    </div>
  );
}

function Tile({ label, value, sub, small }: { label: string; value: string | number; sub: string; small?: boolean }) {
  return (
    <div className="tile">
      <span className="tile-label">{label}</span>
      <strong className={small ? 'small' : ''}>{value}</strong>
      <span className="tile-sub">{sub}</span>
    </div>
  );
}

function Integration({ on, Icon, label, off }: { on: boolean; Icon: typeof Cloud; label: string; off: string }) {
  return (
    <span className={`integration${on ? ' on' : ''}`} title={on ? `${label} is on` : `${label} is off: ${off}`}>
      <Icon size="0.85rem" />
      {label}
      <span className="int-dot" />
    </span>
  );
}

function TripRow({ t, open, onToggle, act }: { t: TripSummary; open: boolean; onToggle: () => void; act: (fn: () => Promise<unknown>) => void }) {
  const phase = phaseOf(t);
  const [c1] = tripColors(t);
  return (
    <motion.div layout className={`adm-trip${open ? ' open' : ''}${t.archived ? ' archived' : ''}`} style={{ '--g1': c1 } as React.CSSProperties}>
      <div className="adm-row">
        <button className="adm-main" onClick={onToggle} aria-expanded={open}>
          <span className="adm-swatch" aria-hidden />
          <span className="adm-name">
            <strong>{t.name}</strong>
            <small>
              {fmtRange(t.startDate, t.endDate)} · {tripLength(t)} days
            </small>
          </span>
          <span className={`phase phase-${t.archived ? 'past' : phase.kind}`}>{t.archived ? 'Archived' : phaseLabel(phase)}</span>
          <span className="adm-strip">
            <DayStrip trip={t} size="sm" animate={false} />
          </span>
          <Avatars people={t.people} max={4} />
          <span className="adm-signins">
            {t.signIns ?? 0} <small>sign-in{t.signIns === 1 ? '' : 's'}</small>
          </span>
          <ChevronDown size="1rem" className={`adm-chev${open ? ' open' : ''}`} />
        </button>
      </div>
      <AnimatePresence initial={false}>
        {open && (
          <motion.div className="adm-detail" initial={{ opacity: 0, height: 0 }} animate={{ opacity: 1, height: 'auto' }} exit={{ opacity: 0, height: 0 }} transition={{ duration: 0.2 }}>
            <div className="adm-detail-in">
              <div className="adm-toolbar">
                <Stats t={t} />
                <span className="adm-slug">/t/{t.slug}</span>
                <span className="spacer" />
                <a className="btn" href={t.url} target="_blank" rel="noopener">
                  Open <ExternalLink size="0.8rem" />
                </a>
                <a className="btn" href={`/admin/api/trips/${t.id}/export`}>
                  <Download size="0.85rem" /> Export
                </a>
                {t.archived ? (
                  <button className="btn" onClick={() => act(() => api(`/admin/api/trips/${t.id}/archive`, { method: 'POST', body: JSON.stringify({ archived: false }) }))}>
                    <ArchiveRestore size="0.85rem" /> Unarchive
                  </button>
                ) : (
                  <button
                    className="btn"
                    onClick={() =>
                      confirm(`Archive ${t.name}? It disappears for everyone except you, and you can bring it back.`) &&
                      act(() => api(`/admin/api/trips/${t.id}/archive`, { method: 'POST', body: JSON.stringify({ archived: true }) }))
                    }
                  >
                    <Archive size="0.85rem" /> Archive
                  </button>
                )}
              </div>
              <h4 className="adm-h4">People and roles</h4>
              <PeopleManager base={`/admin/api/trips/${t.id}/people`} myRole="owner" />
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </motion.div>
  );
}

/** The owner's site settings: every option, grouped, saved as you change it. */
function SiteSettings({ onSiteName }: { onSiteName: (n: string) => void }) {
  const [schema, setSchema] = useState<SettingDef[] | null>(null);
  const [values, setValues] = useState<Record<string, unknown>>({});
  const [status, setStatus] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const take = (r: { schema: SettingDef[]; values: Record<string, unknown> }) => {
    setSchema(r.schema);
    setValues(r.values);
    onSiteName(String(r.values.siteName || 'Hermes'));
  };
  useEffect(() => {
    api('/admin/api/settings').then(take, (e) => setError((e as Error).message));
  }, []);
  const save = async (key: string, v: unknown) => {
    setError(null);
    setValues((cur) => ({ ...cur, [key]: v }));
    try {
      take(await api('/admin/api/settings', { method: 'PUT', body: JSON.stringify({ [key]: v }) }));
      setStatus('Saved');
      window.setTimeout(() => setStatus(null), 1500);
    } catch (e) {
      setError((e as Error).message);
      api('/admin/api/settings').then(take);
    }
  };
  if (!schema) return <main className="home-main">{error && <div className="adm-error">{error}</div>}</main>;
  return (
    <main className="adm-settings">
      <div className="adm-settings-head">
        <div>
          <h1>Settings</h1>
          <p>For the whole site. Trip admins change their own trips from inside each trip; everyone has their own Preferences.</p>
        </div>
        <span className={`adm-saved${status ? ' on' : ''}`}>{status ?? ' '}</span>
        <button
          className="btn"
          onClick={async () => {
            if (!confirm('Put every site setting back to its default? Trips and people are not touched.')) return;
            take(await api('/admin/api/settings', { method: 'DELETE' }));
          }}
        >
          Reset all
        </button>
      </div>
      {error && <div className="adm-error">{error}</div>}
      <div className="adm-settings-card">
        <SettingsBody schema={schema} values={values} onChange={save} />
      </div>
    </main>
  );
}
