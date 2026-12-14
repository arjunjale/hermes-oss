# Backend

**Goal:** one small service for a home server that needs almost no babysitting, survives a disk failure, and is safe to put on the open internet at `trips.example.com`. The AI features run on a local model on the server's NVIDIA GPU, so trip data never goes to a cloud AI.

## The shape: one Go binary, one container

| Piece | Choice | Why it fits the server |
|---|---|---|
| Language | Go, stdlib `net/http` | One static binary, about 30 MB of RAM. |
| Database | SQLite (WAL) via `modernc.org/sqlite` | Pure Go, so there's no CGO and no DB server to run, upgrade or back up separately. Backing up means copying one file. |
| Real-time | **Server-Sent Events + POST** | Stdlib only, debuggable with `curl`, and goes through cloudflared cleanly. Reconnecting resumes from the last op (see Sync). |
| Sign-in | **Cloudflare Access**: email one-time codes for friends, `@example.com` for admin | No passwords, PINs or login form in our code. People who aren't signed in never reach the server. |
| Identity | Access JWT verified with stdlib `crypto/rsa` against the team's certs | No JWT library. The verified email is the user. |
| Front end | Built into the binary with `embed` | No Node on the server. The front end is compiled while the image builds. |
| Container | Multi-stage Dockerfile → distroless `static:nonroot` | Neither Go nor Node is needed on the host. |

There is **1 Go dependency**: `modernc.org/sqlite`. Everything else, including the model client, is the standard library.

## Network

```
internet → Cloudflare → cloudflared (the server)
   trips.example.com       → Access (email code)  → 127.0.0.1:8100  trip listener
   admin.trips.example.com  → Access (@example.com)   → 127.0.0.1:8101  admin listener
   trips.example.com/healthz → Access bypass       → 127.0.0.1:8100  health check only
```

- **Both listeners are bound to loopback**, so only cloudflared can reach them, In compose that means `"127.0.0.1:8100:8100"`.
- **The two listeners have separate routers.** Admin routes don't exist on 8100, and trip routes don't exist on 8101.
- **Client IP** comes from `CF-Connecting-IP`. That header is trustworthy only because the listener is loopback-only.

## Storage: fast disk for the live DB, backed-up disk for everything else

```
/srv/hermes/data/                   fast disk (NVMe)
  hermes.db (+ -wal, -shm)          live database, all trips
/srv/hermes/lake/                   big disk, backed up off-site
  blobs/ab/cd/<sha256>              attachments, content-addressed, write-once
  snapshots/hourly/hermes-<ts>.db   VACUUM INTO every hour, keep 48
  snapshots/daily/hermes-<date>.db  VACUUM INTO at 02:45, keep 30
```

- **Why split the disks:**
  - Only the backed-up disk is backed up off-site, so all user data must end up there.
  - A live SQLite file on a spinning HDD that may spin down makes the first click of the day slow, so the live DB sits on the fast disk.
  - The service snapshots itself into the backed-up disk with `VACUUM INTO`, which produces a consistent copy even mid-write. That means no cron job and no torn copies when the backup job runs.
- **Worst case:** the fast disk dies and we lose at most 1 hour of edits. Attachments are never at risk, because they are written straight to the backed-up disk.
- **Attachments are stored by their sha256.** Re-uploading the same PDF stores nothing new, and files never change after they're written, which suits incremental backup tools well.
  - Garbage collection runs weekly and removes blobs no attachment row has referenced for 30 days, so undo still works.
- **Ownership:** the container runs as uid 1000 with umask 0002.

## Sync protocol

- `GET /t/{slug}/events` opens an SSE stream.
  - **Events:** `op` (with a per-trip sequence number `seq`), `presence` (who's here and what they're dragging) and `ping` every 25 s, which stays under Cloudflare's 100 s idle timeout.
  - **Reconnecting:** the browser sends `Last-Event-ID: <seq>` and the server replays the missed ops from the `op` table. A phone waking from sleep catches up exactly, with no full reload.
- `POST /t/{slug}/ops` submits a batch of ops.
  - **The server validates the member and role** (only member and above can write) and the shape and bounds of each op.
  - **Each op is applied in one transaction:** append to `op`, update the tables, assign the next `seq`, then broadcast.
  - **Idempotent:** every op carries a client-generated id, so a retried POST after a flaky network is harmless.
