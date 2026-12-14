package main

import (
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Place suggestions for the new-plan form (D26): Google Places Autocomplete (New) as you type,
// then Place Details for the one picked, turned into Hermes's own fields (category, typical
// duration, area, city, coordinates, website, weekly opening hours). Requests use a session
// token so a run of keystrokes plus the pick counts as one Google session.

const suggestPerDay = 400 // per person; a typed name is roughly ten requests

type placesLimiter struct {
	mu    sync.Mutex
	day   string
	count map[string]int
}

func (l *placesLimiter) allow(member string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	today := time.Now().UTC().Format("2006-01-02")
	if l.day != today || l.count == nil {
		l.day, l.count = today, map[string]int{}
	}
	if l.count[member] >= suggestPerDay {
		return false
	}
	l.count[member]++
	return true
}

type detailCache struct {
	mu sync.Mutex
	m  map[string]struct {
		at time.Time
		v  map[string]any
	}
}

func (c *detailCache) get(id string) (map[string]any, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	e, ok := c.m[id]
	if !ok || time.Since(e.at) > 24*time.Hour {
		return nil, false
	}
	return e.v, true
}

func (c *detailCache) put(id string, v map[string]any) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.m == nil || len(c.m) > 2000 {
		c.m = map[string]struct {
			at time.Time
			v  map[string]any
		}{}
	}
	c.m[id] = struct {
		at time.Time
		v  map[string]any
	}{time.Now(), v}
}

var (
	placeLimit   placesLimiter
	placeDetails detailCache
)

func validGooglePlaceID(id string) bool {
	if len(id) < 10 || len(id) > 300 {
		return false
	}
	for _, r := range id {
		if !(r == '-' || r == '_' || r >= '0' && r <= '9' || r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z') {
			return false
		}
	}
	return true
}

// bias picks where to centre suggestions: the caller's point, else the trip's places.
func (app *App) bias(r *http.Request, tripID string) (lat, lng float64, ok bool) {
	if v := r.URL.Query().Get("near"); v != "" {
		parts := strings.Split(v, ",")
		if len(parts) == 2 {
			a, e1 := strconv.ParseFloat(parts[0], 64)
			b, e2 := strconv.ParseFloat(parts[1], 64)
			if e1 == nil && e2 == nil && math.Abs(a) <= 90 && math.Abs(b) <= 180 {
				return a, b, true
			}
		}
	}
	ents, err := app.store.Entities(tripID)
	if err != nil {
		return 0, 0, false
	}
	var sa, sb float64
	n := 0
	for _, e := range ents {
		if e.Kind != "place" {
			continue
		}
		if a, b, ok := coords(e.Data); ok {
			sa, sb, n = sa+a, sb+b, n+1
		}
	}
	if n == 0 {
		return 0, 0, false
	}
	return sa / float64(n), sb / float64(n), true
}

