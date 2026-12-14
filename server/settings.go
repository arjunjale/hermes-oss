package main

import (
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"strings"
	"sync"
	"time"
)

// Settings (D23). One schema per scope drives validation here and the forms in the app:
//   - site: the owner's admin settings (admin site), stored under scope "site".
//   - trip: each trip's settings (trip admins), stored in the trip entity's "settings" field so
//     they sync live like everything else. The site has a "New trip defaults" copy of each.
//   - user: each person's preferences, stored under scope "user:<email>".

type Opt struct {
	Value any    `json:"value"`
	Label string `json:"label"`
}

type Setting struct {
	Key     string `json:"key"`
	Section string `json:"section"`
	Label   string `json:"label"`
	Help    string `json:"help,omitempty"`
	Type    string `json:"type"` // bool | int | enum | text | longtext | zone
	Default any    `json:"default"`
	Options []Opt  `json:"options,omitempty"`
	Min     int    `json:"min,omitempty"`
	Max     int    `json:"max,omitempty"`
	Step    int    `json:"step,omitempty"`
	Unit    string `json:"unit,omitempty"`
	Public  bool   `json:"-"` // site settings every signed-in person receives
}

func opts(pairs ...any) []Opt {
	var out []Opt
	for i := 0; i+1 < len(pairs); i += 2 {
		out = append(out, Opt{Value: pairs[i], Label: pairs[i+1].(string)})
	}
	return out
}

var roleOpts = opts("admin", "Trip admin", "member", "Member", "viewer_download", "Viewer (download)", "viewer_attachments", "Viewer (attachments)", "viewer", "Viewer")
var viewOpts = opts("day", "Day", "3day", "3 days", "week", "Week", "month", "Month", "overview", "Overview")
var currencyOpts = currencyOptions()

// ---------- trip settings (trip admins) ----------

