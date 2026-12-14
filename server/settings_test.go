package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"os"
	"strings"
	"testing"
)

func (h *harness) admin(method, path string, body any) (int, map[string]any) {
	var rd *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	} else {
		rd = bytes.NewReader(nil)
	}
	req, _ := http.NewRequest(method, h.adm.URL+path, rd)
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("owner@example.com", testAdmAUD))
	req.Header.Set("Origin", "https://admin.example")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	json.NewDecoder(resp.Body).Decode(&out)
	return resp.StatusCode, out
}

func (h *harness) site(t *testing.T, values map[string]any) {
	t.Helper()
	if code, out := h.admin("PUT", "/admin/api/settings", values); code != 200 {
		t.Fatalf("site settings %v: %d %v", values, code, out)
	}
}

func (h *harness) tripSettings(t *testing.T, email string, values map[string]any) map[string]any {
	t.Helper()
	trip := h.app.mustTrip(h.slug)
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", email, ops(Op{OpID: "s" + randomID(3), Kind: "trip", Entity: trip.ID, Patch: map[string]any{"settings": values}}))
	return firstResult(out)
}

func can(h *harness, email string) map[string]any {
	return h.state(email)["me"].(map[string]any)["can"].(map[string]any)
}

func TestSiteSettingsValidation(t *testing.T) {
	h := newHarness(t)
	code, out := h.admin("GET", "/admin/api/settings", nil)
	if code != 200 || len(out["schema"].([]any)) < 40 {
		t.Fatalf("schema: %d, %d settings", code, len(out["schema"].([]any)))
	}
	for _, bad := range []map[string]any{
		{"maxUploadMB": 0.0},
		{"maxUploadMB": 1.5},
		{"whoCanCreateTrips": "anyone at all"},
		{"pauseEditing": "yes"},
		{"defaultTimeZone": "Mars/Base"},
		{"nope": true},
		{"newTrip.flightBefore": 999.0},
	} {
		if code, _ := h.admin("PUT", "/admin/api/settings", bad); code != 400 {
			t.Fatalf("%v accepted", bad)
		}
	}
	h.site(t, map[string]any{"siteName": "  Trips  ", "defaultTimeZone": "Asia/Tokyo"})
	_, me := h.do("GET", "/api/me", "maya@example.com", nil)
	site := me["site"].(map[string]any)
	if site["siteName"] != "Trips" || site["defaultTimeZone"] != "Asia/Tokyo" {
		t.Fatalf("public site: %v", site)
	}
	if _, leaked := site["aiModel"]; leaked {
		t.Fatal("non-public setting sent to users")
	}
	// Reset brings the defaults back.
	h.admin("DELETE", "/admin/api/settings", nil)
	_, me = h.do("GET", "/api/me", "maya@example.com", nil)
	if me["site"].(map[string]any)["siteName"] != "Hermes" {
		t.Fatal("reset didn't restore defaults")
	}
}

func TestPauseEditing(t *testing.T) {
	h := newHarness(t)
	h.site(t, map[string]any{"pauseEditing": true})
	c := can(h, "maya@example.com")
	if c["edit"] != false || c["readOnlyReason"] != "paused" {
		t.Fatalf("member caps while paused: %v", c)
	}
	move := ops(Op{OpID: "p1", Kind: "item", Entity: h.itemID("Kuromon brunch"), Patch: map[string]any{"startMin": 600}})
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", move); code != 403 {
		t.Fatalf("paused member edit: %d", code)
	}
	if code, out := h.do("POST", "/api/t/"+h.slug+"/ops", "owner@example.com", move); code != 200 || firstResult(out)["error"] != nil {
		t.Fatalf("owner edit while paused: %d %v", code, out)
	}
	if code, _ := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "Oslo", "startDate": "2027-01-01", "endDate": "2027-01-03"}); code != 200 {
		t.Fatal("owner can still create trips while paused")
	}
}

func TestWhoCanCreateTrips(t *testing.T) {
	h := newHarness(t)
	trip := map[string]any{"name": "Seoul", "startDate": "2027-09-01", "endDate": "2027-09-05"}
	if code, _ := h.do("POST", "/api/trips", "arjun@example.com", trip); code != 403 {
		t.Fatal("default: only the owner creates trips")
	}
	h.site(t, map[string]any{"whoCanCreateTrips": "admins"})
	if code, _ := h.do("POST", "/api/trips", "maya@example.com", trip); code != 403 {
		t.Fatal("a member is not a trip admin anywhere")
	}
	if code, _ := h.do("POST", "/api/trips", "arjun@example.com", trip); code != 200 {
		t.Fatal("a trip admin can create trips with 'admins'")
	}
	h.site(t, map[string]any{"whoCanCreateTrips": "everyone"})
	_, me := h.do("GET", "/api/me", "maya@example.com", nil)
	if me["canCreateTrips"] != true {
		t.Fatal("canCreateTrips should be true for everyone")
	}
}

