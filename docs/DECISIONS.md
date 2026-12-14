# Decisions

Format: **D# — title** (status, date). Context → decision → consequences. Open questions are at the bottom.

## D1 — Design locally first, front end only (accepted, 2026-12-12)

- **Context:** the drag-and-drop UX is the whole product and the riskiest part. Backend work is well understood.
- **Decision:** build a clickable prototype in `design/` with Vite, hot reload and mock data in `localStorage`. There's no backend and no auth. We iterate on the UX together in the browser pane until it feels right.
- **Consequences:**
  - The prototype's state shape becomes the API contract.
  - Components carry over into the real app, so this isn't a throwaway.

## D2 — Two listeners, not Host routing (accepted, 2026-12-12)

- **Context:** admin and public hostnames are served from one service.
- **Decision:** admin and public run as separate listeners and routers, and admin also verifies the Access JWT itself.
- **Consequences:** a misconfigured tunnel or a forged Host header can't expose admin.

## D3 — Server-authoritative ops, not CRDT (accepted; transport is set in D10)

- **Context:** a small group edits together; the board is structured data.
- **Decision:** server-authoritative ops, with last-writer-wins per field and fractional indexing.
- **Consequences:** simple and debuggable, and the op log doubles as the history. Yjs only if we want rich-text notes.

## D4 — Data on the backed-up disk (superseded by D10: the live DB is on the fast disk, snapshots and blobs are on the backed-up disk)

- **Context:** only the backed-up disk is in the nightly Drive backup, and booking data matters.
- **Decision:** keep the DB and attachments on the backed-up disk rather than the fast disk.

## D5 — Stack: React + dnd-kit + Framer Motion, Go + SQLite (proposed)

- **Context:** need first-class drag/resize, layout animation and a large ecosystem. The back end should match the other services on the host.
- **Decision:** React with dnd-kit and Framer Motion; Go with SQLite.
- **Alternatives:**
  - Svelte with svelte-dnd-action: lighter, but weaker resize and multi-select.
  - Pragmatic drag-and-drop: good for lists, but awkward for a time grid.

## D6: Prototype interaction model (accepted, 2026-12-12)

- **Drag:** dnd-kit with **Mouse + Touch sensors**, not Pointer.
  - On mouse, drag starts after 5 px of movement, so a click still selects.
  - On touch, drag starts on a 180 ms long-press, so the board still scrolls with a finger.
  - Resize handles stop `mousedown`/`touchstart` from reaching the sensors.
- **Drop target:** found with `pointerWithin`. The start time comes from the dragged block's top edge, snapped to 15 minutes. A dashed ghost in the target column shows the exact time slot before you drop.
- **Overlaps:** overlapping blocks sit **side by side in lanes**, calendar-style, and get a warning icon. Drops are never refused; we warn instead of blocking.
- **Travel time:** straight-line distance × detour factor, split into walk / transit / long-haul buckets. This is a placeholder until real routing (v1).
- **Undo:** snapshot-based in the prototype. Typing in a field coalesces into one undo step. The real app will derive undo from the op log.

## D7: Visual design system v2 (accepted, 2026-12-12)

- **Context:** the first pass read as generic and busy. It had borders everywhere, tinted blocks with stripes, hatching, travel pills on every gap, and footer hints.
- **Decision:**
  - **The chrome is monochrome and quiet; color is reserved for plans.** Surfaces are separated by space and background, not borders. Selected states use the text color, so there's no brand accent color.
  - **Blocks are solid fills with white text and a category icon** (lucide-react). Booked blocks only add a small lock icon.
  - **The categories encode what you do:**
    - Experiences are colored: Sights blue, Culture violet, Outdoors green, Food orange, Nightlife rose, Shopping teal.
    - Logistics are neutral: Transit graphite, Stay stone.
    - A Note is a dashed outline with no fill.
  - **Colors** are defined in oklch at similar lightness, so no category shouts. Dark mode has its own slightly darker values.
  - **Travel times** appear only when you hover a day. They are always shown when the connection doesn't fit.
  - **Hotels** are a quiet neutral bar under the day headers.
  - **The inspector** floats over the board instead of squeezing it. Its header is the block's color, so it's clear what you're editing.
  - **Secondary controls** (undo, theme, density, shortcuts, reset) live in one menu.
- **Consequences:**
  - Adding a category means updating `src/kinds.tsx` and adding one `--c-*` token in `styles.css`.
  - Six vivid colors is the ceiling. Beyond that, categories become hard to tell apart.