var tripSettings = []Setting{
	{Key: "weekStart", Section: "Calendar", Label: "Weeks start on", Type: "enum", Default: "sun", Options: opts("sun", "Sunday", "mon", "Monday")},
	{Key: "dayStart", Section: "Calendar", Label: "Board starts at", Help: "Earliest hour shown on the board.", Type: "int", Default: 6.0, Min: 0, Max: 12, Unit: ":00"},
	{Key: "dayEnd", Section: "Calendar", Label: "Board ends at", Help: "Latest hour shown on the board.", Type: "int", Default: 24.0, Min: 14, Max: 24, Unit: ":00"},
	{Key: "defaultView", Section: "Calendar", Label: "Opens in", Help: "The view people see first (they can pick their own in Preferences).", Type: "enum", Default: "week", Options: viewOpts},
	{Key: "currency", Section: "Calendar", Label: "Currency", Help: "Default for new costs.", Type: "enum", Default: "USD", Options: currencyOpts},

	{Key: "lateCheckIn", Section: "Connections", Label: "Latest hotel check-in", Help: "Arriving after a check-in opens is fine until this time.", Type: "enum", Default: 1440.0,
		Options: opts(1260.0, "21:00", 1320.0, "22:00", 1380.0, "23:00", 1440.0, "Midnight", 1560.0, "02:00", 1680.0, "04:00")},
	{Key: "travelBuffer", Section: "Connections", Label: "Buffer on top of travel", Help: "Extra minutes on every journey between plans.", Type: "int", Default: 10.0, Min: 0, Max: 60, Step: 5, Unit: "min"},
	{Key: "travelBufferPct", Section: "Connections", Label: "Or a share of long journeys", Help: "Whichever is larger: the minutes above or this share of the travel time.", Type: "enum", Default: 15.0,
		Options: opts(0.0, "None", 10.0, "10%", 15.0, "15%", 20.0, "20%", 25.0, "25%", 33.0, "A third")},
	{Key: "flightBefore", Section: "Connections", Label: "At the airport before a flight", Type: "int", Default: 120.0, Min: 0, Max: 240, Step: 15, Unit: "min"},
	{Key: "flightAfter", Section: "Connections", Label: "Clearing the airport after landing", Help: "Counted from touchdown.", Type: "int", Default: 60.0, Min: 0, Max: 180, Step: 15, Unit: "min"},
	{Key: "trainBefore", Section: "Connections", Label: "At the station before a train", Type: "int", Default: 15.0, Min: 0, Max: 60, Step: 5, Unit: "min"},
	{Key: "trainAfter", Section: "Connections", Label: "After a train", Type: "int", Default: 10.0, Min: 0, Max: 60, Step: 5, Unit: "min"},
	{Key: "restaurantBefore", Section: "Connections", Label: "Early for a restaurant booking", Type: "int", Default: 10.0, Min: 0, Max: 60, Step: 5, Unit: "min"},
	{Key: "ticketBefore", Section: "Connections", Label: "Early for a ticketed entry", Type: "int", Default: 15.0, Min: 0, Max: 60, Step: 5, Unit: "min"},
	{Key: "carBefore", Section: "Connections", Label: "Picking up a hire car", Type: "int", Default: 15.0, Min: 0, Max: 90, Step: 5, Unit: "min"},
	{Key: "carAfter", Section: "Connections", Label: "Returning a hire car", Type: "int", Default: 15.0, Min: 0, Max: 90, Step: 5, Unit: "min"},
	{Key: "showLateNotes", Section: "Connections", Label: "Note late check-ins", Help: "Show \"checks in ~19:00\" when someone reaches a hotel after check-in opens.", Type: "bool", Default: true},

	{Key: "travelMode", Section: "Travel times", Label: "Getting around", Help: "How Google times longer trips between plans.", Type: "enum", Default: "transit", Options: opts("transit", "Public transport", "drive", "Driving", "walk", "Walking")},
	{Key: "walkUnderKm", Section: "Travel times", Label: "Walk anything under", Type: "enum", Default: 2.0, Options: opts(0.0, "Never walk", 1.0, "1 km", 2.0, "2 km", 3.0, "3 km", 5.0, "5 km")},
	{Key: "askAI", Section: "Travel times", Label: "AI travel times and confirmations", Help: "Members can ask the AI where Google has no data (trains in Japan, ferries) and paste confirmations.", Type: "bool", Default: true},

	{Key: "locked", Section: "Permissions", Label: "Lock the trip", Help: "Only trip admins can change anything. Good once everything is booked.", Type: "bool", Default: false},
	{Key: "membersCanDeleteOthers", Section: "Permissions", Label: "Members can delete other people's plans", Type: "bool", Default: true},
	{Key: "membersCanEditBookings", Section: "Permissions", Label: "Members can add and edit bookings", Help: "Codes stay private to the travelers either way.", Type: "bool", Default: true},
	{Key: "viewersCanVote", Section: "Permissions", Label: "Viewers can vote on ideas", Type: "bool", Default: false},
	{Key: "viewersSeeCosts", Section: "Permissions", Label: "Viewers see costs", Type: "bool", Default: true},
}

// ---------- site settings (owner, admin site) ----------

