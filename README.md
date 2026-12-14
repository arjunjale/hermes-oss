# Hermes

A self-hosted group trip planner. The core is a drag-and-drop timeline board for itineraries, with bookings, flights across time zones, a map, attachments and live multiplayer. The AI features run on a local model on your own NVIDIA GPU, so trip plans and confirmations never leave your server.

- **Trip app** (`trips.example.com`): friends sign in with a code emailed to them (Cloudflare Access), and each trip lists who can edit or view it.
- **Admin site** (`admin.trips.example.com`): create trips, invite people, site settings, restore backups. A separate listener with its own Access app.
- **AI:** "Ask AI" estimates door-to-door travel times where Google has no data (trains in Japan, ferries), and the owner can paste a confirmation email to get a booking draft. Both use a local model through any OpenAI-compatible server (Ollama by default; vLLM and llama.cpp work too).
- **Public links (optional):** a read-only calendar page per trip, published to a static page host.

## Run it

Needs Docker, an NVIDIA GPU with the NVIDIA Container Toolkit, and a tunnel or reverse proxy that does sign-in (the app trusts Cloudflare Access JWTs).

```bash
cp deploy/hermes.env.example deploy/hermes.env   # then fill it in
sudo mkdir -p /srv/hermes/data /srv/hermes/lake && sudo chown 1000:1000 /srv/hermes/data /srv/hermes/lake
docker compose -f deploy/docker-compose.yml up -d --build
```

The first start downloads the model (`qwen2.5:7b-instruct`, about 5 GB). Pick another with `HERMES_LLM_MODEL` in `deploy/.env`. Optional secrets go in `deploy/secrets/`: `maps-api-key` (Google routing and place search) and `cf-api-token` (Access group sync). Full setup: [docs/BACKEND.md](docs/BACKEND.md).

## Develop

```bash
cd server && HERMES_ENV=dev HERMES_DEV_EMAIL=you@example.com go run .   # loopback only
pnpm --dir design install && pnpm --dir design dev                       # http://localhost:5173, proxies /api
```

For AI locally, run Ollama on your machine and add `HERMES_LLM_URL=http://127.0.0.1:11434/v1`. With no server, the front end falls back to an offline demo trip.

Tests: `cd server && go test ./...` and `pnpm --dir design test`. Both also run in the image build.

## Layout

| Path | What |
|---|---|
| `server/` | Go backend: one binary, SQLite, SSE sync, two listeners (trip app and admin). `llm.go` is the model client. |
| `design/` | React + TypeScript + Vite front end, embedded in the binary |
| `deploy/` | Docker Compose (Hermes + Ollama on the GPU) and the settings template |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Hosts, auth, roles, data model, sync, stack |
| [docs/BACKEND.md](docs/BACKEND.md) | Service shape, storage, travel times and AI, hardening, deploy |
| [docs/DECISIONS.md](docs/DECISIONS.md) | Decision log and open questions |
| [docs/VISION.md](docs/VISION.md) | Product ideas, from MVP to "insane" |
