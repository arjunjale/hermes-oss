package main

import (
	"bufio"
	"bytes"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"io"
	"log/slog"
	"math/big"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

const (
	testAUD    = "aud-travel"
	testAdmAUD = "aud-admin"
	origin     = "https://travel.example"
)

type harness struct {
	t    *testing.T
	app  *App
	srv  *httptest.Server
	adm  *httptest.Server
	key  *rsa.PrivateKey
	slug string
}

func newHarness(t *testing.T) *harness {
	t.Helper()
	key, _ := rsa.GenerateKey(rand.Reader, 2048)
	certs := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"keys": []map[string]any{{
			"kid": "k1", "kty": "RSA", "alg": "RS256",
			"n": base64.RawURLEncoding.EncodeToString(key.N.Bytes()),
			"e": base64.RawURLEncoding.EncodeToString(big.NewInt(int64(key.E)).Bytes()),
		}}})
	}))
	t.Cleanup(certs.Close)
	dir := t.TempDir()
	cfg := Config{Env: "test", DataDir: dir + "/live", LakeDir: dir + "/lake", PublicAUD: testAUD, AdminAUD: testAdmAUD,
		PublicURL: origin, AdminURL: "https://admin.example", OwnerEmails: []string{"owner@example.com"}}
	app, err := newApp(cfg, slog.New(slog.NewTextHandler(io.Discard, nil)))
	if err != nil {
		t.Fatal(err)
	}
	app.access.issuer = "https://test.cloudflareaccess.com"
	app.access.certURL = certs.URL
	h := &harness{t: t, app: app, key: key}
	h.srv = httptest.NewServer(app.publicRoutes())
	h.adm = httptest.NewServer(app.adminRoutes())
	t.Cleanup(func() { h.srv.Close(); h.adm.Close(); app.store.Close() })

	var in importedTrip
	if err := json.Unmarshal(demoTrip, &in); err != nil {
		t.Fatal(err)
	}
	trip, err := app.importTrip(in)
	if err != nil {
		t.Fatal(err)
	}
	h.slug = trip.Slug
	for _, inv := range []inviteReq{
		{Email: "arjun@example.com", MemberID: "m1", Role: "admin"},
		{Email: "maya@example.com", MemberID: "m2", Role: "member"},
		{Email: "leo@example.com", MemberID: "m3", Role: "member"},
		{Email: "priya@example.com", MemberID: "m4", Role: "viewer_attachments"},
		{Email: "mom@example.com", Name: "Mom", Role: "viewer"},
	} {
		if _, err := app.invite(trip.ID, roleOwner, inv); err != nil {
			t.Fatal(err)
		}
	}
	return h
}

func (h *harness) token(email, aud string) string {
	enc := func(v any) string { b, _ := json.Marshal(v); return base64.RawURLEncoding.EncodeToString(b) }
	head := enc(map[string]any{"alg": "RS256", "kid": "k1"})
	body := enc(map[string]any{"aud": []string{aud}, "email": email, "exp": time.Now().Add(time.Hour).Unix(), "iss": "https://test.cloudflareaccess.com"})
	sum := sha256.Sum256([]byte(head + "." + body))
	sig, _ := rsa.SignPKCS1v15(rand.Reader, h.key, crypto.SHA256, sum[:])
	return head + "." + body + "." + base64.RawURLEncoding.EncodeToString(sig)
}

func (h *harness) do(method, path, email string, body any) (int, map[string]any) {
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	req, _ := http.NewRequest(method, h.srv.URL+path, rd)
	if email != "" {
		req.Header.Set("Cf-Access-Jwt-Assertion", h.token(email, testAUD))
	}
	req.Header.Set("Origin", origin)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	json.NewDecoder(resp.Body).Decode(&out)
	return resp.StatusCode, out
}

func (h *harness) state(email string) map[string]any {
	code, st := h.do("GET", "/api/t/"+h.slug+"/state", email, nil)
	if code != 200 {
		h.t.Fatalf("state for %s: %d %v", email, code, st)
	}
	return st
}

