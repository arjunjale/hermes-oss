import { StrictMode, type ReactNode } from 'react';
import { MotionConfig } from 'framer-motion';
import { initPrefs, initSite, usePrefs } from './settings';
import { createRoot } from 'react-dom/client';
import { MeProvider, StoreProvider } from './store';
import { DEMO_CAN, HttpError, SyncStore, api, loadDemo, loadTrip } from './sync';
import { setFileContext } from './files';
import App from './App';
import { Notice, TripList, type MeInfo } from './components/Home';
import './styles.css';
import { startAmbient } from './ambient';

startAmbient();

const root = createRoot(document.getElementById('root')!);

/** Reduce motion (a personal preference) applies to every animation. */
function Motion({ children }: { children: ReactNode }) {
  const prefs = usePrefs();
  return <MotionConfig reducedMotion={prefs.reduceMotion ? 'always' : 'user'}>{children}</MotionConfig>;
}

const render = (node: ReactNode) =>
  root.render(
    <StrictMode>
      <Motion>{node}</Motion>
    </StrictMode>,
  );

/**
 * Server mode when the API answers (trips.example.com, or vite dev with HERMES_API proxying to
 * a local server); the offline demo otherwise, or with ?demo in the URL.
 */
async function boot() {
  const demo = new URLSearchParams(location.search).has('demo');
  const m = location.pathname.match(/^\/t\/([a-z0-9-]+)/);
  if (!demo) {
    let me: MeInfo | null = null;
    try {
      me = await api('/api/me');
    } catch (e) {
      // In vite dev with no local server the proxy fails: fall back to the demo.
      if (!import.meta.env.DEV || (e instanceof HttpError && e.status === 403)) {
        const signedOut = e instanceof HttpError && e.status === 403;
        render(
          <Notice
            title={signedOut ? 'Not signed in' : 'Hermes is unavailable'}
            body={signedOut ? 'Reload the page to sign in again.' : (e as Error).message}
            action={{ label: 'Reload', href: location.href }}
          />,
        );
        return;
      }
    }
    if (me?.email) {
      // Personal preferences and the site's settings come with /api/me.
      initPrefs(me.prefs);
      initSite(me.site);
      if (!m) {
        render(<TripList me={me} />);
        return;
      }
      try {
        const { state, session, seq } = await loadTrip(m[1]);
        const store = new SyncStore(state, session);
        setFileContext(session.slug!);
        store.connect(seq);
        render(
          <StoreProvider store={store}>
            <MeProvider fixed={session.memberId}>
              <App />
            </MeProvider>
          </StoreProvider>,
        );
      } catch (e) {
        const notFound = e instanceof HttpError && e.status === 404;
        render(
          <Notice
            title={notFound ? 'Trip not found' : 'Could not open this trip'}
            body={notFound ? "This trip doesn't exist, or you haven't been added to it." : (e as Error).message}
            action={{ label: 'Your trips', href: '/' }}
          />,
        );
      }
      return;
    }
  }
  initPrefs();
  initSite();
  setFileContext(null);
  const store = new SyncStore(loadDemo(), { mode: 'demo', memberId: 'm1', role: 'member', can: DEMO_CAN });
  render(
    <StoreProvider store={store}>
      <MeProvider>
        <App />
      </MeProvider>
    </StoreProvider>,
  );
}

boot();
