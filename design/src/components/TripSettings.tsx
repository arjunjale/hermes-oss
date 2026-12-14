import { useEffect, useState } from 'react';
import type { TripState } from '../types';
import type { Action } from '../store';
import { SCHEMA, resetPrefs, savePrefs, tripSettings, usePrefs } from '../settings';
import { tripDays } from '../time';
import { SettingsBody, SettingsDialog } from './SettingsForm';
import { ZonePicker } from './NewTrip';

/** Trip admins: the trip's name, dates, time zone and every trip setting. Changes sync live. */
export function TripSettingsDialog({ state, dispatch, onClose }: { state: TripState; dispatch: (a: Action) => void; onClose: () => void }) {
  const values = tripSettings(state);
  const [name, setName] = useState(state.trip.name);
  const [start, setStart] = useState(state.trip.startDate);
  const [end, setEnd] = useState(state.trip.endDate);
  useEffect(() => setName(state.trip.name), [state.trip.name]);
  const datesOk = !!start && !!end && start <= end;
  const len = datesOk ? tripDays({ ...state.trip, startDate: start, endDate: end }).length : 0;
  const saveDates = (s: string, e: string) => {
    if (s && e && s <= e && (s !== state.trip.startDate || e !== state.trip.endDate)) dispatch({ type: 'setTripDates', startDate: s, endDate: e });
  };

  const basics = (
    <div className="set-basics">
      <label className="set-row">
        <span className="set-text">
          <span className="set-label">Name</span>
          <span className="set-help">Part of the trip's address, with its year. Old links keep working.</span>
        </span>
        <span className="set-control">
          <input
            className="set-input"
            value={name}
            maxLength={80}
            onChange={(e) => setName(e.target.value)}
            onBlur={() => name.trim() && name.trim() !== state.trip.name && dispatch({ type: 'updateTrip', patch: { name: name.trim() } })}
            onKeyDown={(e) => e.key === 'Enter' && (e.target as HTMLInputElement).blur()}
          />
        </span>
      </label>
      <div className="set-row">
        <span className="set-text">
          <span className="set-label">Dates</span>
          <span className="set-help">{datesOk ? `${len} days. Plans outside the dates move to "Not in trip".` : 'The end must be on or after the start.'}</span>
        </span>
        <span className="set-control set-dates">
          <input type="date" className="set-input" value={start} max={end} onChange={(e) => setStart(e.target.value)} onBlur={() => saveDates(start, end)} />
          <span>to</span>
          <input type="date" className="set-input" value={end} min={start} onChange={(e) => setEnd(e.target.value)} onBlur={() => saveDates(start, end)} />
        </span>
      </div>
      <div className="set-row wide">
        <span className="set-text">
          <span className="set-label">Time zone</span>
          <span className="set-help">Plans keep their times as written; they're read in this zone.</span>
        </span>
        <span className="set-control">
          <ZonePicker value={state.trip.tz || 'UTC'} onChange={(tz) => dispatch({ type: 'updateTrip', patch: { tz } })} compact />
        </span>
      </div>
    </div>
  );

  return (
    <SettingsDialog title="Trip settings" subtitle={`${state.trip.name}: how the board works and who can do what. Changes apply for everyone at once.`} onClose={onClose}>
      <SettingsBody
        schema={SCHEMA.trip}
        values={values}
        extra={[{ name: 'Basics', body: basics }]}
        onChange={(key, v) => dispatch({ type: 'updateTrip', patch: { settings: { ...values, [key]: v } } })}
      />
    </SettingsDialog>
  );
}

const COLORS = ['#3b6cf6', '#d9622b', '#1f9d6b', '#a43fd1', '#c2410c', '#0e7490', '#be185d', '#4d7c0f', '#52525b'];

/** Everyone: personal preferences (saved to your account), plus your name and colour on this trip. */
export function PreferencesDialog({
  state, me, dispatch, onClose,
}: { state?: TripState; me?: string; dispatch?: (a: Action) => void; onClose: () => void }) {
  const prefs = usePrefs();
  const member = state?.members.find((m) => m.id === me);
  const [name, setName] = useState(member?.name ?? '');
  const onTrip =
    member && dispatch
      ? [
          {
            name: 'On this trip',
            body: (
              <div className="set-basics">
                <label className="set-row">
                  <span className="set-text">
                    <span className="set-label">Your name</span>
                    <span className="set-help">What everyone on {state!.trip.name} sees.</span>
                  </span>
                  <span className="set-control">
                    <input
                      className="set-input"
                      value={name}
                      maxLength={40}
                      onChange={(e) => setName(e.target.value)}
                      onBlur={() => name.trim() && name.trim() !== member.name && dispatch({ type: 'updateMember', id: member.id, patch: { name: name.trim() } })}
                      onKeyDown={(e) => e.key === 'Enter' && (e.target as HTMLInputElement).blur()}
                    />
                  </span>
                </label>
                <div className="set-row">
                  <span className="set-text">
                    <span className="set-label">Your colour</span>
                  </span>
                  <span className="set-control swatches">
                    {COLORS.map((c) => (
                      <button
                        key={c}
                        className={`swatch${member.color === c ? ' on' : ''}`}
                        style={{ background: c }}
                        aria-label={`Colour ${c}`}
                        onClick={() => dispatch({ type: 'updateMember', id: member.id, patch: { color: c } })}
                      />
                    ))}
                  </span>
                </div>
              </div>
            ),
          },
        ]
      : undefined;
  return (
    <SettingsDialog
      title="Preferences"
      subtitle="Just for you, on every device you sign in on."
      onClose={onClose}
      footer={
        <>
          <span className="kbd-hint">Saved as you change them.</span>
          <button className="btn" onClick={() => confirm('Put all your preferences back to the defaults?') && resetPrefs()}>
            Reset to defaults
          </button>
        </>
      }
    >
      <SettingsBody schema={SCHEMA.user} values={prefs} extra={onTrip} onChange={(key, v) => savePrefs({ [key]: v })} />
    </SettingsDialog>
  );
}
