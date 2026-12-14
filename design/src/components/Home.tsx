import { useEffect, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { ArrowRight, LogOut, Plus, SlidersHorizontal, Sparkles } from 'lucide-react';
import { usePrefs, useSite } from '../settings';
import { PreferencesDialog } from './TripSettings';
import { DayStrip, Avatars } from './DayStrip';
import { NewTrip } from './NewTrip';
import { fmtRange, normalizeTrip, phaseLabel, phaseOf, sortTrips, timeIn, tripLength, tzCity, type TripSummary } from '../trips';

export interface MeInfo {
  email: string;
  owner: boolean;
  trips: TripSummary[];
  logout: string;
  site?: Record<string, unknown>;
  prefs?: Record<string, unknown>;
  canCreateTrips?: boolean;
  /** The name this person goes by on their trips (empty if none). */
  name?: string;
}

export const ROLE_LABEL: Record<string, string> = {
  owner: 'Owner',
  admin: 'Trip admin',
  member: 'Member',
  viewer_download: 'Viewer (download)',
  viewer_attachments: 'Viewer (attachments)',
  viewer: 'Viewer',
};

export const nameFromEmail = (email: string) => {
  const s = email.split('@')[0].split(/[._+-]/)[0] || 'there';
  return s[0].toUpperCase() + s.slice(1);
};

function greeting(): string {
  const h = new Date().getHours();
  return h < 5 ? 'Up late' : h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening';
}

/** Re-render every 30 s so clocks and countdowns stay current. */
export function useTick(ms = 30_000) {
  const [, set] = useState(0);
  useEffect(() => {
    const t = window.setInterval(() => set((n) => n + 1), ms);
    return () => window.clearInterval(t);
  }, [ms]);
}

/** Counts up to `to` once, quickly. */
function CountUp({ to }: { to: number }) {
  const [n, setN] = useState(0);
  useEffect(() => {
    const start = performance.now();
    const dur = Math.min(900, 300 + to * 4);
    let raf = 0;
    const step = (now: number) => {
      const p = Math.min(1, (now - start) / dur);
      setN(Math.round(to * (1 - Math.pow(1 - p, 3))));
      if (p < 1) raf = requestAnimationFrame(step);
    };
    raf = requestAnimationFrame(step);
    return () => cancelAnimationFrame(raf);
  }, [to]);
  return <>{n}</>;
}

/** The two strongest experience colors of a trip, for its glow. */
// Each trip gets its own hue: trips in date order step around the colour wheel by the golden
// angle, so neighbours never look alike. A trip outside the known list hashes its slug.
const tripOrder = new Map<string, number>();
export function setTripOrder(trips: TripSummary[]) {
  const sorted = [...trips].sort((a, b) => (a.startDate || '9').localeCompare(b.startDate || '9') || a.slug.localeCompare(b.slug));
  tripOrder.clear();
  sorted.forEach((t, i) => tripOrder.set(t.slug, i));
}
const hueOf = (slug: string) => {
  const i = tripOrder.get(slug);
  if (i != null) return (255 + i * 137.508) % 360;
  let h = 0;
  for (const c of slug) h = (h * 31 + c.charCodeAt(0)) >>> 0;
  return h % 360;
};
const tone = (h: number) => `light-dark(oklch(0.6 0.16 ${h.toFixed(1)}), oklch(0.56 0.14 ${h.toFixed(1)}))`;

export function tripColors(t: TripSummary): [string, string] {
  const h = hueOf(t.slug);
  return [tone(h), tone((h + 40) % 360)];
}

export function Stats({ t }: { t: TripSummary }) {
  const scheduled = t.plans - t.unplanned;
  const bits = [
    `${t.people.length} ${t.people.length === 1 ? 'traveler' : 'travelers'}`,
    scheduled ? `${scheduled} ${scheduled === 1 ? 'plan' : 'plans'}` : 'Nothing planned yet',
    t.unplanned ? `${t.unplanned} ${t.unplanned === 1 ? 'idea' : 'ideas'}` : '',
  ].filter(Boolean);
  return <span className="trip-stats">{bits.join(' · ')}</span>;
}

function Hero({ t, i = 0, first = false }: { t: TripSummary; i?: number; first?: boolean }) {
  const phase = phaseOf(t);
  const [c1, c2] = tripColors(t);
  const city = tzCity(t.tz);
  return (
    <motion.a
      href={`/t/${t.slug}`}
      className="hero"
      style={{ '--g1': c1, '--g2': c2 } as React.CSSProperties}
      initial={{ opacity: 0, y: 14 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ delay: i * 0.08, type: 'spring', stiffness: 220, damping: 26 }}
    >
      <div className="hero-glow" aria-hidden />
      <div className="hero-top">
        <span className={`eyebrow${phase.kind === 'now' ? ' live' : ''}`}>{phase.kind === 'now' ? 'Happening now' : first ? 'Next trip' : 'Coming up'}</span>
        {city && (
          <span className="hero-clock">
            {timeIn(t.tz)} in {city}
          </span>
        )}
      </div>
      <div className="hero-main">
        <div className="hero-text">
          <h2>{t.name}</h2>
          <p className="hero-dates">
            {fmtRange(t.startDate, t.endDate)} · {tripLength(t)} days
          </p>
          {t.route.length > 1 && (
            <p className="route">
              {t.route.map((c, i) => (
                <span key={i}>
                  {i > 0 && <ArrowRight size="0.75rem" />}
                  {c}
                </span>
              ))}
            </p>
          )}
        </div>
        <div className="countdown">
          {phase.kind === 'upcoming' && phase.days > 0 ? (
            <>
              <strong>
                <CountUp to={phase.days} />
              </strong>
              <span>{phase.days === 1 ? 'day to go' : 'days to go'}</span>
            </>
          ) : phase.kind === 'now' ? (
            <>
              <strong>
                <small>Day</small>
                {phase.day}
              </strong>
              <span>of {phase.of}</span>
            </>
          ) : (
            <>
              <strong>Today</strong>
              <span>it starts</span>
            </>
          )}
        </div>
      </div>
      <DayStrip trip={t} />
      <div className="hero-foot">
        <Avatars people={t.people} max={8} />
        <Stats t={t} />
        <span className="hero-open">
          Open trip <ArrowRight size="0.9rem" />
        </span>
      </div>
    </motion.a>
  );
}

function TripCard({ t, i }: { t: TripSummary; i: number }) {
  const phase = phaseOf(t);
  const [c1] = tripColors(t);
  return (
    <motion.a
      href={`/t/${t.slug}`}
      className={`trip-card${phase.kind === 'past' ? ' past' : ''}`}
      style={{ '--g1': c1 } as React.CSSProperties}
      initial={{ opacity: 0, y: 10 }}
      animate={{ opacity: 1, y: 0 }}
      transition={{ delay: 0.08 + i * 0.04, type: 'spring', stiffness: 260, damping: 28 }}
    >
      <div className="tc-top">
        <span className={`phase phase-${phase.kind}`}>{phaseLabel(phase)}</span>
        {t.role && t.role !== 'member' && t.role !== 'owner' && <span className="tc-role">{ROLE_LABEL[t.role] ?? t.role}</span>}
      </div>
      <h3>{t.name}</h3>
      <p className="tc-dates">
        {fmtRange(t.startDate, t.endDate)} · {tripLength(t)} days
      </p>
      {t.route.length > 1 && <p className="tc-route">{t.route.filter((c, i, a) => a.indexOf(c) === i).join(' · ')}</p>}
      <DayStrip trip={t} size="sm" animate={false} />
      <div className="tc-foot">
        <Avatars people={t.people} />
        <Stats t={t} />
      </div>
    </motion.a>
  );
}

/** The landing page at trips.example.com: your next trip up front, everything else below. */
export function TripList({ me }: { me: MeInfo }) {
  useTick();
  const site = useSite();
  const prefs = usePrefs();
  const [creating, setCreating] = useState(false);
  const [prefsOpen, setPrefsOpen] = useState(false);
  const canCreate = me.canCreateTrips ?? me.owner;
  // The demo trip (owner only, set on the admin site) is a button, not a card.
  const all = me.trips.map(normalizeTrip);
  setTripOrder(all);
  const demo = me.owner ? all.find((t) => t.demo) : undefined;
  const trips = all.filter((t) => !t.demo);
  const { now, next, past } = sortTrips(trips);
  const compact = prefs.homeLayout === 'compact';
  const upcoming = [...now, ...next];
  const big = compact ? [] : upcoming;
  const hero = upcoming[0];
  // The name they go by on their trips; the email only when no trip has one.
  const name = me.name?.trim().split(/\s+/)[0] || nameFromEmail(me.email);
  const phase = hero ? phaseOf(hero) : null;
  const lead = !hero
    ? past.length
      ? 'No trips coming up. Time to plan the next one.'
      : ''
    : phase!.kind === 'now'
      ? `You're on day ${(phase as { day: number }).day} of ${hero.name}.`
      : `${hero.name} is ${phaseLabel(phase!).toLowerCase()}.`;

  return (
    <div className="home-page">
      {!!site.announcement && <div className={`banner ${String(site.announcementTone || 'info')}`}>{String(site.announcement)}</div>}
      <header className="home-bar">
        <a href="/" className="wordmark" aria-label={String(site.siteName || 'Hermes')}>
          <span className="wm-mark" aria-hidden />
          {String(site.siteName || 'Hermes')}
        </a>
        <span className="home-email">{me.email}</span>
        {demo && (
          <a className="btn demo-btn" href={`/t/${demo.slug}`} title={`Open the demo trip: ${demo.name}`}>
            <Sparkles size="0.85rem" /> Demo
          </a>
        )}
        <button className="icon-btn" onClick={() => setPrefsOpen(true)} title="Preferences" aria-label="Preferences">
          <SlidersHorizontal size="1rem" />
        </button>
        <a className="icon-btn" href={me.logout} title="Sign out" aria-label="Sign out">
          <LogOut size="1rem" />
        </a>
      </header>
      <main className="home-main">
        <div className="home-greet">
          <div>
            <motion.h1 initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }}>
              {greeting()}, {name}
            </motion.h1>
            {lead && <p>{lead}</p>}
          </div>
          {canCreate && (
            <button className="btn primary" onClick={() => setCreating(true)}>
              <Plus size="0.9rem" strokeWidth={2.4} /> New trip
            </button>
          )}
        </div>

        {trips.length === 0 && (
          <div className="home-empty">
            <span className="wm-mark big" aria-hidden />
            <h2>No trips yet</h2>
            <p>
              {canCreate
                ? 'Start one and invite your friends from inside it.'
                : `When someone adds ${me.email} to a trip, it shows up here. Ask whoever is organising it.`}
            </p>
            {canCreate && (
              <button className="btn primary" onClick={() => setCreating(true)}>
                <Plus size="0.9rem" strokeWidth={2.4} /> New trip
              </button>
            )}
          </div>
        )}

        {big.length > 0 && (
          <div className="hero-list">
            {big.map((t, i) => (
              <Hero key={t.slug} t={t} i={i} first={i === now.length} />
            ))}
          </div>
        )}
        {compact && upcoming.length > 0 && (
          <section className="home-section">
            <h2>Coming up</h2>
            <div className="trip-grid">
              {upcoming.map((t, i) => (
                <TripCard key={t.slug} t={t} i={i} />
              ))}
            </div>
          </section>
        )}
        {past.length > 0 && (
          <section className="home-section">
            <h2>Past trips</h2>
            <div className="trip-grid">
              {past.map((t, i) => (
                <TripCard key={t.slug} t={t} i={i} />
              ))}
            </div>
          </section>
        )}
      </main>
      <AnimatePresence>
        {prefsOpen && <PreferencesDialog key="prefs" onClose={() => setPrefsOpen(false)} />}
        {creating && (
          <NewTrip
            endpoint="/api/trips"
            myName={name}
            onClose={() => setCreating(false)}
            onCreated={(r) => {
              location.href = `/t/${r.slug}`;
            }}
          />
        )}
      </AnimatePresence>
    </div>
  );
}

export function Notice({ title, body, action }: { title: string; body: string; action?: { label: string; href: string } }) {
  return (
    <div className="home-page">
      <div className="notice">
        <span className="wm-mark big" aria-hidden />
        <h1>{title}</h1>
        <p>{body}</p>
        {action && (
          <a className="btn primary" href={action.href}>
            {action.label}
          </a>
        )}
      </div>
    </div>
  );
}