- **The ops are the actions the prototype's reducer already has:** `move`, `unschedule`, `resize`, `update`, `add`, `delete`, `vote`, `attach` and `detach`. Undo becomes "apply the inverse op", which then shows up in everyone's history.
- **Conflicts:** last writer wins per field. With fewer than 10 people on a trip, that's the right trade-off.
- **Presence** POSTs are throttled to 4 per second per person and never stored.

## Travel times between plans (D19)

Each pair of consecutive plans (per person, as in D12) has a **leg**: how you get from one to the next and how long it takes. Padding (D13) adds to the leg.

```
leg(trip_id, from_item, to_item, mode, minutes, source, note, inputs_hash, updated_at, updated_by)
  mode    walk | transit | train | drive | taxi | flight
  source  google | ai | manual            (no row = the straight-line estimate)
```

`inputs_hash` covers both places, the mode and the departure hour. When a plan moves or its place changes, the hash changes and the leg is recomputed. A `manual` leg is never overwritten; it's flagged "check this" instead.

### Layer 1: Google, automatic

- **When:** whenever a plan's time or place changes, a background worker asks Google for the legs on both sides of it.
- **What:** walk, drive, and transit where Google has data, departing at the end time of the first plan.
- **Japan caveat:** as of 2026-12, Google returns walk and drive in Japan but **no transit routes** (it does in the US). Japanese trains therefore fall through to layer 2, and the leg keeps the estimate until then.
- **Key:** a Google Maps key in `deploy/secrets/maps-api-key`, held only on the server and never sent to the browser.
- **Cache:** results are cached in SQLite by (from, to, mode, hour of week) for 30 days. A trip's worth of legs costs a few cents of Google quota.
- **Failure:** the straight-line estimate stays, labelled "est.".

### Layer 2: "Ask AI", on a button, answered by a local model

- **Where the button is:** on a day (all its legs) and on a single leg (in the leg editor, or from a red warning).
- **Endpoint:** `POST /api/t/{slug}/ask-travel` with up to 30 `{from, to}` pairs.
  - Editors and above. 20 asks per person per day (site setting).
- **The model:** a local model on the server's NVIDIA GPU, served by Ollama next to Hermes in `deploy/docker-compose.yml` (default `qwen2.5:7b-instruct`, about 5 GB, fits an 8 GB card). `server/llm.go` talks to any OpenAI-compatible `/v1/chat/completions` endpoint, so vLLM or llama.cpp's server work too (`HERMES_LLM_URL`, `HERMES_LLM_MODEL`).
  - It sends only what's needed: plan titles, place names and coordinates, times. It never sends confirmation codes, emails or notes.
  - **No tools:** Google's walking, transit and driving minutes go into the prompt up front, and the model uses its own knowledge where Google has no data (trains in Japan, ferries).
  - **The answer is structured output** (`response_format: json_schema`, so the server constrains decoding to the schema): `{legs: [{from, to, mode, minutes, note}]}`. The server validates every leg again (known item ids, 1 to 1440 minutes, a known mode) and drops anything else.
- **Saving:** results are stored as `source = ai` with the model's note (e.g. "Nankai Rapi:t from Namba, about 40 min, plus 10 min walk") and broadcast as a normal op, so everyone sees them and undo works.
- **Cost:** none per ask; a few seconds of GPU time. The model unloads from VRAM after 30 idle minutes.
- **Optional cloud model:** with no `HERMES_LLM_URL` but a Gemini key, the same requests go to Gemini (`server/gemini.go`). With neither, the button is hidden and nothing else changes.
- **The same path reads pasted confirmations** (`POST /api/t/{slug}/parse-booking`): the owner pastes an email or ticket, the model returns a booking draft that matches a schema, and the person reviews it before anything is saved.

### Editing by hand

Anyone who can edit can open a leg (click its time on the board) and set the mode, minutes and a note. That leg becomes `manual` and wins over both layers until reset.

## Sign-in: Cloudflare Access with emailed codes (D17)

The backend has no login of its own. Cloudflare Access sits in front of both hostnames and handles sign-in at Cloudflare's edge. Only signed-in requests reach the tunnel, and every one carries a signed token naming the user.

