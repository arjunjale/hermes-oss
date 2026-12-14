package main

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	_ "modernc.org/sqlite"
)

// Store is the SQLite database. Everything the client sees is an entity
// (trip, member, place, item, booking, leg) stored as a JSON document; every
// change is an op appended to the log with a per-trip sequence number.
type Store struct {
	db *sql.DB
}

var migrations = []string{
	// 1: initial schema
	`CREATE TABLE trips (
		id TEXT PRIMARY KEY,
		slug TEXT NOT NULL UNIQUE,
		archived INTEGER NOT NULL DEFAULT 0,
		seq INTEGER NOT NULL DEFAULT 0,
		created_at TEXT NOT NULL
	);
	CREATE TABLE entities (
		trip_id TEXT NOT NULL,
		kind TEXT NOT NULL,
		id TEXT NOT NULL,
		data TEXT NOT NULL,
		updated_at TEXT NOT NULL,
		updated_by TEXT NOT NULL DEFAULT '',
		PRIMARY KEY (trip_id, kind, id)
	);
	CREATE TABLE members (
		trip_id TEXT NOT NULL,
		member_id TEXT NOT NULL,
		email TEXT,
		role TEXT NOT NULL CHECK (role IN ('admin','member','viewer_download','viewer_attachments','viewer')),
		created_at TEXT NOT NULL,
		PRIMARY KEY (trip_id, member_id)
	);
	CREATE UNIQUE INDEX members_email ON members(trip_id, email) WHERE email IS NOT NULL;
	CREATE TABLE ops (
		trip_id TEXT NOT NULL,
		seq INTEGER NOT NULL,
		at TEXT NOT NULL,
		member_id TEXT NOT NULL,
		client_id TEXT NOT NULL DEFAULT '',
		op_id TEXT NOT NULL DEFAULT '',
		kind TEXT NOT NULL,
		entity_id TEXT NOT NULL,
		patch TEXT,
		deleted INTEGER NOT NULL DEFAULT 0,
		PRIMARY KEY (trip_id, seq)
	);
	CREATE UNIQUE INDEX ops_dedupe ON ops(trip_id, client_id, op_id) WHERE op_id <> '';
	CREATE TABLE blobs (
		sha TEXT PRIMARY KEY,
		size INTEGER NOT NULL,
		mime TEXT NOT NULL,
		created_at TEXT NOT NULL
	);
	CREATE TABLE trip_blobs (
		trip_id TEXT NOT NULL,
		sha TEXT NOT NULL,
		added_by TEXT NOT NULL,
		added_at TEXT NOT NULL,
		PRIMARY KEY (trip_id, sha)
	);
	CREATE TABLE route_cache (
		key TEXT PRIMARY KEY,
		minutes INTEGER NOT NULL,
		meters INTEGER NOT NULL,
		fetched_at TEXT NOT NULL
	);
	CREATE TABLE asks (
		trip_id TEXT NOT NULL,
		member_id TEXT NOT NULL,
		at TEXT NOT NULL
	);`,
	// 2: old trip URLs keep working after a rename; settings (site-wide and per person)
	`CREATE TABLE trip_slugs (
		slug TEXT PRIMARY KEY,
		trip_id TEXT NOT NULL REFERENCES trips(id)
	);
	CREATE TABLE settings (
		scope TEXT NOT NULL,
		key TEXT NOT NULL,
		value TEXT NOT NULL,
		updated_at TEXT NOT NULL,
		updated_by TEXT NOT NULL DEFAULT '',
		PRIMARY KEY (scope, key)
	);`,
	// 3: public read-only links (share.go): one page on pages.example.com per trip
	`CREATE TABLE shares (
		trip_id TEXT PRIMARY KEY REFERENCES trips(id),
		page TEXT NOT NULL,
		url TEXT NOT NULL,
		expires_at TEXT NOT NULL,
		seq INTEGER NOT NULL,
		created_by TEXT NOT NULL,
		created_at TEXT NOT NULL
	);`,
}

func openStore(path string) (*Store, error) {
	dsn := "file:" + path + "?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=synchronous(NORMAL)"
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	// One writer at a time keeps SQLite simple and fast enough for a handful of people.
	db.SetMaxOpenConns(1)
	s := &Store{db: db}
	if err := s.migrate(); err != nil {
		db.Close()
		return nil, err
	}
	return s, nil
}

func (s *Store) Close() error { return s.db.Close() }

