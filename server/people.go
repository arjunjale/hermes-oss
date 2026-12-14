package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/mail"
	"strings"
	"sync"
	"time"
)

// Person is a trip member as the people manager sees it (trip admins and the owner only).
type Person struct {
	MemberID string  `json:"memberId"`
	Name     string  `json:"name"`
	Color    string  `json:"color"`
	Email    *string `json:"email"`
	Role     string  `json:"role"` // "" = named in the trip (e.g. on a booking) but can't sign in
}

var palette = []string{"#3b6cf6", "#d9622b", "#1f9d6b", "#a43fd1", "#c2410c", "#0e7490", "#be185d", "#4d7c0f"}

func (app *App) people(tripID string) ([]Person, error) {
	ents, err := app.store.Entities(tripID)
	if err != nil {
		return nil, err
	}
	ms, err := app.store.Members(tripID)
	if err != nil {
		return nil, err
	}
	byID := map[string]Member{}
	for _, m := range ms {
		byID[m.MemberID] = m
	}
	out := []Person{} // never null: clients iterate it
	for _, e := range ents {
		if e.Kind != "member" {
			continue
		}
		p := Person{MemberID: e.ID}
		p.Name, _ = e.Data["name"].(string)
		p.Color, _ = e.Data["color"].(string)
		if m, ok := byID[e.ID]; ok {
			p.Email, p.Role = m.Email, m.Role
		}
		out = append(out, p)
	}
	return out, nil
}

type inviteReq struct {
	Email    string `json:"email"`
	Name     string `json:"name"`
	Role     string `json:"role"`
	MemberID string `json:"memberId"` // link to an existing person (e.g. from an imported trip)
}

// invite gives an email access to a trip with a role, creating the person if needed,
// and adds the email to the Cloudflare Access group so they can receive sign-in codes.
func (app *App) invite(tripID, actorRole string, req inviteReq) (*Person, error) {
	addr, err := mail.ParseAddress(strings.TrimSpace(req.Email))
	if err != nil {
		return nil, fmt.Errorf("that doesn't look like an email address")
	}
	email := strings.ToLower(addr.Address)
	if !validTripRole(req.Role) {
		return nil, fmt.Errorf("unknown role %q", req.Role)
	}
	if !app.canGrant(actorRole, req.Role) {
		return nil, fmt.Errorf("you can't give someone that role")
	}
	if existing, _ := app.store.MemberByEmail(tripID, email); existing == nil && app.store.AccessCount(tripID) >= app.siteInt("maxPeoplePerTrip") {
		return nil, fmt.Errorf("this trip already has %d people, the most allowed", app.siteInt("maxPeoplePerTrip"))
	}
	memberID := req.MemberID
	if memberID == "" {
		memberID = "m" + randomID(4)
	} else if !reID.MatchString(memberID) {
		return nil, fmt.Errorf("bad member id")
	}
	if existing, err := app.store.MemberByID(tripID, memberID); err == nil && existing.Email != nil && *existing.Email != email {
		return nil, fmt.Errorf("that person already signs in as %s", *existing.Email)
	}
	if err := app.store.UpsertMember(tripID, memberID, &email, req.Role); err != nil {
		return nil, err
	}
	if _, err := app.store.Entity(tripID, "member", memberID); err != nil {
		name := strings.TrimSpace(req.Name)
		if name == "" {
			name = strings.Split(email, "@")[0]
		}
		ps, _ := app.people(tripID)
		color := palette[len(ps)%len(palette)]
		if _, err := app.apply(tripID, actor{System: true, MemberID: "admin"}, "", Op{Kind: "member", Entity: memberID, Patch: map[string]any{"name": name, "color": color}}); err != nil {
			return nil, err
		}
	}
	if err := app.cf.addEmail(email); err != nil {
		app.log.Warn("cloudflare_group_add", "err", err.Error())
	}
	app.hub.Reset(tripID) // roles may have changed for connected people
	ps, _ := app.people(tripID)
	for _, p := range ps {
		if p.MemberID == memberID {
			return &p, nil
		}
	}
	return nil, fmt.Errorf("person not found after invite")
}

func (app *App) setRole(tripID, actorRole, memberID, role string) error {
	m, err := app.store.MemberByID(tripID, memberID)
	if err != nil {
		return fmt.Errorf("that person can't sign in yet; invite them by email first")
	}
	if !validTripRole(role) || !app.canGrant(actorRole, role) || !canAssign(actorRole, m.Role) {
		return fmt.Errorf("you can't change that role")
	}
	if err := app.store.UpsertMember(tripID, memberID, m.Email, role); err != nil {
		return err
	}
	app.hub.Reset(tripID)
	return nil
}

