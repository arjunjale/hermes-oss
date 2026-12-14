// Hermes: group trip planner backend (trips.example.com / admin.trips.example.com).
// See docs/BACKEND.md for the design and docs/DECISIONS.md for the why.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

type Config struct {
	Env          string // prod | dev
	DataDir      string // live DB (fast disk)
	LakeDir      string // blobs + snapshots (backed-up disk)
	PublicAddr   string
	AdminAddr    string
	AccessTeam   string
	PublicAUD    string
	AdminAUD     string
	PublicURL    string // https://trips.example.com
	AdminURL     string // https://admin.trips.example.com
	AdminDomain  string
	AdminEmails  []string
	OwnerEmails  []string // "Sam": top role on every trip and the admin site
	DevEmail     string
	AllowOrigins []string // extra origins for state-changing requests (dev)

	MapsKey   string
	LLMURL    string // local model on the GPU (llm.go): an OpenAI-compatible endpoint
	LLMModel  string
	LLMKey    string // optional bearer token for that endpoint (vLLM --api-key)
	GeminiKey string // Gemini for the AI features (gemini.go)
	GeminiURL string // override for tests

	CFToken      string
	CFAccount    string
	CFGroup      string
	CFGroupName  string
	CFPolicyName string

	ViewURL   string // pages.example.com's LAN admin listener, for public links (share.go); "" = off
	ViewToken string // Hermes's client token there: it may only write hermes-* pages
}

func env(k, def string) string {
	if v := strings.TrimSpace(os.Getenv(k)); v != "" {
		return v
	}
	return def
}

// secret reads a value from VAR, or from the file named by VAR_FILE.
func secret(k string) string {
	if v := strings.TrimSpace(os.Getenv(k)); v != "" {
		return v
	}
	if f := os.Getenv(k + "_FILE"); f != "" {
		if b, err := os.ReadFile(f); err == nil {
			return strings.TrimSpace(string(b))
		}
	}
	return ""
}

func loadConfig() Config {
	c := Config{
		Env:          env("HERMES_ENV", "prod"),
		DataDir:      env("HERMES_DATA", "./data/live"),
		LakeDir:      env("HERMES_LAKE", "./data/lake"),
		PublicAddr:   env("HERMES_PUBLIC_ADDR", "127.0.0.1:8100"),
		AdminAddr:    env("HERMES_ADMIN_ADDR", "127.0.0.1:8101"),
		AccessTeam:   env("HERMES_ACCESS_TEAM", "yourteam"),
		PublicAUD:    env("HERMES_ACCESS_AUD_PUBLIC", ""),
		AdminAUD:     env("HERMES_ACCESS_AUD_ADMIN", ""),
		PublicURL:    env("HERMES_PUBLIC_URL", "https://trips.example.com"),
		AdminURL:     env("HERMES_ADMIN_URL", "https://admin.trips.example.com"),
		AdminDomain:  env("HERMES_ADMIN_DOMAIN", "example.com"),
		DevEmail:     strings.ToLower(env("HERMES_DEV_EMAIL", "")),
		MapsKey:      secret("GOOGLE_MAPS_KEY"),
		LLMURL:       env("HERMES_LLM_URL", ""),
		LLMModel:     env("HERMES_LLM_MODEL", "qwen2.5:7b-instruct"),
		LLMKey:       secret("HERMES_LLM_KEY"),
		GeminiKey:    secret("GEMINI_API_KEY"),
		GeminiURL:    env("HERMES_GEMINI_URL", ""),
		CFToken:      secret("CF_API_TOKEN"),
		CFAccount:    env("CF_ACCOUNT_ID", ""),
		CFGroup:      env("CF_ACCESS_GROUP_ID", ""),
		CFGroupName:  env("CF_ACCESS_GROUP_NAME", "hermes-travelers"),
		CFPolicyName: env("CF_ACCESS_POLICY_NAME", ""),
		ViewURL:      env("HERMES_VIEW_URL", ""),
		ViewToken:    secret("HERMES_VIEW_TOKEN"),
	}
	for _, e := range strings.Split(env("HERMES_ADMIN_EMAILS", ""), ",") {
		if e = strings.ToLower(strings.TrimSpace(e)); e != "" {
			c.AdminEmails = append(c.AdminEmails, e)
		}
	}
	for _, e := range strings.Split(env("HERMES_OWNER_EMAILS", ""), ",") {
		if e = strings.ToLower(strings.TrimSpace(e)); e != "" {
			c.OwnerEmails = append(c.OwnerEmails, e)
		}
	}
	for _, o := range strings.Split(env("HERMES_ALLOW_ORIGINS", ""), ",") {
		if o = strings.TrimSpace(o); o != "" {
			c.AllowOrigins = append(c.AllowOrigins, o)
		}
	}
	return c
}

