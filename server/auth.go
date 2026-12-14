package main

import (
	"crypto"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"slices"
	"strings"
	"sync"
	"time"
)

// AccessVerifier checks Cloudflare Access JWTs (RS256) against the team's published keys.
// Every request is verified, on both listeners, even though only cloudflared can reach
// them: a route accidentally left open in Cloudflare still has no way in (D17).
type AccessVerifier struct {
	issuer  string // https://<team>.cloudflareaccess.com
	certURL string
	client  *http.Client

	mu      sync.Mutex
	keys    map[string]*rsa.PublicKey
	fetched time.Time
}

func newAccessVerifier(team string) *AccessVerifier {
	iss := "https://" + team + ".cloudflareaccess.com"
	return &AccessVerifier{issuer: iss, certURL: iss + "/cdn-cgi/access/certs", client: &http.Client{Timeout: 10 * time.Second}}
}

type accessClaims struct {
	Aud   any    `json:"aud"`
	Email string `json:"email"`
	Exp   int64  `json:"exp"`
	Nbf   int64  `json:"nbf"`
	Iss   string `json:"iss"`
}

var errNoToken = errors.New("no access token")

// Verify returns the verified, lowercased email for a token issued to `aud`.
func (v *AccessVerifier) Verify(token, aud string) (string, error) {
	if token == "" {
		return "", errNoToken
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", errors.New("malformed token")
	}
	var hdr struct {
		Alg string `json:"alg"`
		Kid string `json:"kid"`
	}
	if err := decodeSeg(parts[0], &hdr); err != nil {
		return "", err
	}
	if hdr.Alg != "RS256" {
		return "", fmt.Errorf("unexpected alg %q", hdr.Alg)
	}
	key, err := v.key(hdr.Kid)
	if err != nil {
		return "", err
	}
	sig, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	if err := rsa.VerifyPKCS1v15(key, crypto.SHA256, sum[:], sig); err != nil {
		return "", errors.New("bad signature")
	}
	var c accessClaims
	if err := decodeSeg(parts[1], &c); err != nil {
		return "", err
	}
	nowUnix := time.Now().Unix()
	const skew = 60
	if c.Exp == 0 || nowUnix > c.Exp+skew {
		return "", errors.New("token expired")
	}
	if c.Nbf != 0 && nowUnix+skew < c.Nbf {
		return "", errors.New("token not yet valid")
	}
	if c.Iss != v.issuer {
		return "", errors.New("wrong issuer")
	}
	if !audContains(c.Aud, aud) {
		return "", errors.New("token is for a different application")
	}
	email := strings.ToLower(strings.TrimSpace(c.Email))
	if email == "" {
		return "", errors.New("token has no email")
	}
	return email, nil
}

func audContains(aud any, want string) bool {
	switch a := aud.(type) {
	case string:
		return a == want
	case []any:
		for _, x := range a {
			if s, _ := x.(string); s == want {
				return true
			}
		}
	}
	return false
}

func decodeSeg(seg string, into any) error {
	b, err := base64.RawURLEncoding.DecodeString(seg)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, into)
}

// key returns the public key for kid, refetching the certs when the kid is unknown
// (Cloudflare rotates keys) but at most once a minute.
func (v *AccessVerifier) key(kid string) (*rsa.PublicKey, error) {
	v.mu.Lock()
	defer v.mu.Unlock()
	if k, ok := v.keys[kid]; ok && time.Since(v.fetched) < 12*time.Hour {
		return k, nil
	}
	if time.Since(v.fetched) < time.Minute && v.keys != nil {
		if k, ok := v.keys[kid]; ok {
			return k, nil
		}
		return nil, errors.New("unknown signing key")
	}
	keys, err := v.fetch()
	if err != nil {
		if k, ok := v.keys[kid]; ok {
			return k, nil // keep serving with the old keys if Cloudflare is briefly unreachable
		}
		return nil, err
	}
	v.keys, v.fetched = keys, time.Now()
	if k, ok := keys[kid]; ok {
		return k, nil
	}
	return nil, errors.New("unknown signing key")
}

func (v *AccessVerifier) fetch() (map[string]*rsa.PublicKey, error) {
	resp, err := v.client.Get(v.certURL)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("certs: %s", resp.Status)
	}
	var body struct {
		Keys []struct {
			Kid string `json:"kid"`
			Kty string `json:"kty"`
			N   string `json:"n"`
			E   string `json:"e"`
		} `json:"keys"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		return nil, err
	}
	out := map[string]*rsa.PublicKey{}
	for _, k := range body.Keys {
		if k.Kty != "RSA" {
			continue
		}
		n, err1 := base64.RawURLEncoding.DecodeString(k.N)
		e, err2 := base64.RawURLEncoding.DecodeString(k.E)
		if err1 != nil || err2 != nil {
			continue
		}
		out[k.Kid] = &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(new(big.Int).SetBytes(e).Int64())}
	}
	if len(out) == 0 {
		return nil, errors.New("certs: no RSA keys")
	}
	return out, nil
}

// ---------- identity middleware ----------

type ctxKey int

const (
	ctxEmail ctxKey = iota
	ctxTrip
	ctxMember
)

// identify resolves the signed-in email for a listener, or writes an error.
// In dev mode (loopback only, never prod) it trusts HERMES_DEV_EMAIL instead.
func (app *App) identify(w http.ResponseWriter, r *http.Request, aud string) (string, bool) {
	if app.cfg.DevEmail != "" {
		// Dev only: a hermes_dev_as cookie lets you try the app as another person.
		if c, err := r.Cookie("hermes_dev_as"); err == nil && strings.Contains(c.Value, "@") {
			return strings.ToLower(c.Value), true
		}
		return app.cfg.DevEmail, true
	}
	if aud == "" {
		http.Error(w, "Hermes is not configured yet (missing Access application tag)", http.StatusServiceUnavailable)
		return "", false
	}
	tok := r.Header.Get("Cf-Access-Jwt-Assertion")
	if tok == "" {
		if c, err := r.Cookie("CF_Authorization"); err == nil {
			tok = c.Value
		}
	}
	email, err := app.access.Verify(tok, aud)
	if err != nil {
		app.log.Warn("access_denied", "path", r.URL.Path, "err", err.Error(), "ip", r.Header.Get("Cf-Connecting-Ip"))
		http.Error(w, "Not signed in", http.StatusForbidden)
		return "", false
	}
	return email, true
}

// isOwner: the top role ("Sam"), from HERMES_OWNER_EMAILS.
func (app *App) isOwner(email string) bool { return slices.Contains(app.cfg.OwnerEmails, email) }

// adminAllowed: the admin site is for owners, plus an optional explicit list.
// (Cloudflare Access already limits the admin site to @example.com; this is the app's own check.)
func (app *App) adminAllowed(email string) bool {
	if app.isOwner(email) || slices.Contains(app.cfg.AdminEmails, email) {
		return true
	}
	return len(app.cfg.OwnerEmails) == 0 && app.cfg.AdminDomain != "" && strings.HasSuffix(email, "@"+app.cfg.AdminDomain)
}