## D8: Creating plans is always deliberate (accepted, 2026-12-12)

- **Context:** double-clicking the board created a "New plan" right away, so stray clicks left junk behind.
- **Decision:** nothing is created until you confirm it in the **composer**, a staged form.
  - On the board, a click does nothing. Press and drag on empty time to sketch a slot, or double-click; either one opens the composer pre-filled with that time.
  - Other ways to open it: **New plan** in the top bar, the N key, or "Add an idea" on the shelf.
  - Cancelling the composer deletes any files it uploaded.
- **The composer collects:** title, category, idea vs scheduled (day, start, duration), place and city, link, cost and currency, booking details (provider, confirmation number, lock time), notes, and attachments.
  - Booking details create a `Booking`, and the plan's time is locked by default.
  - A place you type in that isn't already known is stored without coordinates until geocoding exists, so it gets no travel estimate yet.

## D9: Attachments and the itinerary PDF (accepted for the prototype, 2026-12-12)

- **Attachments:**
  - Any file can be attached to any plan; photos and PDFs get previews.
  - In the prototype the files live in IndexedDB, while their metadata (`Attachment`) lives on the item. The real app stores the files on the server under the trip's data dir.
  - Detaching keeps the file so undo works. The real app needs garbage collection for files nothing references.
- **PDF export** is built entirely in the browser with **pdf-lib**, and works offline.
  - Order: cover (overview, things to check, bookings) → a page per day (times, category color bar, place, booking confirmation, cost, link, notes, attachment references) → optional ideas list → attachment index with page numbers.
  - Photos are re-encoded to JPEG at up to 2000 px; this also applies EXIF rotation and makes HEIC fail cleanly. PDFs are merged page by page, each stamped with its label (A1, A2...).
  - Other file types are listed but not embedded.
- **Known gap:** the standard PDF fonts are WinAnsi only, so Japanese and other non-Latin text prints as "?". The fix is to embed a Unicode font (for example Noto Sans JP via `@pdf-lib/fontkit`); it adds several MB, so load it only when needed.
- **Open:** keep the export in the browser (offline, no server load) or move it to the server with gotenberg? Leaning browser.

## D10: Backend built for the server (accepted, 2026-12-12)

- **Context:** Hermes will live on the server with the other production services, behind cloudflared, and `trips.example.com` is open to the internet.
- **Decision** (full spec in [BACKEND.md](BACKEND.md)):
  - **One Go binary in one hardened container.** Stdlib HTTP and `modernc.org/sqlite`, with the front end embedded in the binary.
  - **Two loopback listeners:** 8100 public, 8101 admin. Both ports were checked free. (Sign-in was later moved to Cloudflare Access, D17.)
  - **Sync is SSE + POST, not WebSocket.** The stream resumes by `seq`, and ops are idempotent.
  - **Storage:** the live SQLite DB is on the fast disk (NVMe). Hourly and daily `VACUUM INTO` snapshots and content-addressed attachment blobs go to the backed-up disk, which is backed up off-site. At most 1 hour of edits can be lost.
  - **Deploy** is git pull + `docker compose up -d --build`, so the server needs no Go or Node.
- **Consequences:**
  - Nothing new to babysit: no DB server, no cron job, no runtime on the host.
  - Restoring data means copying a snapshot back.
  - Cloudflare, DNS, Access and directory setup need sudo or the dashboard; that's a one-time list in BACKEND.md.

## D11: The left panel holds the views; the board is always on screen (accepted, 2026-12-12)

- **Context:** the List view was a separate page that replaced the board.
- **Decision:**
  - The left panel (same width) is a set of **views**. Today there is one: **Itinerary**, a day-by-day list.
  - More views slot in through the `VIEWS` table in `components/Panel.tsx`. The tab bar appears automatically once there are two or more.
  - **Unplanned** (formerly Ideas) is not a separate tab. It's a collapsible card pinned above the days, ranked by votes, with its own + button (2026-12-12).
  - Hovering an itinerary row highlights its block on the board, and the reverse. Clicking a row selects the block and scrolls to it.
  - The whole panel is a drop target, so dropping a block on it moves the block to Unplanned.
- **On phones:** the panel is the main screen (itinerary first), and the side-panel button switches to the board.

## D12: Per-person bookings; confirmation codes are private (accepted, 2026-12-12)

