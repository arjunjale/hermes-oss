package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"slices"
	"strconv"
	"time"
)

// reqCtx is who is asking and, for trip routes, which trip and with what role.
type reqCtx struct {
	Email    string
	Owner    bool
	Trip     *Trip
	MemberID string // "" for an owner who isn't a member of this trip
	Role     string
	Caps     Caps // role adjusted by trip and site settings
}

func (c *reqCtx) actor() actor { return actor{MemberID: c.MemberID, Role: c.Role, Caps: c.Caps} }

type handler func(w http.ResponseWriter, r *http.Request, c *reqCtx)

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v)
}

func writeErr(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func (app *App) publicRoutes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", app.healthz)
	mux.HandleFunc("GET /api/me", app.withUser(app.handleMe))
	mux.HandleFunc("POST /api/trips", app.withUser(app.handleCreateTrip))
	mux.HandleFunc("GET /api/settings/schema", app.withUser(app.handleSchema))
	mux.HandleFunc("PUT /api/me/prefs", app.withUser(app.handlePrefs))
	mux.HandleFunc("DELETE /api/me/prefs", app.withUser(app.handlePrefs))
	mux.HandleFunc("GET /api/t/{slug}/state", app.withTrip(app.handleState))
	mux.HandleFunc("POST /api/t/{slug}/ops", app.withTrip(app.handleOps))
	mux.HandleFunc("GET /api/t/{slug}/events", app.withTrip(app.handleEvents))
	mux.HandleFunc("POST /api/t/{slug}/files", app.withTrip(app.handleUpload))
	mux.HandleFunc("GET /api/t/{slug}/files/{sha}", app.withTrip(app.handleFile))
	mux.HandleFunc("POST /api/t/{slug}/ask-travel", app.withTrip(app.handleAskTravel))
	mux.HandleFunc("GET /api/t/{slug}/places/suggest", app.withTrip(app.handlePlaceSuggest))
	mux.HandleFunc("GET /api/t/{slug}/places/detail", app.withTrip(app.handlePlaceDetail))
	mux.HandleFunc("POST /api/t/{slug}/parse-booking", app.withTrip(app.handleParseBooking))
	mux.HandleFunc("GET /api/t/{slug}/people", app.withTrip(app.handlePeopleList))
	mux.HandleFunc("POST /api/t/{slug}/people", app.withTrip(app.handlePeopleAdd))
	mux.HandleFunc("PATCH /api/t/{slug}/people/{member}", app.withTrip(app.handlePeopleRole))
	mux.HandleFunc("DELETE /api/t/{slug}/people/{member}", app.withTrip(app.handlePeopleRemove))
	mux.HandleFunc("GET /api/t/{slug}/share", app.withTrip(app.handleShare))
	mux.HandleFunc("POST /api/t/{slug}/share", app.withTrip(app.handleShare))
	mux.HandleFunc("DELETE /api/t/{slug}/share", app.withTrip(app.handleShare))
	mux.Handle("/", app.spa())
	return app.secure(mux, app.cfg.PublicURL)
}

