package main

import (
	"context"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// snapshotLoop writes consistent copies of the live DB onto the backed-up disk
// (VACUUM INTO): every hour (keep 48) and once a day at 02:45 local (keep 30),
// ahead of the nightly rclone to Google Drive at 03:17.
func (app *App) snapshotLoop(ctx context.Context) {
	hourly := filepath.Join(app.cfg.LakeDir, "snapshots", "hourly")
	daily := filepath.Join(app.cfg.LakeDir, "snapshots", "daily")
	lastDaily := ""
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	lastHour := -1
	for {
		select {
		case <-ctx.Done():
			return
		case n := <-t.C:
			if n.Hour() != lastHour && n.Minute() >= 5 {
				lastHour = n.Hour()
				app.snapshot(filepath.Join(hourly, "hermes-"+n.UTC().Format("20060102-1504")+".db"), hourly, app.siteInt("hourlyKept"))
			}
			day := n.Format("2006-01-02")
			if day != lastDaily && (n.Hour() > 2 || (n.Hour() == 2 && n.Minute() >= 45)) {
				lastDaily = day
				app.snapshot(filepath.Join(daily, "hermes-"+day+".db"), daily, app.siteInt("dailyKept"))
			}
		}
	}
}

func (app *App) snapshot(path, dir string, keep int) {
	if _, err := os.Stat(path); err == nil {
		return
	}
	tmp := path + ".partial"
	os.Remove(tmp)
	if err := app.store.Snapshot(tmp); err != nil {
		app.log.Error("snapshot", "path", path, "err", err.Error())
		os.Remove(tmp)
		return
	}
	os.Chmod(tmp, 0o664)
	if err := os.Rename(tmp, path); err != nil {
		app.log.Error("snapshot", "path", path, "err", err.Error())
		return
	}
	app.log.Info("snapshot", "path", path)
	prune(dir, keep)
}

// prune keeps the newest `keep` regular snapshots (pre-migration copies are kept forever).
func prune(dir string, keep int) {
	ents, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	var names []string
	for _, e := range ents {
		n := e.Name()
		if strings.HasPrefix(n, "hermes-") && strings.HasSuffix(n, ".db") && !strings.Contains(n, "premigrate") {
			names = append(names, n)
		}
	}
	sort.Strings(names)
	for len(names) > keep {
		os.Remove(filepath.Join(dir, names[0]))
		names = names[1:]
	}
}

func listSnapshots(lake string) []map[string]any {
	out := []map[string]any{}
	for _, kind := range []string{"hourly", "daily"} {
		dir := filepath.Join(lake, "snapshots", kind)
		ents, _ := os.ReadDir(dir)
		for _, e := range ents {
			if !strings.HasSuffix(e.Name(), ".db") {
				continue
			}
			info, err := e.Info()
			if err != nil {
				continue
			}
			out = append(out, map[string]any{"kind": kind, "name": e.Name(), "size": info.Size(), "at": info.ModTime().UTC().Format(time.RFC3339)})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i]["at"].(string) > out[j]["at"].(string) })
	return out
}
