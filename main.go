// Command pulse is a tiny dependency-free HTTP service used as the guinea pig
// for the DevOps practice tasks (Docker, Compose, CI/CD, Kubernetes, Ansible,
// monitoring, troubleshooting).
//
// Endpoints:
//
//	GET  /healthz    liveness probe
//	GET  /readyz     readiness probe (TCP-checks DB_ADDR / REDIS_ADDR if set)
//	GET  /metrics    Prometheus text exposition format
//	GET  /api/echo   ?msg=hello -> JSON echo with server time
//	GET  /api/items  list in-memory items
//	POST /api/items  {"name":"..."} -> create an item
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
)

// version is overridden at build time:
//
//	go build -ldflags "-X main.version=1.2.3"
var version = "dev"

type config struct {
	addr      string
	dbAddr    string
	redisAddr string
}

func loadConfig() config {
	return config{
		addr:      ":" + getenv("PORT", "8080"),
		dbAddr:    os.Getenv("DB_ADDR"),
		redisAddr: os.Getenv("REDIS_ADDR"),
	}
}

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

type item struct {
	ID   int    `json:"id"`
	Name string `json:"name"`
}

type store struct {
	mu     sync.RWMutex
	items  map[int]item
	nextID int
}

func newStore() *store {
	return &store{items: make(map[int]item), nextID: 1}
}

func (s *store) add(name string) item {
	s.mu.Lock()
	defer s.mu.Unlock()
	it := item{ID: s.nextID, Name: name}
	s.items[it.ID] = it
	s.nextID++
	return it
}

func (s *store) list() []item {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]item, 0, len(s.items))
	for _, it := range s.items {
		out = append(out, it)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].ID < out[j].ID })
	return out
}

type metrics struct {
	start time.Time
	mu    sync.Mutex
	reqs  map[string]int64
}

func newMetrics() *metrics {
	return &metrics{start: time.Now(), reqs: make(map[string]int64)}
}

func (m *metrics) observe(method, path string, status int) {
	key := fmt.Sprintf("%s|%s|%d", method, path, status)
	m.mu.Lock()
	m.reqs[key]++
	m.mu.Unlock()
}

func (m *metrics) render() string {
	var b strings.Builder
	b.WriteString("# HELP pulse_http_requests_total Total HTTP requests.\n")
	b.WriteString("# TYPE pulse_http_requests_total counter\n")
	m.mu.Lock()
	keys := make([]string, 0, len(m.reqs))
	for k := range m.reqs {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		parts := strings.SplitN(k, "|", 3)
		fmt.Fprintf(&b, "pulse_http_requests_total{method=%q,path=%q,status=%q} %d\n",
			parts[0], parts[1], parts[2], m.reqs[k])
	}
	m.mu.Unlock()
	b.WriteString("# HELP pulse_uptime_seconds Process uptime in seconds.\n")
	b.WriteString("# TYPE pulse_uptime_seconds gauge\n")
	fmt.Fprintf(&b, "pulse_uptime_seconds %.3f\n", time.Since(m.start).Seconds())
	b.WriteString("# HELP pulse_build_info Build information.\n")
	b.WriteString("# TYPE pulse_build_info gauge\n")
	fmt.Fprintf(&b, "pulse_build_info{version=%q} 1\n", version)
	return b.String()
}

type statusRecorder struct {
	http.ResponseWriter
	status int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.status = code
	r.ResponseWriter.WriteHeader(code)
}

type app struct {
	cfg     config
	store   *store
	metrics *metrics
}

func newApp(cfg config) *app {
	return &app{cfg: cfg, store: newStore(), metrics: newMetrics()}
}

func (a *app) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", a.handleHealthz)
	mux.HandleFunc("GET /readyz", a.handleReadyz)
	mux.HandleFunc("GET /metrics", a.handleMetrics)
	mux.HandleFunc("GET /api/echo", a.handleEcho)
	mux.HandleFunc("GET /api/items", a.handleListItems)
	mux.HandleFunc("POST /api/items", a.handleCreateItem)
	return a.withMetrics(mux)
}

func (a *app) withMetrics(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		rec := &statusRecorder{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rec, r)
		if r.URL.Path != "/metrics" {
			a.metrics.observe(r.Method, r.URL.Path, rec.status)
		}
	})
}

func (a *app) handleHealthz(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	_, _ = io.WriteString(w, "ok\n")
}

func (a *app) handleReadyz(w http.ResponseWriter, _ *http.Request) {
	checks := map[string]string{}
	ready := true

	if a.cfg.dbAddr != "" {
		if err := dialTCP(a.cfg.dbAddr); err != nil {
			checks["db"] = "down"
			ready = false
		} else {
			checks["db"] = "ok"
		}
	}
	if a.cfg.redisAddr != "" {
		if err := dialTCP(a.cfg.redisAddr); err != nil {
			checks["redis"] = "down"
			ready = false
		} else {
			checks["redis"] = "ok"
		}
	}

	status := "ready"
	code := http.StatusOK
	if !ready {
		status = "not ready"
		code = http.StatusServiceUnavailable
	}
	writeJSON(w, code, map[string]any{"status": status, "checks": checks})
}

func (a *app) handleMetrics(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
	_, _ = io.WriteString(w, a.metrics.render())
}

func (a *app) handleEcho(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{
		"message": r.URL.Query().Get("msg"),
		"time":    time.Now().UTC().Format(time.RFC3339),
	})
}

func (a *app) handleListItems(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, a.store.list())
}

func (a *app) handleCreateItem(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Name string `json:"name"`
	}
	dec := json.NewDecoder(io.LimitReader(r.Body, 1<<20))
	if err := dec.Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid JSON"})
		return
	}
	req.Name = strings.TrimSpace(req.Name)
	if req.Name == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "name is required"})
		return
	}
	writeJSON(w, http.StatusCreated, a.store.add(req.Name))
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func dialTCP(addr string) error {
	conn, err := net.DialTimeout("tcp", addr, time.Second)
	if err != nil {
		return err
	}
	return conn.Close()
}

func main() {
	cfg := loadConfig()
	a := newApp(cfg)

	srv := &http.Server{
		Addr:              cfg.addr,
		Handler:           a.routes(),
		ReadHeaderTimeout: 5 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	go func() {
		log.Printf("pulse %s listening on %s", version, cfg.addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("server error: %v", err)
		}
	}()

	<-ctx.Done()

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutdownCtx); err != nil {
		log.Printf("graceful shutdown failed: %v", err)
	}
	log.Println("pulse stopped")
}