// GET /api/t/{slug}/places/suggest?q=…&s=<session>[&near=lat,lng]
func (app *App) handlePlaceSuggest(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.Edit {
		writeErr(w, 403, readOnlyMsg(c.Caps))
		return
	}
	if app.cfg.MapsKey == "" {
		writeJSON(w, 200, map[string]any{"suggestions": []any{}, "off": true})
		return
	}
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	if len([]rune(q)) < 2 || len(q) > 120 {
		writeJSON(w, 200, map[string]any{"suggestions": []any{}})
		return
	}
	if !placeLimit.allow(c.Trip.ID + ":" + c.MemberID + c.Email) {
		writeErr(w, 429, "too many place lookups today")
		return
	}
	body := map[string]any{"input": q, "languageCode": "en"}
	// Departure and arrival fields search only airports or stations.
	switch r.URL.Query().Get("type") {
	case "airport":
		body["includedPrimaryTypes"] = []string{"airport"}
	case "station":
		body["includedPrimaryTypes"] = []string{"train_station", "transit_station", "subway_station", "bus_station", "ferry_terminal"}
	}
	if s := r.URL.Query().Get("s"); s != "" && len(s) <= 64 {
		body["sessionToken"] = s
	}
	if lat, lng, ok := app.bias(r, c.Trip.ID); ok {
		center := map[string]any{"latitude": lat, "longitude": lng}
		body["locationBias"] = map[string]any{"circle": map[string]any{"center": center, "radius": 50000.0}}
		if r.URL.Query().Get("near") != "" {
			body["origin"] = center // the caller's hotel: Google adds each place's distance from it
		}
	}
	var out struct {
		Suggestions []struct {
			PlacePrediction *struct {
				PlaceID          string   `json:"placeId"`
				Types            []string `json:"types"`
				DistanceMeters   int      `json:"distanceMeters"`
				StructuredFormat struct {
					MainText struct {
						Text    string `json:"text"`
						Matches []struct {
							StartOffset int `json:"startOffset"`
							EndOffset   int `json:"endOffset"`
						} `json:"matches"`
					} `json:"mainText"`
					SecondaryText struct{ Text string } `json:"secondaryText"`
				} `json:"structuredFormat"`
			} `json:"placePrediction"`
		} `json:"suggestions"`
	}
	err := app.travel.google("https://places.googleapis.com/v1/places:autocomplete",
		"suggestions.placePrediction.placeId,suggestions.placePrediction.structuredFormat,suggestions.placePrediction.types,suggestions.placePrediction.distanceMeters", body, &out)
	if err != nil {
		app.log.Warn("places_suggest", "err", err.Error())
		writeErr(w, 502, "place search is unavailable right now")
		return
	}
	list := []map[string]any{}
	for _, s := range out.Suggestions {
		p := s.PlacePrediction
		if p == nil || p.PlaceID == "" {
			continue
		}
		sg := map[string]any{
			"id": p.PlaceID, "name": p.StructuredFormat.MainText.Text, "detail": p.StructuredFormat.SecondaryText.Text,
			"kind": kindForTypes("", p.Types),
		}
		// Which characters of the name matched what was typed (Unicode code point offsets), for bold.
		var match [][2]int
		n := len([]rune(p.StructuredFormat.MainText.Text))
		for _, m := range p.StructuredFormat.MainText.Matches {
			if m.StartOffset >= 0 && m.StartOffset < m.EndOffset && m.EndOffset <= n {
				match = append(match, [2]int{m.StartOffset, m.EndOffset})
			}
		}
		if len(match) > 0 {
			sg["match"] = match
		}
		if p.DistanceMeters > 0 {
			sg["dist"] = p.DistanceMeters
		}
		list = append(list, sg)
		if len(list) == 6 {
			break
		}
	}
	writeJSON(w, 200, map[string]any{"suggestions": list})
}

// GET /api/t/{slug}/places/detail?id=…&s=<session>
func (app *App) handlePlaceDetail(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.Edit {
		writeErr(w, 403, readOnlyMsg(c.Caps))
		return
	}
	id := r.URL.Query().Get("id")
	if app.cfg.MapsKey == "" || !validGooglePlaceID(id) {
		writeErr(w, 400, "unknown place")
		return
	}
	if v, ok := placeDetails.get(id); ok {
		writeJSON(w, 200, v)
		return
	}
	u := "https://places.googleapis.com/v1/places/" + url.PathEscape(id) + "?languageCode=en"
	if s := r.URL.Query().Get("s"); s != "" && len(s) <= 64 {
		u += "&sessionToken=" + url.QueryEscape(s)
	}
	var d googlePlace
	if err := app.travel.googleGet(u, "id,displayName,formattedAddress,location,types,primaryType,websiteUri,googleMapsUri,regularOpeningHours.periods,addressComponents,timeZone", &d); err != nil {
		app.log.Warn("places_detail", "err", err.Error())
		writeErr(w, 502, "place details are unavailable right now")
		return
	}
	v := d.normalize()
	placeDetails.put(id, v)
	writeJSON(w, 200, v)
}

type googlePlace struct {
	ID          string `json:"id"`
	DisplayName struct {
		Text string `json:"text"`
	} `json:"displayName"`
	FormattedAddress string `json:"formattedAddress"`
	Location         struct {
		Latitude  float64 `json:"latitude"`
		Longitude float64 `json:"longitude"`
	} `json:"location"`
	Types               []string `json:"types"`
	PrimaryType         string   `json:"primaryType"`
	WebsiteURI          string   `json:"websiteUri"`
	GoogleMapsURI       string   `json:"googleMapsUri"`
	RegularOpeningHours *struct {
		Periods []struct {
			Open  *struct{ Day, Hour, Minute int } `json:"open"`
			Close *struct{ Day, Hour, Minute int } `json:"close"`
		} `json:"periods"`
	} `json:"regularOpeningHours"`
	TimeZone *struct {
		ID string `json:"id"`
	} `json:"timeZone"`
	AddressComponents []struct {
		LongText string   `json:"longText"`
		Types    []string `json:"types"`
	} `json:"addressComponents"`
}

func (d googlePlace) component(types ...string) string {
	for _, t := range types {
		for _, c := range d.AddressComponents {
			if slices.Contains(c.Types, t) {
				return c.LongText
			}
		}
	}
	return ""
}

