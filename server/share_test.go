package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeView stands in for pages.example.com's admin listener.
type fakeView struct {
	mu        sync.Mutex
	saves     map[string]string // page -> last HTML
	publishes int
	deleted   []string
}

func (h *harness) withFakeView(t *testing.T) *fakeView {
	fv := &fakeView{saves: map[string]string{}}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer client-token" {
			w.WriteHeader(401)
			return
		}
		fv.mu.Lock()
		defer fv.mu.Unlock()
		switch {
		case r.Method == "POST" && r.URL.Path == "/api/pages":
			b, _ := io.ReadAll(r.Body)
			fv.saves[r.URL.Query().Get("slug")] = string(b)
			json.NewEncoder(w).Encode(map[string]any{"slug": r.URL.Query().Get("slug")})
		case r.Method == "POST" && strings.HasSuffix(r.URL.Path, "/publish"):
			fv.publishes++
			json.NewEncoder(w).Encode(map[string]any{"pubUrl": "https://view.example/pub/tok/" + strings.Split(r.URL.Path, "/")[3], "expiresAt": time.Now().AddDate(0, 0, 30).UTC().Format(time.RFC3339)})
		case r.Method == "DELETE":
			fv.deleted = append(fv.deleted, strings.TrimPrefix(r.URL.Path, "/api/pages/"))
			json.NewEncoder(w).Encode(map[string]any{})
		default:
			w.WriteHeader(404)
		}
	}))
	t.Cleanup(srv.Close)
	h.app.cfg.ViewURL, h.app.cfg.ViewToken = srv.URL, "client-token"
	old := shareTemplate
	shareTemplate = func() ([]byte, error) {
		return []byte(`<html><head><title>Hermes</title></head><body><script type="application/json" id="hermes-share">__HERMES_SHARE__</script></body></html>`), nil
	}
	t.Cleanup(func() { shareTemplate = old })
	return fv
}

// Nothing but names, times and addresses leaves the server.
func TestShareStateIsAllowlisted(t *testing.T) {
	h := newHarness(t)
	trip := h.app.mustTrip(h.slug)
	st, err := h.app.shareState(trip.ID)
	if err != nil {
		t.Fatal(err)
	}
	banned := map[string]bool{"notes": true, "costCents": true, "currency": true, "confirmation": true, "details": true, "link": true,
		"attachments": true, "hours": true, "gid": true, "email": true, "padBefore": true, "padAfter": true, "number": false}
	var walk func(path string, v any)
	walk = func(path string, v any) {
		switch x := v.(type) {
		case map[string]any:
			for k, c := range x {
				if banned[k] && c != "" {
					t.Errorf("%s.%s is on the public page", path, k)
				}
				if k == "number" && c != "" {
					t.Errorf("%s.number = %v, want blank", path, c)
				}
				walk(path+"."+k, c)
			}
		case []any:
			for _, c := range x {
				walk(path+"[]", c)
			}
		}
	}
	walk("state", st)
	if n := len(st["members"].([]any)); n != 0 {
		t.Errorf("%d members on the public page", n)
	}
	if n := len(st["legs"].(map[string]any)); n != 0 {
		t.Errorf("%d travel legs on the public page", n)
	}
	for id, v := range st["items"].(map[string]any) {
		it := v.(map[string]any)
		if str(it["day"]) == "" || it["startMin"] == nil {
			t.Errorf("unscheduled plan %s on the public page", id)
		}
	}
	if len(st["items"].(map[string]any)) == 0 {
		t.Fatal("no plans at all")
	}
	for _, v := range st["bookings"].(map[string]any) {
		if b := v.(map[string]any); len(b["travelers"].([]any)) != 0 || b["provider"] != "" {
			t.Errorf("booking leaks who or where: %v", b)
		}
	}
}

func TestSharePermissionsAndLifecycle(t *testing.T) {
	h := newHarness(t)
	fv := h.withFakeView(t)
	base := "/api/t/" + h.slug + "/share"

	for _, who := range []string{"maya@example.com", "priya@example.com", "mom@example.com"} {
		if code, _ := h.do("POST", base, who, nil); code != 403 {
			t.Errorf("%s made a public link: %d", who, code)
		}
	}
	code, out := h.do("POST", base, "arjun@example.com", nil)
	if code != 200 {
		t.Fatalf("admin share: %d %v", code, out)
	}
	sh := out["share"].(map[string]any)
	page := "hermes-" + h.slug
	if sh["page"] != page || !strings.HasPrefix(str(sh["url"]), "https://view.example/pub/") {
		t.Fatalf("share = %v", sh)
	}
	if fv.publishes != 1 {
		t.Fatalf("publishes = %d", fv.publishes)
	}

	// The page carries the trip, safely inside its data block.
	html := fv.saves[page]
	if !strings.Contains(html, `"state":`) || strings.Contains(html, "__HERMES_SHARE__") {
		t.Fatal("trip not in the page")
	}

	// A change is picked up by the worker; the link stays the same (no second publish).
	id := h.itemID(firstScheduledTitle(t, h))
	evil := `</script><script>alert(1)</script>`
	if code, out := h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "o1", Kind: "item", Entity: id, Patch: map[string]any{"title": evil}})); code != 200 {
		t.Fatalf("op: %d %v", code, out)
	}
	h.app.refreshShares(context.Background())
	if fv.publishes != 1 {
		t.Errorf("refresh published again: %d", fv.publishes)
	}
	if html = fv.saves[page]; strings.Contains(html, evil) || !strings.Contains(html, `</script>`) {
		t.Error("a plan title can break out of the data block")
	}
	code, out = h.do("GET", base, "arjun@example.com", nil)
	if code != 200 || out["share"].(map[string]any)["url"] != sh["url"] {
		t.Errorf("get after refresh: %d %v", code, out)
	}

	if code, _ := h.do("DELETE", base, "arjun@example.com", nil); code != 200 {
		t.Fatalf("unshare: %d", code)
	}
	if len(fv.deleted) != 1 || fv.deleted[0] != page {
		t.Errorf("deleted = %v", fv.deleted)
	}
	if code, out := h.do("GET", base, "arjun@example.com", nil); code != 200 || out["share"] != nil {
		t.Errorf("still shared: %v", out)
	}
}

func firstScheduledTitle(t *testing.T, h *harness) string {
	st, _ := h.app.shareState(h.app.mustTrip(h.slug).ID)
	for _, v := range st["items"].(map[string]any) {
		if it := v.(map[string]any); it["bookingId"] == nil {
			return str(it["title"])
		}
	}
	t.Fatal("no scheduled plan")
	return ""
}

func TestShareDays(t *testing.T) {
	now := time.Date(2026, 12, 13, 0, 0, 0, 0, time.UTC)
	for end, want := range map[string]int{"2027-06-06": 206, "2026-12-14": 32, "2026-11-01": 21, "2030-01-01": 365, "bad": 21} {
		if got := shareDays(end, now); got != want {
			t.Errorf("shareDays(%s) = %d, want %d", end, got, want)
		}
	}
}
