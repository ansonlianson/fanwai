package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
)

func TestManagementLoginInstallationsAndWaitlist(t *testing.T) {
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("management-test-password"))
	h := setup(t)
	web := httptest.NewServer(h.relay.routes())
	defer web.Close()
	call := func(action string, body any, cookie *http.Cookie, origin string) (int, []byte, []*http.Cookie) {
		data, _ := json.Marshal(body)
		q, _ := http.NewRequest("POST", web.URL+"/manage/api/"+action, bytes.NewReader(data))
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("Origin", origin)
		if cookie != nil {
			q.AddCookie(cookie)
		}
		resp, err := http.DefaultClient.Do(q)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, raw, resp.Cookies()
	}
	origin := "https://" + web.Listener.Addr().String()
	if status, _, _ := call("installations", map[string]any{}, nil, origin); status != 401 {
		t.Fatal("unauthenticated list", status)
	}
	if status, _, _ := call("login", map[string]string{"password": "bad"}, nil, origin); status != 401 {
		t.Fatal("bad password", status)
	}
	status, _, cookies := call("login", map[string]string{"password": "management-test-password"}, nil, origin)
	if status != 200 || len(cookies) != 1 {
		t.Fatal("login", status)
	}
	cookie := cookies[0]
	if !cookie.Secure || !cookie.HttpOnly || cookie.SameSite != http.SameSiteStrictMode {
		t.Fatal("unsafe cookie")
	}
	// 体验码 management is gone.
	for _, action := range []string{"new", "grant", "list", "stats"} {
		if status, _, _ := call(action, map[string]any{}, cookie, origin); status != 404 {
			t.Fatal("removed action still answers", action, status)
		}
	}
	token := "fwt_" + strings.Repeat("7", 64)
	id := h.open(token)
	if status, _, _ := call("installation-update", map[string]any{"id": id, "exempt": true}, cookie, "https://other.example"); status != 403 {
		t.Fatal("cross-origin write", status)
	}
	if status, raw, _ := call("installation-update", map[string]any{"id": id, "exempt": true, "note": "anson 的手机"}, cookie, origin); status != 200 || !strings.Contains(string(raw), `"exempt":true`) {
		t.Fatalf("exempt toggle %d %s", status, raw)
	}
	if status, _, _ := call("installation-update", map[string]any{"id": id, "exempt": "yes"}, cookie, origin); status != 400 {
		t.Fatal("non-boolean exempt accepted", status)
	}
	// Accepted changes must survive an immediate reload, not just a later timer.
	reloaded := newRelay(filepath.Join(h.relay.dataDir, "config.json"), h.relay.dataDir, realKey, h.fake.server.URL)
	if p := reloaded.state.Passes[id]; p == nil || !p.Exempt || p.Note != "anson 的手机" {
		t.Fatal("exemption not persisted")
	}
	status, raw, _ := call("installations", map[string]any{}, cookie, origin)
	var list []map[string]any
	if json.Unmarshal(raw, &list) != nil || status != 200 || len(list) != 1 || list[0]["kind"] != "legacy" || list[0]["exempt"] != true {
		t.Fatalf("installations %d %s", status, raw)
	}
	// Only the per-device cap, the switch and the TestFlight link are set from the browser.
	if status, _, _ := call("config", map[string]any{"monthlyCostCNY": 100}, cookie, origin); status != 400 {
		t.Fatal("monthly budget still settable", status)
	}
	if status, _, _ := call("config", map[string]any{"testflightURL": "http://testflight.apple.com/join/x"}, cookie, origin); status != 400 {
		t.Fatal("non-https link accepted", status)
	}
	call("config", map[string]any{"dailyCostCNY": 10, "testflightURL": "https://testflight.apple.com/join/AbCd1234"}, cookie, origin)
	if cfg := h.relay.cfg.get(); cfg.DailyCostCNY != 10 || cfg.TestflightURL != "https://testflight.apple.com/join/AbCd1234" {
		t.Fatal("config not saved", cfg.DailyCostCNY, cfg.TestflightURL)
	}
	status, raw, _ = call("budget", map[string]any{}, cookie, origin)
	var budget map[string]any
	if json.Unmarshal(raw, &budget) != nil || status != 200 || budget["balanceCNY"] != 123.45 || budget["balanceCheckedAt"] == nil {
		t.Fatalf("budget %d %s", status, raw)
	}
	// 申请: list newest first, approve, and the decision is kept.
	for _, email := range []string{"first@example.com", "second@example.com"} {
		if status, out, _ := h.post(h.api, "/v1/waitlist", "", map[string]string{"Content-Type": "application/json"},
			map[string]any{"name": "听众", "email": email, "platform": "apple"}); status != 200 {
			t.Fatalf("waitlist %d %v", status, out)
		}
	}
	status, raw, _ = call("waitlist", map[string]any{}, cookie, origin)
	var wl struct {
		Entries       []WaitlistEntry `json:"entries"`
		TestflightURL string          `json:"testflightURL"`
	}
	if json.Unmarshal(raw, &wl) != nil || status != 200 || len(wl.Entries) != 2 || wl.Entries[0].Email != "second@example.com" || wl.TestflightURL == "" {
		t.Fatalf("waitlist list %d %s", status, raw)
	}
	if status, raw, _ := call("waitlist-update", map[string]any{"id": wl.Entries[1].ID, "status": "approved"}, cookie, origin); status != 200 || !strings.Contains(string(raw), `"approved"`) {
		t.Fatalf("approve %d %s", status, raw)
	}
	if status, _, _ := call("waitlist-update", map[string]any{"id": wl.Entries[1].ID, "status": "maybe"}, cookie, origin); status != 400 {
		t.Fatal("unknown status accepted", status)
	}
	if status, _, _ := call("waitlist-update", map[string]any{"id": "WL-NOPE", "status": "declined"}, cookie, origin); status != 404 {
		t.Fatal("unknown entry", status)
	}
	if s := newWaitlistStore(h.relay.dataDir); len(s.entries) != 2 || s.entries[0].Status != "approved" || s.entries[0].DecidedAt == nil {
		t.Fatal("decision not on disk")
	}
	call("logout", map[string]any{}, cookie, origin)
	if status, _, _ := call("installations", map[string]any{}, cookie, origin); status != 401 {
		t.Fatal("logout retained session", status)
	}
}

func TestPublicAdminEndpointsStayClosed(t *testing.T) {
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("test-password"))
	h := setup(t)
	for _, path := range []string{"/admin/installations", "/admin/devpass", "/admin/waitlist", "/manage/api/installations"} {
		res, err := http.Get(h.api.URL + path)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode == 200 {
			t.Fatal("public endpoint", path)
		}
	}
	res, err := http.Post(h.api.URL+"/admin/devpass", "application/json", strings.NewReader(`{"note":"x"}`))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode == 200 {
		t.Fatal("devpass reachable from the public listener")
	}
	res, err = http.Get(h.api.URL + "/manage/")
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != 200 || res.Header.Get("Cache-Control") != "no-store" {
		t.Fatal("management page headers")
	}
}