func TestNewTripsGetSiteDefaults(t *testing.T) {
	h := newHarness(t)
	h.site(t, map[string]any{"newTrip.weekStart": "mon", "newTrip.flightBefore": 90.0, "newTrip.locked": true})
	_, out := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "Lima", "startDate": "2027-10-01", "endDate": "2027-10-09"})
	tr := h.app.mustTrip(out["slug"].(string))
	ts := h.app.tripSettingsOf(tr.ID)
	if ts["weekStart"] != "mon" || ts["flightBefore"] != 90.0 || ts["locked"] != true {
		t.Fatalf("new trip settings: %v", ts)
	}
}

func TestTripSettingsRules(t *testing.T) {
	h := newHarness(t)
	if r := h.tripSettings(t, "maya@example.com", map[string]any{"weekStart": "mon"}); r["error"] == nil {
		t.Fatal("a member changed trip settings")
	}
	if r := h.tripSettings(t, "arjun@example.com", map[string]any{"weekStart": "tuesday"}); r["error"] == nil {
		t.Fatal("bad value accepted")
	}
	if r := h.tripSettings(t, "arjun@example.com", map[string]any{"bogus": 1.0}); r["error"] == nil {
		t.Fatal("unknown key accepted")
	}
	if r := h.tripSettings(t, "arjun@example.com", map[string]any{"weekStart": "mon", "dayStart": 7.0}); r["error"] != nil {
		t.Fatalf("trip admin: %v", r["error"])
	}
	st := h.state("leo@example.com")
	if s := st["trip"].(map[string]any)["settings"].(map[string]any); s["weekStart"] != "mon" {
		t.Fatalf("settings not visible to members: %v", s)
	}
}

func TestLockedTrip(t *testing.T) {
	h := newHarness(t)
	h.tripSettings(t, "arjun@example.com", map[string]any{"locked": true})
	if c := can(h, "maya@example.com"); c["edit"] != false || c["readOnlyReason"] != "locked" {
		t.Fatalf("member on a locked trip: %v", c)
	}
	if c := can(h, "arjun@example.com"); c["edit"] != true {
		t.Fatal("trip admin should still edit a locked trip")
	}
}

func TestViewersCanVote(t *testing.T) {
	h := newHarness(t)
	ramen := h.itemID("Ramen Street")
	vote := func(id string) any {
		st := h.state("mom@example.com")
		cur := st["items"].(map[string]any)[ramen].(map[string]any)["votes"].([]any)
		me := st["me"].(map[string]any)["memberId"].(string)
		next := append(cur, me)
		_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", ops(Op{OpID: id, Kind: "item", Entity: ramen, Patch: map[string]any{"votes": next}}))
		if out["results"] == nil {
			return "refused"
		}
		return firstResult(out)["error"]
	}
	if vote("v1") == nil {
		t.Fatal("viewer voted while voting is off")
	}
	h.tripSettings(t, "arjun@example.com", map[string]any{"viewersCanVote": true})
	if e := vote("v2"); e != nil {
		t.Fatalf("viewer vote refused: %v", e)
	}
	// Voting doesn't open up anything else.
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", ops(Op{OpID: "v3", Kind: "item", Entity: ramen, Patch: map[string]any{"title": "Mine now"}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("viewer edited a title through the vote opening")
	}
}

func TestViewersSeeCosts(t *testing.T) {
	h := newHarness(t)
	hasCost := func(email string) bool {
		for _, it := range h.state(email)["items"].(map[string]any) {
			if _, ok := it.(map[string]any)["costCents"]; ok {
				return true
			}
		}
		return false
	}
	h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "c1", Kind: "item", Entity: h.itemID("Ramen Street"), Patch: map[string]any{"costCents": 1500.0, "currency": "JPY"}}))
	if !hasCost("mom@example.com") {
		t.Fatal("viewer should see costs by default")
	}
	h.tripSettings(t, "arjun@example.com", map[string]any{"viewersSeeCosts": false})
	if hasCost("mom@example.com") {
		t.Fatal("viewer still sees costs")
	}
	if !hasCost("maya@example.com") {
		t.Fatal("member lost costs")
	}
}

func TestMemberPermissions(t *testing.T) {
	h := newHarness(t)
	h.tripSettings(t, "arjun@example.com", map[string]any{"membersCanDeleteOthers": false, "membersCanEditBookings": false})
	// Maya can't delete a plan someone else made.
	var others string
	for id, it := range h.state("maya@example.com")["items"].(map[string]any) {
		if cb, _ := it.(map[string]any)["createdBy"].(string); cb != "" && cb != "m2" {
			others = id
			break
		}
	}
	if others != "" {
		_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "d1", Kind: "item", Entity: others, Delete: true}))
		if firstResult(out)["error"] == nil {
			t.Fatal("member deleted someone else's plan")
		}
	}
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "b1", Kind: "booking", Entity: "bnew1", Patch: map[string]any{"type": "ticket", "title": "Museum", "travelers": []string{}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("member added a booking with bookings locked to admins")
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "b2", Kind: "booking", Entity: "bnew2", Patch: map[string]any{"type": "ticket", "title": "Museum", "travelers": []string{}}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("trip admin booking: %v", firstResult(out)["error"])
	}
}