var siteSettings = append([]Setting{
	{Key: "siteName", Section: "General", Label: "Site name", Help: "Shown in the header and the browser tab.", Type: "text", Default: "Hermes", Public: true},
	{Key: "demoTrip", Section: "General", Label: "Demo trip", Help: "The address name of a trip (e.g. japan-spring-break-2027) that's your Demo button instead of a card in the trip list. Only the owner sees it.", Type: "text", Default: ""},
	{Key: "announcement", Section: "General", Label: "Announcement", Help: "A banner everyone sees at the top. Leave empty for none.", Type: "longtext", Default: "", Public: true},
	{Key: "announcementTone", Section: "General", Label: "Announcement style", Type: "enum", Default: "info", Options: opts("info", "Info", "warning", "Warning", "celebrate", "Celebrate"), Public: true},
	{Key: "pauseEditing", Section: "General", Label: "Pause all editing", Help: "Everyone but you becomes read-only on every trip (for maintenance or a freeze).", Type: "bool", Default: false, Public: true},

	{Key: "whoCanCreateTrips", Section: "Access", Label: "Who can create trips", Type: "enum", Default: "owner", Options: opts("owner", "Only me", "admins", "Anyone who is a trip admin somewhere", "everyone", "Everyone who can sign in")},
	{Key: "tripAdminsCanInvite", Section: "Access", Label: "Trip admins can give people access", Help: "Off: only you add people, from here.", Type: "bool", Default: true},
	{Key: "tripAdminsGrantUpTo", Section: "Access", Label: "Highest role a trip admin can give", Type: "enum", Default: "admin", Options: roleOpts},
	{Key: "maxPeoplePerTrip", Section: "Access", Label: "People per trip", Help: "Sign-ins per trip, counting everyone.", Type: "int", Default: 30.0, Min: 2, Max: 200},
	{Key: "revokeWhenRemoved", Section: "Access", Label: "Sign people out when removed from their last trip", Type: "bool", Default: true},
	{Key: "defaultTimeZone", Section: "Access", Label: "Time zone for new trips", Help: "Empty: the creator's own.", Type: "zone", Default: "", Public: true},

	{Key: "maxUploadMB", Section: "Files", Label: "Largest attachment", Type: "int", Default: 25.0, Min: 1, Max: 100, Unit: "MB", Public: true},
	{Key: "tripStorageGB", Section: "Files", Label: "Storage per trip", Type: "int", Default: 2.0, Min: 1, Max: 50, Unit: "GB"},
	{Key: "allowedFiles", Section: "Files", Label: "Allowed files", Type: "enum", Default: "any", Options: opts("any", "Anything", "documents", "Images, PDFs and documents", "imagesPdf", "Images and PDFs", "images", "Images only"), Public: true},

	{Key: "googleTravelTimes", Section: "Travel times", Label: "Google travel times", Help: "Fill in travel between plans automatically.", Type: "bool", Default: true},
	{Key: "googleCallsPerPass", Section: "Travel times", Label: "Google requests per pass", Help: "Caps cost when a big trip changes at once.", Type: "int", Default: 40.0, Min: 5, Max: 200},
	{Key: "routeCacheDays", Section: "Travel times", Label: "Remember routes for", Type: "int", Default: 30.0, Min: 1, Max: 180, Unit: "days"},
	{Key: "askAI", Section: "AI", Label: "AI help", Help: "Travel time estimates and reading pasted confirmations.", Type: "bool", Default: true, Public: true},
	{Key: "askAIPerDay", Section: "AI", Label: "AI requests per person per day", Type: "int", Default: 20.0, Min: 0, Max: 200},
	{Key: "aiModel", Section: "AI", Label: "Gemini model", Help: "Only used when no local model is set (HERMES_LLM_URL).", Type: "enum", Default: "gemini-3.5-flash-lite", Options: opts("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite (cheapest)", "gemini-3.8-flash", "Gemini 3.8 Flash (better)")},

	{Key: "hourlyKept", Section: "Backups", Label: "Hourly backups kept", Type: "int", Default: 48.0, Min: 6, Max: 168},
	{Key: "dailyKept", Section: "Backups", Label: "Daily backups kept", Type: "int", Default: 30.0, Min: 7, Max: 365},
}, newTripDefaults()...)

// newTripDefaults: a site-level default for every trip setting, copied into new trips.
func newTripDefaults() []Setting {
	out := make([]Setting, 0, len(tripSettings))
	for _, s := range tripSettings {
		d := s
		d.Key = "newTrip." + s.Key
		d.Section = "New trip defaults · " + s.Section
		out = append(out, d)
	}
	return out
}

// ---------- personal preferences (everyone) ----------