func (h *harness) itemID(title string) string {
	ents, _ := h.app.store.Entities(h.app.mustTrip(h.slug).ID)
	for _, e := range ents {
		if e.Kind == "item" && e.Data["title"] == title {
			return e.ID
		}
	}
	h.t.Fatalf("no item %q", title)
	return ""
}

func (app *App) mustTrip(slug string) *Trip {
	t, _ := app.store.TripBySlug(slug)
	return t
}

func ops(list ...Op) map[string]any { return map[string]any{"client": "c1", "ops": list} }

func firstResult(out map[string]any) map[string]any {
	rs, _ := out["results"].([]any)
	if len(rs) == 0 {
		return nil
	}
	return rs[0].(map[string]any)
}

func TestAuthAndTripAccess(t *testing.T) {
	h := newHarness(t)
	if code, _ := h.do("GET", "/api/me", "", nil); code != 403 {
		t.Fatalf("no token: want 403, got %d", code)
	}
	// A token for the admin app must not work on the trip app.
	req, _ := http.NewRequest("GET", h.srv.URL+"/api/me", nil)
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("maya@example.com", testAdmAUD))
	if resp, _ := http.DefaultClient.Do(req); resp.StatusCode != 403 {
		t.Fatalf("wrong aud: want 403, got %d", resp.StatusCode)
	}
	if code, _ := h.do("GET", "/api/t/"+h.slug+"/state", "stranger@example.com", nil); code != 404 {
		t.Fatalf("stranger: want 404, got %d", code)
	}
	_, me := h.do("GET", "/api/me", "maya@example.com", nil)
	if trips := me["trips"].([]any); len(trips) != 1 {
		t.Fatalf("maya should see 1 trip, got %v", me)
	}
	// The owner sees the trip without being a member.
	st := h.state("owner@example.com")
	if st["me"].(map[string]any)["role"] != "owner" {
		t.Fatalf("owner role: %v", st["me"])
	}
}

func TestBookingCodesArePrivate(t *testing.T) {
	h := newHarness(t)
	ua := func(email string) map[string]any {
		return h.state(email)["bookings"].(map[string]any)["b-ua837"].(map[string]any)
	}
	if ua("leo@example.com")["confirmation"] != "LQ7RTE" {
		t.Fatal("Leo should see his own code")
	}
	if _, ok := ua("maya@example.com")["confirmation"]; ok {
		t.Fatal("Maya must not see Leo's code")
	}
	if _, ok := ua("owner@example.com")["confirmation"]; ok {
		t.Fatal("codes stay private even from the owner")
	}
	// Maya can't add herself to Leo's booking to read the code.
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "o1", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"travelers": []string{"m3", "m2"}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("non-traveler changed travelers")
	}
}

func TestRoles(t *testing.T) {
	h := newHarness(t)
	id := h.itemID("Kuromon brunch")
	move := ops(Op{OpID: "o1", Kind: "item", Entity: id, Patch: map[string]any{"startMin": 12 * 60}})
	// Viewers reach the per-change checks (they may rename themselves), which refuse the edit.
	if code, out := h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", move); code == 200 && firstResult(out)["error"] == nil {
		t.Fatalf("viewer edit went through: %d %v", code, out)
	}
	if _, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", move); firstResult(out)["error"] != nil {
		t.Fatalf("member edit failed: %v", out)
	}
	// Members can't manage people; trip admins can, but not above their own role.
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/people", "maya@example.com", inviteReq{Email: "x@example.com", Role: "viewer"}); code != 403 {
		t.Fatalf("member invite: want 403, got %d", code)
	}
	if code, out := h.do("POST", "/api/t/"+h.slug+"/people", "arjun@example.com", inviteReq{Email: "x@example.com", Name: "X", Role: "viewer_download"}); code != 200 {
		t.Fatalf("admin invite: %d %v", code, out)
	}
	if code, _ := h.do("PATCH", "/api/t/"+h.slug+"/people/m2", "arjun@example.com", map[string]string{"role": "owner"}); code != 400 {
		t.Fatalf("assigning owner must fail, got %d", code)
	}
	// Viewers don't receive attachment metadata.
	st := h.state("mom@example.com")
	for _, it := range st["items"].(map[string]any) {
		if _, ok := it.(map[string]any)["attachments"]; ok {
			t.Fatal("viewer received attachments")
		}
	}
	// Clients may only add or remove their own vote.
	ramen := h.itemID("Ramen Street")
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "v1", Kind: "item", Entity: ramen, Patch: map[string]any{"votes": []string{"m2"}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("removing other people's votes must fail")
	}
	// Legs from clients must be hand-set.
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "l1", Kind: "leg", Entity: ramen + ">" + id, Patch: map[string]any{"mode": "walk", "minutes": 5, "source": "google"}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("client-set google leg must fail")
	}
}

