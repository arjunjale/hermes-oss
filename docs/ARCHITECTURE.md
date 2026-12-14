# Architecture (draft)

The backend and how it runs on the server are specified in [BACKEND.md](BACKEND.md); this file is the overview.

## Hosts

| Hostname | Who | Sign-in (Cloudflare Access) | host port |
|---|---|---|---|
| `trips.example.com` | Friends and family | Emailed one-time code; email must be in the `hermes-travelers` group | `127.0.0.1:8100` |
| `admin.trips.example.com` | The owner | Your own domain's login (`@example.com`) | `127.0.0.1:8101` |

- **Isolation:** one binary runs **two listeners** with separate routers, instead of routing on the Host header. Admin routes simply don't exist on `:8100`.
- **Tokens:** each listener accepts only its own Access app's token (`aud`), so a travel token can't be used on admin.
- **Ports:** 8100 and 8101 bind to loopback only.
- **Public links (D31):** a trip's read-only public page is a static file on pages.example.com (`/pub/<token>/hermes-<trip>`), published by Hermes to a separate static page host (optional, `HERMES_VIEW_URL`) with a token that may only touch `hermes-*` pages. Nothing unauthenticated reaches Hermes.

## Auth (D17; details in BACKEND.md)

- **Sign-in happens at Cloudflare, not in our app.**
  - Friends enter their email and get a 6-digit code (Cloudflare Access One-time PIN). Cloudflare sends codes only to emails we've allowed.
  - Requests from people who aren't signed in never reach the server.
- **Identity:** the backend verifies the Access JWT on every request and uses its `email` claim. There are no passwords, PINs, or cookies of our own.
- **Authorization is ours (D20):** `members(trip_id, email, role)`, six levels:
  - **owner** (`HERMES_OWNER_EMAILS`): every trip without being added, plus the admin site.
  - **admin** (trip admin): everything a member can do, plus managing that trip's people from inside the app.
  - **member:** changes plans and bookings.
  - **viewer_download:** read-only; opens and downloads attachments and exports the PDF.
  - **viewer_attachments:** read-only; opens attachments inline only, no downloads or export.
  - **viewer:** plans only; attachments are stripped and the file endpoint refuses them.
  - Trips you're not on return 404. Nobody can grant a role above their own.
- **Private fields (D12):** confirmation codes and booking details go only to the booking's travelers, whatever their role (the owner too). Since identity is a verified email, this holds up.
- **Invites:** the admin page adds someone to a trip and to the Access group through the Cloudflare API. Removing someone also revokes their Access sessions.
- **Sensitive fields:** no passport numbers in MVP.

## Data model (first cut)

```
trip(id, slug, name, start_date, end_date, home_tz, cover, archived, created_at)
member(id, trip_id, email, name, color, role[admin|member|viewer_download|viewer_attachments|viewer])   -- email = verified Access identity; UNIQUE(trip_id, email)
place(id, trip_id, name, lat NULL, lng NULL, address, city, hours_json, source_url)   -- lat/lng NULL until geocoded
item(id, trip_id, kind[sights|culture|nature|food|nightlife|shopping|transit|stay|note], title, notes,
     day DATE NULL,            -- NULL = on the Idea Shelf
     start_min INT NULL,       -- minutes from local midnight
     duration_min INT,
     order_key TEXT,           -- fractional index (shelf order / same-time ties)
     place_id NULL, booking_id NULL, locked BOOL, status[idea|planned|booked],
     cost_cents NULL, currency NULL, link NULL, pad_before NULL, pad_after NULL,   -- NULL = default padding (D13)
     created_by, updated_at)
booking(id, trip_id, type[flight|hotel|train|car|ticket|restaurant], provider, confirmation,
        start_at TIMESTAMPTZ, start_tz, end_at, end_tz, details_json, cost_cents, currency,
        cancel_by NULL)
booking_traveler(booking_id, member_id)           -- who's on it; only they receive confirmation/details_json
attachment(id, trip_id, booking_id NULL, item_id NULL, filename, mime, size, width NULL, height NULL, sha256, path, added_by, added_at)
vote(item_id, member_id, value)
leg(trip_id, from_item, to_item, mode, minutes, source[google|ai|manual], note, inputs_hash, updated_at)   -- D19
op(id, trip_id, member_id, ts, kind, payload_json)   -- append-only log → undo + history
```

- **Days** are derived from the trip date range. The per-day time zone is the hotel's time zone, or else the trip's `home_tz`. An override table is only needed if that proves wrong.

## Sync

- **Server-authoritative ops: POST to submit, Server-Sent Events to receive** (details in BACKEND.md).
  - A client POSTs an op (`item.move {id, day, start_min, order_key}`) with a client-generated id, which makes retries idempotent.
  - The server validates it, applies it in a SQLite transaction, appends it to `op` with the next per-trip `seq`, and broadcasts it over SSE.
  - A reconnecting client sends `Last-Event-ID: <seq>` and gets exactly the ops it missed.
- **Optimistic UI:** the client applies the op immediately and reconciles with the server's echo.
- **Concurrency:** conflicts are last-writer-wins per field. That's enough for 2–8 people.
- **Ordering:** fractional indexing means a reorder touches one row.
- **Rich text:** Yjs is reserved for shared rich-text notes, if we ever want them. There are no CRDTs for the board.

## Stack (proposed, see DECISIONS)

- **Front end:** React, TypeScript and Vite. dnd-kit (drag, resize, multi-select) and Framer Motion (layout animation).
  - Map: MapLibre GL with self-hosted Protomaps `.pmtiles` on the server, so there's no API bill.
- **Back end:** Go (stdlib `net/http`, SSE, stdlib RSA for Access JWTs) and SQLite (`modernc.org/sqlite`, no CGO), its only dependency. The front end is embedded in the binary.
- **Storage on the server:**
  - The live DB is on `/srv/hermes/data/` (fast disk).
  - The service writes `VACUUM INTO` snapshots to `/srv/hermes/lake/snapshots/`, hourly (keep 48) and daily (keep 30).
  - Attachments are content-addressed blobs under `/srv/hermes/lake/blobs/`.
  - **Only the backed-up disk is backed up off-site**, so every piece of user data ends up there.
- **Deploy:** `git pull && docker compose -f deploy/docker-compose.yml up -d --build` (multi-stage build, distroless image, plus an Ollama container on the NVIDIA GPU), and two ingress rules in your tunnel config.

## Integrations (later)

- **Travel time (D19):** Google routing on the server, automatic. "Ask AI" (a local model on the GPU, `server/llm.go`) for trains and anything Google can't route. Manual override always wins.
- **Email-in:** Cloudflare Email Routing → a Worker → `POST` to an admin-authenticated ingest endpoint over the tunnel.
- **AI:** server-side calls only, to a model on your own GPU by default. No key or model endpoint ever reaches the browser.
- **PDF:** built in the browser (D9). The gotenberg sidecar is only an option if server-side scheduled PDFs are ever needed.
