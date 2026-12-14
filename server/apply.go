package main

import (
	"cmp"
	"encoding/json"
	"fmt"
	"math/rand"
	"net/url"
	"os"
	"slices"
	"strconv"
	"strings"
	"time"
)

// `hermes apply <trip> <plan.json> [--commit]`: add a reviewed batch of places, bookings and
// plans to an existing trip. Places are looked up on Google (name, address, coordinates,
// opening hours, time zone) and every plan is checked against its place's hours on that day.
// Without --commit it only prints what it would do.

type applySpec struct {
	Near   string       `json:"near"` // "lat,lng" to bias place lookups
	Places []applyPlace `json:"places"`
	Stays  []applyStay  `json:"stays"`
	// Flights and trains: one booking each, with its legs; travelers by name.
	Bookings []applyBooking `json:"bookings"`
	Items    []applyItem    `json:"items"`
	By       string         `json:"by"`     // member name the plans are created by
	City     string         `json:"city"`   // the city plans and stays are filed under (default London)
	Delete   []string       `json:"delete"` // ids of plans and places to remove from the trip
}

type applyPlace struct {
	Key   string `json:"key"`
	Query string `json:"q"`
}

type applyStay struct {
	Title     string   `json:"title"`
	Place     string   `json:"place"`
	From      string   `json:"from"`
	To        string   `json:"to"`
	CheckIn   string   `json:"checkIn"`
	CheckOut  string   `json:"checkOut"`
	Travelers []string `json:"travelers"` // member names; empty = everyone
	City      string   `json:"city"`      // overrides the batch's city
}

type applyBooking struct {
	Key          string            `json:"key"`
	Type         string            `json:"type"`
	Title        string            `json:"title"`
	Provider     string            `json:"provider"`
	Confirmation string            `json:"confirmation"`
	Travelers    []string          `json:"travelers"`
	Place        string            `json:"place"`
	Segments     []map[string]any  `json:"segments"`
	Details      map[string]string `json:"details"` // private rows: seats, bags, class (travelers only)
}

type applyItem struct {
	Day     string `json:"day"`
	Start   string `json:"start"` // HH:MM local; empty = Unplanned
	Dur     int    `json:"dur"`
	Kind    string `json:"kind"`
	Title   string `json:"title"`
	Place   string `json:"place"`
	Notes   string `json:"notes"`
	Link    string `json:"link"`
	Booking string `json:"booking"` // a booking key: the plan is that booking's card (locked)
	Role    string `json:"role"`    // lands / departs / ride, for a flight or train card
	City    string `json:"city"`    // overrides the batch's city, for a trip through several
}

func newID(prefix string) string {
	return prefix + strconv.FormatInt(time.Now().UnixNano()/1e6, 36) + strconv.FormatInt(rand.Int63n(1<<20), 36)
}

