package main

import (
	_ "embed"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path"
	"regexp"
	"sort"
	"strings"
	"time"
)

func (app *App) adminRoutes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", app.healthz)
	// The admin page is the front end's second entry (design/admin.html); only this listener serves it.
	mux.HandleFunc("GET /{$}", app.withAdmin(func(w http.ResponseWriter, r *http.Request, email string) {
		app.serveWebFile(w, r, "admin.html")
	}))
	mux.HandleFunc("GET /assets/", app.withAdmin(func(w http.ResponseWriter, r *http.Request, email string) {
		app.serveWebFile(w, r, strings.TrimPrefix(path.Clean(r.URL.Path), "/"))
	}))
	mux.HandleFunc("GET /admin/api/whoami", app.withAdmin(func(w http.ResponseWriter, r *http.Request, email string) {
		writeJSON(w, 200, map[string]any{"email": email, "publicUrl": app.cfg.PublicURL, "cloudflare": app.cf.configured(), "google": app.cfg.MapsKey != "", "ai": app.aiBackend(), "roles": tripRoles})
	}))
	mux.HandleFunc("GET /admin/api/trips", app.withAdmin(app.adminTrips))
	mux.HandleFunc("GET /admin/api/settings", app.withAdmin(app.adminSettings))
	mux.HandleFunc("PUT /admin/api/settings", app.withAdmin(app.adminSettings))
	mux.HandleFunc("DELETE /admin/api/settings", app.withAdmin(app.adminSettings))
	mux.HandleFunc("POST /admin/api/trips", app.withAdmin(app.adminCreateTrip))
	mux.HandleFunc("POST /admin/api/trips/import", app.withAdmin(app.adminImport))
	mux.HandleFunc("GET /admin/api/trips/{id}/export", app.withAdmin(app.adminExport))
	mux.HandleFunc("POST /admin/api/trips/{id}/archive", app.withAdmin(app.adminArchive))
	mux.HandleFunc("GET /admin/api/trips/{id}/people", app.withAdmin(app.adminPeople))
	mux.HandleFunc("POST /admin/api/trips/{id}/people", app.withAdmin(app.adminInvite))
	mux.HandleFunc("PATCH /admin/api/trips/{id}/people/{member}", app.withAdmin(app.adminRole))
	mux.HandleFunc("DELETE /admin/api/trips/{id}/people/{member}", app.withAdmin(app.adminRemove))
	mux.HandleFunc("GET /admin/api/snapshots", app.withAdmin(func(w http.ResponseWriter, r *http.Request, email string) {
		writeJSON(w, 200, map[string]any{"snapshots": listSnapshots(app.cfg.LakeDir)})
	}))
	return app.secure(mux, app.cfg.AdminURL)
}

func (app *App) withAdmin(h func(http.ResponseWriter, *http.Request, string)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		email, ok := app.identify(w, r, app.cfg.AdminAUD)
		if !ok {
			return
		}
		if !app.adminAllowed(email) {
			app.log.Warn("admin_denied", "email", email)
			http.Error(w, "Not allowed", http.StatusForbidden)
			return
		}
		h(w, r, email)
	}
}

func (app *App) adminTrips(w http.ResponseWriter, r *http.Request, _ string) {
	trips, err := app.store.Trips()
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	out := []map[string]any{}
	for _, t := range trips {
		ms, _ := app.store.Members(t.ID)
		s := app.tripSummary(&t)
		s["signIns"] = len(ms)
		out = append(out, s)
	}
	writeJSON(w, 200, map[string]any{"trips": out})
}

var reSlugBad = regexp.MustCompile(`[^a-z0-9]+`)

func slugify(name string) string {
	s := strings.Trim(reSlugBad.ReplaceAllString(strings.ToLower(name), "-"), "-")
	if len(s) > 40 {
		s = strings.Trim(s[:40], "-")
	}
	if s == "" {
		s = "trip"
	}
	return s
}

type newTrip struct {
	Name      string `json:"name"`
	StartDate string `json:"startDate"`
	EndDate   string `json:"endDate"`
	TZ        string `json:"tz"`
	MyName    string `json:"myName"` // the creator's name on the trip
}

// createTripFor creates a trip and adds whoever created it as its trip admin, so it opens
// straight into a board they can plan on (and their own booking codes work).
func (app *App) createTripFor(n newTrip, email string) (*Trip, error) {
	if _, err := time.LoadLocation(n.TZ); n.TZ != "" && err != nil {
		return nil, fmt.Errorf("unknown time zone %q", n.TZ)
	}
	t, err := app.createTrip(n)
	if err != nil {
		return nil, err
	}
	name := strings.TrimSpace(n.MyName)
	if name == "" {
		name = nameFromEmail(email)
	}
	if _, err := app.invite(t.ID, roleOwner, inviteReq{Email: email, Name: name, Role: "admin"}); err != nil {
		app.log.Warn("create_trip_add_creator", "trip", t.Slug, "err", err.Error())
	}
	return t, nil
}

