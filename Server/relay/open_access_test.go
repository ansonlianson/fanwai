package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
)

func (h *harness) open(token string) string {
	status, out, _ := h.post(h.api, "/v1/trial/device", token, nil, map[string]any{})
	if status != 200 || out["unlimited"] != true {
		h.t.Fatalf("registration failed: %d %v", status, out)
	}
	return out["usageID"].(string)
}

func TestOpenInstallationSurvivesRestartAndKeepsSecretsSeparate(t *testing.T) {
	h := setup(t)
	token := "fwt_" + strings.Repeat("a", 64)
	id := h.open(token)
	if h.open(token) != id || strings.Contains(id, token) || !strings.HasPrefix(id, "FWU-") {
		t.Fatal("identity changed or exposed auth")
	}
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", id, song("song", "run"), map[string]any{"query": "x"}); status != 401 {
		t.Fatal("public ID authorized paid endpoint")
	}
	if err := h.relay.save(); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "state.json"))
	if strings.Contains(string(raw), token) {
		t.Fatal("raw credential persisted")
	}
	restarted := newRelay(h.relay.cfg.path, h.relay.dataDir, realKey, h.fake.server.URL)
	server := httptest.NewServer(restarted.routes())
	defer server.Close()
	status, out, _ := h.post(server, "/v1/trial/device", token, nil, map[string]any{})
	if status != 200 || out["usageID"] != id {
		t.Fatal("restart failed to restore")
	}
}

func TestOpenHasNoCumulativeOrDailySongWallAndLegacyStillWorks(t *testing.T) {
	h := setup(t)
	token := "fwt_" + strings.Repeat("b", 64)
	id := h.open(token)
	if err := h.relay.cfg.update(func(c *Config) { c.DailySongs = 1; c.DailyCostCNY = 100 }); err != nil {
		t.Fatal(err)
	}
	h.relay.mu.Lock()
	h.relay.state.Passes[id].Used = 9000
	h.relay.mu.Unlock()
	for i := 0; i < 75; i++ {
		status, out, _ := h.post(h.api, "/ds/v1/tools/search", token, song("s"+strconv.Itoa(i), strconv.Itoa(i)), map[string]any{"query": "same-cacheable"})
		if status != 200 {
			t.Fatalf("ordinary concentrated testing stopped at %d: %d %v", i, status, out)
		}
	}
	h.relay.mu.Lock()
	u := h.relay.state.Passes[id].Usage[today()]
	lookups := u.Lookups
	h.relay.mu.Unlock()
	if lookups != 75 {
		t.Fatalf("task count = %d", lookups)
	}
	_, legacy := h.pass("legacy", 1)
	status, _, _ := h.post(h.api, "/ds/v1/tools/search", legacy, song("other", "r"), map[string]any{"query": "q"})
	if status != 200 {
		t.Fatalf("open installations consumed the legacy daily song allowance: %d", status)
	}
	_, another := h.pass("legacy-other", 1)
	status, _, _ = h.post(h.api, "/ds/v1/tools/search", another, song("another", "r"), map[string]any{"query": "q"})
	if status != 429 {
		t.Fatalf("legacy daily contract changed: %d", status)
	}
}

func TestDuplicateOpenRequestsUseOnePaidCall(t *testing.T) {
	h := setup(t)
	token := "fwt_" + strings.Repeat("c", 64)
	h.open(token)
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			status, out, _ := h.post(h.api, "/ds/chat/completions", token, song("one", "one"), map[string]any{"messages": []any{map[string]any{"role": "user", "content": "offline fake"}}})
			if status != 200 {
				t.Errorf("duplicate: %d %v", status, out)
			}
		}()
	}
	wg.Wait()
	if atomic.LoadInt32(&h.fake.chat) != 1 {
		t.Fatal("duplicate upstream chat")
	}
}