// normalize turns a Google place into the plan fields the form fills in.
// zone is the place's IANA time zone, if Google gave a real one.
func (d googlePlace) zone() string {
	if d.TimeZone == nil || len(d.TimeZone.ID) > 64 {
		return ""
	}
	if _, err := time.LoadLocation(d.TimeZone.ID); err != nil {
		return ""
	}
	return d.TimeZone.ID
}

func (d googlePlace) normalize() map[string]any {
	kind := kindForTypes(d.PrimaryType, d.Types)
	link := d.WebsiteURI
	if link == "" {
		link = d.GoogleMapsURI
	}
	out := map[string]any{
		"gid": d.ID, "name": d.DisplayName.Text, "address": d.FormattedAddress,
		"lat": d.Location.Latitude, "lng": d.Location.Longitude,
		"city":        d.component("locality", "postal_town", "administrative_area_level_2", "administrative_area_level_1"),
		"area":        d.component("sublocality_level_1", "neighborhood", "sublocality", "sublocality_level_2"),
		"kind":        kind,
		"durationMin": typicalMinutes[kind],
		"link":        link,
		"tz":          d.zone(),
	}
	if h := d.RegularOpeningHours; h != nil && len(h.Periods) > 0 {
		// hours[weekday] = [[openMin, closeMin], …] with Sunday = 0; closeMin may pass 1440.
		week := make([][][2]int, 7)
		for i := range week {
			week[i] = [][2]int{}
		}
		for _, p := range h.Periods {
			if p.Open == nil {
				continue
			}
			open := p.Open.Hour*60 + p.Open.Minute
			end := 24 * 60
			if p.Close != nil {
				end = p.Close.Hour*60 + p.Close.Minute + ((p.Close.Day-p.Open.Day+7)%7)*24*60
			} else if open == 0 {
				// Open around the clock.
				for i := range week {
					week[i] = [][2]int{{0, 24 * 60}}
				}
				break
			}
			if p.Open.Day >= 0 && p.Open.Day < 7 {
				week[p.Open.Day] = append(week[p.Open.Day], [2]int{open, end})
			}
		}
		out["hours"] = week
	}
	return out
}

// Typical time spent, by category, for a new plan.
var typicalMinutes = map[string]int{
	"food": 90, "nightlife": 120, "culture": 120, "nature": 120, "shopping": 90, "sights": 90, "stay": 30, "transit": 30, "note": 30,
}

// kindForTypes maps Google place types to a Hermes category.
func kindForTypes(primary string, types []string) string {
	all := append([]string{primary}, types...)
	has := func(pred func(string) bool) bool {
		for _, t := range all {
			if t != "" && pred(t) {
				return true
			}
		}
		return false
	}
	is := func(names ...string) func(string) bool {
		return func(t string) bool { return slices.Contains(names, t) }
	}
	switch {
	case has(is("bar", "night_club", "pub", "wine_bar", "cocktail_bar", "karaoke", "casino", "live_music_venue")):
		return "nightlife"
	case has(func(t string) bool {
		return strings.HasSuffix(t, "_restaurant") || slices.Contains([]string{"restaurant", "cafe", "coffee_shop", "bakery", "meal_takeaway", "food_court", "dessert_shop", "ice_cream_shop", "tea_house", "food"}, t)
	}):
		return "food"
	case has(is("lodging", "hotel", "hostel", "motel", "resort_hotel", "bed_and_breakfast", "guest_house", "inn", "ryokan")):
		return "stay"
	case has(is("airport", "train_station", "transit_station", "bus_station", "subway_station", "light_rail_station", "ferry_terminal", "car_rental")):
		return "transit"
	case has(is("museum", "art_gallery", "church", "hindu_temple", "buddhist_temple", "shinto_shrine", "place_of_worship", "historical_landmark", "historical_place", "cultural_center", "cultural_landmark", "performing_arts_theater", "opera_house", "monument", "castle", "library")):
		return "culture"
	case has(is("park", "national_park", "hiking_area", "garden", "botanical_garden", "beach", "state_park", "campground", "nature_preserve", "lake", "mountain_peak", "zoo", "wildlife_park")):
		return "nature"
	case has(func(t string) bool {
		return strings.HasSuffix(t, "_store") || slices.Contains([]string{"shopping_mall", "store", "market", "department_store", "supermarket", "flea_market"}, t)
	}):
		return "shopping"
	}
	return "sights"
}

// googleGet is a GET to a Google Maps Platform endpoint (Place Details).
func (t *TravelWorker) googleGet(u, mask string, out any) error {
	req, _ := http.NewRequest("GET", u, nil)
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