// secure adds the security headers and rejects cross-site writes (CSRF).
func (app *App) secure(next http.Handler, origin string) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "same-origin")
		h.Set("X-Frame-Options", "DENY")
		if h.Get("Content-Security-Policy") == "" {
			h.Set("Content-Security-Policy", "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; font-src 'self'; object-src 'none'; frame-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			o := r.Header.Get("Origin")
			if o != origin && !slices.Contains(app.cfg.AllowOrigins, o) {
				writeErr(w, http.StatusForbidden, "cross-site request refused")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

func (app *App) healthz(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := app.store.db.PingContext(ctx); err != nil {
		http.Error(w, "db: "+err.Error(), http.StatusServiceUnavailable)
		return
	}
	for _, d := range []string{app.cfg.DataDir, app.cfg.LakeDir + "/tmp"} {
		if err := writable(d); err != nil {
			http.Error(w, err.Error(), http.StatusServiceUnavailable)
			return
		}
	}
	w.Write([]byte("ok\n"))
}

func (app *App) withUser(h handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		email, ok := app.identify(w, r, app.cfg.PublicAUD)
		if !ok {
			return
		}
		h(w, r, &reqCtx{Email: email, Owner: app.isOwner(email)})
	}
}

// withTrip resolves the trip and the caller's role on it. A trip you're not on
// is a 404, so trip slugs can't be probed.
func (app *App) withTrip(h handler) http.HandlerFunc {
	return app.withUser(func(w http.ResponseWriter, r *http.Request, c *reqCtx) {
		t, err := app.store.TripBySlugOrAlias(r.PathValue("slug")) // old URLs keep working
		if err != nil || (t.Archived && !c.Owner) {
			writeErr(w, http.StatusNotFound, "no such trip")
			return
		}
		c.Trip = t
		if m, err := app.store.MemberByEmail(t.ID, c.Email); err == nil {
			c.MemberID, c.Role = m.MemberID, m.Role
		}
		if c.Owner {
			c.Role = roleOwner
		}
		if c.Role == "" {
			writeErr(w, http.StatusNotFound, "no such trip")
			return
		}
		c.Caps = app.caps(c.Role, app.tripSettingsOf(t.ID))
		h(w, r, c)
	})
}

func (app *App) handleMe(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	mine, err := app.store.TripsForEmail(c.Email)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	trips := []map[string]any{}
	seen := map[string]bool{}
	for _, m := range mine {
		slug := m["slug"].(string)
		t, err := app.store.TripBySlug(slug)
		if err != nil {
			continue
		}
		s := app.tripSummary(t)
		s["role"] = m["role"]
		if c.Owner {
			s["role"] = roleOwner
			if slug == app.siteStr("demoTrip") {
				s["demo"] = true
			}
		}
		trips, seen[slug] = append(trips, s), true
	}
	if c.Owner {
		// The owner sees every trip, member or not.
		all, _ := app.store.Trips()
		for _, t := range all {
			if seen[t.Slug] || t.Archived {
				continue
			}
			s := app.tripSummary(&t)
			s["role"] = roleOwner
			if t.Slug == app.siteStr("demoTrip") {
				s["demo"] = true // the owner's Demo button, not a card
			}
			trips = append(trips, s)
		}
	}
	for _, s := range trips {
		delete(s, "id")
		delete(s, "url")
	}
	writeJSON(w, 200, map[string]any{
		"email": c.Email, "name": app.store.NameForEmail(c.Email), "owner": c.Owner, "trips": trips, "logout": "/cdn-cgi/access/logout",
		"site": app.publicSite(), "prefs": app.userPrefs(c.Email), "canCreateTrips": app.canCreateTrips(c),
	})
}

// handleCreateTrip lets the owner start a trip from the trip list; they join it as trip admin.
func (app *App) handleCreateTrip(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !app.canCreateTrips(c) {
		writeErr(w, http.StatusForbidden, "you can't create trips here")
		return
	}
	var n newTrip
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<10)).Decode(&n); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	t, err := app.createTripFor(n, c.Email)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"slug": t.Slug})
}