func TestCSRF(t *testing.T) {
	h := newHarness(t)
	b, _ := json.Marshal(ops())
	req, _ := http.NewRequest("POST", h.srv.URL+"/api/t/"+h.slug+"/ops", bytes.NewReader(b))
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("maya@example.com", testAUD))
	req.Header.Set("Origin", "https://evil.example")
	resp, _ := http.DefaultClient.Do(req)
	if resp.StatusCode != 403 {
		t.Fatalf("cross-site POST: want 403, got %d", resp.StatusCode)
	}
}

func TestLiveUpdatesAndReplay(t *testing.T) {
	h := newHarness(t)
	seq := int64(h.state("leo@example.com")["seq"].(float64))
	req, _ := http.NewRequest("GET", h.srv.URL+"/api/t/"+h.slug+"/events", nil)
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("leo@example.com", testAUD))
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	lines := make(chan string, 64)
	go func() {
		sc := bufio.NewScanner(resp.Body)
		for sc.Scan() {
			lines <- sc.Text()
		}
		close(lines)
	}()
	id := h.itemID("Kuromon brunch")
	h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "o9", Kind: "item", Entity: id, Patch: map[string]any{"title": "Brunch moved"}}))
	deadline := time.After(3 * time.Second)
	for got := false; !got; {
		select {
		case l := <-lines:
			if strings.Contains(l, "Brunch moved") {
				got = true
			}
		case <-deadline:
			t.Fatal("no put event within 3s")
		}
	}
	// Replay: a reconnect after `seq` gets the change.
	changed, ok, err := h.app.store.ChangedSince(h.app.mustTrip(h.slug).ID, seq, 100)
	if err != nil || !ok || len(changed) == 0 || changed[len(changed)-1].ID != id {
		t.Fatalf("replay: %v %v %v", changed, ok, err)
	}
	// Retried POST with the same op id is applied once.
	before := h.app.mustTrip(h.slug).Seq
	h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "o9", Kind: "item", Entity: id, Patch: map[string]any{"title": "Brunch moved"}}))
	if h.app.mustTrip(h.slug).Seq != before {
		t.Fatal("duplicate op applied twice")
	}
}

func TestAttachments(t *testing.T) {
	h := newHarness(t)
	img := image.NewRGBA(image.Rect(0, 0, 4, 3))
	img.Set(0, 0, color.Black)
	var pngBuf bytes.Buffer
	png.Encode(&pngBuf, img)

	var body bytes.Buffer
	mw := multipart.NewWriter(&body)
	fw, _ := mw.CreateFormFile("file", "receipt.png")
	fw.Write(pngBuf.Bytes())
	mw.Close()
	req, _ := http.NewRequest("POST", h.srv.URL+"/api/t/"+h.slug+"/files", &body)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	req.Header.Set("Cf-Access-Jwt-Assertion", h.token("maya@example.com", testAUD))
	req.Header.Set("Origin", origin)
	resp, _ := http.DefaultClient.Do(req)
	var att map[string]any
	json.NewDecoder(resp.Body).Decode(&att)
	if resp.StatusCode != 200 || att["mime"] != "image/png" || att["width"].(float64) != 4 {
		t.Fatalf("upload: %d %v", resp.StatusCode, att)
	}
	get := func(email, q string) int {
		req, _ := http.NewRequest("GET", h.srv.URL+"/api/t/"+h.slug+"/files/"+att["id"].(string)+q, nil)
		req.Header.Set("Cf-Access-Jwt-Assertion", h.token(email, testAUD))
		resp, _ := http.DefaultClient.Do(req)
		if resp.StatusCode == 200 && !strings.Contains(resp.Header.Get("Content-Security-Policy"), "sandbox") {
			t.Fatal("file served without sandbox CSP")
		}
		return resp.StatusCode
	}
	if c := get("priya@example.com", ""); c != 200 {
		t.Fatalf("viewer_attachments inline: %d", c)
	}
	if c := get("priya@example.com", "?download=1"); c != 403 {
		t.Fatalf("viewer_attachments download: want 403, got %d", c)
	}
	if c := get("mom@example.com", ""); c != 403 {
		t.Fatalf("viewer: want 403, got %d", c)
	}
	if c := get("maya@example.com", "?download=1"); c != 200 {
		t.Fatalf("member download: %d", c)
	}
}