// devSafe: the dev identity bypass is honoured only off prod and on loopback listeners.
func (c Config) devSafe() error {
	if c.DevEmail == "" {
		return nil
	}
	if c.Env == "prod" {
		return errors.New("HERMES_DEV_EMAIL is set but HERMES_ENV=prod; refusing to start")
	}
	for _, a := range []string{c.PublicAddr, c.AdminAddr} {
		host, _, err := net.SplitHostPort(a)
		if err != nil {
			return err
		}
		ip := net.ParseIP(host)
		if host != "localhost" && (ip == nil || !ip.IsLoopback()) {
			return fmt.Errorf("dev identity requires loopback listeners, got %s", a)
		}
	}
	return nil
}

type App struct {
	cfg    Config
	store  *Store
	log    *slog.Logger
	access *AccessVerifier
	hub    *Hub
	travel *TravelWorker
	cf     *cloudflare
	site   siteCache // site settings (settings.go)
}

func main() {
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	cfg := loadConfig()
	if len(os.Args) == 2 && os.Args[1] == "health" {
		// Docker healthcheck: the image has no shell or curl.
		addr := cfg.PublicAddr
		if strings.HasPrefix(addr, ":") {
			addr = "127.0.0.1" + addr
		}
		c := http.Client{Timeout: 3 * time.Second}
		resp, err := c.Get("http://" + addr + "/healthz")
		if err != nil || resp.StatusCode != 200 {
			os.Exit(1)
		}
		os.Exit(0)
	}
	if len(os.Args) == 2 && os.Args[1] == "schema" {
		// The settings schemas for design/src/settings.schema.json (no database needed).
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", "  ")
		enc.Encode(schemaExport())
		return
	}
	if len(os.Args) > 1 {
		os.Exit(runCLI(cfg, os.Args[1:]))
	}
	if err := cfg.devSafe(); err != nil {
		logger.Error("config", "err", err.Error())
		os.Exit(2)
	}
	app, err := newApp(cfg, logger)
	if err != nil {
		logger.Error("startup", "err", err.Error())
		os.Exit(1)
	}
	defer app.store.Close()

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	go app.snapshotLoop(ctx)
	go app.travel.Run(ctx)
	go app.shareWorker(ctx)

	pub := &http.Server{Addr: cfg.PublicAddr, Handler: app.publicRoutes(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 120 * time.Second}
	adm := &http.Server{Addr: cfg.AdminAddr, Handler: app.adminRoutes(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 120 * time.Second}
	errc := make(chan error, 2)
	go func() { errc <- pub.ListenAndServe() }()
	go func() { errc <- adm.ListenAndServe() }()
	logger.Info("listening", "public", cfg.PublicAddr, "admin", cfg.AdminAddr, "env", cfg.Env, "dev_identity", cfg.DevEmail != "",
		"configured", cfg.PublicAUD != "" && cfg.AdminAUD != "", "google", cfg.MapsKey != "", "local_ai", cfg.LLMURL != "", "gemini", cfg.GeminiKey != "", "cloudflare_api", cfg.CFToken != "")

	select {
	case <-ctx.Done():
	case err := <-errc:
		if !errors.Is(err, http.ErrServerClosed) {
			logger.Error("listener", "err", err.Error())
		}
	}
	shut, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	app.hub.CloseAll()
	pub.Shutdown(shut)
	adm.Shutdown(shut)
}

func newApp(cfg Config, logger *slog.Logger) (*App, error) {
	for _, d := range []string{cfg.DataDir, filepath.Join(cfg.LakeDir, "blobs"), filepath.Join(cfg.LakeDir, "snapshots", "hourly"), filepath.Join(cfg.LakeDir, "snapshots", "daily"), filepath.Join(cfg.LakeDir, "tmp")} {
		if err := os.MkdirAll(d, 0o2775); err != nil {
			return nil, err
		}
	}
	dbPath := filepath.Join(cfg.DataDir, "hermes.db")
	if _, err := os.Stat(dbPath); err == nil && pendingMigrations(dbPath) {
		// Take a copy before changing the schema.
		pre := filepath.Join(cfg.LakeDir, "snapshots", "daily", "hermes-premigrate-"+time.Now().UTC().Format("20060102-150405")+".db")
		if s, err := openStoreNoMigrate(dbPath); err == nil {
			if err := s.Snapshot(pre); err != nil {
				logger.Warn("premigrate_snapshot", "err", err.Error())
			}
			s.Close()
		}
	}
	store, err := openStore(dbPath)
	if err != nil {
		return nil, err
	}
	app := &App{cfg: cfg, store: store, log: logger, access: newAccessVerifier(cfg.AccessTeam), hub: newHub(), cf: newCloudflare(cfg)}
	app.loadSite()
	app.hub.rules = app.viewRules
	app.reslugAll()
	app.travel = newTravelWorker(app)
	return app, nil
}
