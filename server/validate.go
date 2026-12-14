package main

import (
	"encoding/json"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"time"
)

// Fields a client may set, per entity kind. Anything else in a patch is rejected.
var allowedFields = map[string][]string{
	"trip":    {"name", "startDate", "endDate", "tz", "settings", "dayZones"},
	"member":  {"name", "color"},
	"place":   {"name", "lat", "lng", "city", "area", "address", "gid", "hours", "tz"},
	"item":    {"kind", "title", "notes", "day", "startMin", "durationMin", "orderKey", "placeId", "bookingId", "locked", "status", "city", "votes", "createdBy", "link", "costCents", "currency", "attachments", "padBefore", "padAfter", "role"},
	"booking": {"type", "title", "provider", "confirmation", "startDate", "startTime", "startTz", "endDate", "endTime", "endTz", "city", "placeId", "costCents", "currency", "cancelBy", "travelers", "details", "segments"},
	"leg":     {"mode", "minutes", "source", "note", "simulated", "inputsHash"},
	// One person's public rows on one plan (gate, meeting point, their seat): id "<item>~<member>".
	"fact": {"item", "member", "rows"},
}

// Booking fields only the people on the booking may see or change (D12).
var privateBookingFields = []string{"confirmation", "details", "segments"}

var (
	reID   = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)
	reLeg  = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}>[A-Za-z0-9_-]{1,64}$`)
	reFact = regexp.MustCompile(`^([A-Za-z0-9_-]{1,64})~([A-Za-z0-9_-]{1,64})$`)
	reDate = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}$`)
)

const maxPatchBytes = 64 << 10

type actor struct {
	MemberID string
	Role     string
	System   bool // server-side workers (Google, AI)
	Caps     Caps // what this person may do on this trip right now (settings.go)
}

