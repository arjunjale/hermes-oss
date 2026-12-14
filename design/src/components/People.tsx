import type { Member } from '../types';
import { useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { X } from 'lucide-react';
import { api } from '../sync';
import { ROLE_LABEL } from './Home';
import { Dropdown } from './Dropdown';

/** Toggle who a booking is for. At least one person stays selected. */
export function PeoplePicker({
  members, value, onChange, disabled,
}: { members: Member[]; value: string[]; onChange: (ids: string[]) => void; disabled?: boolean }) {
  const all = members.every((m) => value.includes(m.id));
  return (
    <div className="people">
      {members.map((m) => {
        const on = value.includes(m.id);
        return (
          <button
            key={m.id}
            type="button"
            disabled={disabled}
            className={`person${on ? ' on' : ''}`}
            style={{ ['--pc' as string]: m.color }}
            aria-pressed={on}
            onClick={() => {
              const next = on ? value.filter((v) => v !== m.id) : [...value, m.id];
              if (next.length) onChange(next);
            }}
          >
            <span className="person-dot">{m.name[0]}</span>
            {m.name}
          </button>
        );
      })}
      <button type="button" className="person all" disabled={disabled || all} onClick={() => onChange(members.map((m) => m.id))}>
        Everyone
      </button>
    </div>
  );
}

// ---------- People and roles (trip admins and the owner) ----------


interface Person {
  memberId: string;
  name: string;
  color: string;
  email: string | null;
  role: string; // '' = on the trip by name only, can't sign in
}

const ROLE_ORDER = ['admin', 'member', 'viewer_download', 'viewer_attachments', 'viewer'];
const RANK: Record<string, number> = { viewer: 0, viewer_attachments: 1, viewer_download: 2, member: 3, admin: 4, owner: 5 };

/** People and roles for one trip: list, change roles, remove, give access. `base` is the
 *  people endpoint (trip app or admin); the server checks every rule again. */
export function PeopleManager({ base, myRole, myId, canInvite = true }: { base: string; myRole: string; myId?: string; canInvite?: boolean }) {
  const [people, setPeople] = useState<Person[] | null>(null);
  const [cloudflare, setCloudflare] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [email, setEmail] = useState('');
  const [name, setName] = useState('');
  const [link, setLink] = useState('');
  const [role, setRole] = useState('member');
  const [busy, setBusy] = useState(false);
  const assignable = ROLE_ORDER.filter((r) => RANK[r] <= RANK[myRole]);

  const load = async () => {
    try {
      const r = await api(base);
      setPeople(r.people ?? []);
      setCloudflare(r.cloudflare !== false);
    } catch (e) {
      setError((e as Error).message);
    }
  };
  useEffect(() => {
    load();
  }, [base]);

  const run = async (fn: () => Promise<unknown>) => {
    setError(null);
    setBusy(true);
    try {
      await fn();
      await load();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy(false);
    }
  };
  const unlinked = (people ?? []).filter((p) => !p.role);

  return (
    <div className="pm">
      {people && people.length === 0 && <p className="pm-empty">Nobody is on this trip yet.</p>}
      <ul className="people-list">
        {(people ?? []).map((p) => {
          const editable = !!p.role && RANK[p.role] <= RANK[myRole] && p.memberId !== myId;
          return (
            <li key={p.memberId}>
              <span className="person-dot" style={{ background: p.color }}>
                {p.name[0]}
              </span>
              <span className="people-who">
                <strong>
                  {p.name}
                  {p.memberId === myId && <em> (you)</em>}
                </strong>
                <small>{p.email ?? 'No sign-in'}</small>
              </span>
              {p.role ? (
                editable ? (
                  <Dropdown
                    label={`Role for ${p.name}`}
                    value={p.role}
                    onChange={(r) => run(() => api(`${base}/${p.memberId}`, { method: 'PATCH', body: JSON.stringify({ role: r }) }))}
                    options={assignable.map((r) => ({ value: r, label: ROLE_LABEL[r] }))}
                  />
                ) : (
                  <span className="people-role">{ROLE_LABEL[p.role] ?? p.role}</span>
                )
              ) : (
                <span className="people-role muted">No access</span>
              )}
              {editable ? (
                <button
                  className="link danger"
                  onClick={() => confirm(`Remove ${p.name}'s access? Their plans and bookings stay.`) && run(() => api(`${base}/${p.memberId}`, { method: 'DELETE' }))}
                >
                  Remove
                </button>
              ) : (
                <span />
              )}
            </li>
          );
        })}
      </ul>
      {canInvite && (
      <form
        className="people-invite"
        onSubmit={(e) => {
          e.preventDefault();
          if (!email.trim()) return;
          run(async () => {
            await api(base, { method: 'POST', body: JSON.stringify({ email, name, role, memberId: link }) });
            setEmail('');
            setName('');
            setLink('');
          });
        }}
      >
        <input type="email" required placeholder="Email address" value={email} onChange={(e) => setEmail(e.target.value)} />
        {unlinked.length > 0 && (
          <Dropdown label="Who this is" value={link} onChange={setLink} options={[{ value: '', label: 'New person' }, ...unlinked.map((p) => ({ value: p.memberId, label: `This is ${p.name}` }))]} />
        )}
        {!link && <input placeholder="Name" value={name} onChange={(e) => setName(e.target.value)} />}
        <Dropdown label="Role" value={role} onChange={setRole} options={assignable.map((r) => ({ value: r, label: ROLE_LABEL[r] }))} />
        <button className="btn primary" type="submit" disabled={!email.trim() || busy}>
          Give access
        </button>
      </form>
      )}
      {!canInvite && <p className="dialog-note">Only the owner adds people to trips on this site.</p>}
      {!cloudflare && <p className="dialog-note">Cloudflare group sync is off: add new emails to the hermes-travelers Access group too.</p>}
      {error && <div className="att-error">{error}</div>}
    </div>
  );
}

export function PeopleDialog({ slug, myRole, myId, canInvite, onClose }: { slug: string; myRole: string; myId: string; canInvite?: boolean; onClose: () => void }) {
  return (
    <motion.div className="modal-scrim" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <motion.div className="dialog people-dialog" role="dialog" aria-modal aria-label="People and roles" initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 8 }}>
        <header className="dialog-head">
          <div>
            <h2>People and roles</h2>
            <p>Everyone signs in with a code emailed to them. Only the people on a booking ever see its confirmation code.</p>
          </div>
          <button className="icon-btn" onClick={onClose} aria-label="Close">
            <X size="1rem" />
          </button>
        </header>
        <div className="dialog-body">
          <PeopleManager base={`/api/t/${slug}/people`} myRole={myRole} myId={myId} canInvite={canInvite} />
        </div>
      </motion.div>
    </motion.div>
  );
}
