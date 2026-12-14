package main

import (
	"database/sql"
	"errors"
	"fmt"
	"strings"
)

// Trip URLs are /t/<name>-<year> (D22). Names are unique per year among active trips, so the
// plain form is almost always free; an archived trip with the same name gets -2, -3, ...
// Old slugs stay as aliases, so links keep working after a rename.

func slugBase(name, startDate string) string {
	s := slugify(name)
	if len(startDate) >= 4 {
		s += "-" + startDate[:4]
	}
	return s
}

// SlugOwner reports which trip a slug (current or old) belongs to, or "" if it's free.
func (s *Store) SlugOwner(slug string) (string, error) {
	var id string
	err := s.db.QueryRow(`SELECT id FROM trips WHERE slug = ?`, slug).Scan(&id)
	if errors.Is(err, sql.ErrNoRows) {
		err = s.db.QueryRow(`SELECT trip_id FROM trip_slugs WHERE slug = ?`, slug).Scan(&id)
	}
	if errors.Is(err, sql.ErrNoRows) {
		return "", nil
	}
	return id, err
}

// TripBySlugOrAlias finds a trip by its current slug or one it used to have.
func (s *Store) TripBySlugOrAlias(slug string) (*Trip, error) {
	if t, err := s.TripBySlug(slug); err == nil {
		return t, nil
	}
	var id string
	if err := s.db.QueryRow(`SELECT trip_id FROM trip_slugs WHERE slug = ?`, slug).Scan(&id); err != nil {
		return nil, errNotFound
	}
	return s.TripByID(id)
}

// SetSlug gives a trip a new slug and keeps the old one as an alias.
func (s *Store) SetSlug(tripID, slug string) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var old string
	if err := tx.QueryRow(`SELECT slug FROM trips WHERE id = ?`, tripID).Scan(&old); err != nil {
		return err
	}
	if old == slug {
		return nil
	}
	if _, err := tx.Exec(`INSERT INTO trip_slugs (slug, trip_id) VALUES (?, ?) ON CONFLICT (slug) DO NOTHING`, old, tripID); err != nil {
		return err
	}
	if _, err := tx.Exec(`DELETE FROM trip_slugs WHERE slug = ? AND trip_id = ?`, slug, tripID); err != nil {
		return err
	}
	if _, err := tx.Exec(`UPDATE trips SET slug = ? WHERE id = ?`, slug, tripID); err != nil {
		return err
	}
	return tx.Commit()
}

// ReleaseSlug forgets an old URL of a trip so another trip can use it.
func (s *Store) ReleaseSlug(tripID, slug string) error {
	_, err := s.db.Exec(`DELETE FROM trip_slugs WHERE slug = ? AND trip_id = ?`, slug, tripID)
	return err
}

// uniqueSlug returns base, or base-2, base-3, ... whichever no other trip uses (now or before).
func (app *App) uniqueSlug(base, tripID string) (string, error) {
	for n := 1; n < 100; n++ {
		slug := base
		if n > 1 {
			slug = fmt.Sprintf("%s-%d", base, n)
		}
		owner, err := app.store.SlugOwner(slug)
		if err != nil {
			return "", err
		}
		if owner == "" || owner == tripID {
			return slug, nil
		}
	}
	return "", fmt.Errorf("no free URL for %q", base)
}

// reslug moves a trip to the URL its name and year call for. Active trips win: an archived
// trip holding the plain URL moves to <base>-archived. It reports whether anything changed.
func (app *App) reslug(tripID string) (bool, error) {
	t, err := app.store.TripByID(tripID)
	if err != nil {
		return false, err
	}
	d, err := app.store.Entity(tripID, "trip", tripID)
	if err != nil {
		return false, err
	}
	base := slugBase(str(d["name"]), str(d["startDate"]))
	numbered := func(slug, prefix string) bool {
		return slug == prefix || (strings.HasPrefix(slug, prefix+"-") && isDigits(strings.TrimPrefix(slug, prefix+"-")))
	}
	if t.Archived {
		if t.Slug == base || numbered(t.Slug, base+"-archived") {
			return false, nil
		}
		slug, err := app.uniqueSlug(base+"-archived", tripID)
		if err != nil {
			return false, err
		}
		return true, app.moveSlug(t, slug)
	}
	if t.Slug == base {
		return false, nil
	}
	// The plain URL held by an archived trip: move that one aside.
	if owner, err := app.store.SlugOwner(base); err == nil && owner != "" && owner != tripID {
		if o, err := app.store.TripByID(owner); err == nil && o.Archived && o.Slug == base {
			aside, err := app.uniqueSlug(base+"-archived", o.ID)
			if err != nil {
				return false, err
			}
			if err := app.moveSlug(o, aside); err != nil {
				return false, err
			}
			app.store.ReleaseSlug(o.ID, base) // the active trip takes it over completely
		}
	}
	if numbered(t.Slug, base) {
		if owner, _ := app.store.SlugOwner(base); owner != "" && owner != tripID {
			return false, nil // base-N because another active trip has base (shouldn't happen: names are unique per year)
		}
	}
	slug, err := app.uniqueSlug(base, tripID)
	if err != nil {
		return false, err
	}
	if slug == t.Slug {
		return false, nil
	}
	return true, app.moveSlug(t, slug)
}

func (app *App) moveSlug(t *Trip, slug string) error {
	if err := app.store.SetSlug(t.ID, slug); err != nil {
		return err
	}
	app.log.Info("trip_url", "trip", t.ID, "from", t.Slug, "to", slug)
	return nil
}

// reslugAll brings every trip's URL to the name-year form: active trips first, so they get the
// plain URLs (run at startup; cheap when nothing changes).
func (app *App) reslugAll() {
	trips, err := app.store.Trips()
	if err != nil {
		return
	}
	for _, archived := range []bool{false, true} {
		for _, t := range trips {
			if t.Archived != archived {
				continue
			}
			if _, err := app.reslug(t.ID); err != nil {
				app.log.Warn("reslug", "trip", t.ID, "err", err.Error())
			}
		}
	}
}

func isDigits(s string) bool {
	if s == "" {
		return false
	}
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return true
}