func TestPeopleSettings(t *testing.T) {
	h := newHarness(t)
	h.site(t, map[string]any{"tripAdminsGrantUpTo": "member"})
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/people", "arjun@example.com", inviteReq{Email: "x@example.com", Name: "X", Role: "admin"}); code != 400 {
		t.Fatal("trip admin gave a role above the site's limit")
	}
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/people", "arjun@example.com", inviteReq{Email: "x@example.com", Name: "X", Role: "member"}); code != 200 {
		t.Fatal("trip admin couldn't give an allowed role")
	}
	h.site(t, map[string]any{"maxPeoplePerTrip": 6.0}) // 5 demo sign-ins + X = 6
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/people", "arjun@example.com", inviteReq{Email: "y@example.com", Name: "Y", Role: "viewer"}); code != 400 {
		t.Fatal("went over the people limit")
	}
	h.site(t, map[string]any{"maxPeoplePerTrip": 30.0, "tripAdminsCanInvite": false})
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/people", "arjun@example.com", inviteReq{Email: "y@example.com", Name: "Y", Role: "viewer"}); code != 403 {
		t.Fatal("trip admin invited with invites turned off")
	}
}

func TestPrefs(t *testing.T) {
	h := newHarness(t)
	_, me := h.do("GET", "/api/me", "maya@example.com", nil)
	if me["prefs"].(map[string]any)["timeFormat"] != "12h" {
		t.Fatal("default prefs")
	}
	if code, _ := h.do("PUT", "/api/me/prefs", "maya@example.com", map[string]any{"timeFormat": "13h"}); code != 400 {
		t.Fatal("bad pref accepted")
	}
	code, out := h.do("PUT", "/api/me/prefs", "maya@example.com", map[string]any{"timeFormat": "12h", "sidebarWidth": 24.0, "theme": "dark"})
	if code != 200 || out["prefs"].(map[string]any)["timeFormat"] != "12h" {
		t.Fatalf("prefs: %d %v", code, out)
	}
	// Prefs are per person.
	_, other := h.do("GET", "/api/me", "leo@example.com", nil)
	if other["prefs"].(map[string]any)["theme"] != "system" {
		t.Fatal("prefs leaked between people")
	}
	h.do("DELETE", "/api/me/prefs", "maya@example.com", nil)
	_, me = h.do("GET", "/api/me", "maya@example.com", nil)
	if me["prefs"].(map[string]any)["theme"] != "system" {
		t.Fatal("prefs reset")
	}
}

func TestAllowedFiles(t *testing.T) {
	for _, c := range []struct {
		rule, mime string
		ok         bool
	}{
		{"any", "application/zip", true},
		{"images", "image/png", true},
		{"images", "application/pdf", false},
		{"imagesPdf", "application/pdf", true},
		{"imagesPdf", "text/plain; charset=utf-8", false},
		{"documents", "application/vnd.openxmlformats-officedocument.wordprocessingml.document", true},
		{"documents", "application/zip", false},
	} {
		if fileAllowed(c.rule, c.mime) != c.ok {
			t.Errorf("%s / %s: want %v", c.rule, c.mime, c.ok)
		}
	}
}

// The app imports the schema from design/src/settings.schema.json; regenerate it with
// `go run . schema > ../design/src/settings.schema.json` when settings change.
func TestSchemaFileInSync(t *testing.T) {
	raw, err := os.ReadFile("../design/src/settings.schema.json")
	if err != nil {
		t.Skip("design/src not present (image build)")
	}
	want, _ := json.MarshalIndent(schemaExport(), "", "  ")
	var a, b any
	json.Unmarshal(raw, &a)
	json.Unmarshal(want, &b)
	ga, _ := json.Marshal(a)
	gb, _ := json.Marshal(b)
	if string(ga) != string(gb) {
		t.Fatal("design/src/settings.schema.json is stale: run `go run . schema > ../design/src/settings.schema.json`")
	}
}

func TestViewerRenamesThemselves(t *testing.T) {
	h := newHarness(t)
	me := h.state("mom@example.com")["me"].(map[string]any)["memberId"].(string)
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", ops(Op{OpID: "r1", Kind: "member", Entity: me, Patch: map[string]any{"name": "Mum", "color": "#be185d"}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("viewer rename: %v", firstResult(out)["error"])
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", ops(Op{OpID: "r2", Kind: "member", Entity: "m2", Patch: map[string]any{"name": "Not Maya"}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("viewer renamed someone else")
	}
}

// The home screen greets people by the name their trips use, not their email.
func TestMeName(t *testing.T) {
	h := newHarness(t)
	if _, me := h.do("GET", "/api/me", "maya@example.com", nil); !strings.HasPrefix(str(me["name"]), "Maya") {
		t.Fatalf("name: %v", me["name"])
	}
	if _, me := h.do("GET", "/api/me", "mom@example.com", nil); me["name"] != "Mom" {
		t.Fatalf("name: %v", me["name"])
	}
}