// checkOp validates a client op against the stored entity. It runs inside the
// write transaction, so `before` is current.
func checkOp(a actor, op Op, before, after map[string]any) error {
	fields, ok := allowedFields[op.Kind]
	if !ok {
		return fmt.Errorf("unknown kind %q", op.Kind)
	}
	if op.Kind == "leg" {
		if !reLeg.MatchString(op.Entity) {
			return fmt.Errorf("bad leg id")
		}
	} else if op.Kind == "fact" {
		if !reFact.MatchString(op.Entity) {
			return fmt.Errorf("bad id")
		}
	} else if !reID.MatchString(op.Entity) {
		return fmt.Errorf("bad id")
	}
	if a.System {
		return nil
	}
	if !a.Caps.Edit {
		// Read-only people may still vote when the trip allows it; nothing else.
		voteOnly := a.Caps.Vote && op.Kind == "item" && !op.Delete && before != nil && len(op.Patch) == 1
		_, isVote := op.Patch["votes"]
		// Your own name and colour are yours to change, unless all editing is paused.
		ownMember := op.Kind == "member" && op.Entity == a.MemberID && before != nil && !op.Delete && a.Caps.ReadOnlyReason != "paused"
		if !(voteOnly && isVote) && !ownMember {
			return fmt.Errorf("%s", readOnlyMsg(a.Caps))
		}
	}
	if raw, _ := json.Marshal(op.Patch); len(raw) > maxPatchBytes {
		return fmt.Errorf("change too large")
	}
	for k := range op.Patch {
		if k == "id" {
			continue
		}
		if !slices.Contains(fields, k) {
			return fmt.Errorf("field %q not allowed on %s", k, op.Kind)
		}
	}

	switch op.Kind {
	case "trip":
		if op.Delete || before == nil {
			return fmt.Errorf("trips are created and removed by the admin")
		}
		if !a.Caps.ManageTrip {
			return fmt.Errorf("only trip admins can change the trip's name, dates and settings")
		}
		if v, ok := op.Patch["settings"]; ok && v != nil {
			if err := checkTripSettings(v); err != nil {
				return err
			}
		}
		if v, ok := op.Patch["dayZones"]; ok && v != nil {
			if err := checkDayZones(v); err != nil {
				return err
			}
		}
		if after != nil {
			s, _ := after["startDate"].(string)
			e, _ := after["endDate"].(string)
			if !reDate.MatchString(s) || !reDate.MatchString(e) || s > e {
				return fmt.Errorf("trip dates must be YYYY-MM-DD with start <= end")
			}
			if tz, ok := after["tz"].(string); !ok || tz == "" {
				return fmt.Errorf("a trip needs a time zone")
			} else if _, err := time.LoadLocation(tz); err != nil || tz == "Local" {
				return fmt.Errorf("unknown time zone %q", tz)
			}
		}
	case "place":
		if v, ok := op.Patch["tz"]; ok && v != nil {
			if s, isStr := v.(string); !isStr || !validZone(s) {
				return fmt.Errorf("unknown time zone")
			}
		}
	case "member":
		// People edit only their own name and colour; joining and leaving is the admin's job.
		if op.Delete || before == nil || op.Entity != a.MemberID {
			return fmt.Errorf("you can only change your own name and colour")
		}
	case "booking":
		// Whoever creates a booking may fill it in; after that only its travelers may
		// change the private fields or the traveler list (else anyone could add themselves).
		mine := before == nil
		if before != nil {
			travelers := stringList(before["travelers"])
			mine = len(travelers) == 0 || slices.Contains(travelers, a.MemberID)
		}
		if !a.Caps.EditBookings {
			return fmt.Errorf("only trip admins can change bookings on this trip")
		}
		touchesPrivate := op.Delete
		for _, f := range append(slices.Clone(privateBookingFields), "travelers") {
			if _, ok := op.Patch[f]; ok {
				touchesPrivate = true
			}
		}
		if touchesPrivate && !mine {
			return fmt.Errorf("only the people on this booking can change it")
		}
		if v, ok := op.Patch["details"]; ok && v != nil {
			if err := checkDetails(v); err != nil {
				return err
			}
		}
		if v, ok := op.Patch["segments"]; ok && v != nil {
			if err := checkSegments(v); err != nil {
				return err
			}
		}
	case "item":
		if v, ok := op.Patch["role"]; ok && v != nil && v != "departs" && v != "lands" && v != "ride" {
			return fmt.Errorf("a plan's role is departs, lands or ride")
		}
		if op.Delete && before != nil && !a.Caps.DeleteOthers {
			if cb, _ := before["createdBy"].(string); cb != a.MemberID {
				return fmt.Errorf("only trip admins can delete other people's plans on this trip")
			}
		}
		if after != nil {
			if before == nil {
				after["createdBy"] = a.MemberID
			} else if cb, ok := before["createdBy"]; ok {
				after["createdBy"] = cb
			}
			if before != nil {
				if err := checkVotes(a.MemberID, stringList(before["votes"]), stringList(after["votes"])); err != nil {
					return err
				}
			}
			if d, ok := after["day"].(string); ok && !reDate.MatchString(d) {
				return fmt.Errorf("bad day")
			}
			if n, ok := after["durationMin"].(float64); ok && (n < 5 || n > 24*60) {
				return fmt.Errorf("bad duration")
			}
		}
	case "fact":
		// Everyone sees everyone's public rows; each person writes only their own.
		m := reFact.FindStringSubmatch(op.Entity)
		if m[2] != a.MemberID {
			return fmt.Errorf("you can only change your own rows")
		}
		if after != nil {
			if str(after["item"]) != m[1] || str(after["member"]) != m[2] {
				return fmt.Errorf("rows must name their plan and person")
			}
			if err := checkDetails(after["rows"]); err != nil {
				return err
			}
		}
	case "leg":
		// Clients may only set legs by hand; Google and AI legs come from the server.
		if after != nil {
			if src, _ := after["source"].(string); src != "manual" {
				return fmt.Errorf("legs from the app must be source=manual")
			}
			if n, ok := after["minutes"].(float64); !ok || n < 0 || n > 24*60 {
				return fmt.Errorf("bad minutes")
			}
			delete(after, "simulated")
		}
	}
	return nil
}

// checkVotes allows only adding or removing the caller's own vote.
func checkVotes(me string, before, after []string) error {
	for _, v := range after {
		if v != me && !slices.Contains(before, v) {
			return fmt.Errorf("you can only add your own vote")
		}
	}
	for _, v := range before {
		if v != me && !slices.Contains(after, v) {
			return fmt.Errorf("you can only remove your own vote")
		}
	}
	return nil
}

