package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
	_ "time/tzdata"
)

// TravelWorker keeps "leg" entities (time between consecutive plans) filled from
// Google: walking under 2 km, transit above it where Google has data (it has none for
// Japan, so those stay estimates until someone asks the AI). Legs set by hand or by
// the AI are never overwritten (D19). It also geocodes places typed in without coordinates.
type TravelWorker struct {
	app    *App
	client *http.Client
	nudge  chan string
	geo    chan [2]string
}

func newTravelWorker(app *App) *TravelWorker {
	return &TravelWorker{app: app, client: &http.Client{Timeout: 15 * time.Second}, nudge: make(chan string, 64), geo: make(chan [2]string, 64)}
}

func (t *TravelWorker) Nudge(tripID string) {
	select {
	case t.nudge <- tripID:
	default:
	}
}

func (t *TravelWorker) Geocode(tripID, placeID string) {
	select {
	case t.geo <- [2]string{tripID, placeID}:
	default:
	}
}

func (t *TravelWorker) Run(ctx context.Context) {
	pending := map[string]bool{}
	tick := time.NewTicker(3 * time.Second) // debounce: a drag sends many ops
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case id := <-t.nudge:
			pending[id] = true
		case g := <-t.geo:
			t.geocode(ctx, g[0], g[1])
		case <-tick.C:
			for id := range pending {
				delete(pending, id)
				if t.app.cfg.MapsKey != "" {
					t.refresh(ctx, id)
				}
			}
		}
	}
}

// ---------- which pairs need a leg (same rules as the client's model.ts) ----------

type planItem struct {
	ID, Day, PlaceID, BookingID, Kind string
	Start, Dur                        int
	Window                            bool // hotel check-in: done whenever it fits (see design/src/model.ts sequence)
}

type pair struct{ From, To planItem }

func num(v any) (int, bool) {
	f, ok := v.(float64)
	return int(f), ok
}

func tripPairs(ents []Entity) []pair {
	var members []string
	bookings := map[string]map[string]any{}
	byDay := map[string][]planItem{}
	for _, e := range ents {
		switch e.Kind {
		case "member":
			members = append(members, e.ID)
		case "booking":
			bookings[e.ID] = e.Data
		case "item":
			day, _ := e.Data["day"].(string)
			start, ok := num(e.Data["startMin"])
			if day == "" || !ok {
				continue
			}
			dur, _ := num(e.Data["durationMin"])
			pl, _ := e.Data["placeId"].(string)
			bk, _ := e.Data["bookingId"].(string)
			kind, _ := e.Data["kind"].(string)
			if kind == "note" {
				continue // notes aren't places
			}
			byDay[day] = append(byDay[day], planItem{ID: e.ID, Day: day, PlaceID: pl, BookingID: bk, Kind: kind, Start: start, Dur: dur})
		}
	}
	travelers := func(it planItem) []string {
		if b, ok := bookings[it.BookingID]; ok {
			if t := stringList(b["travelers"]); len(t) > 0 {
				return t
			}
		}
		return members
	}
	// Hotel check-ins are windows: the board checks them wherever they fit in a person's day,
	// so they need travel times from and to every fixed plan around them, not just their neighbours.
	for day, items := range byDay {
		for i, it := range items {
			b, ok := bookings[it.BookingID]
			if ok && str(b["type"]) == "hotel" && str(b["startDate"]) == day && str(b["endDate"]) != day {
				items[i].Window = true
			} else if !ok && it.Kind == "stay" {
				items[i].Window = true
			}
		}
	}
	seen := map[string]bool{}
	var out []pair
	add := func(a, b planItem) {
		key := a.ID + ">" + b.ID
		if !seen[key] {
			seen[key] = true
			out = append(out, pair{a, b})
		}
	}
	for _, items := range byDay {
		sort.Slice(items, func(i, j int) bool {
			if items[i].Start != items[j].Start {
				return items[i].Start < items[j].Start
			}
			return items[i].Dur > items[j].Dur
		})
		for _, m := range members {
			var mine []planItem
			for _, it := range items {
				if slices.Contains(travelers(it), m) {
					mine = append(mine, it)
				}
			}
			var fixed, windows []planItem
			for _, it := range mine {
				if it.Window {
					windows = append(windows, it)
				} else {
					fixed = append(fixed, it)
				}
			}
			for k := 1; k < len(fixed); k++ {
				a, b := fixed[k-1], fixed[k]
				if b.Start < a.Start+a.Dur {
					continue
				}
				add(a, b)
			}
			for _, w := range windows {
				// From the last fixed plan before it opens (or any later one) to it, and on to what follows.
				first := 0
				for k, f := range fixed {
					if f.Start < w.Start {
						first = k
					}
				}
				for k := first; k < len(fixed); k++ {
					add(fixed[k], w)
					if fixed[k].Start > w.Start {
						add(w, fixed[k])
					}
				}
			}
		}
	}
	return out
}