// removeAccess takes away someone's sign-in for a trip. Their name stays on plans and
// bookings. If they're on no other trip, they also leave the Access group and their
// Cloudflare sessions are revoked, so they're out now rather than when the session ends.
func (app *App) removeAccess(tripID, actorRole, memberID string) error {
	m, err := app.store.MemberByID(tripID, memberID)
	if err != nil {
		return fmt.Errorf("that person has no access to remove")
	}
	if !canAssign(actorRole, m.Role) {
		return fmt.Errorf("you can't remove someone above your own role")
	}
	email, err := app.store.RemoveMember(tripID, memberID)
	if err != nil {
		return err
	}
	if email != "" && app.siteBool("revokeWhenRemoved") && !app.store.EmailOnAnyTrip(email) && !app.isOwner(email) {
		if err := app.cf.removeEmail(email); err != nil {
			app.log.Warn("cloudflare_group_remove", "err", err.Error())
		}
		if err := app.cf.revoke(email); err != nil {
			app.log.Warn("cloudflare_revoke", "err", err.Error())
		}
	}
	app.hub.Reset(tripID)
	return nil
}

// ---------- trip-app handlers (trip admins) ----------

func (app *App) handlePeopleList(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !canManagePeople(c.Role) {
		writeErr(w, 403, "only trip admins can manage people")
		return
	}
	ps, err := app.people(c.Trip.ID)
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"people": ps, "roles": tripRoles, "cloudflare": app.cf.configured()})
}

func (app *App) handlePeopleAdd(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.Invite {
		writeErr(w, 403, "only the owner can add people to trips here")
		return
	}
	var req inviteReq
	if err := json.NewDecoder(io.LimitReader(r.Body, 8<<10)).Decode(&req); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	p, err := app.invite(c.Trip.ID, c.Role, req)
	if err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, p)
}