- **Context:** friends fly on different flights. Everyone needs to see everyone's flights, but booking codes give control of someone else's reservation.
- **Decision:**
  - A booking has `travelers`. Its block shows those people's avatars when it isn't for everyone.
  - **The confirmation code, provider-specific details (seats, rooms) and editing** are visible only to the travelers on the booking. Everyone else sees the booking itself, its time, and "Private".
  - **Checks run per person:** Leo's Narita arrival is checked against Leo's next plan, and two people's overlapping flights are not a conflict. Warnings name who they affect.
  - The PDF export follows the same rule for whoever exports it.
  - The prototype has a "view as" switch on the avatars for trying this out.
- **Consequences:**
  - Privacy needs a trustworthy identity. Each person now signs in with their own email (D17), which replaced the personal-PIN idea.
  - The server must strip private fields before sending anything. Hiding them in the UI is not enough.

## D13: Padding (accepted, 2026-12-12)

- **Decision:**
  - Each plan has "arrive early" and "time after" padding.
  - **Defaults** come from the booking type, else the category:
    - flight departure: 2h before; flight arrival: 1h after
    - train: 15m before / 10m after
    - restaurant: 10m before; ticket: 15m before; car: 15m / 15m
    - transit category: 10m before; everything else: none
  - Any plan can override its defaults.
- **A connection fits when** gap ≥ padding after A + travel + padding before B.
- **Display:** padding is **invisible** on the board until a connection doesn't fit. Then red hatched bands show the "time after" and the "leave by" window, labelled for example "Leo · short 54m · leave by 16:41".
- **Consequences:** the warning chip in the top bar, the itinerary list and the PDF all use the same calculation (`model.ts`).

## D14: Calendar views (accepted, 2026-12-12)

- **Views (in this order):** Day, 3 days, Week (a 7-day window), Month and Overview.
- **Overview** (renamed from the first "Month", 2026-12-12) is the trip's weeks, not a calendar month:
  - It shows Monday–Sunday rows with trip days. No empty weeks come before or between them. When the trip runs out, the following weeks (shown empty) fill the page to 4.
  - Weeks run straight across month boundaries. A trip over the end of March and the start of April shows as one continuous block, with the month named on the 1st.
  - Pages hold 4 weeks; the arrows move a page at a time, and the label shows the dates and page (for example "15 Mar – 11 Apr · 1/2").
  - Each row is a quarter of the screen height, so every page has the same rhythm.
- **Month** is real calendar months for the trip's year(s), scrolled continuously.
  - It opens at the trip's month, and the arrows move one month.
  - Trip days take drops. Plans that fall outside the trip show with a red outline.
- **Navigation:** arrows move by the window size. In Overview and Month, clicking a trip date opens it in Day view.
- **Month view:** you can drag plans between days; they keep their time.
- **Persistence:** the chosen view is remembered.

## D15: The inspector opens next to what you clicked (accepted, 2026-12-12)

- **Where it opens:**
  - From a block: beside the block. If there's no room it goes on the other side, or over the right end of a very wide block.
  - From the side panel: beside the row, and the board also scrolls to the block.
  - From the month grid: beside the pill.
- **Behavior:** it follows its anchor while scrolling. On phones it's a bottom sheet.

## D16: Side panel widths; scheduling needs a date and a time (accepted, 2026-12-12)

- **Panel width:** Narrow (15rem), Default (18) and Wide (25). Choose them from the menu, or drag the panel edge, which snaps to those widths; double-clicking the edge cycles through them.
  - The wide panel shows full place names.
  - The narrow panel drops the secondary lines.
- **Top bar:** just the trip title and larger, darker dates.
- **New plans:** the "Unplanned / On the schedule" toggle is gone. A plan is scheduled only if it has **both a date and a time**; otherwise it goes to Unplanned.
- **Bookings:** booking details (type, provider, code, who) are always available, both in the composer and as "Add booking details" in the inspector.

## D17: Sign-in through Cloudflare Access email codes (accepted, 2026-12-12)

- **Context:** the plan was per-trip passwords plus personal PINs. That meant an internet-facing login we'd have to build and protect, and shared passwords. Cloudflare already fronts the server and can verify emails.
- **Decision:**
  - `trips.example.com` is a Cloudflare Access app.
    - **Login method:** One-time PIN, an emailed 6-digit code that's single-use and expires in 10 minutes.
    - **Policy:** Include = the `hermes-travelers` group; Require = One-time PIN.
    - **Session:** 30 days.
  - The admin site keeps your own domain's login.
  - `/healthz` is bypassed for monitoring.
  - The backend verifies the Access JWT (signature, `iss`, per-listener `aud`, expiry) on every request, and identity is its `email` claim.
  - Trip membership and roles live in our DB. The admin page invites people by adding the member row and the Access group entry through the Cloudflare API, and revokes sessions on removal.