func TestSuccessfulAnswerWithoutUsageKeepsConservativeBudget(t *testing.T) {
	h := setup(t)
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"useful answer"}}]}`))
	}))
	defer upstream.Close()
	h.relay.upstream = upstream.URL
	token := "fwt_" + strings.Repeat("d", 64)
	id := h.open(token)
	status, out, _ := h.post(h.api, "/ds/chat/completions", token, song("one", "one"), map[string]any{"messages": []any{map[string]any{"role": "user", "content": "offline fake"}}})
	if status != 200 || out["choices"] == nil {
		t.Fatal("useful answer discarded")
	}
	h.relay.mu.Lock()
	u := *h.relay.state.Passes[id].Usage[today()]
	d := *h.relay.state.Days[today()]
	held := len(h.relay.state.Reservations)
	h.relay.mu.Unlock()
	if u.CostCNY <= 0 || u.UncertainCNY != u.CostCNY || d.UncertainCNY != u.CostCNY || held != 0 || u.CallErrors != 0 {
		t.Fatalf("unknown billing was freed or counted as a failed call: %+v %+v held=%d", u, d, held)
	}
}

// Kept outside provider mocks: reservation tests never send a paid request.
func TestBudgetModesRestartAndCacheRemainAvailable(t *testing.T) {
	h := setup(t)
	token := "fwt_" + strings.Repeat("e", 64)
	id := h.open(token)
	_ = h.relay.cfg.update(func(c *Config) { c.DailyCostCNY = 0.005; c.MonthlyCostCNY = 1 })
	cfg := h.relay.cfg.get()
	var wg sync.WaitGroup
	var count atomic.Int32
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			a := &admitted{pass: h.relay.state.Passes[id]}
			if _, ok := h.relay.reserveSpend(httptest.NewRecorder(), a, "search", nil, cfg); ok {
				count.Add(1)
			}
		}()
	}
	wg.Wait()
	if count.Load() != 1 {
		t.Fatalf("concurrent reservations %d", count.Load())
	}
	restarted := newRelay(h.relay.cfg.path, h.relay.dataDir, realKey, h.fake.server.URL)
	restarted.mu.Lock()
	d := restarted.state.Days[today()]
	held := len(restarted.state.Reservations)
	restarted.mu.Unlock()
	if d == nil || d.UncertainCNY != 0.005 || held != 0 {
		t.Fatal("restart lost unconfirmed spend")
	}
	a := &admitted{pass: restarted.state.Passes[id]}
	if _, ok := restarted.reserveSpend(httptest.NewRecorder(), a, "search", nil, cfg); ok {
		t.Fatal("restart bypassed budget")
	}
	cfg.BudgetMode = "alert"
	reservation, ok := restarted.reserveSpend(httptest.NewRecorder(), a, "search", nil, cfg)
	if !ok {
		t.Fatal("alert mode blocked ordinary use")
	}
	restarted.finishReservation(reservation, a, 0, false)
	h.relay.cacheWrite("search", "cached|8|false", []byte(`{"results":[{"url":"https://example.org"}]}`))
	status, out, _ := h.post(h.api, "/ds/v1/tools/search", token, song("cache", "run"), map[string]any{"query": "cached"})
	if status != 200 {
		t.Fatalf("cache stopped by budget %d %v", status, out)
	}
}

func TestUsageAdministrationDoesNotExposeTokensOrChangeFeedback(t *testing.T) {
	h := setup(t)
	token := "fwt_" + strings.Repeat("f", 64)
	id := h.open(token)
	status, _, _ := h.post(h.admin, "/admin/installation-update", "", nil, map[string]any{"id": id, "note": "朋友本人发来编号", "testing": true, "review": true, "disabled": true})
	if status != 200 {
		t.Fatal(status)
	}
	status, out, _ := h.post(h.api, "/ds/v1/tools/search", token, song("x", "x"), map[string]any{"query": "x"})
	if status != 403 || errType(out) != "code_disabled" {
		t.Fatal("manual pause failed")
	}
	h.post(h.admin, "/admin/installation-update", "", nil, map[string]any{"id": id, "disabled": false, "note": ""})
	res, err := http.Get(h.admin.URL + "/admin/installations")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var records []map[string]any
	if json.NewDecoder(res.Body).Decode(&records) != nil || len(records) != 1 {
		t.Fatal("bad list")
	}
	raw, _ := json.Marshal(records)
	if strings.Contains(string(raw), hashToken(token)) || strings.Contains(string(raw), "devices") {
		t.Fatal("auth exposed in management")
	}
}