func haversineKm(lat1, lng1, lat2, lng2 float64) float64 {
	rad := func(d float64) float64 { return d * math.Pi / 180 }
	dLat, dLng := rad(lat2-lat1), rad(lng2-lng1)
	h := math.Sin(dLat/2)*math.Sin(dLat/2) + math.Cos(rad(lat1))*math.Cos(rad(lat2))*math.Sin(dLng/2)*math.Sin(dLng/2)
	return 2 * 6371 * math.Asin(math.Sqrt(h))
}

func coords(p map[string]any) (lat, lng float64, ok bool) {
	lat, ok1 := p["lat"].(float64)
	lng, ok2 := p["lng"].(float64)
	return lat, lng, ok1 && ok2
}

func (t *TravelWorker) refresh(ctx context.Context, tripID string) {
	ents, err := t.app.store.Entities(tripID)
	if err != nil {
		return
	}
	places := map[string]map[string]any{}
	legs := map[string]map[string]any{}
	for _, e := range ents {
		switch e.Kind {
		case "place":
			places[e.ID] = e.Data
		case "leg":
			legs[e.ID] = e.Data
		}
	}
	if !t.app.siteBool("googleTravelTimes") {
		return
	}
	ts := t.app.tripSettingsOf(tripID)
	far := map[string]string{"transit": "TRANSIT", "drive": "DRIVE", "walk": "WALK"}[str(ts["travelMode"])]
	if far == "" {
		far = "TRANSIT"
	}
	walkKm, _ := ts["walkUnderKm"].(float64)
	maxCalls := t.app.siteInt("googleCallsPerPass")
	calls := 0
	for _, p := range tripPairs(ents) {
		if ctx.Err() != nil || calls >= maxCalls {
			return
		}
		legID := p.From.ID + ">" + p.To.ID
		existing := legs[legID]
		if src, _ := existing["source"].(string); src == "manual" || src == "ai" {
			continue
		}
		pa, pb := places[p.From.PlaceID], places[p.To.PlaceID]
		la, lo, ok1 := coords(pa)
		lb, lob, ok2 := coords(pb)
		if !ok1 || !ok2 {
			continue
		}
		km := haversineKm(la, lo, lb, lob)
		if km < 0.25 {
			continue
		}
		mode := "WALK"
		if km > walkKm {
			mode = far
		}
		hash := p.From.PlaceID + "|" + p.To.PlaceID + "|" + mode
		if h, _ := existing["inputsHash"].(string); h == hash {
			continue
		}
		calls++
		minutes, meters, err := t.route(la, lo, lb, lob, mode)
		system := actor{System: true, MemberID: "google"}
		if err != nil {
			if existing != nil {
				t.app.apply(tripID, system, "", Op{Kind: "leg", Entity: legID, Delete: true})
			}
			continue
		}
		t.app.apply(tripID, system, "", Op{Kind: "leg", Entity: legID, Patch: map[string]any{
			"mode": map[string]string{"WALK": "walk", "TRANSIT": "transit", "DRIVE": "drive"}[mode], "minutes": minutes, "source": "google",
			"note": fmt.Sprintf("%.1f km by %s (Google)", float64(meters)/1000, strings.ToLower(mode)), "inputsHash": hash,
		}})
	}
}

