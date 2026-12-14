package main

import (
	"bytes"
	"embed"
	"io/fs"
	"net/http"
	"path"
	"strings"
	"time"
)

// The built front end (design/dist) is copied to server/web/dist at image build time.
//
//go:embed all:web
var webFS embed.FS

// spa serves the front end: real files when they exist, index.html for app routes
// (/, /t/<slug>), and 404 for unknown /api paths.
func (app *App) spa() http.Handler {
	dist, err := fs.Sub(webFS, "web/dist")
	if err != nil {
		return http.NotFoundHandler()
	}
	files := http.FileServerFS(dist)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api/") {
			writeErr(w, 404, "not found")
			return
		}
		p := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
		if p != "" && p != "admin.html" { // the admin page is served by the admin listener only
			if f, err := dist.Open(p); err == nil {
				f.Close()
				if strings.HasPrefix(p, "assets/") {
					w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
				}
				files.ServeHTTP(w, r)
				return
			}
		}
		idx, err := fs.ReadFile(dist, "index.html")
		if err != nil {
			http.Error(w, "front end not built", http.StatusNotFound)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Cache-Control", "no-cache")
		w.Write(idx)
	})
}

// serveWebFile serves one built file (no directory listings, no fallback).
func (app *App) serveWebFile(w http.ResponseWriter, r *http.Request, name string) {
	dist, err := fs.Sub(webFS, "web/dist")
	if err != nil {
		http.NotFound(w, r)
		return
	}
	b, err := fs.ReadFile(dist, name)
	if err != nil || !(name == "admin.html" || strings.HasPrefix(name, "assets/")) {
		http.NotFound(w, r)
		return
	}
	if strings.HasPrefix(name, "assets/") {
		w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
	} else {
		w.Header().Set("Cache-Control", "no-store")
	}
	http.ServeContent(w, r, name, time.Time{}, bytes.NewReader(b))
}