func TestTripPairs(t *testing.T) {
	var in importedTrip
	json.Unmarshal(demoTrip, &in)
	var ents []Entity
	for _, m := range in.Members {
		ents = append(ents, Entity{Kind: "member", ID: str(m["id"]), Data: m})
	}
	for id, b := range in.Bookings {
		ents = append(ents, Entity{Kind: "booking", ID: id, Data: b})
	}
	for id, it := range in.Items {
		ents = append(ents, Entity{Kind: "item", ID: id, Data: it})
	}
	ps := tripPairs(ents)
	title := func(id string) string { return str(in.Items[id]["title"]) }
	found := false
	for _, p := range ps {
		// Two people's overlapping flights are not a pair; Leo's arrival → check-in is.
		if title(p.From.ID) == "UA 837 lands at Narita" && title(p.To.ID) == "Check in, Park Hotel" {
			found = true
		}
		if title(p.From.ID) == "NH 7 lands at Haneda" && title(p.To.ID) == "UA 837 lands at Narita" {
			t.Fatal("different people's flights paired")
		}
	}
	if !found {
		t.Fatal("missing Leo's arrival leg")
	}
}

func TestCreateTrip(t *testing.T) {
	h := newHarness(t)
	body := map[string]any{"name": "China", "startDate": "2027-05-21", "endDate": "2027-06-06", "tz": "Asia/Shanghai"}
	if code, _ := h.do("POST", "/api/trips", "maya@example.com", body); code != 403 {
		t.Fatalf("non-owner create: want 403, got %d", code)
	}
	code, out := h.do("POST", "/api/trips", "owner@example.com", body)
	if code != 200 {
		t.Fatalf("owner create: %d %v", code, out)
	}
	slug := out["slug"].(string)
	// The creator lands in the trip as its admin, and an empty trip's people list is [] not null.
	code, st := h.do("GET", "/api/t/"+slug+"/state", "owner@example.com", nil)
	if code != 200 || st["me"].(map[string]any)["memberId"] == "" {
		t.Fatalf("creator not on trip: %v", st["me"])
	}
	_, ppl := h.do("GET", "/api/t/"+slug+"/people", "owner@example.com", nil)
	if ps, ok := ppl["people"].([]any); !ok || len(ps) != 1 {
		t.Fatalf("people: %v", ppl)
	}
	// One trip per name per year, case and spacing ignored; another year is fine.
	if code, out := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": " china ", "startDate": "2027-09-01", "endDate": "2027-09-05"}); code != 400 {
		t.Fatalf("same name same year: want 400, got %d %v", code, out)
	}
	if code, _ := h.do("POST", "/api/trips", "owner@example.com", map[string]any{"name": "China", "startDate": "2028-05-01", "endDate": "2028-05-05"}); code != 200 {
		t.Fatalf("same name next year: want 200, got %d", code)
	}
	// Renaming another trip onto a taken name in the same year is refused.
	trip := h.app.mustTrip(h.slug)
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "r1", Kind: "trip", Entity: trip.ID, Patch: map[string]any{"name": "China"}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("rename onto a taken name in the same year must fail")
	}
}

