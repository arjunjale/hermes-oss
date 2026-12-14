package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Public read-only links (D31). A trip admin turns one on; Hermes renders the
// calendar as one self-contained HTML page (the share build of the front end
// with the trip inlined) and publishes it on pages.example.com, whose /pub/ links
// are outside Cloudflare Access. trips.example.com itself never serves anyone
// who isn't signed in.
//
// What the page carries is an ALLOWLIST, applied on top of the usual viewer
// stripping: plans that are on the calendar (title, kind, time, place), their
// places (name and address), and bookings without codes, details, costs or
// travelers. No people, notes, costs, links, attachments, votes, ideas, travel
// legs or opening hours. The page has no network access (view's CSP), so what
// is in the file is all there is.
//
// The page is rebuilt after changes (shareWorker) and keeps its URL; turning
// the link off unpublishes and deletes the page.

type shareRow struct {
	TripID    string `json:"-"`
	Page      string `json:"page"`
	URL       string `json:"url"`
	ExpiresAt string `json:"expiresAt"`
	Seq       int64  `json:"-"`
	CreatedBy string `json:"-"`
	CreatedAt string `json:"createdAt"`
}

func (s *Store) Share(tripID string) (*shareRow, error) {
	r := shareRow{TripID: tripID}
	err := s.db.QueryRow(`SELECT page, url, expires_at, seq, created_by, created_at FROM shares WHERE trip_id = ?`, tripID).
		Scan(&r.Page, &r.URL, &r.ExpiresAt, &r.Seq, &r.CreatedBy, &r.CreatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return &r, err
}

func (s *Store) Shares() ([]shareRow, error) {
	rows, err := s.db.Query(`SELECT trip_id, page, url, expires_at, seq, created_by, created_at FROM shares`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []shareRow
	for rows.Next() {
		var r shareRow
		if err := rows.Scan(&r.TripID, &r.Page, &r.URL, &r.ExpiresAt, &r.Seq, &r.CreatedBy, &r.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func (s *Store) PutShare(r shareRow) error {
	_, err := s.db.Exec(`INSERT INTO shares (trip_id, page, url, expires_at, seq, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(trip_id) DO UPDATE SET page = excluded.page, url = excluded.url, expires_at = excluded.expires_at, seq = excluded.seq`,
		r.TripID, r.Page, r.URL, r.ExpiresAt, r.Seq, r.CreatedBy, r.CreatedAt)
	return err
}

func (s *Store) DeleteShare(tripID string) error {
	_, err := s.db.Exec(`DELETE FROM shares WHERE trip_id = ?`, tripID)
	return err
}

// ---------- what the public page may contain ----------

var (
	shareTripKeys    = []string{"id", "name", "startDate", "endDate", "tz", "dayZones"}
	shareSettingKeys = []string{"weekStart", "dayStart", "dayEnd", "defaultView"}
	shareItemKeys    = []string{"id", "kind", "title", "day", "startMin", "durationMin", "orderKey", "placeId", "bookingId", "locked", "status", "city", "role"}
	sharePlaceKeys   = []string{"id", "name", "lat", "lng", "city", "area", "address", "tz"}
	shareBookingKeys = []string{"id", "type", "title", "startDate", "startTime", "startTz", "endDate", "endTime", "endTz", "city", "placeId"}
	shareSegmentKeys = []string{"from", "to", "depDate", "depTime", "fromTz", "arrDate", "arrTime", "toTz"}
)

func pick(m map[string]any, keys []string) map[string]any {
	out := make(map[string]any, len(keys))
	for _, k := range keys {
		if v, ok := m[k]; ok && v != nil {
			out[k] = v
		}
	}
	return out
}

// shareState is the trip as the public page sees it (the TripState shape the front end uses).
func (app *App) shareState(tripID string) (map[string]any, error) {
	ents, err := app.store.Entities(tripID)
	if err != nil {
		return nil, err
	}
	rules := app.viewRules(tripID)
	rules.ViewersSeeCosts = false
	var trip map[string]any
	items, places, bookings := map[string]any{}, map[string]any{}, map[string]any{}
	allPlaces := map[string]map[string]any{}
	usedPlaces := map[string]bool{}
	for _, e := range ents {
		// The usual stripping for a viewer who is on no booking, then the allowlist.
		d := viewFor("", "viewer", e.Kind, e.Data, rules)
		switch e.Kind {
		case "trip":
			trip = pick(d, shareTripKeys)
			if s, ok := d["settings"].(map[string]any); ok {
				trip["settings"] = pick(s, shareSettingKeys)
			}
		case "item":
			if str(d["day"]) == "" || d["startMin"] == nil {
				continue // ideas and unplanned plans live in the side panel, which the page doesn't have
			}
			it := pick(d, shareItemKeys)
			it["votes"] = []any{}
			it["createdBy"] = ""
			items[e.ID] = it
			usedPlaces[str(d["placeId"])] = true
		case "booking":
			b := pick(d, shareBookingKeys)
			b["provider"], b["confirmation"], b["travelers"] = "", "", []any{}
			if segs, ok := d["segments"].([]any); ok {
				var out []any
				for _, s := range segs {
					if m, ok := s.(map[string]any); ok {
						seg := pick(m, shareSegmentKeys)
						seg["number"] = ""
						out = append(out, seg)
					}
				}
				b["segments"] = out
			}
			bookings[e.ID] = b
			usedPlaces[str(d["placeId"])] = true
		case "place":
			allPlaces[e.ID] = pick(d, sharePlaceKeys)
		}
	}
	if trip == nil {
		return nil, errNotFound
	}
	for id := range usedPlaces {
		if p, ok := allPlaces[id]; ok {
			places[id] = p
		}
	}
	return map[string]any{
		"trip": trip, "members": []any{}, "places": places, "items": items,
		"bookings": bookings, "legs": map[string]any{}, "facts": map[string]any{},
	}, nil
}

// shareTemplate is the share build of the front end (design: pnpm build:share), copied to
// web/share at image build time. Tests set it directly.
var shareTemplate = func() ([]byte, error) { return fs.ReadFile(webFS, "web/share/share.html") }

const shareMarker = "__HERMES_SHARE__"

// renderShare puts the trip into the page. The JSON goes in a <script type="application/json">
// block; json.Marshal escapes <, > and & so it can't close the tag.
func (app *App) renderShare(tripID string) (title string, page []byte, err error) {
	st, err := app.shareState(tripID)
	if err != nil {
		return "", nil, err
	}
	tmpl, err := shareTemplate()
	if err != nil {
		return "", nil, fmt.Errorf("the public page isn't built into this server: %w", err)
	}
	data, err := json.Marshal(map[string]any{"state": st, "generatedAt": time.Now().UTC().Format(time.RFC3339)})
	if err != nil {
		return "", nil, err
	}
	if bytes.Count(tmpl, []byte(shareMarker)) != 1 {
		return "", nil, errors.New("the public page template has no data slot")
	}
	title = str(st["trip"].(map[string]any)["name"])
	out := bytes.Replace(tmpl, []byte(shareMarker), data, 1)
	out = bytes.Replace(out, []byte("<title>Hermes</title>"), []byte("<title>"+html.EscapeString(title)+"</title>"), 1)
	return title, out, nil
}

// shareDays: the link lasts until a month after the trip (at least 21 days, at most a year).
func shareDays(endDate string, now time.Time) int {
	end, err := time.Parse("2006-01-02", endDate)
	if err != nil {
		return 21
	}
	days := int(end.AddDate(0, 0, 31).Sub(now).Hours() / 24)
	return max(21, min(365, days))
}

// ---------- pages.example.com ----------

// viewCall talks to view's LAN admin listener with Hermes's client token, which may only
// touch pages named hermes-* (view: clients.go).
func (app *App) viewCall(ctx context.Context, method, path string, q url.Values, body io.Reader, out any) error {
	if app.cfg.ViewURL == "" || app.cfg.ViewToken == "" {
		return errors.New("public links are off: HERMES_VIEW_URL and the view token aren't set")
	}
	u := strings.TrimRight(app.cfg.ViewURL, "/") + path
	if len(q) > 0 {
		u += "?" + q.Encode()
	}
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, method, u, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+app.cfg.ViewToken)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return fmt.Errorf("pages.example.com: %w", err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode/100 != 2 {
		var e struct{ Error string }
		json.Unmarshal(b, &e)
		return fmt.Errorf("pages.example.com: %d %s", resp.StatusCode, e.Error)
	}
	if out != nil {
		return json.Unmarshal(b, out)
	}
	return nil
}

func (app *App) viewSave(ctx context.Context, page, title string, html []byte) error {
	q := url.Values{"slug": {page}, "title": {title}, "tags": {"hermes"}, "source": {"hermes"}}
	return app.viewCall(ctx, "POST", "/api/pages", q, bytes.NewReader(html), nil)
}

// publishShare builds the page and (re)publishes it. A new link gets a fresh /pub/ URL;
// an existing one keeps its URL (view's save keeps the share).
func (app *App) publishShare(ctx context.Context, tripID, by string) (*shareRow, error) {
	t, err := app.store.TripByID(tripID)
	if err != nil {
		return nil, err
	}
	cur, err := app.store.Share(tripID)
	if err != nil {
		return nil, err
	}
	title, page, err := app.renderShare(tripID)
	if err != nil {
		return nil, err
	}
	row := shareRow{TripID: tripID, Page: "hermes-" + t.Slug, Seq: t.Seq, CreatedBy: by, CreatedAt: time.Now().UTC().Format(time.RFC3339)}
	if cur != nil {
		row.Page, row.URL, row.ExpiresAt, row.CreatedBy, row.CreatedAt = cur.Page, cur.URL, cur.ExpiresAt, cur.CreatedBy, cur.CreatedAt
	}
	if err := app.viewSave(ctx, row.Page, title, page); err != nil {
		return nil, err
	}
	if cur == nil {
		trip, _ := app.store.Entity(tripID, "trip", tripID)
		var pub struct {
			PubURL    string `json:"pubUrl"`
			ExpiresAt string `json:"expiresAt"`
		}
		body, _ := json.Marshal(map[string]any{"days": shareDays(str(trip["endDate"]), time.Now())})
		if err := app.viewCall(ctx, "POST", "/api/pages/"+url.PathEscape(row.Page)+"/publish", nil, bytes.NewReader(body), &pub); err != nil {
			return nil, err
		}
		if pub.PubURL == "" {
			return nil, errors.New("pages.example.com gave no link")
		}
		row.URL, row.ExpiresAt = pub.PubURL, pub.ExpiresAt
	}
	if err := app.store.PutShare(row); err != nil {
		return nil, err
	}
	return &row, nil
}

func (app *App) unshare(ctx context.Context, tripID string) error {
	cur, err := app.store.Share(tripID)
	if err != nil || cur == nil {
		return err
	}
	// Deleting the page also ends the link. A page that's already gone is fine.
	if err := app.viewCall(ctx, "DELETE", "/api/pages/"+url.PathEscape(cur.Page), nil, nil, nil); err != nil && !strings.Contains(err.Error(), ": 404") {
		return err
	}
	return app.store.DeleteShare(tripID)
}

// ---------- API: GET / POST / DELETE /api/t/{slug}/share (trip admins) ----------

func (app *App) handleShare(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.ManageTrip {
		writeErr(w, 403, "Only trip admins can make a public link.")
		return
	}
	switch r.Method {
	case "GET":
		cur, err := app.store.Share(c.Trip.ID)
		if err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"share": cur, "available": app.cfg.ViewURL != "" && app.cfg.ViewToken != ""})
	case "POST":
		row, err := app.publishShare(r.Context(), c.Trip.ID, c.Email)
		if err != nil {
			app.log.Warn("share", "trip", c.Trip.ID, "err", err.Error())
			writeErr(w, 502, err.Error())
			return
		}
		app.log.Info("share_on", "trip", c.Trip.ID, "by", c.Email, "page", row.Page)
		writeJSON(w, 200, map[string]any{"share": row})
	case "DELETE":
		if err := app.unshare(r.Context(), c.Trip.ID); err != nil {
			writeErr(w, 502, err.Error())
			return
		}
		app.log.Info("share_off", "trip", c.Trip.ID, "by", c.Email)
		writeJSON(w, 200, map[string]any{"share": nil})
	}
}

// ---------- keeping pages current ----------

// shareWorker rebuilds each public page after its trip changes (at most once a minute per
// trip, so a burst of edits is one rebuild), and keeps the link alive until a month after
// the trip if the trip's dates move later.
func (app *App) shareWorker(ctx context.Context) {
	tick := time.NewTicker(time.Minute)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			app.refreshShares(ctx)
		}
	}
}

func (app *App) refreshShares(ctx context.Context) {
	rows, err := app.store.Shares()
	if err != nil {
		app.log.Warn("share_refresh", "err", err.Error())
		return
	}
	for _, row := range rows {
		t, err := app.store.TripByID(row.TripID)
		if err != nil {
			continue
		}
		if t.Seq > row.Seq {
			if _, err := app.publishShare(ctx, row.TripID, row.CreatedBy); err != nil {
				app.log.Warn("share_refresh", "trip", row.TripID, "err", err.Error())
				continue
			}
		}
		trip, _ := app.store.Entity(row.TripID, "trip", row.TripID)
		exp, err := time.Parse(time.RFC3339, row.ExpiresAt)
		want := time.Now().AddDate(0, 0, shareDays(str(trip["endDate"]), time.Now()))
		if err == nil && want.Sub(exp) > 48*time.Hour {
			var out struct {
				ExpiresAt string `json:"expiresAt"`
			}
			body, _ := json.Marshal(map[string]any{"days": int(want.Sub(exp).Hours()/24) + 1})
			if err := app.viewCall(ctx, "POST", "/api/pages/"+url.PathEscape(row.Page)+"/extend", nil, bytes.NewReader(body), &out); err == nil && out.ExpiresAt != "" {
				row.ExpiresAt = out.ExpiresAt
				cur, _ := app.store.Share(row.TripID)
				if cur != nil {
					cur.ExpiresAt = out.ExpiresAt
					app.store.PutShare(*cur)
				}
			}
		}
	}
}