func (app *App) handleState(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	t, err := app.store.TripByID(c.Trip.ID) // fresh seq, read before the entities
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	ents, err := app.store.Entities(t.ID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	out := map[string]any{
		"seq":      t.Seq,
		"slug":     t.Slug,
		"me":       map[string]any{"email": c.Email, "memberId": c.MemberID, "role": c.Role, "can": c.Caps},
		"site":     app.publicSite(),
		"members":  []any{},
		"places":   map[string]any{},
		"items":    map[string]any{},
		"bookings": map[string]any{},
		"legs":     map[string]any{},
		"facts":    map[string]any{},
	}
	var members []any
	for _, e := range ents {
		d := viewFor(c.MemberID, c.Role, e.Kind, e.Data, app.viewRules(c.Trip.ID))
		switch e.Kind {
		case "trip":
			out["trip"] = d
		case "member":
			members = append(members, d)
		case "place":
			out["places"].(map[string]any)[e.ID] = d
		case "item":
			out["items"].(map[string]any)[e.ID] = d
		case "booking":
			out["bookings"].(map[string]any)[e.ID] = d
		case "leg":
			out["legs"].(map[string]any)[e.ID] = d
		case "fact":
			out["facts"].(map[string]any)[e.ID] = d
		}
	}
	if members != nil {
		out["members"] = members
	}
	writeJSON(w, 200, out)
}

type opsBody struct {
	Client string `json:"client"`
	Ops    []Op   `json:"ops"`
}

func (app *App) handleOps(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.Edit && !c.Caps.Vote && (c.MemberID == "" || c.Caps.ReadOnlyReason == "paused") {
		writeErr(w, 403, readOnlyMsg(c.Caps))
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, 1<<20)
	var body opsBody
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	if len(body.Ops) > 100 {
		writeErr(w, 400, "too many changes in one request")
		return
	}
	type result struct {
		ID    string `json:"id"`
		Seq   int64  `json:"seq,omitempty"`
		Dup   bool   `json:"dup,omitempty"` // already applied (a retry): no event will be sent for it
		Error string `json:"error,omitempty"`
	}
	var results []result
	for _, op := range body.Ops {
		a, err := app.apply(c.Trip.ID, c.actor(), body.Client, op)
		if err != nil {
			results = append(results, result{ID: op.OpID, Error: err.Error()})
			continue
		}
		results = append(results, result{ID: op.OpID, Seq: a.Seq, Dup: a.Dup})
	}
	writeJSON(w, 200, map[string]any{"results": results})
}

// apply validates and stores one op, broadcasts it, and nudges the travel worker.
func (app *App) apply(tripID string, a actor, clientID string, op Op) (*Applied, error) {
	if op.Patch == nil && !op.Delete {
		op.Patch = map[string]any{}
	}
	if op.Kind == "trip" && (op.Patch["name"] != nil || op.Patch["startDate"] != nil) {
		// Renaming or moving a trip across years must keep names unique per year.
		cur, _ := app.store.Entity(tripID, "trip", tripID)
		name, start := str(cur["name"]), str(cur["startDate"])
		if v, ok := op.Patch["name"].(string); ok {
			name = v
		}
		if v, ok := op.Patch["startDate"].(string); ok && reDate.MatchString(v) {
			start = v
		}
		if (name != str(cur["name"]) || start[:min(4, len(start))] != str(cur["startDate"])[:min(4, len(str(cur["startDate"])))]) && reDate.MatchString(start) {
			if err := app.nameTaken(name, start, tripID); err != nil {
				return nil, err
			}
		}
	}
	res, err := app.store.ApplyOp(tripID, a.MemberID, clientID, op, func(before, after map[string]any) error {
		return checkOp(a, op, before, after)
	})
	if err != nil {
		return nil, err
	}
	if !res.Dup {
		app.hub.Broadcast(tripID, res)
		if op.Kind == "trip" {
			reset := false
			if op.Patch["name"] != nil || op.Patch["startDate"] != nil {
				// A new name or year means a new URL; open pages reload and pick it up.
				changed, err := app.reslug(tripID)
				reset = err == nil && changed
			}
			if _, ok := op.Patch["settings"]; ok {
				reset = true // settings can change what people may do and see
			}
			if reset {
				app.hub.Reset(tripID)
			}
		}
		switch op.Kind {
		case "item", "place", "booking":
			app.travel.Nudge(tripID)
		}
		if op.Kind == "place" && !op.Delete {
			app.travel.Geocode(tripID, op.Entity)
		}
	}
	return res, nil
}

func (app *App) handleEvents(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	fl, ok := w.(http.Flusher)
	if !ok {
		writeErr(w, 500, "streaming unsupported")
		return
	}
	h := w.Header()
	h.Set("Content-Type", "text/event-stream")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Accel-Buffering", "no")
	w.WriteHeader(200)

	sub := &Sub{MemberID: c.MemberID, Role: c.Role, ClientID: r.URL.Query().Get("client")}
	app.hub.Subscribe(c.Trip.ID, sub)
	defer app.hub.Unsubscribe(c.Trip.ID, sub)

	// Replay whatever happened since the client's last event (phone asleep, network blip).
	last := r.Header.Get("Last-Event-ID")
	if last == "" {
		last = r.URL.Query().Get("after")
	}
	if last != "" {
		after, _ := strconv.ParseInt(last, 10, 64)
		changed, ok, err := app.store.ChangedSince(c.Trip.ID, after, 3000)
		switch {
		case err != nil || !ok:
			writeEvent(w, Event{Name: "reset", Data: map[string]any{}})
		default:
			for i := range changed {
				writeEvent(w, appliedEvent(c.MemberID, c.Role, &changed[i], app.viewRules(c.Trip.ID)))
			}
		}
	}
	fl.Flush()

	ping := time.NewTicker(25 * time.Second) // under Cloudflare's 100 s idle timeout
	defer ping.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-ping.C:
			fmt.Fprint(w, ": ping\n\n")
			fl.Flush()
		case e, ok := <-sub.ch:
			if !ok {
				return
			}
			writeEvent(w, e)
			fl.Flush()
		}
	}
}

func writeEvent(w http.ResponseWriter, e Event) {
	b, _ := json.Marshal(e.Data)
	if e.ID > 0 {
		fmt.Fprintf(w, "id: %d\n", e.ID)
	}
	fmt.Fprintf(w, "event: %s\ndata: %s\n\n", e.Name, b)
}

var errForbidden = errors.New("forbidden")

func readOnlyMsg(c Caps) string {
	switch c.ReadOnlyReason {
	case "paused":
		return "editing is paused for now"
	case "locked":
		return "this trip is locked; only trip admins can change it"
	}
	return "view-only access"
}

// canCreateTrips follows the site's "Who can create trips" setting.
func (app *App) canCreateTrips(c *reqCtx) bool {
	if c.Owner {
		return true
	}
	if app.siteBool("pauseEditing") {
		return false
	}
	switch app.siteStr("whoCanCreateTrips") {
	case "everyone":
		return true
	case "admins":
		return app.store.AdminAnywhere(c.Email)
	}
	return false
}