**What a friend sees:**
1. They open `trips.example.com` and get Cloudflare's sign-in page, branded "Hermes".
2. They enter their email and receive a 6-digit code from `noreply@notify.cloudflare.com`. It's single-use and expires in 10 minutes.
3. They're signed in for 30 days and land on their trips.

Cloudflare only sends a code to emails the policy allows. Anyone else sees "code sent" and never gets one.

### Cloudflare setup (in the dashboard, once)

| Access application | Login method | Policy | Session |
|---|---|---|---|
| `trips.example.com` | One-time PIN | **Include:** Access group `hermes-travelers` (email list). **Require:** login method = One-time PIN | 30 days |
| `trips.example.com/healthz` | none | **Bypass** (returns only `ok`; for Uptime Kuma) | - |
| `admin.trips.example.com` | the existing `@example.com` login | **Include:** emails ending in `@example.com` | 24 hours |

- **Policy gotcha:** put the emails under Include and One-time PIN under **Require**. Include rules are OR'd, so One-time PIN under Include would let *any* email in.
- **Cookie settings:** set the Access cookie to SameSite **Lax** and HttpOnly on both apps.
- **Branding:** set the login page name and logo under Zero Trust → Custom pages.
- **Seats:** the free plan covers **50 users**. A seat is used the first time someone signs in, and seats can be removed in the dashboard.

### What the backend does with it

- **Every request is verified, on both listeners:**
  - The JWT comes from the `Cf-Access-Jwt-Assertion` header.
  - Check the RS256 signature against `https://<team>.cloudflareaccess.com/cdn-cgi/access/certs`. Cache the keys and refetch on an unknown `kid`, since Cloudflare rotates them.
  - Check `iss`, `exp` and `nbf`.
  - Check `aud` against **that listener's own** Access app tag. A travel token can't be replayed on admin, and the reverse also fails.
  - Missing or invalid token → `403`, plus an error log line. Through the tunnel this only happens if Cloudflare is misconfigured, which is exactly why we check: a route accidentally left open still has no way in.
- **Identity = the verified `email` claim**, lowercased. We never trust `Cf-Access-Authenticated-User-Email` or any other unsigned header.
- **Authorization lives in our database:**
  - `members(trip_id, member_id, email, role)` decides which trips an email sees and what it may do there. Roles, highest first: owner (from config, every trip), admin, member, viewer_download, viewer_attachments, viewer (D20). `server/roles.go` is the one place that maps roles to capabilities.
  - A trip you're not on returns `404`, so its existence isn't revealed.
- **Private fields (D12):** `confirmation`, `details_json` and private attachments are stripped from every snapshot, op broadcast and export unless the request's member is in `booking_traveler`.
  - SSE fan-out is serialized per session for this reason.
  - Only travelers can edit those fields.
- **No cookies of our own:**
  - The Access cookie (`CF_Authorization`) is the session, so there's no signing key or epoch to manage.
  - **Sign out** is a link to `/cdn-cgi/access/logout`.

### Inviting and removing people (admin page)

- **Invite** (email, name, role, trip):
  1. Insert the `member` row.
  2. Add the email to the `hermes-travelers` Access group through the Cloudflare API.
  3. Show the link to share. Cloudflare sends no invite email, and we don't either.
- **Remove:** delete the member row.
  - If the email is on no other trip, remove it from the Access group and call Access **revoke user sessions**, so they're out immediately rather than in 30 days.
- **API token:** scoped to *Access: Organizations, Identity Providers, and Groups: Edit* on this account only. It's kept in `deploy/secrets/cf-api-token` (0600) and mounted read-only into the container.
  - If the token is missing, the admin page still works but tells you to add the email to the group by hand.

### Local development

- `HERMES_DEV_EMAIL=you@example.com` skips JWT checks and acts as that user.
- It is honoured only when every listener is bound to loopback **and** `HERMES_ENV` is not `prod`. If dev mode is requested in any other setup, the service refuses to start.

## Hardening

Everyone reaching the app is signed in, but that's still not a reason to trust them.