func runApply(app *App, args []string) int {
	if len(args) < 3 {
		fmt.Fprintln(os.Stderr, "usage: hermes apply <trip-slug> <plan.json> [--commit]")
		return 2
	}
	commit := slices.Contains(args, "--commit")
	trip, err := app.store.TripBySlug(args[1])
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		return 1
	}
	raw, err := os.ReadFile(args[2])
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		return 1
	}
	var spec applySpec
	if err := json.Unmarshal(raw, &spec); err != nil {
		fmt.Fprintln(os.Stderr, "error: plan file:", err)
		return 1
	}
	ents, _ := app.store.Entities(trip.ID)
	members := map[string]string{} // first name (lower) -> id
	var memberList []string
	existingByGid := map[string]string{}
	existingTitles := map[string]bool{}
	tripData := map[string]any{}
	byID := map[string]Entity{}
	for _, e := range ents {
		byID[e.ID] = e
		switch e.Kind {
		case "trip":
			tripData = e.Data
		case "member":
			n := str(e.Data["name"])
			members[strings.ToLower(strings.Fields(n + " x")[0])] = e.ID
			memberList = append(memberList, fmt.Sprintf("%s (%s)", n, e.ID))
		case "place":
			if g := str(e.Data["gid"]); g != "" {
				existingByGid[g] = e.ID
			}
		case "item":
			if !slices.Contains(spec.Delete, e.ID) { // a plan being replaced doesn't block its successor
				existingTitles[strings.ToLower(str(e.Data["title"]))] = true
			}
		}
	}
	fmt.Printf("Trip %s: %s, %s to %s (%s)\nMembers: %s\n\n", trip.Slug, str(tripData["name"]), str(tripData["startDate"]), str(tripData["endDate"]), str(tripData["tz"]), strings.Join(memberList, ", "))
	memberID := func(name string) (string, bool) {
		id, ok := members[strings.ToLower(strings.Fields(name + " x")[0])]
		return id, ok
	}
	by, ok := memberID(spec.By)
	if !ok {
		fmt.Fprintf(os.Stderr, "error: %q is not a member of this trip\n", spec.By)
		return 1
	}

	// Places: Google autocomplete for the query, then details for the best match.
	var ops []Op
	placeID := map[string]string{}
	placeData := map[string]map[string]any{}
	city := spec.City
	if city == "" {
		city = "London"
	}
	lat, lng := 51.5072, -0.1276
	if p := strings.Split(spec.Near, ","); len(p) == 2 {
		lat, _ = strconv.ParseFloat(strings.TrimSpace(p[0]), 64)
		lng, _ = strconv.ParseFloat(strings.TrimSpace(p[1]), 64)
	}
	problems := 0
	fmt.Println("PLACES")
	for _, p := range spec.Places {
		d, err := app.lookupPlace(p.Query, lat, lng)
		if err != nil {
			fmt.Printf("  !! %-14s %q: %v\n", p.Key, p.Query, err)
			problems++
			continue
		}
		placeData[p.Key] = d
		if id, ok := existingByGid[str(d["gid"])]; ok {
			placeID[p.Key] = id
			fmt.Printf("  =  %-14s %s · %s (already on the trip)\n", p.Key, str(d["name"]), str(d["address"]))
			continue
		}
		id := newID("p")
		placeID[p.Key] = id
		patch := map[string]any{"name": d["name"], "city": d["city"], "address": d["address"], "lat": d["lat"], "lng": d["lng"], "gid": d["gid"]}
		if a := str(d["area"]); a != "" {
			patch["area"] = a
		}
		if h, ok := d["hours"]; ok {
			patch["hours"] = h
		}
		if z := str(d["tz"]); z != "" {
			patch["tz"] = z
		}
		if str(patch["city"]) == "" {
			patch["city"] = city
		}
		ops = append(ops, Op{OpID: newID("o"), Kind: "place", Entity: id, Patch: patch})
		fmt.Printf("  +  %-14s %s · %s\n", p.Key, str(d["name"]), str(d["address"]))
	}

	// Hotel stays.
	fmt.Println("\nSTAYS")
	for _, s := range spec.Stays {
		var travelers []string
		for _, n := range s.Travelers {
			id, ok := memberID(n)
			if !ok {
				fmt.Printf("  !! %q is not a member\n", n)
				problems++
				continue
			}
			travelers = append(travelers, id)
		}
		if travelers == nil {
			travelers = []string{}
		}
		bid := newID("b")
		tz := str(tripData["tz"])
		if d := placeData[s.Place]; d != nil && str(d["tz"]) != "" {
			tz = str(d["tz"])
		}
		patch := map[string]any{
			"type": "hotel", "title": s.Title, "provider": "", "confirmation": "",
			"startDate": s.From, "startTz": tz, "endDate": s.To, "endTz": tz, "travelers": travelers, "city": cmp.Or(s.City, city),
		}
		if s.CheckIn != "" {
			patch["startTime"] = s.CheckIn
		}
		if s.CheckOut != "" {
			patch["endTime"] = s.CheckOut
		}
		if id := placeID[s.Place]; id != "" {
			patch["placeId"] = id
		}
		ops = append(ops, Op{OpID: newID("o"), Kind: "booking", Entity: bid, Patch: patch})
		fmt.Printf("  +  %s · %s to %s · check-in %s, out %s\n", s.Title, s.From, s.To, s.CheckIn, s.CheckOut)
	}

	// Flights and trains.
	fmt.Println("\nBOOKINGS")
	bookingID := map[string]string{}
	for _, b := range spec.Bookings {
		if b.Type != "flight" && b.Type != "train" {
			fmt.Printf("  !! %s: only flights and trains here\n", b.Title)
			problems++
			continue
		}
		var travelers []string
		for _, n := range b.Travelers {
			id, ok := memberID(n)
			if !ok {
				fmt.Printf("  !! %q is not a member\n", n)
				problems++
				continue
			}
			travelers = append(travelers, id)
		}
		if len(b.Segments) == 0 {
			fmt.Printf("  !! %s: no legs\n", b.Title)
			problems++
			continue
		}
		segs := make([]any, len(b.Segments))
		for i, g := range b.Segments {
			segs[i] = g
		}
		if err := checkSegments(segs); err != nil {
			fmt.Printf("  !! %s: %v\n", b.Title, err)
			problems++
			continue
		}
		first, last := b.Segments[0], b.Segments[len(b.Segments)-1]
		id := newID("b")
		bookingID[b.Key] = id
		patch := map[string]any{
			"type": b.Type, "title": b.Title, "provider": b.Provider, "confirmation": b.Confirmation, "travelers": travelers,
			"startDate": first["depDate"], "startTime": first["depTime"], "startTz": first["fromTz"],
			"endDate": last["arrDate"], "endTime": last["arrTime"], "endTz": last["toTz"], "segments": segs,
		}
		if pid := placeID[b.Place]; pid != "" {
			patch["placeId"] = pid
		}
		if len(b.Details) > 0 {
			rows := map[string]any{}
			for k, v := range b.Details {
				rows[k] = v
			}
			if err := checkDetails(rows); err != nil {
				fmt.Printf("  !! %s: %v\n", b.Title, err)
				problems++
				continue
			}
			patch["details"] = rows
		}
		ops = append(ops, Op{OpID: newID("o"), Kind: "booking", Entity: id, Patch: patch})
		var legs []string
		for _, g := range b.Segments {
			legs = append(legs, fmt.Sprintf("%s %s %s %s (%s) -> %s %s %s (%s)", str(g["number"]), str(g["from"]), str(g["depDate"]), str(g["depTime"]), str(g["fromTz"]), str(g["to"]), str(g["arrDate"]), str(g["arrTime"]), str(g["toTz"])))
		}
		fmt.Printf("  +  %s for %s: %s\n", b.Title, strings.Join(b.Travelers, ", "), strings.Join(legs, "; "))
	}

	// Plans, each checked against its place's hours that day.
	fmt.Println("\nPLANS")
	order := 0
	for _, it := range spec.Items {
		if existingTitles[strings.ToLower(it.Title)] {
			fmt.Printf("  =  %s already on the trip, skipped\n", it.Title)
			continue
		}
		if !slices.Contains(planKinds, it.Kind) {
			fmt.Printf("  !! %s: unknown kind %q\n", it.Title, it.Kind)
			problems++
			continue
		}
		patch := map[string]any{
			"kind": it.Kind, "title": it.Title, "durationMin": it.Dur, "orderKey": fmt.Sprintf("%s%03d", strconv.FormatInt(time.Now().Unix(), 36), order),
			"locked": false, "status": "idea", "votes": []string{by}, "createdBy": by, "city": cmp.Or(it.City, city),
			"day": nil, "startMin": nil,
		}
		order++
		if it.Notes != "" {
			patch["notes"] = it.Notes
		}
		if it.Link != "" {
			patch["link"] = it.Link
		}
		if it.Booking != "" {
			bid := bookingID[it.Booking]
			if bid == "" {
				fmt.Printf("  !! %s: booking %q isn't in this batch\n", it.Title, it.Booking)
				problems++
				continue
			}
			patch["bookingId"], patch["locked"] = bid, true
			if it.Role != "" {
				patch["role"] = it.Role
			}
		}
		when := "Unplanned"
		check := ""
		if it.Day != "" && it.Start != "" {
			if !reDate.MatchString(it.Day) || !reHHMM.MatchString(it.Start) {
				fmt.Printf("  !! %s: bad day or time\n", it.Title)
				problems++
				continue
			}
			m := parseHHMM(it.Start)
			patch["day"], patch["startMin"], patch["status"] = it.Day, m, "planned"
			if it.Booking != "" {
				patch["status"] = "booked"
			}
			when = fmt.Sprintf("%s %s-%s", it.Day[5:], it.Start, hhmmOf(m+it.Dur))
			if d := placeData[it.Place]; d != nil {
				check = openCheck(d["hours"], it.Day, m, it.Dur)
				if strings.HasPrefix(check, "CLOSED") {
					problems++
				}
			}
		}
		if id := placeID[it.Place]; id != "" {
			patch["placeId"] = id
		} else if it.Place != "" {
			fmt.Printf("  !! %s: place %q wasn't found\n", it.Title, it.Place)
			problems++
		}
		ops = append(ops, Op{OpID: newID("o"), Kind: "item", Entity: newID("n"), Patch: patch})
		where := ""
		if d := placeData[it.Place]; d != nil {
			where = " @ " + str(d["name"])
		}
		fmt.Printf("  +  %-17s %-9s %s%s %s\n", when, it.Kind, it.Title, where, check)
	}

	// Deletes: plans and places, by id. A place still used by a plan that stays is refused.
	if len(spec.Delete) > 0 {
		fmt.Println("\nDELETE")
	}
	gone := map[string]bool{}
	for _, id := range spec.Delete {
		gone[id] = true
	}
	for _, id := range spec.Delete {
		e, ok := byID[id]
		if !ok || (e.Kind != "item" && e.Kind != "place") {
			fmt.Printf("  !! %s: no plan or place with that id\n", id)
			problems++
			continue
		}
		if e.Kind == "place" {
			used := ""
			for _, o := range ents {
				if o.Kind == "item" && !gone[o.ID] && str(o.Data["placeId"]) == id {
					used = str(o.Data["title"])
				}
			}
			if used != "" {
				fmt.Printf("  !! place %s is still used by %q\n", str(e.Data["name"]), used)
				problems++
				continue
			}
		}
		ops = append(ops, Op{OpID: newID("o"), Kind: e.Kind, Entity: id, Delete: true})
		fmt.Printf("  -  %-6s %s\n", e.Kind, cmp.Or(str(e.Data["title"]), str(e.Data["name"])))
	}

	fmt.Printf("\n%d changes, %d problems.\n", len(ops), problems)
	if !commit {
		fmt.Println("Dry run: nothing written. Add --commit to apply.")
		return 0
	}
	if problems > 0 {
		fmt.Fprintln(os.Stderr, "error: fix the problems first")
		return 1
	}
	admin := actor{System: true, MemberID: "admin"}
	for _, op := range ops {
		if _, err := app.apply(trip.ID, admin, "", op); err != nil {
			fmt.Fprintf(os.Stderr, "error: %s %s: %v\n", op.Kind, op.Entity, err)
			return 1
		}
	}
	fmt.Printf("Applied %d changes.\n", len(ops))
	return 0
}

