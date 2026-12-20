package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func do(t *testing.T, h http.Handler, method, target, body string) *httptest.ResponseRecorder {
	t.Helper()
	var r *http.Request
	if body == "" {
		r = httptest.NewRequest(method, target, nil)
	} else {
		r = httptest.NewRequest(method, target, strings.NewReader(body))
		r.Header.Set("Content-Type", "application/json")
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func TestHealthz(t *testing.T) {
	h := newApp(config{}).routes()
	w := do(t, h, http.MethodGet, "/healthz", "")
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", w.Code)
	}
	if got := w.Body.String(); got != "ok\n" {
		t.Fatalf("body = %q, want %q", got, "ok\n")
	}
}

func TestReadyzWithoutDependencies(t *testing.T) {
	h := newApp(config{}).routes()
	w := do(t, h, http.MethodGet, "/readyz", "")
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", w.Code)
	}
}

func TestReadyzWithUnreachableDependency(t *testing.T) {
	h := newApp(config{dbAddr: "127.0.0.1:1"}).routes()
	w := do(t, h, http.MethodGet, "/readyz", "")
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("status = %d, want 503", w.Code)
	}
	if !strings.Contains(w.Body.String(), `"db":"down"`) {
		t.Fatalf("body = %q, want db down", w.Body.String())
	}
}

func TestItems(t *testing.T) {
	h := newApp(config{}).routes()

	w := do(t, h, http.MethodPost, "/api/items", `{"name":"alpha"}`)
	if w.Code != http.StatusCreated {
		t.Fatalf("create status = %d, want 201; body=%s", w.Code, w.Body.String())
	}
	var created item
	if err := json.Unmarshal(w.Body.Bytes(), &created); err != nil {
		t.Fatalf("decode created item: %v", err)
	}
	if created.ID != 1 || created.Name != "alpha" {
		t.Fatalf("created = %+v", created)
	}

	w = do(t, h, http.MethodPost, "/api/items", `{"name":"  "}`)
	if w.Code != http.StatusBadRequest {
		t.Fatalf("empty name status = %d, want 400", w.Code)
	}

	w = do(t, h, http.MethodGet, "/api/items", "")
	if w.Code != http.StatusOK {
		t.Fatalf("list status = %d, want 200", w.Code)
	}
	var items []item
	if err := json.Unmarshal(w.Body.Bytes(), &items); err != nil {
		t.Fatalf("decode items: %v", err)
	}
	if len(items) != 1 || items[0].Name != "alpha" {
		t.Fatalf("items = %+v", items)
	}
}

func TestMetrics(t *testing.T) {
	h := newApp(config{}).routes()
	do(t, h, http.MethodGet, "/healthz", "")
	do(t, h, http.MethodGet, "/healthz", "")

	w := do(t, h, http.MethodGet, "/metrics", "")
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", w.Code)
	}
	body := w.Body.String()
	want := `pulse_http_requests_total{method="GET",path="/healthz",status="200"} 2`
	if !strings.Contains(body, want) {
		t.Fatalf("metrics body missing %q:\n%s", want, body)
	}
	if !strings.Contains(body, "pulse_build_info") {
		t.Fatalf("metrics body missing pulse_build_info:\n%s", body)
	}
}
