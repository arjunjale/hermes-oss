import { motion } from 'framer-motion';
import { KIND_ORDER, datesOf, todayIn, type TripSummary } from '../trips';
import { fmtDay } from '../time';

/**
 * One column per trip day; each column is a stack of the day's plans by category, so the
 * shape of the trip (busy days, food days, travel days) reads at a glance.
 */
export function DayStrip({ trip, size = 'lg', animate = true }: { trip: TripSummary; size?: 'lg' | 'sm'; animate?: boolean }) {
  const dates = datesOf(trip);
  const max = Math.max(4, ...dates.map((d) => Object.values(trip.days[d] ?? {}).reduce((a, b) => a + b, 0)));
  const today = todayIn(trip.tz);
  return (
    <div className={`daystrip ${size}`} role="img" aria-label={`${dates.length} days, ${trip.plans - trip.unplanned} plans scheduled`}>
      {dates.map((d, i) => {
        const kinds = trip.days[d] ?? {};
        const total = Object.values(kinds).reduce((a, b) => a + b, 0);
        const f = fmtDay(d);
        return (
          <div key={d} className={`ds-day${d === today ? ' today' : ''}`} title={`${f.weekday} ${f.date}: ${total} ${total === 1 ? 'plan' : 'plans'}`}>
            <motion.div
              className="ds-bar"
              style={{ height: total ? `${Math.max(10, (total / max) * 100)}%` : '32%', transformOrigin: 'bottom' }}
              initial={animate ? { scaleY: 0 } : false}
              animate={{ scaleY: 1 }}
              transition={{ delay: animate ? 0.15 + i * 0.025 : 0, type: 'spring', stiffness: 260, damping: 26 }}
            >
              {total === 0 ? (
                <span className="ds-empty" />
              ) : (
                KIND_ORDER.filter((k) => kinds[k]).map((k) => <span key={k} style={{ flexGrow: kinds[k], background: `var(--c-${k})` }} />)
              )}
            </motion.div>
            {size === 'lg' && <span className="ds-label">{Number(d.slice(8))}</span>}
          </div>
        );
      })}
    </div>
  );
}

export function Avatars({ people, max = 5 }: { people: { name: string; color: string }[]; max?: number }) {
  const shown = people.slice(0, max);
  return (
    <span className="avatars" aria-label={people.map((p) => p.name).join(', ')}>
      {shown.map((p, i) => (
        <span key={i} className="avatar" style={{ background: p.color }} title={p.name}>
          {p.name[0]}
        </span>
      ))}
      {people.length > max && <span className="avatar more">+{people.length - max}</span>}
    </span>
  );
}
