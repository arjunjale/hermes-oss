package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"text/tabwriter"
	"time"
)

// runCLI is for setup and recovery from the host:  docker exec hermes hermes <command>
// It opens the same database as the running server (SQLite WAL allows that). Changes made
// here reach connected browsers on their next reload.
func runCLI(cfg Config, args []string) int {
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelWarn}))
	app, err := newApp(cfg, log)
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		return 1
	}
	defer app.store.Close()
	fail := func(err error) int { fmt.Fprintln(os.Stderr, "error:", err); return 1 }
	tw := tabwriter.NewWriter(os.Stdout, 0, 2, 2, ' ', 0)
	defer tw.Flush()

	switch args[0] {
	case "trips":
		trips, err := app.store.Trips()
		if err != nil {
			return fail(err)
		}
		fmt.Fprintln(tw, "ID\tSLUG\tNAME\tDATES\tSIGN-INS\tARCHIVED")
		for _, t := range trips {
			d, _ := app.store.Entity(t.ID, "trip", t.ID)
			ms, _ := app.store.Members(t.ID)
			fmt.Fprintf(tw, "%s\t%s\t%v\t%v to %v\t%d\t%v\n", t.ID, t.Slug, d["name"], d["startDate"], d["endDate"], len(ms), t.Archived)
		}
	case "create":
		fs := flag.NewFlagSet("create", flag.ContinueOnError)
		var n newTrip
		fs.StringVar(&n.Name, "name", "", "trip name")
		fs.StringVar(&n.StartDate, "start", "", "YYYY-MM-DD")
		fs.StringVar(&n.EndDate, "end", "", "YYYY-MM-DD")
		fs.StringVar(&n.TZ, "tz", "UTC", "IANA time zone")
		if err := fs.Parse(args[1:]); err != nil {
			return 2
		}
		t, err := app.createTrip(n)
		if err != nil {
			return fail(err)
		}
		fmt.Printf("created %s  %s/t/%s\n", t.ID, cfg.PublicURL, t.Slug)
	case "cloudflare":
		msg, err := app.cf.check(slices.Contains(args, "--write"))
		if err != nil {
			return fail(err)
		}
		fmt.Println(msg)
	case "site":
		// hermes site <key> <value>: set one text site setting.
		key, val := arg(args, 1), arg(args, 2)
		var def *Setting
		for i := range siteSettings {
			if siteSettings[i].Key == key {
				def = &siteSettings[i]
			}
		}
		if def == nil || def.Type != "text" {
			return fail(fmt.Errorf("no text site setting %q", key))
		}
		if err := app.store.PutSettings("site", "cli", map[string]any{key: val}); err != nil {
			return fail(err)
		}
		fmt.Printf("site %s = %q (restart the server to pick it up)\n", key, val)
	case "apply":
		return runApply(app, args)
	case "import":
		fs := flag.NewFlagSet("import", flag.ContinueOnError)
		if err := fs.Parse(args[1:]); err != nil || fs.NArg() != 1 {
			fmt.Fprintln(os.Stderr, "usage: hermes import <file.json | demo>")
			return 2
		}
		var raw []byte
		if fs.Arg(0) == "demo" {
			raw = demoTrip
		} else if raw, err = os.ReadFile(fs.Arg(0)); err != nil {
			return fail(err)
		}
		var in importedTrip
		if err := json.Unmarshal(raw, &in); err != nil {
			return fail(err)
		}
		t, err := app.importTrip(in)
		if err != nil {
			return fail(err)
		}
		fmt.Printf("imported %s  %s/t/%s\n", t.ID, cfg.PublicURL, t.Slug)
	case "people":
		t, err := tripArg(app, args)
		if err != nil {
			return fail(err)
		}
		ps, err := app.people(t.ID)
		if err != nil {
			return fail(err)
		}
		fmt.Fprintln(tw, "MEMBER\tNAME\tEMAIL\tROLE")
		for _, p := range ps {
			e := "-"
			if p.Email != nil {
				e = *p.Email
			}
			r := p.Role
			if r == "" {
				r = "(no access)"
			}
			fmt.Fprintf(tw, "%s\t%s\t%s\t%s\n", p.MemberID, p.Name, e, r)
		}
	case "invite":
		fs := flag.NewFlagSet("invite", flag.ContinueOnError)
		slug := fs.String("trip", "", "trip slug")
		var req inviteReq
		fs.StringVar(&req.Email, "email", "", "sign-in email")
		fs.StringVar(&req.Role, "role", "member", strings.Join(tripRoles, "|"))
		fs.StringVar(&req.Name, "name", "", "name for a new person")
		fs.StringVar(&req.MemberID, "member", "", "existing member id to link (see `hermes people`)")
		if err := fs.Parse(args[1:]); err != nil {
			return 2
		}
		t, err := app.store.TripBySlug(*slug)
		if err != nil {
			return fail(fmt.Errorf("no trip %q", *slug))
		}
		p, err := app.invite(t.ID, roleOwner, req)
		if err != nil {
			return fail(err)
		}
		fmt.Printf("%s (%s) can sign in as %s with role %s\n", p.Name, p.MemberID, *p.Email, p.Role)
	case "remove":
		// Takes away someone's sign-in on a trip; their plans and bookings stay.
		fs := flag.NewFlagSet("remove", flag.ContinueOnError)
		slug := fs.String("trip", "", "trip slug")
		member := fs.String("member", "", "member id (see `hermes people`)")
		if err := fs.Parse(args[1:]); err != nil {
			return 2
		}
		t, err := app.store.TripBySlug(*slug)
		if err != nil {
			return fail(fmt.Errorf("no trip %q", *slug))
		}
		if err := app.removeAccess(t.ID, roleOwner, *member); err != nil {
			return fail(err)
		}
		fmt.Printf("%s no longer has access to %s\n", *member, t.Slug)
	case "archive", "unarchive":
		t, err := app.store.TripBySlug(arg(args, 1))
		if err != nil {
			return fail(fmt.Errorf("no trip %q", arg(args, 1)))
		}
		if args[0] == "unarchive" {
			d, _ := app.store.Entity(t.ID, "trip", t.ID)
			if err := app.nameTaken(str(d["name"]), str(d["startDate"]), t.ID); err != nil {
				return fail(err)
			}
		}
		if err := app.store.SetArchived(t.ID, args[0] == "archive"); err != nil {
			return fail(err)
		}
		app.reslug(t.ID)
		fmt.Printf("%sd %s\n", args[0], t.Slug)
	case "tz":
		// Changes the time zone a trip's board uses. Plans keep their local day and time.
		t, err := app.store.TripBySlug(arg(args, 1))
		if err != nil {
			return fail(fmt.Errorf("no trip %q", arg(args, 1)))
		}
		zone := arg(args, 2)
		if _, err := time.LoadLocation(zone); zone == "" || err != nil {
			return fail(fmt.Errorf("unknown time zone %q (use an IANA name like Asia/Shanghai)", zone))
		}
		if _, err := app.apply(t.ID, actor{System: true, MemberID: "admin"}, "", Op{Kind: "trip", Entity: t.ID, Patch: map[string]any{"tz": zone}}); err != nil {
			return fail(err)
		}
		fmt.Printf("%s now uses %s\n", t.Slug, zone)
	case "share":
		// The trip's public read-only link: hermes share <slug> [on|off|html]. html prints the page.
		t, err := tripArg(app, args)
		if err != nil {
			return fail(err)
		}
		switch arg(args, 2) {
		case "html":
			_, page, err := app.renderShare(t.ID)
			if err != nil {
				return fail(err)
			}
			os.Stdout.Write(page)
			return 0
		case "on":
			row, err := app.publishShare(context.Background(), t.ID, "admin")
			if err != nil {
				return fail(err)
			}
			fmt.Println(row.URL)
		case "off":
			if err := app.unshare(context.Background(), t.ID); err != nil {
				return fail(err)
			}
			fmt.Println("off")
		default:
			row, err := app.store.Share(t.ID)
			if err != nil {
				return fail(err)
			}
			if row == nil {
				fmt.Println("no public link (hermes share " + t.Slug + " on)")
			} else {
				fmt.Printf("%s\nexpires %s\n", row.URL, row.ExpiresAt)
			}
		}
	case "view-check":
		// Can this server reach pages.example.com with its token? Deletes a page that doesn't exist:
		// 404 means reachable and accepted; nothing is created or published.
		err := app.viewCall(context.Background(), "DELETE", "/api/pages/hermes-reachability-check", nil, nil, nil)
		if err == nil || strings.Contains(err.Error(), ": 404") {
			fmt.Println("pages.example.com reachable, token accepted")
			return 0
		}
		return fail(err)
	case "snapshot":
		dir := filepath.Join(cfg.LakeDir, "snapshots", "daily")
		path := filepath.Join(dir, "hermes-manual-"+time.Now().UTC().Format("20060102-150405")+".db")
		if err := app.store.Snapshot(path); err != nil {
			return fail(err)
		}
		fmt.Println("wrote", path)
	default:
		fmt.Fprintln(os.Stderr, "commands: trips | create | import <file|demo> | people <slug> | invite | remove | archive <slug> | unarchive <slug> | tz <slug> <zone> | share <slug> [on|off|html] | snapshot")
		return 2
	}
	return 0
}

func tripArg(app *App, args []string) (*Trip, error) {
	if len(args) < 2 {
		return nil, fmt.Errorf("which trip? give its slug")
	}
	return app.store.TripBySlug(args[1])
}

func arg(args []string, i int) string {
	if i < len(args) {
		return args[i]
	}
	return ""
}
