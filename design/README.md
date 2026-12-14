# design/: clickable prototype

This is front end only: no backend, no auth, mock data in `localStorage`. Its purpose is to get the board UX right before writing the server.

| File | What |
|---|---|
| `src/types.ts` | State shape (future API contract) |
| `src/mock.ts` | Demo trip: 16 days (20 Mar – 4 Apr 2027), Tokyo → Hakone → Kyoto (+ Nara) → Osaka (+ Hiroshima), 4 people, 18 bookings, 7 unplanned |
| `src/store.tsx` | Reducer, undo/redo, persistence. Actions map to future server ops |
| `src/kinds.tsx` | Design system: category → label, icon, color token |
| `src/files.ts` | Attachment blobs in IndexedDB |
| `src/pdf.ts` | Itinerary PDF builder (pdf-lib) |
| `src/travel.ts` | Simulated "Ask AI" for travel times |
| `src/model.ts` | Derived: lane layout, travel gaps, warnings, city per day |
| `src/App.tsx` | Drag-and-drop wiring (dnd-kit), top bar, keyboard shortcuts |
| `src/components/` | Board, MonthView (Overview + Month), MiniCal, TripDates, Block, Panel (side panel views), Shelf (Unplanned section), Popover + DetailPanel (inspector), Composer, People, Attachments, ExportDialog |
| `src/styles.css` | Tokens at the top (surfaces, text, `--c-<category>`), then components |

## Try

- **Drag** a shelf idea onto a day. Drag a block to another time or day, or back onto the shelf.
- **Resize** a block by dragging its top or bottom edge.
- **Add** a plan: drag on empty time to sketch a slot, double-click, use New plan, or press N. Nothing is created until you confirm in the composer.
- **Attach** photos or PDFs in the composer or the inspector.
- **Export:** the download icon in the top bar builds the itinerary PDF.
- **Select** a block to edit it in the side panel.
- **Keyboard:** arrows nudge the selected block (up/down 15 min, left/right one day), Delete removes it, Cmd+Z undoes.
- **Warnings:** Day 3 has a deliberately tight Shibuya → Meiji Jingu connection. The red chip in the top bar jumps to it.
- **Travel times:** hover a day to see the time between plans.
- **More menu (...):** theme, density, undo/redo, reset.
- **View as someone else:** click an avatar in the top bar. Booking codes and seat details for bookings you're not on show as Private.
- **Padding:** day 16's brunch ends too late for the 2-hour airport window, so a "leave by" band appears. Day 1 shows Leo's Narita arrival.
- **Split day:** day 14 has Universal Studios booked for Leo and Priya only.
- **Views:** Day / 3 days / Week / Month in the top bar. Click a date in Month to open it.
- **Mini calendar:** the calendar button in the top bar (or C).
- **Trip dates:** click the dates in the top bar. Shorten the trip and the cut days' plans move to "Not in trip". Cmd+Z undoes.
- **Travel times:** hover a day to see them, each labelled Google / AI / est. Click one to edit it, or use the sparkle on a day header to "Ask AI" (simulated).
