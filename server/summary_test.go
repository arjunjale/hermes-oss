package main

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestTripSummary(t *testing.T) {
	h := newHarness(t)
	s := h.app.tripSummary(h.app.mustTrip(h.slug))
	t.Logf("route=%v plans=%v unplanned=%v kinds=%v days=%d", s["route"], s["plans"], s["unplanned"], s["kinds"], len(s["days"].(map[string]map[string]int)))
	if len(s["route"].([]string)) < 2 {
		t.Fatalf("route too short: %v", s["route"])
	}
}

func TestAdminPageOnlyOnAdminListener(t *testing.T) {
	if _, err := webFS.Open("web/dist/admin.html"); err != nil {
		t.Skip("front end not built")
	}
	h := newHarness(t)
	resp, err := http.Get(h.srv.URL + "/admin.html")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	if strings.Contains(string(b), "Hermes admin") {
		t.Fatal("public listener served the admin page")
	}
	req, _ := http.NewRequest("GET", h.adm.URL+"/", nil)
	if resp, _ := http.DefaultClient.Do(req); resp.StatusCode != 403 {
		t.Fatalf("admin page without sign-in: want 403, got %d", resp.StatusCode)
	}
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("owner@example.com", testAdmAUD))
	resp, _ = http.DefaultClient.Do(req)
	b, _ = io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || !strings.Contains(string(b), "Hermes admin") {
		t.Fatalf("owner admin page: %d", resp.StatusCode)
	}
}

func TestTripTimeZone(t *testing.T) {
	h := newHarness(t)
	trip := h.app.mustTrip(h.slug)
	set := func(id, tz string) any {
		_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: id, Kind: "trip", Entity: trip.ID, Patch: map[string]any{"tz": tz}}))
		return firstResult(out)["error"]
	}
	if e := set("z1", "Mars/Base"); e == nil {
		t.Fatal("unknown zone accepted")
	}
	if e := set("z2", "Asia/Shanghai"); e != nil {
		t.Fatalf("valid zone refused: %v", e)
	}
	if d, _ := h.app.store.Entity(trip.ID, "trip", trip.ID); d["tz"] != "Asia/Shanghai" {
		t.Fatalf("tz not saved: %v", d["tz"])
	}
}

func TestTripURLs(t *testing.T) {
	h := newHarness(t)
	if h.slug != "japan-spring-break-2027" {
		t.Fatalf("demo slug: %q", h.slug)
	}
	_, out := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "China", "startDate": "2027-05-21", "endDate": "2027-06-06"})
	if out["slug"] != "china-2027" {
		t.Fatalf("new trip slug: %v", out["slug"])
	}
	// Renaming moves the URL; the old one still opens the trip.
	trip := h.app.mustTrip(h.slug)
	_, res := h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "n1", Kind: "trip", Entity: trip.ID, Patch: map[string]any{"name": "Japan in spring"}}))
	if firstResult(res)["error"] != nil {
		t.Fatal(firstResult(res)["error"])
	}
	if got := h.app.mustTrip("japan-in-spring-2027"); got == nil || got.ID != trip.ID {
		t.Fatal("renamed trip not at its new URL")
	}
	code, st := h.do("GET", "/api/t/japan-spring-break-2027/state", "arjun@example.com", nil)
	if code != 200 || st["slug"] != "japan-in-spring-2027" {
		t.Fatalf("old URL: %d %v", code, st["slug"])
	}
	// An archived trip keeps its URL; a new one with the same name and year gets -2.
	h.app.store.SetArchived(h.app.mustTrip("china-2027").ID, true)
	_, out = h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "China", "startDate": "2027-07-01", "endDate": "2027-07-05"})
	if out["slug"] != "china-2027-2" {
		t.Fatalf("second China slug: %v", out["slug"])
	}
	// Startup normalisation leaves good slugs alone and fixes old random ones.
	old := h.app.mustTrip("china-2027-2")
	h.app.store.SetSlug(old.ID, "china-c8e9")
	h.app.reslugAll()
	// The live trip takes the plain URL from the archived one; every old URL still resolves.
	if tr := h.app.mustTrip("china-2027"); tr == nil || tr.ID != old.ID || h.app.mustTrip("japan-in-spring-2027") == nil {
		t.Fatal("reslugAll: live trip should own china-2027")
	}
	for _, s := range []string{"china-c8e9", "china-2027-2"} {
		if tr, _ := h.app.store.TripBySlugOrAlias(s); tr == nil || tr.ID != old.ID {
			t.Fatalf("old URL %s no longer resolves", s)
		}
	}
}

func TestActiveTripWinsURL(t *testing.T) {
	h := newHarness(t)
	_, a := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "China", "startDate": "2027-05-21", "endDate": "2027-06-06"})
	first := h.app.mustTrip(a["slug"].(string))
	h.app.store.SetArchived(first.ID, true)
	_, b := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "China", "startDate": "2027-05-21", "endDate": "2027-06-06"})
	second := h.app.mustTrip(b["slug"].(string))
	// Reproduce production: the archived copy holds china-2027, the live one china-2027-2.
	if first.Slug != "china-2027" || second.Slug != "china-2027-2" {
		t.Fatalf("setup: %s %s", first.Slug, second.Slug)
	}
	h.app.reslugAll()
	if tr := h.app.mustTrip("china-2027"); tr == nil || tr.ID != second.ID {
		t.Fatal("active trip should own china-2027")
	}
	if tr := h.app.mustTrip("china-2027-archived"); tr == nil || tr.ID != first.ID {
		t.Fatal("archived trip should move to china-2027-archived")
	}
	if tr, _ := h.app.store.TripBySlugOrAlias("china-2027-2"); tr == nil || tr.ID != second.ID {
		t.Fatal("the live trip's old URL should still work")
	}
	h.app.reslugAll() // idempotent
	if h.app.mustTrip("china-2027").ID != second.ID || h.app.mustTrip("china-2027-archived").ID != first.ID {
		t.Fatal("second pass changed URLs")
	}
}
