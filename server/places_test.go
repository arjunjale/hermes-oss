package main

import (
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestKindForTypes(t *testing.T) {
	cases := map[string][]string{
		"food":      {"ramen_restaurant"},
		"nightlife": {"bar", "restaurant"},
		"culture":   {"buddhist_temple", "tourist_attraction"},
		"nature":    {"park"},
		"shopping":  {"clothing_store"},
		"stay":      {"hotel", "lodging"},
		"transit":   {"train_station"},
		"sights":    {"tourist_attraction"},
	}
	for want, types := range cases {
		if got := kindForTypes("", types); got != want {
			t.Errorf("%v: got %s, want %s", types, got, want)
		}
	}
	if kindForTypes("museum", nil) != "culture" {
		t.Error("primary type ignored")
	}
}

func TestNormalizePlace(t *testing.T) {
	raw := `{"id":"ChIJ123","displayName":{"text":"Ichiran Shibuya"},"formattedAddress":"1-22-7 Jinnan, Shibuya City, Tokyo",
	"location":{"latitude":35.661,"longitude":139.700},"types":["ramen_restaurant","restaurant"],"primaryType":"ramen_restaurant",
	"websiteUri":"https://ichiran.com","addressComponents":[{"longText":"Shibuya City","types":["locality"]},{"longText":"Jinnan","types":["sublocality_level_1"]}],
	"regularOpeningHours":{"periods":[{"open":{"day":1,"hour":10,"minute":0},"close":{"day":2,"hour":2,"minute":0}}]}}`
	var g googlePlace
	if err := json.Unmarshal([]byte(raw), &g); err != nil {
		t.Fatal(err)
	}
	v := g.normalize()
	if v["kind"] != "food" || v["durationMin"] != 90 || v["city"] != "Shibuya City" || v["area"] != "Jinnan" || v["link"] != "https://ichiran.com" {
		t.Fatalf("normalize: %v", v)
	}
	week := v["hours"].([][][2]int)
	if len(week[1]) != 1 || week[1][0] != [2]int{600, 26 * 60} {
		t.Fatalf("Monday hours past midnight: %v", week[1])
	}
	if len(week[0]) != 0 {
		t.Fatal("Sunday should be closed")
	}
	// Open around the clock: a period with no close.
	var all googlePlace
	json.Unmarshal([]byte(`{"regularOpeningHours":{"periods":[{"open":{"day":0,"hour":0,"minute":0}}]}}`), &all)
	if h := all.normalize()["hours"].([][][2]int); h[3][0] != [2]int{0, 1440} {
		t.Fatalf("24h: %v", h)
	}
}

func TestPlaceEndpointsNeedEdit(t *testing.T) {
	h := newHarness(t)
	if code, _ := h.do("GET", "/api/t/"+h.slug+"/places/suggest?q=ramen", "mom@example.com", nil); code != 403 {
		t.Fatalf("viewer suggest: %d", code)
	}
	code, out := h.do("GET", "/api/t/"+h.slug+"/places/suggest?q=ramen", "maya@example.com", nil)
	if code != 200 || out["off"] != true {
		t.Fatalf("no Maps key: want off, got %d %v", code, out)
	}
	if code, _ := h.do("GET", "/api/t/"+h.slug+"/places/detail?id=bad id", "maya@example.com", nil); code != 400 {
		t.Fatalf("bad id: %d", code)
	}
}

type roundTrip func(*http.Request) (*http.Response, error)

func (f roundTrip) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestPlaceSuggestDistanceAndMatches(t *testing.T) {
	h := newHarness(t)
	h.app.cfg.MapsKey = "test-maps"
	var sent map[string]any
	h.app.travel.client = &http.Client{Transport: roundTrip(func(r *http.Request) (*http.Response, error) {
		json.NewDecoder(r.Body).Decode(&sent)
		body := `{"suggestions":[{"placePrediction":{"placeId":"ChIJabc","types":["ramen_restaurant","restaurant"],"distanceMeters":420,
			"structuredFormat":{"mainText":{"text":"Ichiran Shibuya","matches":[{"endOffset":7},{"startOffset":8,"endOffset":99}]},"secondaryText":{"text":"Jinnan, Shibuya"}}}}]}`
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(body))}, nil
	})}
	code, out := h.do("GET", "/api/t/"+h.slug+"/places/suggest?q=ichiran&s=tok&near=35.66,139.70", "maya@example.com", nil)
	if code != 200 {
		t.Fatalf("suggest: %d %v", code, out)
	}
	if sent["origin"] == nil {
		t.Fatal("the hotel should be sent as the origin, for distances")
	}
	sg := out["suggestions"].([]any)[0].(map[string]any)
	if sg["dist"].(float64) != 420 || sg["kind"] != "food" {
		t.Fatalf("suggestion: %v", sg)
	}
	m := sg["match"].([]any)
	if len(m) != 1 || m[0].([]any)[0].(float64) != 0 || m[0].([]any)[1].(float64) != 7 {
		t.Fatalf("matches (an out-of-range one dropped): %v", m)
	}
	// Without a hotel, no origin and no distance.
	sent = nil
	h.do("GET", "/api/t/"+h.slug+"/places/suggest?q=ichiran&s=tok", "maya@example.com", nil)
	if sent["origin"] != nil {
		t.Fatal("no origin without near")
	}
}