func stringList(v any) []string {
	arr, _ := v.([]any)
	out := make([]string, 0, len(arr))
	for _, x := range arr {
		if s, ok := x.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

// viewFor returns the entity as a given member may see it: private booking fields
// are removed unless they are on the booking, and attachments are removed for roles
// that may not see them. The stored document is never modified.
// viewRules are the trip settings that change what people see.
type viewRules struct{ ViewersSeeCosts bool }

func (app *App) viewRules(tripID string) viewRules {
	return viewRules{ViewersSeeCosts: tripBool(app.tripSettingsOf(tripID), "viewersSeeCosts")}
}

func viewFor(memberID, role, kind string, data map[string]any, rules viewRules) map[string]any {
	if data != nil && (kind == "item" || kind == "booking") && !canEdit(role) && !rules.ViewersSeeCosts {
		data = without(data, "costCents", "currency")
	}
	if kind == "item" && data != nil && !canSeeAttachments(role) {
		return without(data, "attachments")
	}
	if kind != "booking" || data == nil {
		return data
	}
	travelers := stringList(data["travelers"])
	if len(travelers) == 0 || slices.Contains(travelers, memberID) {
		return data
	}
	out := make(map[string]any, len(data))
	for k, v := range data {
		if !slices.Contains(privateBookingFields, k) {
			out[k] = v
		}
	}
	out["private"] = true
	return out
}

// without returns a copy of m minus the given keys (m itself is never modified).
func without(m map[string]any, keys ...string) map[string]any {
	hit := false
	for _, k := range keys {
		if _, ok := m[k]; ok {
			hit = true
		}
	}
	if !hit {
		return m
	}
	out := make(map[string]any, len(m))
	for k, v := range m {
		if !slices.Contains(keys, k) {
			out[k] = v
		}
	}
	return out
}

// checkDetails: a booking's private details are a small map of short labels to short values
// (itinerary code, PIN, seat). Only the people on the booking ever see them.
func checkDetails(v any) error {
	m, ok := v.(map[string]any)
	if !ok {
		return fmt.Errorf("details must be label: value pairs")
	}
	if len(m) > 30 {
		return fmt.Errorf("at most 30 rows")
	}
	for k, x := range m {
		s, ok := x.(string)
		if !ok || strings.TrimSpace(k) == "" || len([]rune(k)) > 60 || len([]rune(s)) > 500 {
			return fmt.Errorf("each row needs a label (up to 60 characters) and a text value (up to 500)")
		}
	}
	return nil
}

// checkSegments: the legs of a flight or train with connections, in order. Each has a number,
// where it leaves from and arrives at, and local dates, times and IANA zones at each end.
func checkSegments(v any) error {
	list, ok := v.([]any)
	if !ok || len(list) > 16 {
		return fmt.Errorf("segments must be a list of up to 16 legs")
	}
	text := map[string]int{"number": 40, "from": 120, "to": 120, "fromPlaceId": 64, "toPlaceId": 64}
	for _, x := range list {
		m, ok := x.(map[string]any)
		if !ok {
			return fmt.Errorf("each leg must be an object")
		}
		for k, val := range m {
			s, isStr := val.(string)
			switch {
			case text[k] > 0:
				if !isStr || len([]rune(s)) > text[k] {
					return fmt.Errorf("leg %s is too long", k)
				}
			case k == "depDate" || k == "arrDate":
				if !isStr || (s != "" && !reDate.MatchString(s)) {
					return fmt.Errorf("leg dates are YYYY-MM-DD")
				}
			case k == "depTime" || k == "arrTime":
				if !isStr || (s != "" && !reHHMM.MatchString(s)) {
					return fmt.Errorf("leg times are HH:MM")
				}
			case k == "fromTz" || k == "toTz":
				if !isStr {
					return fmt.Errorf("leg time zones are names")
				}
				if _, err := time.LoadLocation(s); s != "" && (err != nil || s == "Local") {
					return fmt.Errorf("unknown time zone %q", s)
				}
			default:
				return fmt.Errorf("leg field %q not allowed", k)
			}
		}
	}
	return nil
}

func validZone(s string) bool {
	if s == "" || s == "Local" || len(s) > 64 {
		return false
	}
	_, err := time.LoadLocation(s)
	return err == nil
}

// checkDayZones: a day's time zone set by hand (where you are that day), by date.
func checkDayZones(v any) error {
	m, ok := v.(map[string]any)
	if !ok || len(m) > 400 {
		return fmt.Errorf("day zones must be date: zone pairs")
	}
	for d, z := range m {
		s, isStr := z.(string)
		if !reDate.MatchString(d) || !isStr || !validZone(s) {
			return fmt.Errorf("day zones must be YYYY-MM-DD: a known time zone")
		}
	}
	return nil
}