func nameFromEmail(email string) string {
	local := strings.Split(email, "@")[0]
	local = strings.FieldsFunc(local, func(r rune) bool { return r == '.' || r == '_' || r == '-' || r == '+' })[0]
	if local == "" {
		return "Me"
	}
	return strings.ToUpper(local[:1]) + local[1:]
}

// tripSummary is what trip lists show: name, dates, size, and who's on it.
func (app *App) tripSummary(t *Trip) map[string]any {
	ents, _ := app.store.Entities(t.ID)
	out := map[string]any{"id": t.ID, "slug": t.Slug, "archived": t.Archived, "url": app.cfg.PublicURL + "/t/" + t.Slug}
	people := []map[string]any{}
	plans, unplanned := 0, 0
	kinds := map[string]int{}
	days := map[string]map[string]int{} // date -> kind -> scheduled plans
	city := map[string]string{}         // place id -> city
	type stop struct {
		day   string
		start float64
		place string
		city  string
	}
	var stops []stop
	for _, e := range ents {
		switch e.Kind {
		case "trip":
			out["name"], out["startDate"], out["endDate"], out["tz"] = e.Data["name"], e.Data["startDate"], e.Data["endDate"], e.Data["tz"]
		case "member":
			people = append(people, map[string]any{"name": e.Data["name"], "color": e.Data["color"]})
		case "place":
			city[e.ID] = str(e.Data["city"])
		case "item":
			plans++
			k := str(e.Data["kind"])
			kinds[k]++
			day := str(e.Data["day"])
			if day == "" {
				unplanned++
				continue
			}
			if days[day] == nil {
				days[day] = map[string]int{}
			}
			days[day][k]++
			start, _ := e.Data["startMin"].(float64)
			if k != "transit" && k != "note" {
				stops = append(stops, stop{day, start, str(e.Data["placeId"]), str(e.Data["city"])})
			}
		}
	}
	// The route: cities in the order you visit them (a city needs two plans to count).
	sort.Slice(stops, func(i, j int) bool {
		if stops[i].day != stops[j].day {
			return stops[i].day < stops[j].day
		}
		return stops[i].start < stops[j].start
	})
	seen := map[string]int{}
	cityOf := func(st stop) string {
		if st.city != "" {
			return st.city
		}
		return city[st.place]
	}
	for _, st := range stops {
		seen[cityOf(st)]++
	}
	route := []string{}
	for _, st := range stops {
		c := cityOf(st)
		if c == "" || seen[c] < 2 || (len(route) > 0 && route[len(route)-1] == c) {
			continue
		}
		route = append(route, c)
	}
	out["people"], out["plans"], out["unplanned"], out["kinds"], out["days"], out["route"] = people, plans, unplanned, kinds, days, route
	return out
}

// nameTaken enforces one trip per name per year (by start date), ignoring archived trips.
func (app *App) nameTaken(name, startDate, exceptID string) error {
	trips, err := app.store.Trips()
	if err != nil {
		return err
	}
	key := strings.ToLower(strings.Join(strings.Fields(name), " "))
	for _, t := range trips {
		if t.Archived || t.ID == exceptID {
			continue
		}
		d, err := app.store.Entity(t.ID, "trip", t.ID)
		if err != nil {
			continue
		}
		if strings.ToLower(strings.Join(strings.Fields(str(d["name"])), " ")) == key && len(str(d["startDate"])) >= 4 && str(d["startDate"])[:4] == startDate[:4] {
			return fmt.Errorf("There's already a trip called %q in %s", strings.TrimSpace(name), startDate[:4])
		}
	}
	return nil
}

func (app *App) createTrip(n newTrip) (*Trip, error) {
	n.Name = strings.TrimSpace(n.Name)
	if n.Name == "" || !reDate.MatchString(n.StartDate) || !reDate.MatchString(n.EndDate) || n.StartDate > n.EndDate {
		return nil, fmt.Errorf("need a name and start <= end dates (YYYY-MM-DD)")
	}
	if err := app.nameTaken(n.Name, n.StartDate, ""); err != nil {
		return nil, err
	}
	if n.TZ == "" {
		n.TZ = "UTC"
	}
	slug, err := app.uniqueSlug(slugBase(n.Name, n.StartDate), "")
	if err != nil {
		return nil, err
	}
	return app.store.CreateTrip(slug, map[string]any{"name": n.Name, "startDate": n.StartDate, "endDate": n.EndDate, "tz": n.TZ, "settings": app.newTripSettings()})
}

func (app *App) adminCreateTrip(w http.ResponseWriter, r *http.Request, email string) {
	var n newTrip
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<10)).Decode(&n); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	t, err := app.createTripFor(n, email)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, app.tripSummary(t))
}

// importedTrip is the prototype's TripState shape (and what export produces).
type importedTrip struct {
	Trip     map[string]any            `json:"trip"`
	Members  []map[string]any          `json:"members"`
	Places   map[string]map[string]any `json:"places"`
	Bookings map[string]map[string]any `json:"bookings"`
	Items    map[string]map[string]any `json:"items"`
	Legs     map[string]map[string]any `json:"legs"`
}