func (app *App) handlePeopleRole(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !canManagePeople(c.Role) {
		writeErr(w, 403, "only trip admins can manage people")
		return
	}
	var req struct {
		Role string `json:"role"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 4<<10)).Decode(&req); err != nil {
		writeErr(w, 400, "bad request body")
		return
	}
	if err := app.setRole(c.Trip.ID, c.Role, r.PathValue("member"), req.Role); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (app *App) handlePeopleRemove(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !canManagePeople(c.Role) {
		writeErr(w, 403, "only trip admins can manage people")
		return
	}
	if r.PathValue("member") == c.MemberID {
		writeErr(w, 400, "you can't remove yourself")
		return
	}
	if err := app.removeAccess(c.Trip.ID, c.Role, r.PathValue("member")); err != nil {
		writeErr(w, 400, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

// ---------- Cloudflare Access group (who may receive sign-in codes) ----------

type cloudflare struct {
	token, account, group string
	groupName             string // found by name when no id is set
	policyName            string // or: a reusable Access policy whose email list Hermes edits (e.g. "travel people")
	policy                string
	base                  string // API root; tests point it at a fake
	client                *http.Client
	mu                    sync.Mutex
}

func newCloudflare(cfg Config) *cloudflare {
	return &cloudflare{token: cfg.CFToken, account: cfg.CFAccount, group: cfg.CFGroup, groupName: cfg.CFGroupName, policyName: cfg.CFPolicyName, client: &http.Client{Timeout: 15 * time.Second}}
}

func (c *cloudflare) configured() bool {
	return c.token != "" && c.account != "" && (c.policyName != "" || c.group != "" || c.groupName != "")
}

// policyID is the reusable Access policy's id, found by its name (once).
func (c *cloudflare) policyID() (string, error) {
	if c.policy != "" {
		return c.policy, nil
	}
	var ps []struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}
	if err := c.call("GET", "/access/policies?per_page=100", nil, &ps); err != nil {
		return "", err
	}
	for _, p := range ps {
		if strings.EqualFold(p.Name, c.policyName) {
			c.policy = p.ID
			return p.ID, nil
		}
	}
	return "", fmt.Errorf("no reusable Access policy called %q in this Cloudflare account", c.policyName)
}

// The fields of a reusable policy that are sent back on update (the rest are read-only).
var policyFields = []string{"name", "decision", "include", "exclude", "require", "session_duration", "approval_required", "approval_groups",
	"purpose_justification_required", "purpose_justification_prompt", "isolation_required", "connection_rules", "mfa_config"}

// editPolicy reads the policy, lets fn change its include list, and writes the whole policy back.
func (c *cloudflare) editPolicy(fn func(g *cfGroup) bool) error {
	id, err := c.policyID()
	if err != nil {
		return err
	}
	var raw map[string]any
	if err := c.call("GET", "/access/policies/"+id, nil, &raw); err != nil {
		return err
	}
	b, _ := json.Marshal(raw)
	var g cfGroup
	json.Unmarshal(b, &g)
	if !fn(&g) {
		return nil
	}
	body := map[string]any{}
	for _, k := range policyFields {
		if v, ok := raw[k]; ok && v != nil {
			body[k] = v
		}
	}
	body["include"] = g.Include
	return c.call("PUT", "/access/policies/"+id, body, nil)
}

// groupID is the Access group's id: the configured one, else found by its name (once).
func (c *cloudflare) groupID() (string, error) {
	if c.group != "" {
		return c.group, nil
	}
	var groups []struct {
		ID   string `json:"id"`
		Name string `json:"name"`
	}
	if err := c.call("GET", "/access/groups?per_page=100", nil, &groups); err != nil {
		return "", err
	}
	for _, g := range groups {
		if strings.EqualFold(g.Name, c.groupName) {
			c.group = g.ID
			return g.ID, nil
		}
	}
	return "", fmt.Errorf("no Access group called %q in this Cloudflare account", c.groupName)
}

func (c *cloudflare) call(method, path string, body any, out any) error {
	var rd io.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	}
	root := c.base
	if root == "" {
		root = "https://api.cloudflare.com/client/v4"
	}
	req, _ := http.NewRequest(method, root+"/accounts/"+c.account+path, rd)
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	var env struct {
		Success bool            `json:"success"`
		Errors  []any           `json:"errors"`
		Result  json.RawMessage `json:"result"`
	}
	json.Unmarshal(raw, &env)
	if resp.StatusCode >= 300 || !env.Success {
		return fmt.Errorf("cloudflare %s %s: %s %v", method, path, resp.Status, env.Errors)
	}
	if out != nil {
		return json.Unmarshal(env.Result, out)
	}
	return nil
}

type cfGroup struct {
	Name    string           `json:"name"`
	Include []map[string]any `json:"include"`
	Exclude []map[string]any `json:"exclude,omitempty"`
	Require []map[string]any `json:"require,omitempty"`
}

func groupEmail(rule map[string]any) string {
	e, _ := rule["email"].(map[string]any)
	s, _ := e["email"].(string)
	return strings.ToLower(s)
}

// editGroup reads the Access group, lets fn change its include list, and writes it back.
func (c *cloudflare) editGroup(fn func(g *cfGroup) bool) error {
	if !c.configured() {
		return fmt.Errorf("Cloudflare API not configured: add the email to the trips.example.com Access policy by hand")
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.policyName != "" {
		return c.editPolicy(fn)
	}
	id, err := c.groupID()
	if err != nil {
		return err
	}
	var g cfGroup
	if err := c.call("GET", "/access/groups/"+id, nil, &g); err != nil {
		return err
	}
	if !fn(&g) {
		return nil
	}
	return c.call("PUT", "/access/groups/"+id, g, nil)
}

func (c *cloudflare) addEmail(email string) error {
	return c.editGroup(func(g *cfGroup) bool {
		for _, r := range g.Include {
			if groupEmail(r) == email {
				return false
			}
		}
		g.Include = append(g.Include, map[string]any{"email": map[string]any{"email": email}})
		return true
	})
}

func (c *cloudflare) removeEmail(email string) error {
	return c.editGroup(func(g *cfGroup) bool {
		var keep []map[string]any
		for _, r := range g.Include {
			if groupEmail(r) != email {
				keep = append(keep, r)
			}
		}
		if len(keep) == len(g.Include) {
			return false
		}
		if len(keep) == 0 {
			// Cloudflare rejects an empty include list; leave a harmless placeholder.
			keep = []map[string]any{{"email": map[string]any{"email": "nobody@invalid.example"}}}
		}
		g.Include = keep
		return true
	})
}

func (c *cloudflare) revoke(email string) error {
	if !c.configured() {
		return nil
	}
	return c.call("POST", "/access/organizations/revoke_user", map[string]any{"email": email}, nil)
}

// canGrant: the owner can give any trip role; a trip admin up to their own level and the
// site's "Highest role a trip admin can give".
func (app *App) canGrant(actorRole, role string) bool {
	if actorRole == roleOwner {
		return validTripRole(role)
	}
	return canAssign(actorRole, role) && roleRank(role) <= roleRank(app.siteStr("tripAdminsGrantUpTo"))
}

// check reports whether the API token, account and group work, for `hermes cloudflare`.
// It never prints the token.
func (c *cloudflare) check(write bool) (string, error) {
	if c.token == "" {
		return "", fmt.Errorf("no API token (deploy/secrets/cf-api-token)")
	}
	if c.account == "" {
		return "", fmt.Errorf("no account id (CF_ACCOUNT_ID in deploy/hermes.env)")
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.policyName != "" {
		id, err := c.policyID()
		if err != nil {
			return "", err
		}
		var g cfGroup
		if err := c.call("GET", "/access/policies/"+id, nil, &g); err != nil {
			return "", err
		}
		n := 0
		for _, r := range g.Include {
			if groupEmail(r) != "" {
				n++
			}
		}
		if write {
			// Write the policy back exactly as it is: proves the token can edit it, changes nothing.
			if err := c.editPolicy(func(*cfGroup) bool { return true }); err != nil {
				return "", fmt.Errorf("read works, writing failed: %w", err)
			}
			return fmt.Sprintf("policy %q (%s): read and write work; %d emails, unchanged.", c.policyName, id, n), nil
		}
		return fmt.Sprintf("policy %q (%s) readable: %d emails. Run with --write to test editing (writes it back unchanged).", c.policyName, id, n), nil
	}
	id, err := c.groupID()
	if err != nil {
		return "", err
	}
	var g cfGroup
	if err := c.call("GET", "/access/groups/"+id, nil, &g); err != nil {
		return "", err
	}
	raw, _ := json.Marshal(g)
	return fmt.Sprintf("group %q (%s) works; %d bytes of rules", c.groupName, id, len(raw)), nil
}
