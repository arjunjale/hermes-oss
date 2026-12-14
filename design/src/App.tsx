import { useEffect, useRef, useState } from 'react';
import type { TripState } from './types';
import {
  DndContext, DragOverlay, MouseSensor, TouchSensor, pointerWithin, rectIntersection, useSensor, useSensors,
  type CollisionDetection, type DragEndEvent, type DragMoveEvent, type DragStartEvent,
} from '@dnd-kit/core';
import { AnimatePresence, motion } from 'framer-motion';
import { ArrowLeft, Eye, Globe2, LogOut, Lock, PauseCircle, Settings2, SlidersHorizontal, Users, CalendarDays, ChevronLeft, ChevronRight, Download, Settings, Plus, Redo2, Undo2 } from 'lucide-react';
import { MiniCal } from './components/MiniCal';
import { ShareCard, ShareDialog } from './components/Share';
import { TripDates } from './components/TripDates';
import { Composer, type ComposeSeed } from './components/Composer';
import { ExportDialog } from './components/ExportDialog';
import { useMe, useStore, useSync } from './store';
import { api } from './sync';
import { PeopleDialog } from './components/People';
import type { Tight } from './components/Shelf';
import { PreferencesDialog, TripSettingsDialog } from './components/TripSettings';
import { DENSITY_ZOOM, getPrefs, num, savePrefs, tripSettings, usePrefs, useSite, weekStartsOn } from './settings';
import { DAY_END, DAY_START, WEEKS_PER_PAGE, ZOOMS, addDays, clamp, fmtDay, monthOf, remPx, setDayHours, setWeekStart, snap, tripDays, tripWeeks } from './time';
import { travelersOf, isEveryone } from './model';
import { iconFor } from './kinds';
import { Board, type Preview } from './components/Board';
import { MonthsView, OverviewView } from './components/MonthView';
import { Panel, type PanelView } from './components/Panel';
import { DetailPanel } from './components/DetailPanel';
import { Popover } from './components/Popover';
import { LegEditor } from './components/LegEditor';
import { askAI, dayPairs } from './travel';
import { BlockFace } from './components/Block';
import { prefetchNotes } from './components/Notes';
import { setViewer } from './dayzones';
import { typingIn } from './keys';

type Theme = 'system' | 'light' | 'dark';
export type Range = 'day' | '3day' | 'week' | 'overview' | 'month';

const RANGES: { id: Range; label: string; span: number }[] = [
  { id: 'day', label: 'Day', span: 1 },
  { id: '3day', label: '3 days', span: 3 },
  { id: 'week', label: 'Week', span: 7 },
  { id: 'month', label: 'Month', span: 0 },
  { id: 'overview', label: 'Overview', span: 0 },
];

/** Side panel widths in rem. Drag the edge to anything in between; it snaps near these. */
const PANEL_WIDTHS = [
  { label: 'Narrow', rem: 15 },
  { label: 'Default', rem: 18 },
  { label: 'Wide', rem: 25 },
];

/** The calendar card's swipe: d = 1 forward (out to the left), -1 back, 0 a view change. */
const SWIPE = {
  enter: (d: number) => (d === 0 ? { x: 0, opacity: 0, scale: 0.985 } : { x: d > 0 ? '55%' : '-55%', opacity: 0.6, scale: 0.97 }),
  center: { x: 0, opacity: 1, scale: 1 },
  exit: (d: number) => (d === 0 ? { x: 0, opacity: 0, scale: 0.985 } : { x: d > 0 ? '-55%' : '55%', opacity: 0, scale: 0.97 }),
};

const collision: CollisionDetection = (args) => {
  const hits = pointerWithin(args);
  return hits.length ? hits : rectIntersection(args);
};

const narrow = () => window.matchMedia('(max-width: 48rem)').matches;
const SMALL_WINDOW = '(max-width: 70rem)';
const smallWindow = () => window.matchMedia(SMALL_WINDOW).matches;