func (app *App) importTrip(in importedTrip) (*Trip, error) {
	if in.Trip == nil {
		return nil, fmt.Errorf("missing trip")
	}
	t, err := app.createTrip(newTrip{Name: str(in.Trip["name"]), StartDate: str(in.Trip["startDate"]), EndDate: str(in.Trip["endDate"]), TZ: str(in.Trip["tz"])})
	if err != nil {
		return nil, err
	}
	sys := actor{System: true, MemberID: "admin"}
	put := func(kind, id string, data map[string]any) error {
		patch := map[string]any{}
		for k, v := range data {
			if k != "id" {
				patch[k] = v
			}
		}
		_, err := app.apply(t.ID, sys, "", Op{Kind: kind, Entity: id, Patch: patch})
		return err
	}
	for _, m := range in.Members {
		if err := put("member", str(m["id"]), m); err != nil {
			return nil, fmt.Errorf("member %v: %w", m["id"], err)
		}
	}
	for _, group := range []struct {
		kind string
		m    map[string]map[string]any
	}{{"place", in.Places}, {"booking", in.Bookings}, {"item", in.Items}, {"leg", in.Legs}} {
		for id, d := range group.m {
			if group.kind == "leg" {
				delete(d, "simulated")
			}
			if err := put(group.kind, id, d); err != nil {
				return nil, fmt.Errorf("%s %s: %w", group.kind, id, err)
			}
		}
	}
	return app.store.TripByID(t.ID)
}

func (app *App) adminImport(w http.ResponseWriter, r *http.Request, _ string) {
	var in importedTrip
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<20)).Decode(&in); err != nil {
		writeErr(w, 400, "bad JSON: "+err.Error())
		return
	}
	t, err := app.importTrip(in)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, t)
}

func (app *App) exportTrip(tripID string) (*importedTrip, error) {
	ents, err := app.store.Entities(tripID)
	if err != nil {
		return nil, err
	}
	out := &importedTrip{Members: []map[string]any{}, Places: map[string]map[string]any{}, Bookings: map[string]map[string]any{}, Items: map[string]map[string]any{}, Legs: map[string]map[string]any{}}
	for _, e := range ents {
		switch e.Kind {
		case "trip":
			out.Trip = e.Data
		case "member":
			out.Members = append(out.Members, e.Data)
		case "place":
			out.Places[e.ID] = e.Data
		case "booking":
			out.Bookings[e.ID] = e.Data
		case "item":
			out.Items[e.ID] = e.Data
		case "leg":
			out.Legs[e.ID] = e.Data
		}
	}
	return out, nil
}

func (app *App) adminExport(w http.ResponseWriter, r *http.Request, _ string) {
	t, err := app.store.TripByID(r.PathValue("id"))
	if err != nil {
		writeErr(w, 404, "no such trip")
		return
	}
	out, err := app.exportTrip(t.ID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	w.Header().Set("Content-Disposition", `attachment; filename="`+t.Slug+`.json"`)
	writeJSON(w, 200, out)
}

func (app *App) adminArchive(w http.ResponseWriter, r *http.Request, _ string) {
	var req struct {
		Archived bool `json:"archived"`
	}
	json.NewDecoder(io.LimitReader(r.Body, 1<<10)).Decode(&req)
	if !req.Archived {
		// Bringing a trip back must not break one-name-per-year.
		d, err := app.store.Entity(r.PathValue("id"), "trip", r.PathValue("id"))
		if err != nil {
			writeErr(w, 404, "no such trip")
			return
		}
		if err := app.nameTaken(str(d["name"]), str(d["startDate"]), r.PathValue("id")); err != nil {
			writeErr(w, 400, err.Error())
			return
		}
	}
	if err := app.store.SetArchived(r.PathValue("id"), req.Archived); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	app.reslug(r.PathValue("id"))
	app.hub.Reset(r.PathValue("id"))
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (app *App) adminPeople(w http.ResponseWriter, r *http.Request, _ string) {
	ps, err := app.people(r.PathValue("id"))
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"people": ps})
}

func (app *App) adminInvite(w http.ResponseWriter, r *http.Request, _ string) {
	var req inviteReq
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<10)).Decode(&req); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	if _, err := app.store.TripByID(r.PathValue("id")); err != nil {
		writeErr(w, 404, "no such trip")
		return
	}
	p, err := app.invite(r.PathValue("id"), roleOwner, req)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, p)
}

func (app *App) adminRole(w http.ResponseWriter, r *http.Request, _ string) {
	var req struct {
		Role string `json:"role"`
	}
	json.NewDecoder(io.LimitReader(r.Body, 1<<10)).Decode(&req)
	if err := app.setRole(r.PathValue("id"), roleOwner, r.PathValue("member"), req.Role); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (app *App) adminRemove(w http.ResponseWriter, r *http.Request, _ string) {
	if err := app.removeAccess(r.PathValue("id"), roleOwner, r.PathValue("member")); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}