func TestBookingPrivateDetails(t *testing.T) {
	h := newHarness(t)
	ua := func(email string) map[string]any {
		return h.state(email)["bookings"].(map[string]any)["b-ua837"].(map[string]any)
	}
	// Leo (on the booking) adds his own rows.
	det := map[string]any{"Itinerary code": "XK7Q2P", "Locker PIN": "4417", "Seat": "38C"}
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(Op{OpID: "d1", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"details": det}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("traveler adds details: %v", out)
	}
	if got := ua("leo@example.com")["details"].(map[string]any); got["Locker PIN"] != "4417" || len(got) != 3 {
		t.Fatalf("Leo sees his details: %v", got)
	}
	if _, ok := ua("maya@example.com")["details"]; ok {
		t.Fatal("Maya must not see Leo's private details")
	}
	if _, ok := ua("owner@example.com")["details"]; ok {
		t.Fatal("private details stay private even from the owner")
	}
	// Maya can't overwrite them, and bad shapes are refused.
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "d2", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"details": map[string]any{"x": "y"}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("non-traveler changed private details")
	}
	for i, bad := range []any{"just text", map[string]any{"": "empty label"}, map[string]any{"n": 5}} {
		_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(Op{OpID: fmt.Sprintf("d3%d", i), Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"details": bad}}))
		if firstResult(out)["error"] == nil {
			t.Fatalf("bad details accepted: %v", bad)
		}
	}
}

func TestPublicRowsArePerPerson(t *testing.T) {
	h := newHarness(t)
	item := h.itemID("Senso-ji and Nakamise")
	mine := map[string]any{"item": item, "member": "m2", "rows": map[string]any{"Meeting point": "Kaminarimon gate", "My phone": "+1 555 0100"}}
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "f1", Kind: "fact", Entity: item + "~m2", Patch: mine}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("Maya keeps her own rows: %v", out)
	}
	// Everyone on the trip sees them, viewers included.
	for _, who := range []string{"leo@example.com", "mom@example.com", "owner@example.com"} {
		f, _ := h.state(who)["facts"].(map[string]any)[item+"~m2"].(map[string]any)
		if f == nil || f["rows"].(map[string]any)["Meeting point"] != "Kaminarimon gate" {
			t.Fatalf("%s should see Maya's public rows: %v", who, f)
		}
	}
	// Nobody else writes or deletes them, even with a matching body.
	for i, op := range []Op{
		{Kind: "fact", Entity: item + "~m2", Patch: map[string]any{"item": item, "member": "m2", "rows": map[string]any{"x": "y"}}},
		{Kind: "fact", Entity: item + "~m2", Delete: true},
		{Kind: "fact", Entity: item + "~m3", Patch: map[string]any{"item": item, "member": "m2", "rows": map[string]any{"x": "y"}}},
	} {
		op.OpID = fmt.Sprintf("f2%d", i)
		_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(op))
		if firstResult(out)["error"] == nil {
			t.Fatalf("Leo changed someone else's rows: %+v", op)
		}
	}
	// Viewers can't add rows; bad ids are refused.
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "mom@example.com", ops(Op{OpID: "f3", Kind: "fact", Entity: item + "~m5", Patch: map[string]any{"item": item, "member": "m5", "rows": map[string]any{"a": "b"}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("a viewer added rows")
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "f4", Kind: "fact", Entity: "m2", Patch: mine}))
	if firstResult(out)["error"] == nil {
		t.Fatal("bad fact id accepted")
	}
	// Maya removes hers.
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "f5", Kind: "fact", Entity: item + "~m2", Delete: true}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("Maya deletes her rows: %v", out)
	}
}