export default function App() {
  const { state, dispatch, canUndo, canRedo } = useStore();
  const { me, setMe, canSwitch } = useMe();
  // Zones and drawn journeys follow your own flights and hotels (dayzones.ts).
  setViewer(me);
  const { store, session, online, conn, toast } = useSync();
  const can = session.can;
  const server = session.mode === 'server';
  // The public page (share.tsx): the calendar only, no side panel, nothing to change.
  const shared = session.mode === 'share';
  // Settings: personal preferences, the trip's settings, the site's. Board hours and the
  // week start are module-level (time.ts) so every view and helper agrees.
  const prefs = usePrefs();
  useEffect(() => {
    if (!shared) prefetchNotes();
  }, [shared]);
  const site = useSite();
  const ts = tripSettings(state);
  // The board shows the trip's hours, stretched to fit any plan outside them (nothing hides).
  {
    let first = num(ts.dayStart, 6);
    let last = num(ts.dayEnd, 24);
    for (const i of Object.values(state.items)) {
      if (i.startMin == null || i.day == null) continue;
      first = Math.min(first, Math.floor(i.startMin / 60));
      last = Math.max(last, Math.min(24, Math.ceil((i.startMin + i.durationMin) / 60)));
    }
    setDayHours(first, last);
  }
  setWeekStart(weekStartsOn(state, prefs));
  const [tripSettingsOpen, setTripSettingsOpen] = useState(false);
  const [prefsOpen, setPrefsOpen] = useState(false);
  const [tight, setTight] = useState<Tight | null>(null);
  const [peopleOpen, setPeopleOpen] = useState(false);
  const [shareOpen, setShareOpen] = useState(false);
  const allDays = tripDays(state.trip);
  const [selected, setSelected] = useState<string | null>(null);
  const [anchor, setAnchor] = useState<string | null>(null);
  const [panelView, setPanelView] = useState<PanelView>('itinerary');
  const [panelW, setPanelW] = useState<number>(() => num(prefs.sidebarWidth, 18));
  const [resizingPanel, setResizingPanel] = useState(false);
  const [range, setRange] = useState<Range>(() => (prefs.defaultView && prefs.defaultView !== 'trip' ? prefs.defaultView : ts.defaultView ?? 'week') as Range);
  const [cursor, setCursor] = useState<string>(allDays[0]);
  const [hovered, setHovered] = useState<string | null>(null);
  const [zoom, setZoom] = useState(() => DENSITY_ZOOM[String(prefs.density)] ?? 1);
  const theme = (prefs.theme ?? 'system') as Theme;
  // On phones the panel is the main view (itinerary list); the toggle swaps to the board.
  const [shelfOpen, setShelfOpenState] = useState(() => !shared && prefs.sidebarOpen !== false);
  const setShelfOpen = (v: boolean | ((x: boolean) => boolean)) =>
    setShelfOpenState((cur) => {
      const next = !shared && (typeof v === 'function' ? v(cur) : v);
      // On small windows the panel's state is temporary; the preference is for big ones.
      if (!smallWindow() && next !== cur) void savePrefs({ sidebarOpen: next });
      return next;
    });
  // Small windows hide the side panel on their own (and bring it back when there's room).
  useEffect(() => {
    const mq = window.matchMedia(SMALL_WINDOW);
    const apply = () => setShelfOpenState(!shared && !mq.matches && getPrefs().sidebarOpen !== false);
    if (mq.matches) apply();
    mq.addEventListener('change', apply);
    return () => mq.removeEventListener('change', apply);
  }, []);
  const [dragId, setDragId] = useState<string | null>(null);
  const [preview, setPreview] = useState<Preview | null>(null);
  const [overShelf, setOverShelf] = useState(false);
  const [settling, setSettling] = useState<string | null>(null);
  const [menuOpen, setMenuOpen] = useState(false);
  const [calOpen, setCalOpen] = useState(false);
  const [legOpen, setLegOpen] = useState<string | null>(null);
  const [askingDay, setAskingDay] = useState<string | null>(null);
  const [askingLeg, setAskingLeg] = useState<string | null>(null);
  const [datesOpen, setDatesOpen] = useState(false);
  const [focusMonth, setFocusMonth] = useState(() => monthOf(allDays[0]));
  const [compose, setCompose] = useState<ComposeSeed | null>(null);
  const [exporting, setExporting] = useState(false);
  const modal = compose != null || exporting || datesOpen || peopleOpen || tripSettingsOpen || prefsOpen;
  const hourRem = ZOOMS[zoom];

  useEffect(() => {
    document.title = `${state.trip.name} · ${String(site.siteName || 'Hermes')}`;
  }, [state.trip.name, site.siteName]);

  // ---------- visible window ----------
  const span = RANGES.find((r) => r.id === range)!.span;
  const startIdx = clamp(allDays.indexOf(cursor), 0, Math.max(0, allDays.length - span));
  const grid = range === 'overview' || range === 'month';
  const days = grid ? allDays : allDays.slice(startIdx, startIdx + span);
  // Overview: every week the trip touches, across month boundaries (it scrolls); at least
  // WEEKS_PER_PAGE rows, filled with the following (empty) weeks when the trip is short.
  const weeks = tripWeeks(state.trip);
  const page = 0;
  const pageWeeks = weeks.slice();
  while (pageWeeks.length < WEEKS_PER_PAGE) pageWeeks.push(addDays(pageWeeks[pageWeeks.length - 1], 7));
  // Month: calendar months of the trip's year(s), scrolled.
  // The calendar card swipes when you move through the trip: forward slides it left (under
  // the side panel), back slides it right. Switching views just cross-fades. Month view
  // scrolls on its own, so it doesn't swipe.
  // Day, 3 days and week are one horizontal strip of every trip day (scrolled, not paged), so
  // only the view itself is a "window"; overview pages still swipe.
  const windowKey = range === 'month' ? 'month' : range === 'overview' ? `overview:${page}` : range;
  const windowOrder = range === 'overview' ? String(page).padStart(4, '0') : (days[0] ?? '');
  const lastWindow = useRef({ key: windowKey, range, order: windowOrder, dir: 0 });
  if (lastWindow.current.key !== windowKey) {
    const dir = lastWindow.current.range === range ? (windowOrder > lastWindow.current.order ? 1 : -1) : 0;
    lastWindow.current = { key: windowKey, range, order: windowOrder, dir };
  }
  const swipeDir = lastWindow.current.dir;

  /** Make sure a day is on screen in the current view. */
  const reveal = (day: string) => {
    if (range === 'month') setFocusMonth(monthOf(day));
    else if (range === 'overview') setCursor(day);
    else if (!days.includes(day)) setCursor(day);
  };

  // ---------- selection ----------
  // Selection may point at an item that undo removed.
  const sel = selected ? state.items[selected] : undefined;
  const deselect = () => {
    setSelected(null);
    setAnchor(null);
    setLegOpen(null);
  };
  // A press outside an open plan window only closes it; the click that follows doesn't open
  // another plan (click again for that).
  const justClosed = useRef(0);
  const dismissPopover = () => {
    justClosed.current = performance.now();
    deselect();
  };
  const select = (id: string | null, at?: string) => {
    // Clicking the open plan again (on the board or in the side panel) closes it.
    if (!id || id === selected) return deselect();
    if (performance.now() - justClosed.current < 500) return;
    setLegOpen(null);
    setSelected(id);
    setAnchor(at ?? `[data-item="${id}"]`);
  };
  const scrollToBlock = (id: string) =>
    requestAnimationFrame(() =>
      requestAnimationFrame(() =>
        document.querySelector(`[data-item="${id}"], [data-pill="${id}"]`)?.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'center' }),
      ),
    );
  /** From the side panel: open next to the row, and bring the block into view on the board. */
  const focusFromList = (id: string) => {
    const it = state.items[id];
    if (narrow()) setShelfOpen(false);
    if (it?.day) {
      reveal(it.day);
      scrollToBlock(id);
    }
    select(id, narrow() ? undefined : it?.day ? `[data-row="${id}"]` : `[data-idea="${id}"]`);
  };

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (modal || typingIn(e)) return;
      const mod = e.metaKey || e.ctrlKey;
      if (mod && e.key.toLowerCase() === 'z') {
        e.preventDefault();
        dispatch({ type: e.shiftKey ? 'redo' : 'undo' });
        return;
      }
      if (e.key === 'Escape') {
        deselect();
        setCalOpen(false);
        setMenuOpen(false);
      }
      if (e.key.toLowerCase() === 'c' && !mod) {
        e.preventDefault();
        setCalOpen((v) => !v);
        return;
      }
      if (e.key === '[' && !mod) {
        e.preventDefault();
        setShelfOpen((v) => !v);
        return;
      }
      if (e.key.toLowerCase() === 'n' && !mod) {
        e.preventDefault();
        if (can.edit) setCompose({ day: null });
        return;
      }
      if (!sel || sel.locked || !can.edit) return;
      // Only the Delete key deletes a plan, never Backspace, and always behind a confirm.
      if (e.key === 'Delete') {
        e.preventDefault();
        if (!can.deleteOthers && sel.createdBy && sel.createdBy !== me) return store.toast("Only trip admins can delete other people's plans on this trip.");
        if (!confirm(`Delete "${sel.title}"? You can undo it right after.`)) return;
        dispatch({ type: 'delete', id: sel.id });
        deselect();
      }
      if (sel.day == null || sel.startMin == null) return;
      const nudge = (dDay: number, dMin: number) => {
        e.preventDefault();
        const di = clamp(allDays.indexOf(sel.day!) + dDay, 0, allDays.length - 1);
        const start = clamp(sel.startMin! + dMin, DAY_START, DAY_END - sel.durationMin);
        dispatch({ type: 'move', id: sel.id, day: allDays[di], startMin: start });
        if (dDay) reveal(allDays[di]);
      };
      if (e.key === 'ArrowUp') nudge(0, -15);
      if (e.key === 'ArrowDown') nudge(0, 15);
      if (e.key === 'ArrowLeft') nudge(-1, 0);
      if (e.key === 'ArrowRight') nudge(1, 0);
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  });

  // ---------- drag and drop ----------
  const mouse = useSensor(MouseSensor, { activationConstraint: { distance: 5 } });
  const touch = useSensor(TouchSensor, { activationConstraint: { delay: 180, tolerance: 6 } });
  // Viewers can't drag anything.
  const sensors = useSensors(...(can.edit ? [mouse, touch] : []));

  const compute = (e: DragMoveEvent): { preview: Preview | null; shelf: boolean } => {
    const id = e.active.data.current?.itemId as string;
    const over = e.over;
    if (!over) return { preview: null, shelf: false };
    if (over.id === 'shelf') return { preview: null, shelf: true };
    const day = over.data.current?.day as string | undefined;
    const it = state.items[id];
    if (day && over.data.current?.month) {
      // Month cells keep the plan's time (or 10:00 for something unplanned).
      const dur = it?.durationMin ?? 60;
      return { preview: { day, startMin: clamp(it?.startMin ?? 10 * 60, DAY_START, DAY_END - dur) }, shelf: false };
    }
    const rect = e.active.rect.current.translated;
    const col = day && document.querySelector<HTMLElement>(`[data-col="${day}"]`);
    if (!day || !rect || !col) return { preview: null, shelf: false };
    const top = col.getBoundingClientRect().top;
    const dur = it?.durationMin ?? 60;
    const raw = DAY_START + ((rect.top - top) / (remPx() * hourRem)) * 60;
    return { preview: { day, startMin: clamp(snap(raw), DAY_START, DAY_END - dur) }, shelf: false };
  };

  const onDragStart = (e: DragStartEvent) => setDragId(e.active.data.current?.itemId as string);
  const onDragMove = (e: DragMoveEvent) => {
    const r = compute(e);
    setOverShelf(r.shelf);
    setPreview((p) => (p?.day === r.preview?.day && p?.startMin === r.preview?.startMin ? p : r.preview));
  };
  const onDragEnd = (e: DragEndEvent) => {
    const id = e.active.data.current?.itemId as string;
    const r = compute(e);
    if (r.shelf) dispatch({ type: 'unschedule', id });
    else if (r.preview) dispatch({ type: 'move', id, ...r.preview });
    setSettling(id);
    requestAnimationFrame(() => requestAnimationFrame(() => setSettling(null)));
    setDragId(null);
    setPreview(null);
    setOverShelf(false);
  };
  const onDragCancel = () => {
    setDragId(null);
    setPreview(null);
    setOverShelf(false);
  };

  // ---------- side panel width ----------
  const startPanelResize = (e: React.PointerEvent) => {
    e.preventDefault();
    const left = (e.currentTarget.parentElement as HTMLElement).getBoundingClientRect().left;
    setResizingPanel(true);
    const move = (ev: PointerEvent) => {
      let w = clamp((ev.clientX - left) / remPx(), 14, 32);
      const near = PANEL_WIDTHS.find((p) => Math.abs(p.rem - w) < 0.75);
      if (near) w = near.rem;
      setPanelW(Math.round(w * 4) / 4);
    };
    const up = () => {
      window.removeEventListener('pointermove', move);
      window.removeEventListener('pointerup', up);
      setResizingPanel(false);
      // The width you drag to becomes your preference.
      setPanelW((w) => {
        void savePrefs({ sidebarWidth: Math.round(w) });
        return w;
      });
    };
    window.addEventListener('pointermove', move);
    window.addEventListener('pointerup', up);
  };

  const dragItem = dragId ? state.items[dragId] : null;
  const first = fmtDay(allDays[0]);
  const last = fmtDay(allDays[allDays.length - 1]);

  // "Ask AI" for travel times (simulated in the prototype; see travel.ts and BACKEND.md D19).
  // On the server, answers arrive as leg changes over the live stream.
  const askServer = async (pairs: { from: string; to: string }[], replace: boolean) => {
    try {
      const r = await api(`/api/t/${session.slug}/ask-travel`, { method: 'POST', body: JSON.stringify({ pairs, replace }) });
      store.toast(r.updated ? `Updated ${r.updated} travel ${r.updated === 1 ? 'time' : 'times'}.` : (r.note ?? 'Nothing to update.'));
    } catch (e) {
      store.toast((e as Error).message);
    }
  };
  const askDay = async (day: string) => {
    if (!can.edit) return;
    setAskingDay(day);
    try {
      if (server) await askServer(dayPairs(state, day), false);
      else {
        const legs = await askAI(state, dayPairs(state, day));
        if (Object.keys(legs).length) dispatch({ type: 'setLegs', legs });
      }
    } finally {
      setAskingDay(null);
    }
  };
  const askLeg = async (key: string) => {
    if (!can.edit) return;
    const [from, to] = key.split('>');
    setAskingLeg(key);
    try {
      // Asking about one leg on purpose replaces whatever is there.
      if (server) await askServer([{ from, to }], true);
      else {
        const legs = await askAI({ ...state, legs: { ...state.legs, [key]: undefined as never } }, [{ from, to }]);
        if (legs[key]) dispatch({ type: 'setLegs', legs });
      }
    } finally {
      setAskingLeg(null);
    }
  };
  const openLeg = (key: string) => {
    setSelected(null);
    setAnchor(null);
    setLegOpen(key);
  };

  const pillAnchor = (id: string) => (grid ? `[data-pill="${id}"]` : undefined);
  /** From the Tight connections card: go to that day and open the connection (or the plan). */
  const openTight = (t: Tight) => {
    reveal(t.day);
    scrollToBlock(t.to);
    if (t.short != null && !grid) window.setTimeout(() => openLeg(t.key), 350);
    else select(t.to, pillAnchor(t.to));
  };

  return (
    <DndContext
      sensors={sensors}
      collisionDetection={collision}
      onDragStart={onDragStart}
      onDragMove={onDragMove}
      onDragEnd={onDragEnd}
      onDragCancel={onDragCancel}
    >
      <div
        className={`app${shared ? ' shared' : ''}${can.edit ? '' : ' read-only'}${can.vote ? '' : ' no-vote'}${prefs.showTravelTimes === false ? ' hide-travel' : ''}${
          prefs.showLateNotes === false || ts.showLateNotes === false ? ' hide-late' : ''
        }`}
      >
        <div className="banners">
          {!!site.announcement && <div className={`banner ${String(site.announcementTone || 'info')}`}>{String(site.announcement)}</div>}
          {can.readOnlyReason === 'paused' && (
            <div className="banner readonly">
              <PauseCircle size="0.9rem" /> Editing is paused for now. You can look around; changes are off until it's back on.
            </div>
          )}
          {can.readOnlyReason === 'locked' && (
            <div className="banner readonly">
              <Lock size="0.85rem" /> This trip is locked. Only trip admins can change it.
            </div>
          )}
        </div>
        <header className="topbar">
          <div className="tb-left">
          {!shared && (
            <a className="icon-btn back-trips" href="/" aria-label="All trips" title="All trips">
              <ArrowLeft size="1.05rem" />
            </a>
          )}
          <div className="crumbs">
            <h1>{state.trip.name}</h1>
            <button className="dates" onClick={() => can.manageTrip && setDatesOpen(true)} title={can.manageTrip ? 'Change trip dates and time zone' : undefined}>
              {first.weekday} {first.date} – {last.weekday} {last.date} · {allDays.length} days
            </button>
          </div>
          {/* Positioned against the top bar so the title can truncate without clipping it. */}
          <AnimatePresence>
            {datesOpen && <TripDates key="dates" state={state} onClose={() => setDatesOpen(false)} dispatch={dispatch} />}
          </AnimatePresence>
          </div>
          {/* Middle: where you are in the trip. Click the range for the calendar. */}
          <div className="tb-center">
            <div className="seg range-seg" role="tablist" aria-label="Calendar view">
              {RANGES.map((r) => (
                <button key={r.id} role="tab" aria-selected={range === r.id} className={range === r.id ? 'on' : ''} onClick={() => setRange(r.id)}>
                  {r.label}
                </button>
              ))}
            </div>
          </div>
          <div className="tb-right">
          <div className="members" title={canSwitch ? 'Demo: click someone to see the trip as them' : 'Who is here now'}>
            {[...state.members].sort((x, y) => (x.id === me ? -1 : y.id === me ? 1 : x.name.localeCompare(y.name))).map((m) => {
              const here = online.includes(m.id);
              return (
                <button
                  key={m.id}
                  className={`avatar${m.id === me ? ' me' : ''}${server ? (here ? ' online' : ' away') : ''}`}
                  style={{ background: m.color }}
                  title={canSwitch ? (m.id === me ? `Viewing as ${m.name}` : `View as ${m.name}`) : `${m.name}${m.id === me ? ' (you)' : ''}${here ? ', here now' : ''}`}
                  onClick={() => canSwitch && setMe(m.id)}
                >
                  {m.name[0]}
                </button>
              );
            })}
          </div>
          <div className="range-nav">
            <div className="menu-anchor">
              <button
                className={`icon-btn cal-btn${calOpen ? ' on' : ''}`}
                onClick={() => setCalOpen((v) => !v)}
                title="Calendar (C)"
                aria-label="Calendar"
                aria-haspopup="dialog"
                aria-expanded={calOpen}
              >
                <CalendarDays size="1.05rem" aria-hidden />
              </button>
              <AnimatePresence>
                {calOpen && (
                  <MiniCal
                    key="cal"
                    state={state}
                    onClose={() => setCalOpen(false)}
                    onPick={(d) => {
                      // Stays open: only a click outside (or Esc) closes it.
                      setRange('day');
                      setCursor(d);
                    }}
                  />
                )}
              </AnimatePresence>
            </div>
          </div>
          {!can.edit && (
            <span className="view-only" title="Your role on this trip is read-only">
              <Eye size="0.8rem" /> View only
            </span>
          )}
          {can.download && (
            <button className="icon-btn" onClick={() => setExporting(true)} title="Export itinerary PDF" aria-label="Export PDF">
              <Download size="1rem" />
            </button>
          )}
          {server && <span className={`conn conn-${conn}`} title={conn === 'live' ? 'Live: changes sync instantly' : conn === 'connecting' ? 'Reconnecting...' : 'Offline: your changes will sync when you reconnect'} />}
          <div className="menu-anchor">
            <button className={`icon-btn${menuOpen ? ' on' : ''}`} onClick={() => setMenuOpen((v) => !v)} aria-label="More" aria-expanded={menuOpen}>
              <Settings size="1.05rem" />
            </button>
            {/* Scrim sits outside AnimatePresence so it vanishes instantly and never eats the next click. */}
            {menuOpen && <div className="scrim" onClick={() => setMenuOpen(false)} />}
            <AnimatePresence>
              {menuOpen && (
                <motion.div
                  className="menu"
                  initial={{ opacity: 0, y: -4, scale: 0.98 }}
                  animate={{ opacity: 1, y: 0, scale: 1 }}
                  exit={{ opacity: 0, y: -4, scale: 0.98 }}
                  transition={{ duration: 0.14 }}
                >
                  {!shared && (
                  <div className="menu-row">
                    <span>Edit</span>
                    <div className="seg sm">
                      <button onClick={() => dispatch({ type: 'undo' })} disabled={!canUndo} aria-label="Undo" title="Undo (Cmd+Z)">
                        <Undo2 size="0.85rem" />
                      </button>
                      <button onClick={() => dispatch({ type: 'redo' })} disabled={!canRedo} aria-label="Redo" title="Redo (Shift+Cmd+Z)">
                        <Redo2 size="0.85rem" />
                      </button>
                    </div>
                  </div>
                  )}
                  <div className="menu-row">
                    <span>Theme</span>
                    <div className="seg sm">
                      {(['system', 'light', 'dark'] as Theme[]).map((t) => (
                        <button key={t} className={theme === t ? 'on' : ''} onClick={() => savePrefs({ theme: t })}>
                          {t === 'system' ? 'Auto' : t[0].toUpperCase() + t.slice(1)}
                        </button>
                      ))}
                    </div>
                  </div>
                  <div className="menu-row">
                    <span>Density</span>
                    <div className="seg sm">
                      {['Compact', 'Default', 'Roomy'].map((label, i) => (
                        <button
                          key={label}
                          className={zoom === i ? 'on' : ''}
                          onClick={() => {
                            setZoom(i);
                            void savePrefs({ density: ['compact', 'comfortable', 'roomy'][i] });
                          }}
                        >
                          {label}
                        </button>
                      ))}
                    </div>
                  </div>
                  {!shared && (
                  <div className="menu-row">
                    <span>Side panel</span>
                    <div className="seg sm">
                      {PANEL_WIDTHS.map((p) => (
                        <button
                          key={p.label}
                          className={panelW === p.rem ? 'on' : ''}
                          onClick={() => {
                            setPanelW(p.rem);
                            void savePrefs({ sidebarWidth: p.rem });
                          }}
                        >
                          {p.label}
                        </button>
                      ))}
                    </div>
                  </div>
                  )}
                  {can.manageTrip && (
                    <>
                      <button
                        className="menu-item"
                        onClick={() => {
                          setMenuOpen(false);
                          setTripSettingsOpen(true);
                        }}
                      >
                        <Settings2 size="0.85rem" /> Trip settings...
                      </button>
                      <button
                        className="menu-item"
                        onClick={() => {
                          setMenuOpen(false);
                          setDatesOpen(true);
                        }}
                      >
                        Trip dates and time zone...
                      </button>
                    </>
                  )}
                  {server && can.manageTrip && (
                    <button
                      className="menu-item"
                      onClick={() => {
                        setMenuOpen(false);
                        setShareOpen(true);
                      }}
                    >
                      <Globe2 size="0.85rem" /> Public link...
                    </button>
                  )}
                  {!shared && (
                    <>
                      <button
                        className="menu-item"
                        onClick={() => {
                          setMenuOpen(false);
                          setPrefsOpen(true);
                        }}
                      >
                        <SlidersHorizontal size="0.85rem" /> Preferences...
                      </button>
                      <div className="menu-sep" />
                      <div className="menu-keys">
                        <span>Drag on empty time to add a plan</span>
                        <span>Drag a block to move it, drag an edge to resize</span>
                        <span>Arrow keys nudge, Delete removes, N adds, C calendar</span>
                      </div>
                      <div className="menu-sep" />
                    </>
                  )}
                  {can.managePeople && (
                    <button
                      className="menu-item"
                      onClick={() => {
                        setMenuOpen(false);
                        setPeopleOpen(true);
                      }}
                    >
                      <Users size="0.85rem" /> People and roles...
                    </button>
                  )}
                  {shared ? null : server ? (
                    <>
                      <a className="menu-item" href="/">
                        All my trips
                      </a>
                      <a className="menu-item" href="/cdn-cgi/access/logout">
                        <LogOut size="0.85rem" /> Sign out ({session.email})
                      </a>
                    </>
                  ) : (
                    <button
                      className="menu-item danger"
                      onClick={() => {
                        if (confirm('Reset the demo trip? Undo still works afterwards.')) {
                          dispatch({ type: 'reset' });
                          deselect();
                          setMenuOpen(false);
                        }
                      }}
                    >
                      Reset demo trip
                    </button>
                  )}
                </motion.div>
              )}
            </AnimatePresence>
          </div>
          {can.edit && (
            <button className={`new-plan${compose ? ' on' : ''}`} onClick={() => setCompose({ day: null })} title="Add event (N)" aria-label="Add event">
              <Plus size="0.95rem" strokeWidth={2.6} />
              <span>Add event</span>
              <kbd>N</kbd>
            </button>
          )}
          </div>
        </header>

        <main className={`main${shelfOpen ? ' panel-open' : ''}`}>
          <AnimatePresence>
            {Object.keys(state.items).length === 0 && can.edit && compose == null && (
              <motion.div className="welcome" initial={{ opacity: 0, y: 10 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 6 }}>
                <span className="wm-mark big" aria-hidden />
                <h2>Start planning {state.trip.name}</h2>
                <p>Add the flights and stays first, then ideas for things to do. Drag on the board to add a plan at a time, or press N.</p>
                <div className="welcome-actions">
                  <button className="btn primary" onClick={() => setCompose({ day: null })}>
                    <Plus size="0.9rem" strokeWidth={2.4} /> Add a plan
                  </button>
                  {can.managePeople && (
                    <button className="btn" onClick={() => setPeopleOpen(true)}>
                      <Users size="0.9rem" /> Invite people
                    </button>
                  )}
                </div>
              </motion.div>
            )}
          </AnimatePresence>
          <AnimatePresence initial={false}>
            {shelfOpen && (
              <motion.div
                className={`shelf-wrap${resizingPanel ? ' resizing' : ''}`}
                style={{ ['--shelf-w' as string]: `${panelW}rem` }}
                initial={{ width: 0, opacity: 0, marginRight: '0rem' }}
                animate={{ width: `${panelW}rem`, opacity: 1, marginRight: 'var(--gap)' }}
                exit={{ width: 0, opacity: 0, marginRight: '0rem' }}
                transition={resizingPanel ? { duration: 0 } : { type: 'spring', stiffness: 400, damping: 40 }}
              >
                <Panel
                  view={panelView}
                  onView={setPanelView}
                  width={panelW}
                  state={state}
                  days={allDays}
                  selected={selected}
                  hovered={hovered}
                  dragFromBoard={!!dragItem && dragItem.day != null}
                  onSelect={(id) => select(id, `[data-idea="${id}"]`)}
                  onFocus={focusFromList}
                  onHover={setHovered}
                  onNew={() => can.edit && setCompose({ day: null })}
                  onHoverTight={setTight}
                  onOpenTight={openTight}
                  dispatch={dispatch}
                />
              </motion.div>
            )}
          </AnimatePresence>
          {/* The side panel's edge: a strip centred on the border. Drag it to resize (remembered);
              hover it for the hide button. With the panel hidden it sits at the left edge. */}
          {!shared && (
          <motion.div
            className={`edge-zone${shelfOpen ? '' : ' closed'}${resizingPanel ? ' active' : ''}`}
            initial={false}
            animate={{ left: shelfOpen ? `calc(${panelW}rem + var(--gap) / 2)` : '0rem' }}
            transition={resizingPanel ? { duration: 0 } : { type: 'spring', stiffness: 400, damping: 40 }}
            onPointerDown={shelfOpen ? startPanelResize : undefined}
            onDoubleClick={
              shelfOpen
                ? () => setPanelW((w) => PANEL_WIDTHS[(PANEL_WIDTHS.findIndex((p) => p.rem === w) + 1) % PANEL_WIDTHS.length].rem)
                : undefined
            }
            title={shelfOpen ? 'Drag to resize' : undefined}
          >
            <button
              className="edge-toggle"
              onPointerDown={(e) => e.stopPropagation()}
              onDoubleClick={(e) => e.stopPropagation()}
              onClick={() => setShelfOpen((v) => !v)}
              aria-label={shelfOpen ? 'Hide the side panel' : 'Show the side panel'}
              title={shelfOpen ? 'Hide the side panel ([)' : 'Show the side panel ([)'}
            >
              {shelfOpen ? <ChevronLeft size="0.85rem" strokeWidth={2.75} /> : <ChevronRight size="0.85rem" strokeWidth={2.75} />}
            </button>
          </motion.div>
          )}

          <div className="board-stage">
          <AnimatePresence initial={false} mode="popLayout" custom={swipeDir}>
          <motion.div
            key={windowKey}
            className="board-card"
            custom={swipeDir}
            variants={SWIPE}
            initial="enter"
            animate="center"
            exit="exit"
            transition={{ x: { type: 'spring', stiffness: 260, damping: 32 }, opacity: { duration: 0.2 }, scale: { type: 'spring', stiffness: 260, damping: 32 } }}
          >
          {range === 'overview' || range === 'month' ? (
            (() => {
              const common = {
                state,
                allDays,
                selected,
                hovered,
                onSelect: (id: string) => select(id || null, `[data-pill="${id}"]`),
                onHover: setHovered,
                onOpenDay: (d: string) => {
                  setRange('day');
                  setCursor(d);
                },
              };
              return range === 'overview' ? <OverviewView {...common} weeks={pageWeeks} /> : <MonthsView {...common} focusMonth={focusMonth} />;
            })()
          ) : (
            <Board
              state={state}
              days={allDays}
              allDays={allDays}
              span={span}
              cursor={days[0]}
              onCursor={setCursor}
              hourRem={hourRem}
              selected={selected}
              hovered={hovered}
              tight={tight}
              dragId={dragId}
              preview={preview}
              settling={settling}
              onSelect={(id) => select(id)}
              onHover={setHovered}
              onCompose={(day, startMin, durationMin) => can.edit && setCompose({ day, startMin, durationMin })}
              onOpenLeg={openLeg}
              onAskDay={can.askAI ? askDay : undefined}
              askingDay={askingDay}
              quiet={shared}
              dispatch={dispatch}
            />
          )}
          </motion.div>
          </AnimatePresence>
          </div>
        </main>

        <AnimatePresence>
          {legOpen && !sel && (
            <Popover key={`leg-${legOpen}`} anchor={`[data-leg="${legOpen}"]`} deps={[state.legs?.[legOpen]?.minutes, range, cursor, panelW]} onDismiss={() => setLegOpen(null)}>
              <LegEditor
                key={`${legOpen}:${state.legs?.[legOpen]?.source ?? 'estimate'}`}
                legKey={legOpen}
                state={state}
                asking={askingLeg === legOpen}
                onAsk={can.askAI ? () => askLeg(legOpen) : undefined}
                onClose={() => setLegOpen(null)}
                dispatch={dispatch}
              />
            </Popover>
          )}
        </AnimatePresence>

        <AnimatePresence>
          {sel && (
            <Popover key="inspector" anchor={anchor} deps={[sel.day, sel.startMin, sel.durationMin, range, cursor, panelW]} onDismiss={dismissPopover}>
              {shared ? (
                <ShareCard key={sel.id} item={sel} state={state} onClose={deselect} />
              ) : (
                <DetailPanel key={sel.id} item={sel} state={state} days={allDays} onClose={deselect} dispatch={dispatch} />
              )}
            </Popover>
          )}
        </AnimatePresence>

        <AnimatePresence>
          {compose && (
            <Composer
              key="composer"
              seed={compose}
              state={state}
              days={allDays}
              onClose={() => setCompose(null)}
              onCreate={(item, place, booking, fact, more) => {
                dispatch({ type: 'add', item, place, booking, fact, more });
                setCompose(null);
                if (item.day) {
                  reveal(item.day);
                  scrollToBlock(item.id);
                  select(item.id, pillAnchor(item.id));
                } else select(item.id, `[data-idea="${item.id}"]`);
              }}
            />
          )}
          {shareOpen && session.slug && <ShareDialog key="share" slug={session.slug} onClose={() => setShareOpen(false)} />}
          {exporting && <ExportDialog key="export" state={state} onClose={() => setExporting(false)} />}
          {tripSettingsOpen && <TripSettingsDialog key="tripset" state={state} dispatch={dispatch} onClose={() => setTripSettingsOpen(false)} />}
          {prefsOpen && <PreferencesDialog key="prefs" state={state} me={me} dispatch={dispatch} onClose={() => setPrefsOpen(false)} />}
                    {peopleOpen && session.slug && <PeopleDialog key="people" slug={session.slug} myRole={session.role} myId={session.memberId} canInvite={can.invite} onClose={() => setPeopleOpen(false)} />}
        </AnimatePresence>
      </div>

      <AnimatePresence>
        {toast && (
          <motion.div className="toast" role="status" initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: 8 }}>
            {toast}
          </motion.div>
        )}
      </AnimatePresence>

      <DragOverlay dropAnimation={null}>
        {dragItem && (
          <DragGhost
            item={dragItem}
            state={state}
            hourRem={hourRem}
            startMin={preview?.startMin ?? dragItem.startMin}
            overShelf={overShelf}
            pill={grid}
          />
        )}
      </DragOverlay>
    </DndContext>
  );
}

function DragGhost({
  item, state, hourRem, startMin, overShelf, pill,
}: { item: TripState['items'][string]; state: TripState; hourRem: number; startMin: number | null; overShelf: boolean; pill: boolean }) {
  if (item.day != null && !overShelf && !pill) {
    const h = (item.durationMin / 60) * hourRem - 0.125;
    const who = travelersOf(state, item);
    return (
      <div className={`lifted block-like k-${item.kind}`} style={{ height: `${h}rem` }}>
        <BlockFace
          item={item}
          place={item.placeId ? state.places[item.placeId] : undefined}
          travelers={isEveryone(state, who) ? undefined : state.members.filter((m) => who.includes(m.id))}
          startMin={startMin}
          durationMin={item.durationMin}
          heightRem={h}
        />
      </div>
    );
  }
  const Icon = iconFor(item);
  return (
    <div className={`lifted pill-like k-${item.kind}`}>
      <Icon size="0.85rem" strokeWidth={2.2} aria-hidden />
      <span>{item.title}</span>
    </div>
  );
}