- **Consequences:**
  - **Gone:** passwords, PINs, our own sessions, login rate limiting, and the `x/crypto` dependency. The server has one Go dependency left.
  - **Never reaching the server:** people who aren't signed in.
  - **Private fields:** codes now rest on a verified email.
  - **Limits:** the free Zero Trust plan covers 50 users.
  - **UX:** friends see Cloudflare's sign-in page (branded "Hermes"), and codes come from `noreply@notify.cloudflare.com`, so tell them to check spam the first time.
  - **Local dev** uses `HERMES_DEV_EMAIL`, which only works on loopback outside prod.
- **Supersedes:** the trip-password and PIN parts of ARCHITECTURE/BACKEND. D2 (two listeners) still holds.

## D18: Mini calendar, editable trip dates, "Not in trip" (accepted, 2026-12-12)

- **Mini calendar:**
  - Opened by the calendar button in the top bar or the C key. Modelled on a menu-bar calendar.
  - Shows the month with prev / today / trip / next controls.
  - The trip is highlighted as a band with rounded ends, dots mark days with plans (category colors), and today is ringed.
  - Clicking a trip day opens it in Day view.
- **Trip dates:**
  - Changed by clicking the dates in the top bar, or "Change trip dates..." in the menu.
  - The editor previews which plans would fall outside before you save. It can be undone.
- **Nothing is deleted when dates shrink:**
  - Plans outside the new range keep their date and appear in a **Not in trip** card under Unplanned, with their old date in red.
  - Drag one onto a day to bring it back, or onto the panel to unplan it.
  - They count toward "to check".
- **Week start:** the mini calendar runs Sunday to Saturday, like a menu-bar calendar. Overview and Month still start on Monday (`weekStart(d, startsOn)` takes either).

## D19: Travel times from Google, the AI, or by hand (accepted, 2026-12-12)

- **Context:** the straight-line estimate is a placeholder. Google routing gives real walking and driving times in Japan but **no transit** there (checked 2026-12-12), and flights aren't routable at all.
- **Decision:** every pair of consecutive plans has a **leg** (mode, minutes, note, source), and padding (D13) adds to it.
  1. **Google, automatically:** walk, drive, and transit where Google has data. Runs on the server, cached; the key never reaches the browser.
  2. **"Ask AI", on a button** (per day, or per leg from the editor or a red warning): one request to the model (D27), with Google's minutes in the prompt.
     - The answer is structured JSON that the server validates again.
  3. **By hand:** click any travel time to set the mode, minutes and a note. That leg is "set by hand" and nothing overwrites it.
- **Display:** each travel time shows its source (Google / AI / set by hand / est.).
- **Prototype:** "Ask AI" is simulated from distance and labelled "(demo)". The Shibuya to Meiji Jingu walk is a real Google answer.

## D20: Six roles, checked on the server (accepted, 2026-12-12)

- **Context:** friends, partners and parents need different access: some plan, some only look, and some shouldn't get the documents.
- **Decision:** owner > trip admin > member > viewer with download > viewer with attachments > viewer.
  - Owner comes from `HERMES_OWNER_EMAILS` and sees every trip; the rest are per trip in `members`.
  - Trip admins manage their trip's people in the app (People and roles); nobody grants a role above their own.
  - Viewers get attachments stripped from every snapshot and event; the file endpoint refuses them. Downloads (`?download=1`), non-viewable types and PDF export need viewer_download or above.
  - Private booking codes stay with the booking's travelers regardless of role, the owner included.
- **Why:** the UI only hides controls; every rule is enforced in `server/roles.go`, `validate.go` and `files.go` and covered by `server_test.go`.

## D21: Trip names are unique per year; creators join their trip (accepted, 2026-12-12)

- **Decision:** two active trips can't share a name (case and spacing ignored) if they start in the same year. Checked on create, import, rename, date changes that cross a year, and unarchive. Archived trips don't count.
- **Also:** whoever creates a trip (the owner from the trip list, or admin) is added to it as trip admin, so it opens straight into a board they can plan on.
- **Why:** a double-click on the old admin page made two identical "China" trips; names are how people find trips.

## D22: Trip URLs are name-year; old URLs keep working (accepted, 2026-12-12)