var userSettings = []Setting{
	{Key: "theme", Section: "Appearance", Label: "Theme", Type: "enum", Default: "system", Options: opts("system", "Match my device", "light", "Light", "dark", "Dark")},
	{Key: "density", Section: "Appearance", Label: "Board size", Help: "How tall an hour is on the board.", Type: "enum", Default: "comfortable", Options: opts("compact", "Compact", "comfortable", "Comfortable", "roomy", "Roomy")},
	{Key: "reduceMotion", Section: "Appearance", Label: "Reduce motion", Type: "bool", Default: false},
	{Key: "homeLayout", Section: "Appearance", Label: "Trip list", Type: "enum", Default: "cards", Options: opts("cards", "Big cards", "compact", "Compact grid")},

	{Key: "timeFormat", Section: "Time", Label: "Clock", Type: "enum", Default: "12h", Options: opts("24h", "24-hour (18:30)", "12h", "12-hour (6:30 pm)")},
	{Key: "weekStart", Section: "Time", Label: "Weeks start on", Type: "enum", Default: "trip", Options: opts("trip", "Trip setting", "sun", "Sunday", "mon", "Monday")},

	{Key: "defaultView", Section: "Board", Label: "Open trips in", Type: "enum", Default: "trip", Options: append(opts("trip", "Trip setting"), viewOpts...)},
	{Key: "sidebarOpen", Section: "Board", Label: "Show the side panel", Type: "bool", Default: true},
	{Key: "sidebarWidth", Section: "Board", Label: "Side panel width", Help: "Also saved when you drag its edge.", Type: "int", Default: 18.0, Min: 14, Max: 32, Unit: "rem"},
	{Key: "unplannedOpen", Section: "Side panel", Label: "Unplanned starts open", Help: "Otherwise it starts collapsed; click its title to open it.", Type: "bool", Default: false},
	{Key: "tightOpen", Section: "Side panel", Label: "Tight connections starts open", Type: "bool", Default: false},
	{Key: "showTravelTimes", Section: "Board", Label: "Show travel times between plans", Type: "bool", Default: true},
	{Key: "showLateNotes", Section: "Board", Label: "Show late check-in notes", Type: "bool", Default: true},
}

func findSetting(list []Setting, key string) (Setting, bool) {
	for _, s := range list {
		if s.Key == key {
			return s, true
		}
	}
	return Setting{}, false
}

// validateSetting checks a value against its definition and returns it normalised.
func validateSetting(def Setting, v any) (any, error) {
	bad := func() (any, error) { return nil, fmt.Errorf("%s: invalid value", def.Label) }
	switch def.Type {
	case "bool":
		b, ok := v.(bool)
		if !ok {
			return bad()
		}
		return b, nil
	case "int":
		f, ok := v.(float64)
		if !ok || f != math.Trunc(f) || int(f) < def.Min || int(f) > def.Max {
			return nil, fmt.Errorf("%s: must be a whole number from %d to %d", def.Label, def.Min, def.Max)
		}
		return f, nil
	case "enum":
		for _, o := range def.Options {
			if o.Value == v {
				return v, nil
			}
		}
		return bad()
	case "text", "longtext":
		s, ok := v.(string)
		limit := 80
		if def.Type == "longtext" {
			limit = 1000
		}
		if !ok || len(s) > limit {
			return nil, fmt.Errorf("%s: up to %d characters", def.Label, limit)
		}
		return strings.TrimSpace(s), nil
	case "zone":
		s, ok := v.(string)
		if !ok {
			return bad()
		}
		if s == "" && def.Default == "" {
			return s, nil
		}
		if _, err := time.LoadLocation(s); err != nil || s == "Local" || s == "" {
			return nil, fmt.Errorf("%s: unknown time zone", def.Label)
		}
		return s, nil
	}
	return bad()
}

// withDefaults fills in every setting from the schema under the stored values.
func withDefaults(list []Setting, stored map[string]any) map[string]any {
	out := make(map[string]any, len(list))
	for _, s := range list {
		out[s.Key] = s.Default
		if v, ok := stored[s.Key]; ok {
			if nv, err := validateSetting(s, v); err == nil {
				out[s.Key] = nv
			}
		}
	}
	return out
}

// ---------- storage ----------

func (s *Store) Settings(scope string) (map[string]any, error) {
	rows, err := s.db.Query(`SELECT key, value FROM settings WHERE scope = ?`, scope)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]any{}
	for rows.Next() {
		var k, raw string
		if err := rows.Scan(&k, &raw); err != nil {
			return nil, err
		}
		var v any
		if json.Unmarshal([]byte(raw), &v) == nil {
			out[k] = v
		}
	}
	return out, rows.Err()
}

