package main

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

var reSHA = regexp.MustCompile(`^[0-9a-f]{64}$`)

func (app *App) blobPath(sha string) string {
	return filepath.Join(app.cfg.LakeDir, "blobs", sha[:2], sha[2:4], sha)
}

func writable(dir string) error {
	f, err := os.CreateTemp(dir, ".probe-*")
	if err != nil {
		return fmt.Errorf("%s not writable: %w", dir, err)
	}
	name := f.Name()
	f.Close()
	return os.Remove(name)
}

// handleUpload stores an attachment by its sha256 (write-once, de-duplicated) on the
// backed-up disk and returns its metadata; the client then attaches it to a plan via an op.
func (app *App) handleUpload(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !c.Caps.Edit {
		writeErr(w, 403, readOnlyMsg(c.Caps))
		return
	}
	maxFileBytes := int64(app.siteInt("maxUploadMB")) << 20
	maxTripBytes := int64(app.siteInt("tripStorageGB")) << 30
	r.Body = http.MaxBytesReader(w, r.Body, maxFileBytes+(1<<20))
	mr, err := r.MultipartReader()
	if err != nil {
		writeErr(w, 400, "expected a multipart upload")
		return
	}
	var part interface {
		io.Reader
		FileName() string
		FormName() string
	}
	for {
		p, err := mr.NextPart()
		if err != nil {
			writeErr(w, 400, "no file in the upload")
			return
		}
		if p.FormName() == "file" {
			part = p
			break
		}
	}
	name := cleanName(part.FileName())

	tmp, err := os.CreateTemp(filepath.Join(app.cfg.LakeDir, "tmp"), "up-*")
	if err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	defer os.Remove(tmp.Name())
	h := sha256.New()
	head := make([]byte, 0, 512)
	n, err := io.Copy(io.MultiWriter(tmp, h, &capWriter{buf: &head, max: 512}), io.LimitReader(part, maxFileBytes+1))
	tmp.Close()
	if err != nil {
		writeErr(w, 400, "upload failed: "+err.Error())
		return
	}
	if n > maxFileBytes {
		writeErr(w, 413, fmt.Sprintf("%s is over %d MB", name, maxFileBytes>>20))
		return
	}
	if app.store.TripBytes(c.Trip.ID)+n > maxTripBytes {
		writeErr(w, 413, "this trip has used its 2 GB of attachments")
		return
	}
	sha := hex.EncodeToString(h.Sum(nil))
	mt := sniff(head, name)
	if !fileAllowed(app.siteStr("allowedFiles"), mt) {
		writeErr(w, 415, fmt.Sprintf("%s: this kind of file isn't allowed here", name))
		return
	}

	dst := app.blobPath(sha)
	if _, err := os.Stat(dst); err != nil {
		if err := os.MkdirAll(filepath.Dir(dst), 0o2775); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		if err := os.Rename(tmp.Name(), dst); err != nil {
			writeErr(w, 500, err.Error())
			return
		}
		os.Chmod(dst, 0o664)
	}
	if err := app.store.AddBlob(c.Trip.ID, sha, mt, n, c.MemberID); err != nil {
		writeErr(w, 500, err.Error())
		return
	}
	att := map[string]any{"id": sha, "name": name, "mime": mt, "size": n, "addedBy": c.MemberID, "addedAt": time.Now().UTC().Format(time.RFC3339)}
	if strings.HasPrefix(mt, "image/") {
		if f, err := os.Open(dst); err == nil {
			if cfg, _, err := image.DecodeConfig(f); err == nil {
				att["width"], att["height"] = cfg.Width, cfg.Height
			}
			f.Close()
		}
	}
	writeJSON(w, 200, att)
}

type capWriter struct {
	buf *[]byte
	max int
}

func (c *capWriter) Write(p []byte) (int, error) {
	if room := c.max - len(*c.buf); room > 0 {
		if len(p) < room {
			room = len(p)
		}
		*c.buf = append(*c.buf, p[:room]...)
	}
	return len(p), nil
}

func sniff(head []byte, name string) string {
	mt := http.DetectContentType(head)
	if mt == "application/octet-stream" || strings.HasPrefix(mt, "text/plain") {
		if byExt := mime.TypeByExtension(strings.ToLower(filepath.Ext(name))); byExt != "" {
			mt = byExt
		}
	}
	if i := strings.Index(mt, ";"); i > 0 && !strings.HasPrefix(mt, "text/") {
		mt = mt[:i]
	}
	return mt
}

var reUnsafeName = regexp.MustCompile(`[^\w.\- ()]+`)

func cleanName(n string) string {
	n = filepath.Base(strings.ReplaceAll(n, "\\", "/"))
	n = strings.TrimSpace(reUnsafeName.ReplaceAllString(n, "_"))
	if n == "" || n == "." {
		n = "file"
	}
	if len(n) > 120 {
		n = n[len(n)-120:]
	}
	return n
}

// handleFile serves an attachment. Every response is sandboxed so an uploaded HTML or
// SVG can never run script on our origin. Images and PDFs open inline for anyone who may
// see attachments; everything else, and any explicit download, needs the download role.
func (app *App) handleFile(w http.ResponseWriter, r *http.Request, c *reqCtx) {
	if !canSeeAttachments(c.Role) {
		writeErr(w, 403, "your role can't open attachments")
		return
	}
	sha := r.PathValue("sha")
	if !reSHA.MatchString(sha) {
		writeErr(w, 404, "not found")
		return
	}
	mt, _, err := app.store.TripBlob(c.Trip.ID, sha)
	if err != nil {
		writeErr(w, 404, "not found")
		return
	}
	viewable := strings.HasPrefix(mt, "image/") && mt != "image/svg+xml" || mt == "application/pdf"
	download := r.URL.Query().Get("download") == "1" || !viewable
	if download && !canDownload(c.Role) {
		writeErr(w, 403, "your role can view attachments but not download them")
		return
	}
	f, err := os.Open(app.blobPath(sha))
	if err != nil {
		writeErr(w, 404, "not found")
		return
	}
	defer f.Close()
	st, _ := f.Stat()
	h := w.Header()
	h.Set("Content-Type", mt)
	h.Set("Content-Security-Policy", "sandbox; default-src 'none'; img-src 'self' data:; style-src 'unsafe-inline'; plugin-types application/pdf")
	h.Set("Cache-Control", "private, max-age=31536000, immutable")
	name := cleanName(r.URL.Query().Get("name"))
	disp := "inline"
	if download {
		disp = "attachment"
	}
	h.Set("Content-Disposition", mime.FormatMediaType(disp, map[string]string{"filename": name}))
	http.ServeContent(w, r, "", st.ModTime(), f)
}

// fileAllowed applies the site's "Allowed files" setting to a sniffed MIME type.
func fileAllowed(rule, mt string) bool {
	img := strings.HasPrefix(mt, "image/")
	pdf := mt == "application/pdf"
	doc := strings.HasPrefix(mt, "text/") || strings.Contains(mt, "officedocument") || strings.Contains(mt, "msword") ||
		strings.Contains(mt, "ms-excel") || strings.Contains(mt, "opendocument") || mt == "application/rtf"
	switch rule {
	case "images":
		return img
	case "imagesPdf":
		return img || pdf
	case "documents":
		return img || pdf || doc
	}
	return true
}