var errNoRoute = fmt.Errorf("no route")

// route asks Google Routes for door-to-door minutes, cached for 30 days.
func (t *TravelWorker) route(lat1, lng1, lat2, lng2 float64, mode string) (int, int, error) {
	key := fmt.Sprintf("%.4f,%.4f>%.4f,%.4f|%s", lat1, lng1, lat2, lng2, mode)
	if m, d, ok := t.app.store.CachedRoute(key, time.Duration(t.app.siteInt("routeCacheDays"))*24*time.Hour); ok {
		if m < 0 {
			return 0, 0, errNoRoute
		}
		return m, d, nil
	}
	wp := func(lat, lng float64) map[string]any {
		return map[string]any{"location": map[string]any{"latLng": map[string]any{"latitude": lat, "longitude": lng}}}
	}
	body := map[string]any{"origin": wp(lat1, lng1), "destination": wp(lat2, lng2), "travelMode": mode}
	var out struct {
		Routes []struct {
			Duration       string `json:"duration"`
			DistanceMeters int    `json:"distanceMeters"`
		} `json:"routes"`
	}
	if err := t.google("https://routes.googleapis.com/directions/v2:computeRoutes", "routes.duration,routes.distanceMeters", body, &out); err != nil {
		return 0, 0, err
	}
	if len(out.Routes) == 0 {
		t.app.store.PutRoute(key, -1, 0) // remember "no route" too (e.g. transit in Japan)
		return 0, 0, errNoRoute
	}
	secs, _ := strconv.Atoi(strings.TrimSuffix(out.Routes[0].Duration, "s"))
	minutes := int(math.Ceil(float64(secs) / 60))
	t.app.store.PutRoute(key, minutes, out.Routes[0].DistanceMeters)
	return minutes, out.Routes[0].DistanceMeters, nil
}

func (t *TravelWorker) google(url, mask string, body any, out any) error {
	b, _ := json.Marshal(body)
	req, _ := http.NewRequest("POST", url, bytes.NewReader(b))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Goog-Api-Key", t.app.cfg.MapsKey)
	req.Header.Set("X-Goog-FieldMask", mask)
	resp, err := t.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != 200 {
		return fmt.Errorf("google %s: %s", resp.Status, strings.TrimSpace(string(raw[:min(len(raw), 300)])))
	}
	return json.Unmarshal(raw, out)
}

// geocode fills lat/lng for a place typed in by hand (name + city), so travel times work.
func (t *TravelWorker) geocode(ctx context.Context, tripID, placeID string) {
	if t.app.cfg.MapsKey == "" {
		return
	}
	p, err := t.app.store.Entity(tripID, "place", placeID)
	if err != nil {
		return
	}
	if _, _, ok := coords(p); ok {
		return
	}
	name, _ := p["name"].(string)
	city, _ := p["city"].(string)
	q := strings.TrimSpace(name + ", " + city)
	if name == "" {
		return
	}
	var out struct {
		Places []struct {
			Location struct {
				Latitude  float64 `json:"latitude"`
				Longitude float64 `json:"longitude"`
			} `json:"location"`
			FormattedAddress string `json:"formattedAddress"`
		} `json:"places"`
	}
	if err := t.google("https://places.googleapis.com/v1/places:searchText", "places.location,places.formattedAddress", map[string]any{"textQuery": q, "pageSize": 1}, &out); err != nil || len(out.Places) == 0 {
		return
	}
	loc := out.Places[0].Location
	t.app.apply(tripID, actor{System: true, MemberID: "google"}, "", Op{Kind: "place", Entity: placeID, Patch: map[string]any{"lat": loc.Latitude, "lng": loc.Longitude}})
	t.Nudge(tripID)
}
