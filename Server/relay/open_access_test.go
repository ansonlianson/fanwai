package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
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

// REQ-1202 #1 (B): the phone left in the middle of a model call. The relay still finishes it, and the
// same lookup asking again on return gets that answer without a second paid call; another lookup does not.
func TestAnAnswerThePhoneLeftIsFinishedAndKeptForTheSameLookup(t *testing.T) {
	h := setup(t)
	var calls int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		atomic.AddInt32(&calls, 1)
		time.Sleep(300 * time.Millisecond)
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"finished"}}],"usage":{"prompt_tokens":10,"completion_tokens":5,"prompt_cache_hit_tokens":0,"prompt_cache_miss_tokens":10}}`))
	}))
	defer upstream.Close()
	h.relay.upstream = upstream.URL
	token := "fwt_" + strings.Repeat("e", 64)
	h.open(token)
	body, _ := json.Marshal(map[string]any{"messages": []any{map[string]any{"role": "user", "content": "the same prompt"}}})
	ask := func(run string, wait time.Duration) (int, string) {
		ctx, cancel := context.WithTimeout(context.Background(), wait)
		defer cancel()
		q, _ := http.NewRequestWithContext(ctx, "POST", h.api.URL+"/ds/chat/completions", bytes.NewReader(body))
		q.Header.Set("Authorization", "Bearer "+token)
		for k, v := range song("song", run) {
			q.Header.Set(k, v)
		}
		resp, err := http.DefaultClient.Do(q)
		if err != nil {
			return 0, ""
		}
		defer resp.Body.Close()
		raw, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, string(raw)
	}
	if status, _ := ask("run1", 50*time.Millisecond); status != 0 {
		t.Fatalf("the phone was meant to give up, got %d", status)
	}
	time.Sleep(500 * time.Millisecond)
	if atomic.LoadInt32(&calls) != 1 {
		t.Fatalf("upstream calls = %d", calls)
	}
	status, reply := ask("run1", 5*time.Second)
	if status != 200 || !strings.Contains(reply, "finished") || atomic.LoadInt32(&calls) != 1 {
		t.Fatalf("resumed lookup paid again or got nothing: %d %q calls=%d", status, reply, calls)
	}
	if status, _ := ask("run2", 5*time.Second); status != 200 || atomic.LoadInt32(&calls) != 2 {
		t.Fatalf("a new lookup must get a fresh answer: %d calls=%d", status, calls)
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
	a.pass.Exempt = true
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

func TestEachPassUsesIndependentDailyBudget(t *testing.T) {
	h := setup(t)
	owner := "fwt_" + strings.Repeat("1", 64)
	regular := "fwt_" + strings.Repeat("2", 64)
	other := "fwt_" + strings.Repeat("9", 64)
	h.open(other)
	ownerID := h.open(owner)
	h.open(regular)
	// 0.5.68: 免上限 is a per-installation switch in the admin, not a config number.
	if status, _, _ := h.post(h.admin, "/admin/installation-update", "", nil, map[string]any{"id": ownerID, "exempt": true}); status != 200 {
		t.Fatal("exempt toggle", status)
	}
	if err := h.relay.cfg.update(func(c *Config) { c.DailyCostCNY = toolCost }); err != nil {
		t.Fatal(err)
	}
	lookup := func(token, query string, want int) {
		t.Helper()
		status, reply, _ := h.post(h.api, "/ds/v1/tools/search", token, song(query, "r"), map[string]any{"query": query})
		if status != want || (want == 429 && (errType(reply) != "personal_daily_budget" || !strings.Contains(fmt.Sprint(reply), "联系作者"))) || (want == 503 && errType(reply) != "service_budget") {
			t.Fatalf("%s: %d %v", query, status, reply)
		}
	}
	lookup(owner, "owner-first", 200)
	lookup(regular, "shared-budget", 200)
	lookup(regular, "over-budget", 429)
	lookup(other, "separate-budget", 200)
	lookup(owner, "owner-after", 200)
	for token, wantPaused := range map[string]bool{owner: false, regular: true} {
		status, view, _ := h.post(h.api, "/v1/trial/device", token, nil, map[string]any{})
		if status != 200 || view["budgetPaused"] != wantPaused {
			t.Fatalf("status disagrees with search: %v", view)
		}
	}
	h.relay.mu.Lock()
	day := *h.relay.day()
	h.relay.mu.Unlock()
	if day.DailyExemptCostCNY != 2*toolCost || day.CostCNY != 4*toolCost {
		t.Fatalf("wrong ledger: %+v", day)
	}
	if err := h.relay.cfg.update(func(c *Config) { c.MonthlyCostCNY = 3 * toolCost }); err != nil {
		t.Fatal(err)
	}
	lookup(owner, "month-full", 503)
}

func TestOwnerReservationSurvivesRestartOutsideDailyBudget(t *testing.T) {
	h := setup(t)
	id := h.open("fwt_" + strings.Repeat("3", 64))
	cfg := h.relay.cfg.get()
	cfg.DailyCostCNY = toolCost
	h.relay.state.Passes[id].Exempt = true
	a := &admitted{pass: h.relay.state.Passes[id]}
	if _, ok := h.relay.reserveSpend(httptest.NewRecorder(), a, "search", nil, cfg); !ok {
		t.Fatal("owner reservation rejected")
	}
	if h.relay.personalBudgetReached(cfg, &Pass{Code: "other"}, today(), toolCost) {
		t.Fatal("owner reservation consumed shared headroom")
	}
	restarted := newRelay(h.relay.cfg.path, h.relay.dataDir, realKey, h.fake.server.URL)
	restarted.state.Passes[id].Exempt = false // un-exempting later does not reclassify what was spent
	day := restarted.day()
	if day.CostCNY != toolCost || day.UncertainCNY != toolCost || day.DailyExemptCostCNY != toolCost || restarted.personalBudgetReached(cfg, &Pass{Code: "other"}, today(), toolCost) {
		t.Fatalf("restart reclassified owner costs: %+v", day)
	}
}