// lookupPlace finds a place on Google (autocomplete near a point, then details) and returns it
// as the app stores places: name, address, coordinates, city, area, hours, zone, Google id.
func (app *App) lookupPlace(q string, lat, lng float64) (map[string]any, error) {
	if app.cfg.MapsKey == "" {
		return nil, fmt.Errorf("no Google Maps key")
	}
	body := map[string]any{
		"input": q, "languageCode": "en",
		"locationBias": map[string]any{"circle": map[string]any{"center": map[string]any{"latitude": lat, "longitude": lng}, "radius": 50000.0}},
	}
	var out struct {
		Suggestions []struct {
			PlacePrediction *struct {
				PlaceID string `json:"placeId"`
			} `json:"placePrediction"`
		} `json:"suggestions"`
	}
	if err := app.travel.google("https://places.googleapis.com/v1/places:autocomplete", "suggestions.placePrediction.placeId", body, &out); err != nil {
		return nil, err
	}
	var id string
	for _, s := range out.Suggestions {
		if s.PlacePrediction != nil && s.PlacePrediction.PlaceID != "" {
			id = s.PlacePrediction.PlaceID
			break
		}
	}
	if id == "" {
		return nil, fmt.Errorf("no match")
	}
	var d googlePlace
	u := "https://places.googleapis.com/v1/places/" + url.PathEscape(id) + "?languageCode=en"
	if err := app.travel.googleGet(u, "id,displayName,formattedAddress,location,types,primaryType,websiteUri,googleMapsUri,regularOpeningHours.periods,addressComponents,timeZone", &d); err != nil {
		return nil, err
	}
	return d.normalize(), nil
}

