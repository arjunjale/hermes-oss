// The public read-only page (server/share.go, published on pages.example.com). The whole app is
// inlined into one HTML file with the trip in a JSON block; view's CSP blocks every request,
// so nothing here talks to a server and nothing is saved except this browser's theme and density.
import { StrictMode, type ReactNode } from 'react';
import { MotionConfig } from 'framer-motion';
import { createRoot } from 'react-dom/client';
import { initPrefs, initSite, usePrefs } from './settings';
import { MeProvider, StoreProvider } from './store';
import { SHARE_CAN, SyncStore } from './sync';
import { setFileContext } from './files';
import App from './App';
import { Notice } from './components/Home';
import type { TripState } from './types';
import './styles.css';
import { startAmbient } from './ambient';

startAmbient();
const root = createRoot(document.getElementById('root')!);

function Motion({ children }: { children: ReactNode }) {
  const prefs = usePrefs();
  return <MotionConfig reducedMotion={prefs.reduceMotion ? 'always' : 'user'}>{children}</MotionConfig>;
}

function load(): TripState | null {
  try {
    const raw = document.getElementById('hermes-share')?.textContent ?? '';
    const data = JSON.parse(raw) as { state: TripState };
    const s = data.state;
    return { trip: s.trip, members: [], places: s.places ?? {}, items: s.items ?? {}, bookings: s.bookings ?? {}, legs: {}, facts: {} };
  } catch {
    return null;
  }
}

initPrefs();
initSite();
setFileContext(null);
const state = load();
root.render(
  <StrictMode>
    <Motion>
      {state ? (
        <StoreProvider store={new SyncStore(state, { mode: 'share', memberId: '', role: 'viewer', can: SHARE_CAN })}>
          <MeProvider fixed="">
            <App />
          </MeProvider>
        </StoreProvider>
      ) : (
        <Notice title="This itinerary couldn't be opened" body="The page is incomplete. Ask whoever sent the link for a new one." />
      )}
    </Motion>
  </StrictMode>,
);