func (s *Store) PutSettings(scope, by string, values map[string]any) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for k, v := range values {
		raw, _ := json.Marshal(v)
		if _, err := tx.Exec(`INSERT INTO settings (scope, key, value, updated_at, updated_by) VALUES (?, ?, ?, ?, ?)
			ON CONFLICT (scope, key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
			scope, k, string(raw), now(), by); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) ResetSettings(scope string) error {
	_, err := s.db.Exec(`DELETE FROM settings WHERE scope = ?`, scope)
	return err
}

// ---------- site settings, cached ----------

type siteCache struct {
	mu sync.RWMutex
	v  map[string]any
}

func (app *App) loadSite() {
	stored, err := app.store.Settings("site")
	if err != nil {
		app.log.Warn("settings_load", "err", err.Error())
		stored = map[string]any{}
	}
	v := withDefaults(siteSettings, stored)
	app.site.mu.Lock()
	app.site.v = v
	app.site.mu.Unlock()
}

func (app *App) siteVal(key string) any {
	app.site.mu.RLock()
	defer app.site.mu.RUnlock()
	if app.site.v == nil {
		if s, ok := findSetting(siteSettings, key); ok {
			return s.Default
		}
		return nil
	}
	return app.site.v[key]
}

func (app *App) siteBool(key string) bool { b, _ := app.siteVal(key).(bool); return b }
func (app *App) siteInt(key string) int   { f, _ := app.siteVal(key).(float64); return int(f) }
func (app *App) siteStr(key string) string {
	s, _ := app.siteVal(key).(string)
	return s
}

// publicSite is what every signed-in person receives.
func (app *App) publicSite() map[string]any {
	out := map[string]any{}
	for _, s := range siteSettings {
		if s.Public {
			out[s.Key] = app.siteVal(s.Key)
		}
	}
	out["askAI"] = app.siteBool("askAI") && app.aiReady()
	return out
}

// newTripSettings: the site's defaults for a new trip.
func (app *App) newTripSettings() map[string]any {
	out := map[string]any{}
	for _, s := range tripSettings {
		out[s.Key] = app.siteVal("newTrip." + s.Key)
	}
	return out
}

// ---------- trip settings ----------

func (app *App) tripSettingsOf(tripID string) map[string]any {
	d, _ := app.store.Entity(tripID, "trip", tripID)
	stored, _ := d["settings"].(map[string]any)
	return withDefaults(tripSettings, stored)
}

func tripBool(ts map[string]any, key string) bool { b, _ := ts[key].(bool); return b }
func tripInt(ts map[string]any, key string) int   { f, _ := ts[key].(float64); return int(f) }

// checkTripSettings validates a trip's "settings" object.
func checkTripSettings(v any) error {
	m, ok := v.(map[string]any)
	if !ok {
		return fmt.Errorf("trip settings must be an object")
	}
	for k, val := range m {
		def, ok := findSetting(tripSettings, k)
		if !ok {
			return fmt.Errorf("unknown trip setting %q", k)
		}
		if _, err := validateSetting(def, val); err != nil {
			return err
		}
	}
	return nil
}

// ---------- permissions that depend on settings ----------

// Caps is what one person may do on one trip right now: their role, adjusted by the trip's
// and the site's settings. The client gets the same map to hide what would be refused.
type Caps struct {
	Edit           bool `json:"edit"`
	Vote           bool `json:"vote"`
	ManageTrip     bool `json:"manageTrip"`
	ManagePeople   bool `json:"managePeople"`
	Invite         bool `json:"invite"`
	SeeAttachments bool `json:"seeAttachments"`
	Download       bool `json:"download"`
	SeeCosts       bool `json:"seeCosts"`
	AskAI          bool `json:"askAI"`
	DeleteOthers   bool `json:"deleteOthers"`
	EditBookings   bool `json:"editBookings"`
	ReadBookings   bool `json:"readBookings"` // paste any text → a plan draft (AI); the site owner only
	// Why editing is off, for the banner: "paused", "locked" or "".
	ReadOnlyReason string `json:"readOnlyReason,omitempty"`
}

func (app *App) caps(role string, ts map[string]any) Caps {
	owner := role == roleOwner
	admin := canManagePeople(role)
	paused := app.siteBool("pauseEditing") && !owner
	locked := tripBool(ts, "locked") && !admin
	c := Caps{
		SeeAttachments: canSeeAttachments(role),
		Download:       canDownload(role),
		SeeCosts:       canEdit(role) || tripBool(ts, "viewersSeeCosts"),
		ManagePeople:   admin,
		Invite:         admin && (owner || app.siteBool("tripAdminsCanInvite")),
	}
	switch {
	case paused:
		c.ReadOnlyReason = "paused"
	case locked:
		c.ReadOnlyReason = "locked"
	}
	c.Edit = canEdit(role) && c.ReadOnlyReason == ""
	c.ManageTrip = admin && !paused
	c.Vote = c.Edit || (!paused && !locked && tripBool(ts, "viewersCanVote"))
	c.AskAI = c.Edit && app.siteBool("askAI") && tripBool(ts, "askAI") && app.aiReady()
	c.DeleteOthers = c.Edit && (admin || tripBool(ts, "membersCanDeleteOthers"))
	c.EditBookings = c.Edit && (admin || tripBool(ts, "membersCanEditBookings"))
	c.ReadBookings = c.EditBookings && owner && app.siteBool("askAI") && app.aiReady()
	return c
}

// ---------- HTTP ----------

func schemaJSON(list []Setting) []Setting { return list }

// GET /api/settings/schema: the trip and personal schemas, for the app's forms.
func (app *App) handleSchema(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	writeJSON(w, 200, map[string]any{"trip": schemaJSON(tripSettings), "user": schemaJSON(userSettings)})
}

func (app *App) userPrefs(email string) map[string]any {
	stored, _ := app.store.Settings("user:" + email)
	return withDefaults(userSettings, stored)
}

// PUT /api/me/prefs {key: value, ...}; DELETE resets to defaults.
func (app *App) handlePrefs(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if r.Method == http.MethodDelete {
		if err := app.store.ResetSettings("user:" + c.Email); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"prefs": app.userPrefs(c.Email)})
		return
	}
	values, err := decodeSettings(r, userSettings)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	if err := app.store.PutSettings("user:"+c.Email, c.Email, values); err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"prefs": app.userPrefs(c.Email)})
}

func decodeSettings(r *http.Request, list []Setting) (map[string]any, error) {
	var in map[string]any
	if err := json.NewDecoder(io.LimitReader(r.Body, 32<<10)).Decode(&in); err != nil {
		return nil, fmt.Errorf("bad request body")
	}
	out := map[string]any{}
	for k, v := range in {
		def, ok := findSetting(list, k)
		if !ok {
			return nil, fmt.Errorf("unknown setting %q", k)
		}
		nv, err := validateSetting(def, v)
		if err != nil {
			return nil, err
		}
		out[k] = nv
	}
	return out, nil
}

// Admin: GET/PUT /admin/api/settings.
func (app *App) adminSettings(w http.ResponseWriter, r *http.Request, email string) {
	switch r.Method {
	case http.MethodPut:
		values, err := decodeSettings(r, siteSettings)
		if err != nil {
			writeErr(w, 400, err.Error())
			return
		}
		if err := app.store.PutSettings("site", email, values); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		app.loadSite()
		app.hub.ResetAll() // permissions may have changed everywhere
	case http.MethodDelete:
		if err := app.store.ResetSettings("site"); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		app.loadSite()
		app.hub.ResetAll()
	}
	app.site.mu.RLock()
	values := app.site.v
	app.site.mu.RUnlock()
	writeJSON(w, 200, map[string]any{"schema": siteSettings, "values": values})
}

// schemaExport is what the app imports as settings.schema.json (kept in sync by a test).
func schemaExport() map[string]any {
	return map[string]any{"site": siteSettings, "trip": tripSettings, "user": userSettings}
}