func (s *Store) migrate() error {
	if _, err := s.db.Exec(`CREATE TABLE IF NOT EXISTS schema_version (v INTEGER NOT NULL)`); err != nil {
		return err
	}
	var v int
	if err := s.db.QueryRow(`SELECT COALESCE(MAX(v), 0) FROM schema_version`).Scan(&v); err != nil {
		return err
	}
	for i := v; i < len(migrations); i++ {
		tx, err := s.db.Begin()
		if err != nil {
			return err
		}
		if _, err := tx.Exec(migrations[i]); err != nil {
			tx.Rollback()
			return fmt.Errorf("migration %d: %w", i+1, err)
		}
		if _, err := tx.Exec(`INSERT INTO schema_version (v) VALUES (?)`, i+1); err != nil {
			tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// pendingMigrations reports whether opening would run migrations (so a snapshot is taken first).
func pendingMigrations(path string) bool {
	db, err := sql.Open("sqlite", "file:"+path+"?mode=ro")
	if err != nil {
		return false
	}
	defer db.Close()
	var v int
	if err := db.QueryRow(`SELECT COALESCE(MAX(v), 0) FROM schema_version`).Scan(&v); err != nil {
		return false
	}
	return v < len(migrations)
}

func now() string { return time.Now().UTC().Format(time.RFC3339Nano) }

func randomID(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return hex.EncodeToString(b)
}

// ---------- trips ----------

type Trip struct {
	ID       string `json:"id"`
	Slug     string `json:"slug"`
	Archived bool   `json:"archived"`
	Seq      int64  `json:"seq"`
	Created  string `json:"createdAt"`
}

var errNotFound = errors.New("not found")

func (s *Store) TripBySlug(slug string) (*Trip, error) {
	return s.scanTrip(s.db.QueryRow(`SELECT id, slug, archived, seq, created_at FROM trips WHERE slug = ?`, slug))
}

func (s *Store) TripByID(id string) (*Trip, error) {
	return s.scanTrip(s.db.QueryRow(`SELECT id, slug, archived, seq, created_at FROM trips WHERE id = ?`, id))
}

func (s *Store) scanTrip(row *sql.Row) (*Trip, error) {
	var t Trip
	var arch int
	if err := row.Scan(&t.ID, &t.Slug, &arch, &t.Seq, &t.Created); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return nil, errNotFound
		}
		return nil, err
	}
	t.Archived = arch == 1
	return &t, nil
}

func (s *Store) Trips() ([]Trip, error) {
	rows, err := s.db.Query(`SELECT id, slug, archived, seq, created_at FROM trips ORDER BY created_at DESC`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Trip
	for rows.Next() {
		var t Trip
		var arch int
		if err := rows.Scan(&t.ID, &t.Slug, &arch, &t.Seq, &t.Created); err != nil {
			return nil, err
		}
		t.Archived = arch == 1
		out = append(out, t)
	}
	return out, rows.Err()
}

// CreateTrip makes the trip row and its "trip" entity. Further entities come in through ops.
func (s *Store) CreateTrip(slug string, data map[string]any) (*Trip, error) {
	id := "t" + randomID(6)
	tx, err := s.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	if _, err := tx.Exec(`INSERT INTO trips (id, slug, created_at) VALUES (?, ?, ?)`, id, slug, now()); err != nil {
		if strings.Contains(err.Error(), "UNIQUE") {
			return nil, fmt.Errorf("slug %q is taken", slug)
		}
		return nil, err
	}
	data["id"] = id
	raw, _ := json.Marshal(data)
	if _, err := tx.Exec(`INSERT INTO entities (trip_id, kind, id, data, updated_at, updated_by) VALUES (?, 'trip', ?, ?, ?, 'admin')`, id, id, string(raw), now()); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return s.TripByID(id)
}

func (s *Store) SetArchived(tripID string, archived bool) error {
	_, err := s.db.Exec(`UPDATE trips SET archived = ? WHERE id = ?`, boolInt(archived), tripID)
	return err
}

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// ---------- members ----------

type Member struct {
	TripID   string  `json:"tripId"`
	MemberID string  `json:"memberId"`
	Email    *string `json:"email"`
	Role     string  `json:"role"`
}

func (s *Store) MemberByEmail(tripID, email string) (*Member, error) {
	var m Member
	err := s.db.QueryRow(`SELECT trip_id, member_id, email, role FROM members WHERE trip_id = ? AND email = ?`, tripID, email).
		Scan(&m.TripID, &m.MemberID, &m.Email, &m.Role)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	return &m, err
}

func (s *Store) Members(tripID string) ([]Member, error) {
	rows, err := s.db.Query(`SELECT trip_id, member_id, email, role FROM members WHERE trip_id = ? ORDER BY created_at`, tripID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Member
	for rows.Next() {
		var m Member
		if err := rows.Scan(&m.TripID, &m.MemberID, &m.Email, &m.Role); err != nil {
			return nil, err
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

// TripsForEmail lists the trips an email can open.
func (s *Store) TripsForEmail(email string) ([]map[string]any, error) {
	rows, err := s.db.Query(`
		SELECT t.slug, m.role, e.data FROM members m
		JOIN trips t ON t.id = m.trip_id
		JOIN entities e ON e.trip_id = t.id AND e.kind = 'trip' AND e.id = t.id
		WHERE m.email = ? AND t.archived = 0
		ORDER BY t.created_at DESC`, email)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []map[string]any
	for rows.Next() {
		var slug, role, raw string
		if err := rows.Scan(&slug, &role, &raw); err != nil {
			return nil, err
		}
		var d map[string]any
		json.Unmarshal([]byte(raw), &d)
		out = append(out, map[string]any{"slug": slug, "role": role, "name": d["name"], "startDate": d["startDate"], "endDate": d["endDate"]})
	}
	return out, rows.Err()
}

// NameForEmail is the name a person goes by on their trips (their most recent membership
// with one), or "" when no trip names them.
func (s *Store) NameForEmail(email string) string {
	var name string
	s.db.QueryRow(`
		SELECT json_extract(e.data, '$.name') FROM members m
		JOIN entities e ON e.trip_id = m.trip_id AND e.kind = 'member' AND e.id = m.member_id
		WHERE m.email = ? AND coalesce(json_extract(e.data, '$.name'), '') != ''
		ORDER BY m.created_at DESC LIMIT 1`, strings.ToLower(email)).Scan(&name)
	return name
}

// UpsertMember links an email (may be nil) and role to a member id. The member
// entity (name, colour) is created separately through an op so clients see it live.
// Emails are stored lowercased.
func (s *Store) UpsertMember(tripID, memberID string, email *string, role string) error {
	if email != nil {
		e := strings.ToLower(strings.TrimSpace(*email))
		email = &e
	}
	_, err := s.db.Exec(`
		INSERT INTO members (trip_id, member_id, email, role, created_at) VALUES (?, ?, ?, ?, ?)
		ON CONFLICT (trip_id, member_id) DO UPDATE SET email = excluded.email, role = excluded.role`,
		tripID, memberID, email, role, now())
	if err != nil && strings.Contains(err.Error(), "UNIQUE") {
		return fmt.Errorf("that email is already on this trip")
	}
	return err
}

func (s *Store) MemberByID(tripID, memberID string) (*Member, error) {
	var m Member
	err := s.db.QueryRow(`SELECT trip_id, member_id, email, role FROM members WHERE trip_id = ? AND member_id = ?`, tripID, memberID).
		Scan(&m.TripID, &m.MemberID, &m.Email, &m.Role)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	return &m, err
}

// RemoveMember unlinks a person's sign-in from a trip. Their member entity stays,
// so plans they created and bookings they're on still make sense.
func (s *Store) RemoveMember(tripID, memberID string) (string, error) {
	var email sql.NullString
	s.db.QueryRow(`SELECT email FROM members WHERE trip_id = ? AND member_id = ?`, tripID, memberID).Scan(&email)
	_, err := s.db.Exec(`DELETE FROM members WHERE trip_id = ? AND member_id = ?`, tripID, memberID)
	return email.String, err
}

func (s *Store) EmailOnAnyTrip(email string) bool {
	var n int
	s.db.QueryRow(`SELECT COUNT(*) FROM members WHERE email = ?`, email).Scan(&n)
	return n > 0
}

// ---------- entities ----------

type Entity struct {
	Kind string         `json:"kind"`
	ID   string         `json:"id"`
	Data map[string]any `json:"data"`
}

func (s *Store) Entity(tripID, kind, id string) (map[string]any, error) {
	var raw string
	err := s.db.QueryRow(`SELECT data FROM entities WHERE trip_id = ? AND kind = ? AND id = ?`, tripID, kind, id).Scan(&raw)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, errNotFound
	}
	if err != nil {
		return nil, err
	}
	var d map[string]any
	if err := json.Unmarshal([]byte(raw), &d); err != nil {
		return nil, err
	}
	return d, nil
}

func (s *Store) Entities(tripID string) ([]Entity, error) {
	rows, err := s.db.Query(`SELECT kind, id, data FROM entities WHERE trip_id = ?`, tripID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []Entity
	for rows.Next() {
		var e Entity
		var raw string
		if err := rows.Scan(&e.Kind, &e.ID, &raw); err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(raw), &e.Data); err != nil {
			return nil, err
		}
		out = append(out, e)
	}
	return out, rows.Err()
}

// Op is one change to one entity: a field-level merge patch (null removes a field) or a delete.
type Op struct {
	OpID   string         `json:"id"`
	Kind   string         `json:"kind"`
	Entity string         `json:"entity"`
	Patch  map[string]any `json:"patch,omitempty"`
	Delete bool           `json:"delete,omitempty"`
}

// Applied is the result of an op: the entity as stored afterwards (nil if deleted).
type Applied struct {
	Seq      int64
	Kind     string
	ID       string
	Data     map[string]any
	Deleted  bool
	By       string
	ClientID string
	OpID     string
	Dup      bool
}

// ApplyOp merges an op into the stored entity inside one transaction, appends it
// to the op log with the next sequence number, and returns the result. `check`
// runs inside the transaction with the before/after documents and may reject it.
func (s *Store) ApplyOp(tripID, memberID, clientID string, op Op, check func(before, after map[string]any) error) (*Applied, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	if op.OpID != "" {
		var seq int64
		err := tx.QueryRow(`SELECT seq FROM ops WHERE trip_id = ? AND client_id = ? AND op_id = ?`, tripID, clientID, op.OpID).Scan(&seq)
		if err == nil {
			// Retried POST: already applied.
			return &Applied{Seq: seq, Kind: op.Kind, ID: op.Entity, Dup: true}, nil
		}
	}

	var before map[string]any
	var raw string
	err = tx.QueryRow(`SELECT data FROM entities WHERE trip_id = ? AND kind = ? AND id = ?`, tripID, op.Kind, op.Entity).Scan(&raw)
	switch {
	case err == nil:
		json.Unmarshal([]byte(raw), &before)
	case errors.Is(err, sql.ErrNoRows):
	default:
		return nil, err
	}

	var after map[string]any
	if !op.Delete {
		after = map[string]any{}
		for k, v := range before {
			after[k] = v
		}
		for k, v := range op.Patch {
			if v == nil {
				delete(after, k)
			} else {
				after[k] = v
			}
		}
		after["id"] = op.Entity
	}
	if check != nil {
		if err := check(before, after); err != nil {
			return nil, err
		}
	}
	if op.Delete && before == nil {
		return &Applied{Kind: op.Kind, ID: op.Entity, Deleted: true, Dup: true}, nil
	}

	var seq int64
	if err := tx.QueryRow(`UPDATE trips SET seq = seq + 1 WHERE id = ? RETURNING seq`, tripID).Scan(&seq); err != nil {
		return nil, err
	}
	ts := now()
	if op.Delete {
		if _, err := tx.Exec(`DELETE FROM entities WHERE trip_id = ? AND kind = ? AND id = ?`, tripID, op.Kind, op.Entity); err != nil {
			return nil, err
		}
	} else {
		doc, _ := json.Marshal(after)
		if _, err := tx.Exec(`
			INSERT INTO entities (trip_id, kind, id, data, updated_at, updated_by) VALUES (?, ?, ?, ?, ?, ?)
			ON CONFLICT (trip_id, kind, id) DO UPDATE SET data = excluded.data, updated_at = excluded.updated_at, updated_by = excluded.updated_by`,
			tripID, op.Kind, op.Entity, string(doc), ts, memberID); err != nil {
			return nil, err
		}
	}
	var patch any
	if !op.Delete {
		p, _ := json.Marshal(op.Patch)
		patch = string(p)
	}
	if _, err := tx.Exec(`INSERT INTO ops (trip_id, seq, at, member_id, client_id, op_id, kind, entity_id, patch, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		tripID, seq, ts, memberID, clientID, op.OpID, op.Kind, op.Entity, patch, boolInt(op.Delete)); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return &Applied{Seq: seq, Kind: op.Kind, ID: op.Entity, Data: after, Deleted: op.Delete, By: memberID, ClientID: clientID, OpID: op.OpID}, nil
}

// ChangedSince returns the entities touched after `seq`, current state (nil data = deleted),
// newest seq per entity. ok=false when there are too many to replay and the client should reload.
func (s *Store) ChangedSince(tripID string, seq int64, limit int) (out []Applied, ok bool, err error) {
	rows, err := s.db.Query(`SELECT kind, entity_id, MAX(seq) FROM ops WHERE trip_id = ? AND seq > ? GROUP BY kind, entity_id ORDER BY MAX(seq)`, tripID, seq)
	if err != nil {
		return nil, false, err
	}
	type ke struct {
		kind, id string
		seq      int64
	}
	var keys []ke
	for rows.Next() {
		var k ke
		if err := rows.Scan(&k.kind, &k.id, &k.seq); err != nil {
			rows.Close()
			return nil, false, err
		}
		keys = append(keys, k)
	}
	rows.Close()
	if len(keys) > limit {
		return nil, false, nil
	}
	for _, k := range keys {
		d, err := s.Entity(tripID, k.kind, k.id)
		a := Applied{Seq: k.seq, Kind: k.kind, ID: k.id, Data: d}
		if errors.Is(err, errNotFound) {
			a.Deleted = true
		} else if err != nil {
			return nil, false, err
		}
		out = append(out, a)
	}
	return out, true, nil
}

// ---------- blobs ----------

func (s *Store) AddBlob(tripID, sha, mime string, size int64, by string) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.Exec(`INSERT OR IGNORE INTO blobs (sha, size, mime, created_at) VALUES (?, ?, ?, ?)`, sha, size, mime, now()); err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT OR IGNORE INTO trip_blobs (trip_id, sha, added_by, added_at) VALUES (?, ?, ?, ?)`, tripID, sha, by, now()); err != nil {
		return err
	}
	return tx.Commit()
}

func (s *Store) TripBlob(tripID, sha string) (mime string, size int64, err error) {
	err = s.db.QueryRow(`SELECT b.mime, b.size FROM trip_blobs t JOIN blobs b ON b.sha = t.sha WHERE t.trip_id = ? AND t.sha = ?`, tripID, sha).Scan(&mime, &size)
	if errors.Is(err, sql.ErrNoRows) {
		err = errNotFound
	}
	return
}

func (s *Store) TripBytes(tripID string) int64 {
	var n int64
	s.db.QueryRow(`SELECT COALESCE(SUM(b.size), 0) FROM trip_blobs t JOIN blobs b ON b.sha = t.sha WHERE t.trip_id = ?`, tripID).Scan(&n)
	return n
}

// ---------- route cache + ask rate limit ----------

func (s *Store) CachedRoute(key string, maxAge time.Duration) (minutes, meters int, ok bool) {
	var at string
	if err := s.db.QueryRow(`SELECT minutes, meters, fetched_at FROM route_cache WHERE key = ?`, key).Scan(&minutes, &meters, &at); err != nil {
		return 0, 0, false
	}
	t, _ := time.Parse(time.RFC3339Nano, at)
	return minutes, meters, time.Since(t) < maxAge
}

func (s *Store) PutRoute(key string, minutes, meters int) {
	s.db.Exec(`INSERT INTO route_cache (key, minutes, meters, fetched_at) VALUES (?, ?, ?, ?)
		ON CONFLICT (key) DO UPDATE SET minutes = excluded.minutes, meters = excluded.meters, fetched_at = excluded.fetched_at`,
		key, minutes, meters, now())
}

func (s *Store) AsksToday(tripID, memberID string) int {
	var n int
	since := time.Now().UTC().Add(-24 * time.Hour).Format(time.RFC3339Nano)
	s.db.QueryRow(`SELECT COUNT(*) FROM asks WHERE trip_id = ? AND member_id = ? AND at > ?`, tripID, memberID, since).Scan(&n)
	return n
}

func (s *Store) RecordAsk(tripID, memberID string) {
	s.db.Exec(`INSERT INTO asks (trip_id, member_id, at) VALUES (?, ?, ?)`, tripID, memberID, now())
}

// Snapshot writes a consistent copy of the live database (safe while it's in use).
func (s *Store) Snapshot(path string) error {
	_, err := s.db.Exec(`VACUUM INTO ?`, path)
	return err
}

// openStoreNoMigrate opens an existing database without touching the schema (for the pre-migration snapshot).
func openStoreNoMigrate(path string) (*Store, error) {
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=busy_timeout(5000)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	return &Store{db: db}, nil
}

// AdminAnywhere: is this email a trip admin on any active trip?
func (s *Store) AdminAnywhere(email string) bool {
	var n int
	s.db.QueryRow(`SELECT COUNT(*) FROM members m JOIN trips t ON t.id = m.trip_id WHERE m.email = ? AND m.role = 'admin' AND t.archived = 0`, email).Scan(&n)
	return n > 0
}

// AccessCount: how many people can sign in to a trip.
func (s *Store) AccessCount(tripID string) int {
	var n int
	s.db.QueryRow(`SELECT COUNT(*) FROM members WHERE trip_id = ? AND email IS NOT NULL`, tripID).Scan(&n)
	return n
}
