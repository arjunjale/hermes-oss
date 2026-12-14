import { createContext, useContext, useState, useSyncExternalStore, type ReactNode } from 'react';
import type { SyncStore } from './sync';

export type { Action } from './sync';

const Ctx = createContext<SyncStore | null>(null);

export function StoreProvider({ store, children }: { store: SyncStore; children: ReactNode }) {
  return <Ctx.Provider value={store}>{children}</Ctx.Provider>;
}

function useSyncStore(): SyncStore {
  const s = useContext(Ctx);
  if (!s) throw new Error('useStore outside StoreProvider');
  return s;
}

/** Trip state plus dispatch (same shape the components have always used). */
export function useStore() {
  const store = useSyncStore();
  const snap = useSyncExternalStore(store.subscribe, store.getSnapshot);
  return { state: snap.state, dispatch: store.dispatch, canUndo: snap.canUndo, canRedo: snap.canRedo };
}

/** Session, presence, connection status and toasts. */
export function useSync() {
  const store = useSyncStore();
  const snap = useSyncExternalStore(store.subscribe, store.getSnapshot);
  return { store, session: snap.session, online: snap.online, conn: snap.conn, toast: snap.toast };
}

// The person using the app. On the server it's the signed-in member; in the demo you can
// switch it from the avatars to see what each person sees (private codes, attachments).
const MeCtx = createContext<{ me: string; setMe: (id: string) => void; canSwitch: boolean }>({ me: 'm1', setMe: () => {}, canSwitch: false });

export function MeProvider({ fixed, children }: { fixed?: string; children: ReactNode }) {
  const [me, setMeState] = useState(() => localStorage.getItem('hermes.me') || 'm1');
  const setMe = (id: string) => {
    localStorage.setItem('hermes.me', id);
    setMeState(id);
  };
  const value = fixed !== undefined ? { me: fixed, setMe: () => {}, canSwitch: false } : { me, setMe, canSwitch: true };
  return <MeCtx.Provider value={value}>{children}</MeCtx.Provider>;
}

export const useMe = () => useContext(MeCtx);