- **Decision:** `/t/<name>-<year>` (for example `/t/china-2027`), from the trip's name and start year. A rename or a move to another year changes it, and the old URL stays as an alias that still opens the trip (the address bar updates). If an archived trip already has the URL, the new one gets `-2`.
- **Replaces:** the random suffix from D-earlier. Guessable URLs are fine: Cloudflare Access stops strangers, and trips you're not on return 404.
- **Migration:** existing trips are moved to the new form at startup (`japan-demo` → `japan-spring-break-2027`, `china-625e` → `china-2027`).

## D23: Settings at three levels, one schema (accepted, 2026-12-12)

- **Decision:** `server/settings.go` defines every setting once (key, label, help, type, default, limits) for three scopes:
  - **Site** (owner, admin site → Settings): name, announcement, pause all editing, who can create trips, invite rules, role limit, people per trip, sign-out on removal, default time zone, upload size, storage, file types, Google and AI options, backup retention, and a default for every trip setting ("New trips ·").
  - **Trip** (trip admins, menu → Trip settings): name, dates, time zone, week start, board hours, default view, currency, connection timings (buffer, airport, station, restaurant, ticket, car, late check-in), travel mode, walking distance, Ask AI, lock, and member/viewer permissions.
  - **Personal** (everyone, menu or trip list → Preferences): theme, board size, reduce motion, trip list layout, clock, week start, default view, side panel, travel times, late notes, confirm delete; plus your name and colour on each trip.
- **Enforcement:** the server validates every value and turns settings into per-request permissions (`Caps`); the client hides what would be refused. Trip settings live in the trip entity, so they sync live; a change reloads open pages.
- **One source:** `go run . schema` writes `design/src/settings.schema.json`; a server test fails if it's stale. The forms are generated from it.

## D24: Connection checks (accepted, 2026-12-12)

- **Need** = time after the earlier plan + travel + buffer + time before the later one. The buffer is the larger of `travelBuffer` (10 min) and `travelBufferPct` (15%) of the travel time; no travel, no buffer.
- **Arrivals:** clearing the airport counts from touchdown and overlaps the landing block.
- **Windows:** hotel check-in is a window: arriving after it opens is fine until the late check-in cutoff (midnight by default); it shows as a quiet note. A late check-in pushes what follows.
- **Order:** each person's day keeps its planned order, except a check-in placed before their flight or train lands, or one overlapping the next fixed plan, which moves after it.
- **Conflicts:** only two fixed plans can conflict; notes take no part. Tests: `design/src/model.test.ts` (pinned demo warnings included).

## D25: Every currency (accepted, 2026-12-12)

- **Decision:** all 157 current ISO 4217 currencies (`server/currencies.go`, generated from `Intl.supportedValuesOf('currency')` with English names), popular ones first in every picker.
- **Storage:** amounts are in minor units, except the ISO zero-decimal currencies (JPY, KRW, VND, ISK, CLP and others in `design/src/money.ts`), which are stored whole. That list must never change for an existing code.

## D26: Place suggestions from Google (accepted, 2026-12-12)

- **Decision:** typing a plan's name suggests real places (Places Autocomplete, biased to the day's hotel or the trip's places); picking one fills in the place (address, area, city, coordinates, Google id, weekly opening hours), category, typical duration and website. The form warns when the place is closed at the chosen time. Session tokens group keystrokes and the pick into one Google session; 400 lookups per person per day; details cached for a day.

## D27: AI on a local model on the server's NVIDIA GPU (accepted)

- **Decision:** the AI features (travel times, reading pasted confirmations) call a local model through any OpenAI-compatible `/v1/chat/completions` endpoint (`server/llm.go`, `HERMES_LLM_URL`, `HERMES_LLM_MODEL`). The compose file runs Ollama next to Hermes with the GPU reserved; the default model is `qwen2.5:7b-instruct` (about 5 GB, fits an 8 GB card). vLLM or llama.cpp's server work the same way.
- **Shape-safe:** every request uses `response_format: json_schema`, so the model server constrains decoding to the schema; the server validates every field again, and the person reviews a booking draft before it's saved. Pasted text is treated as data.
- **Private:** trip plans and pasted confirmations never leave the machine. The model port isn't published; only the hermes container reaches it.
- **Trade-off:** no per-call cost and no account, but a few seconds per answer and a GPU to keep. A cold start loads the model into VRAM first, so the client allows 3 minutes.