func parseHHMM(s string) int {
	h, _ := strconv.Atoi(s[:2])
	m, _ := strconv.Atoi(s[3:5])
	return h*60 + m
}

func hhmmOf(m int) string { return fmt.Sprintf("%02d:%02d", (m/60)%24, m%60) }

// openCheck says whether a place is open for the whole of a plan, from its weekly hours
// (Sunday first, minutes after midnight; a close past 24:00 runs into the next day).
func openCheck(hours any, day string, start, dur int) string {
	raw, _ := json.Marshal(hours)
	var week [][][2]int
	if json.Unmarshal(raw, &week) != nil || len(week) != 7 {
		return "(no hours)"
	}
	t, err := time.Parse("2006-01-02", day)
	if err != nil {
		return ""
	}
	wd := int(t.Weekday())
	end := start + dur
	spans := append([][2]int{}, week[wd]...)
	// Yesterday's hours that run past midnight.
	for _, p := range week[(wd+6)%7] {
		if p[1] > 24*60 {
			spans = append(spans, [2]int{0, p[1] - 24*60})
		}
	}
	if len(spans) == 0 {
		return "CLOSED that day"
	}
	for _, p := range spans {
		if start >= p[0] && end <= p[1] {
			return "ok"
		}
	}
	var s []string
	for _, p := range spans {
		s = append(s, fmt.Sprintf("%s-%s", hhmmOf(p[0]), hhmmOf(p[1])))
	}
	return "CLOSED then (open " + strings.Join(s, ", ") + ")"
}