- **CSRF:** every non-GET request must carry `Origin: https://trips.example.com` (or the admin origin), in addition to SameSite=Lax on the Access cookie.
- **Headers:** a strict CSP (`default-src 'self'`, no third-party anything), `nosniff`, `frame-ancestors 'none'`, and `Referrer-Policy: same-origin`.
- **Uploads:**
  - Limits: 25 MB per file, 2 GB per trip, and 1 MB per JSON body.
  - Images and PDFs display inline; any other type is forced to download.
  - **Every file response gets `Content-Security-Policy: sandbox`**, so an uploaded HTML or SVG file can never run script on our origin.
- **Limits:**
  - Ops and presence are rate-limited per member.
  - SSE streams are capped per member.
  - `ReadHeaderTimeout` and per-handler timeouts are set on every server.
- **Container:** read-only root filesystem, non-root user, `cap_drop: [ALL]`, `no-new-privileges`, and a 512 MB memory limit. Only the two data directories are mounted.
- **Admin site** covers creating and archiving trips, inviting and removing people, changing roles, exporting a trip as a zip, and restoring a snapshot.

## Deploy (git, like everything else)

- **First time on the server:** `git clone`, copy `deploy/hermes.env.example` to `deploy/hermes.env`, and install the NVIDIA Container Toolkit.
- **Every release:** `git pull && docker compose -f deploy/docker-compose.yml up -d --build` (about 1 s of downtime). Clients reconnect their SSE streams and replay what they missed.
- **Migrations:** numbered SQL files, applied on start, forward-only. The service takes a snapshot before running any migration.
- **Rollback:** `git checkout <tag> && docker compose up -d --build`. Restoring data means copying a snapshot back, from the admin page or by hand.
- **Health:**
  - `/healthz` checks that the DB answers and that both data dirs are writable.
  - Point an uptime checker at `https://trips.example.com/healthz`.
- **Logs:** JSON lines to stdout, read with `docker logs hermes`.

### One-time setup

1. Add two ingress rules to `/etc/cloudflared/config.yml` (8100, 8101) and restart cloudflared.
2. Create DNS CNAMEs for the trip and admin hostnames pointing at the tunnel.
3. In Zero Trust:
   - Add **One-time PIN** as a login method. New accounts don't get it by default.
   - Create the `hermes-travelers` group.
   - Create the three Access applications in the table above.
   - Note the **AUD tag** for the trip app and the admin site; they go into the service config.
4. Optional: create the scoped API token (`deploy/secrets/cf-api-token`) and a Google Maps key (`deploy/secrets/maps-api-key`). Without the Maps key, travel times stay estimates until someone asks the AI.
5. `sudo mkdir -p /srv/hermes/data /srv/hermes/lake && sudo chown 1000:1000 /srv/hermes/data /srv/hermes/lake`.
6. GPU: install the NVIDIA driver and the NVIDIA Container Toolkit, then check with `docker run --rm --gpus all nvidia/cuda:12.4.1-base-ubuntu22.04 nvidia-smi`. The first `up` downloads the model (`ollama-pull`).

## Not chosen, and why

- **Postgres:** it would be another server to upgrade and back up. SQLite handles this load with room to spare.
- **Node/Bun backend:** that would put a second runtime and an npm supply chain on the server. Go matches what's already there.
- **WebSockets:** they would work through cloudflared too, but SSE + POST needs no dependency, retries are plain HTTP, and resume-by-`seq` is built into SSE. If live cursors at 30 Hz ever matter, they can be revisited.
- **Trip passwords + personal PINs (the earlier design):** that meant writing our own login, brute-force protection and session handling for an internet-facing form, and a shared password is still shared. Access gives verified emails for free.
- **Our own emailed codes:** that would mean an outbound mail provider, SPF/DKIM for your domain, code storage and rate limits. It does the same job as Access's One-time PIN with more to run and secure.
- **Cloud Run / Firebase:** they would put the data off your own server and add cost. The point is that you own it.
- **A cloud AI API by default:** trip plans and pasted confirmations would leave the server. A 7B-class model on a consumer GPU handles these two bounded, schema-shaped questions well.
- **PDF on the server (gotenberg):** the itinerary PDF already builds in the browser (D9), works offline and costs the server nothing. That decision is open again only if we need server-side scheduled PDFs.