## D28: Gemini as an optional cloud model

- **Decision:** with no local model set but a Gemini key (`GEMINI_API_KEY_FILE`), the same requests go to Gemini (`server/gemini.go`): Flash-Lite by default, minimal thinking, a 4k answer cap, structured output via `responseJsonSchema`. The key is sent in a header, never in a URL.

## D29: Flights and trains keep their own time zones; paste anything is the owner's (accepted, 2026-12-13)

- **Decision:** a transit plan has From and To ends, each with a place (airports or stations from Google, which also gives the time zone), a local date and time, and a zone chip. The booking stores those local times and zones; the board shows the plan in trip time: the whole ride if it's up to 4 hours on one trip day, else "lands at" on arrival or "departs" on the way home.
- **Paste anything:** pasting into New plan (or typing) offers "Fill in with AI", first whenever Google has nothing; the AI reads any text (confirmations, messages, notes) into a plan, with IANA zones per end that the server checks. Only the site owner (`HERMES_OWNER_EMAILS`) can use it, since a confirmation is the most private thing pasted into the app.

## D30: Each day has its own time zone; plans keep local clock times (accepted, 2026-12-13)

- **Decision:** a trip has a home zone, and every day has a zone (dayzones.ts): set by hand (trip admins, `trip.dayZones`), else the zone a flight or train lands in that day, else that night's hotel (its place's zone), else the day before's. Plans store the local clock where they happen; only rides that cross zones convert.
- **Split days:** a ride that leaves and lands on the same local date in different zones splits the day: before it the board shows the old zone's clock, from landing the new one's, and the ride spans its local departure to local arrival. If it lands at or before it leaves on the clock (a short hop west), the whole day runs on the new zone and plans before the departure show their own local time on them.
- **On screen:** a dashed line with "Istanbul time +3h" where the zone changes (at landing, or at the top of a day after an overnight change); the day header shows the zone (GMT, or GMT → TRT), and admins can set it there.
- **Journeys drawn whole (2026-12-13):** every flight and train leg and layover is drawn from the booking on the days it falls on, on each day's clock (SFO-JFK and the layover on Friday in Pacific time, JFK-LHR into Saturday until landing), behind plans, and listed in the side panel. Each moment belongs to one day only (days in different zones overlap; the earlier day keeps it). The plan card sits at landing; the zone switch is drawn at the landing, just before the card.
- **Your own flights (2026-12-13):** a flight's legs are private to the people on it (server-side, like confirmation codes); everyone still sees its landing card. Day zones follow your own flights, trains and hotels, so someone else's landing never moves your clock, and only your own journeys are drawn.
- **Limits:** one split per day.

## D31: Public read-only links live on pages.example.com (accepted, 2026-12-13)

- **Decision:** a trip admin can turn on one public link per trip (menu, Public link...). Hermes renders the calendar as a single self-contained HTML page (the share build, `design/vite.share.config.ts`, with the trip inlined) and publishes it on pages.example.com, a separate static page host (optional, `HERMES_VIEW_URL`) whose `/pub/<token>/` links sit outside Cloudflare Access. trips.example.com keeps serving only signed-in people.
- **What it shows:** the calendar with no side panel; clicking a plan shows its name, time and place (name, address, a Maps link). The server builds it from an allowlist (`server/share.go`): plans with a day and time, their places, and bookings without codes, details, providers, costs or travelers. No people, notes, costs, links, attachments, votes, unplanned ideas, travel legs, opening hours, connection warnings or clashes. Flight numbers in segments are blanked; a plan's title stays as written.
- **Live enough:** a worker rebuilds the page within about a minute of a change; the URL stays the same. The link lasts until a month after the trip (at least 21 days), stretches if the trip moves later, and turning it off deletes the page.
- **Least privilege:** Hermes holds a client token (`deploy/secrets/view-token`) that can only save, publish, unpublish, extend and delete `hermes-*` pages on the page host. The API it expects is in `server/share.go`.
- **Why not on trips.example.com:** an Access Bypass path on the hostile-internet host plus a second, unauthenticated read path through the server is more surface than a static file with no network access (the page host serves it with `connect-src 'none'`).

## Open questions

- [ ] Mobile: full drag editing on phone, or list view plus light edits only?
- [ ] Currency handling for expenses: store native currency + convert on display?
- [ ] Self-host map tiles (Protomaps on the server) vs. a free hosted tile service to start?
- [x] Should trips have a no-login read-only share link? Yes, on pages.example.com (D31).