func TestBookingSegments(t *testing.T) {
	h := newHarness(t)
	legs := []any{
		map[string]any{"number": "B6 416", "from": "San Francisco (SFO)", "to": "New York (JFK)", "depDate": "2027-02-05", "depTime": "11:03", "fromTz": "America/Los_Angeles", "arrDate": "2027-02-05", "arrTime": "19:39", "toTz": "America/New_York"},
		map[string]any{"number": "B6 7", "from": "New York (JFK)", "to": "London Heathrow (LHR)", "depDate": "2027-02-05", "depTime": "21:10", "fromTz": "America/New_York", "arrDate": "2027-02-06", "arrTime": "09:30", "toTz": "Europe/London"},
	}
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(Op{OpID: "s1", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"segments": legs}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("legs saved: %v", out)
	}
	if got, _ := h.state("leo@example.com")["bookings"].(map[string]any)["b-ua837"].(map[string]any)["segments"].([]any); len(got) != 2 {
		t.Fatalf("the traveler sees the legs: %v", got)
	}
	for i, bad := range []any{
		"SFO-JFK",
		[]any{map[string]any{"depTime": "7pm"}},
		[]any{map[string]any{"fromTz": "Mars/Olympus"}},
		[]any{map[string]any{"script": "x"}},
	} {
		_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(Op{OpID: fmt.Sprintf("s2%d", i), Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"segments": bad}}))
		if firstResult(out)["error"] == nil {
			t.Fatalf("bad legs accepted: %v", bad)
		}
	}
}

func TestDayZonesAndPlaceZones(t *testing.T) {
	h := newHarness(t)
	trip := h.app.mustTrip(h.slug)
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: "z1", Kind: "trip", Entity: trip.ID, Patch: map[string]any{"dayZones": map[string]any{"2027-03-25": "Europe/Paris"}}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("admin sets a day's zone: %v", out)
	}
	for i, bad := range []any{map[string]any{"25 March": "Europe/Paris"}, map[string]any{"2027-03-25": "Mars/Olympus"}, "Europe/Paris"} {
		_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "arjun@example.com", ops(Op{OpID: fmt.Sprintf("z2%d", i), Kind: "trip", Entity: trip.ID, Patch: map[string]any{"dayZones": bad}}))
		if firstResult(out)["error"] == nil {
			t.Fatalf("bad day zones accepted: %v", bad)
		}
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "z3", Kind: "trip", Entity: trip.ID, Patch: map[string]any{"dayZones": map[string]any{}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("an editor changed the trip's day zones")
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "z4", Kind: "place", Entity: "p-new", Patch: map[string]any{"name": "Louvre", "city": "Paris", "tz": "Europe/Paris"}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("place with a zone: %v", out)
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "z5", Kind: "place", Entity: "p-bad", Patch: map[string]any{"name": "X", "city": "Y", "tz": "Nowhere"}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("place with a bad zone accepted")
	}
}

func TestFlightLegsOnlyForTravelers(t *testing.T) {
	h := newHarness(t)
	legs := []any{map[string]any{"number": "UA 837", "from": "SFO", "to": "NRT", "depDate": "2027-03-19", "depTime": "11:40", "fromTz": "America/Los_Angeles", "arrDate": "2027-03-20", "arrTime": "15:50", "toTz": "Asia/Tokyo"}}
	_, out := h.do("POST", "/api/t/"+h.slug+"/ops", "leo@example.com", ops(Op{OpID: "s1", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"segments": legs}}))
	if firstResult(out)["error"] != nil {
		t.Fatalf("Leo saves his legs: %v", out)
	}
	ua := func(email string) map[string]any {
		return h.state(email)["bookings"].(map[string]any)["b-ua837"].(map[string]any)
	}
	if _, ok := ua("leo@example.com")["segments"]; !ok {
		t.Fatal("Leo sees his own legs")
	}
	m := ua("maya@example.com")
	if _, ok := m["segments"]; ok {
		t.Fatal("Maya must not see Leo's flight legs")
	}
	// ...but she still knows when he lands.
	if m["endDate"] != "2027-03-20" || m["endTime"] == nil {
		t.Fatalf("Maya sees when Leo lands: %v", m)
	}
	_, out = h.do("POST", "/api/t/"+h.slug+"/ops", "maya@example.com", ops(Op{OpID: "s2", Kind: "booking", Entity: "b-ua837", Patch: map[string]any{"segments": []any{}}}))
	if firstResult(out)["error"] == nil {
		t.Fatal("Maya changed Leo's legs")
	}
}
