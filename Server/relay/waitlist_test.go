package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func (h *harness) apply(body any, headers map[string]string) (int, map[string]any, http.Header) {
	all := map[string]string{"Content-Type": "application/json", "Origin": "https://fanwai.xyz"}
	for k, v := range headers {
		all[k] = v
	}
	return h.post(h.api, "/v1/waitlist", "", all, body)
}

func TestWaitlistValidatesAndDedupes(t *testing.T) {
	h := setup(t)
	bad := []struct {
		body map[string]any
		want string
	}{
		{map[string]any{"name": "", "email": "a@example.com", "platform": "apple"}, "称呼"},
		{map[string]any{"name": strings.Repeat("长", 41), "email": "a@example.com", "platform": "apple"}, "称呼"},
		{map[string]any{"name": "小林", "email": "not-an-email", "platform": "apple"}, "邮箱格式不对"},
		{map[string]any{"name": "小林", "email": "a@b", "platform": "apple"}, "邮箱格式不对"},
		{map[string]any{"name": "小林", "email": "a b@example.com", "platform": "apple"}, "邮箱格式不对"},
		{map[string]any{"name": "小林", "email": "a@example.com", "platform": "spotify"}, "听歌"},
		{map[string]any{"name": "小林", "email": "a@example.com", "platform": "qq", "note": strings.Repeat("字", 301)}, "300"},
	}
	for _, c := range bad {
		status, out, _ := h.apply(c.body, map[string]string{"X-Forwarded-For": "198.51.100.1"})
		if status != 400 || !strings.Contains(fmt.Sprint(out), c.want) {
			t.Errorf("%v: %d %v", c.body, status, out)
		}
	}
	status, out, header := h.apply(map[string]any{"name": " 小林 ", "email": "Lin@Example.com", "platform": "netease", "note": strings.Repeat("字", 300)}, nil)
	if status != 200 || out["ok"] != true || header.Get("Access-Control-Allow-Origin") != "https://fanwai.xyz" || header.Get("Cache-Control") != "no-store" {
		t.Fatalf("apply: %d %v %v", status, out, header)
	}
	// The same address again updates the entry instead of adding one.
	h.apply(map[string]any{"name": "林", "email": "lin@example.com", "platform": "qq"}, nil)
	s := newWaitlistStore(h.relay.dataDir)
	if len(s.entries) != 1 {
		t.Fatalf("entries %+v", s.entries)
	}
	e := s.entries[0]
	if e.Name != "林" || e.Email != "lin@example.com" || e.Platform != "qq" || e.Note != "" || e.Status != "pending" || !strings.HasPrefix(e.ID, "WL-") || e.Created.IsZero() {
		t.Fatalf("entry %+v", e)
	}
	info, err := os.Stat(filepath.Join(h.relay.dataDir, "waitlist.json"))
	if err != nil || info.Mode().Perm() != 0o600 {
		t.Fatalf("waitlist.json %v %v", info, err)
	}
	// A decision survives the same person applying again.
	if _, err := h.relay.decideWaitlist(e.ID, "approved"); err != nil {
		t.Fatal(err)
	}
	h.apply(map[string]any{"name": "林", "email": "lin@example.com", "platform": "apple"}, nil)
	if s := newWaitlistStore(h.relay.dataDir); s.entries[0].Status != "approved" || s.entries[0].Platform != "apple" {
		t.Fatalf("after re-applying %+v", s.entries[0])
	}
	// Deleted on request, from the server only.
	if status, _, _ := h.post(h.api, "/admin/waitlist-delete", "", nil, map[string]any{"email": "lin@example.com"}); status == 200 {
		t.Fatal("deletion reachable from the public listener")
	}
	if status, out, _ := h.post(h.admin, "/admin/waitlist-delete", "", nil, map[string]any{"email": "LIN@example.com "}); status != 200 || out["deleted"] != float64(1) {
		t.Fatalf("delete: %d %v", status, out)
	}
	if s := newWaitlistStore(h.relay.dataDir); len(s.entries) != 0 {
		t.Fatal("entry still on disk")
	}
	if status, _, _ := h.post(h.admin, "/admin/waitlist-delete", "", nil, map[string]any{"email": "lin@example.com"}); status != 404 {
		t.Fatal("second delete", status)
	}
}

func TestWaitlistKeepsWhereTheyCameFrom(t *testing.T) {
	h := setup(t)
	if status, out, _ := h.apply(map[string]any{"name": "a", "email": "a@example.com", "platform": "apple", "source": strings.Repeat("字", 41)}, nil); status != 400 || !strings.Contains(fmt.Sprint(out), "40") {
		t.Errorf("long source: %d %v", status, out)
	}
	// A page from before 12-10 sends no source: still accepted.
	if status, _, _ := h.apply(map[string]any{"name": "旧", "email": "old@example.com", "platform": "qq"}, nil); status != 200 {
		t.Fatal("submission without a source", status)
	}
	// Their own words, minus line breaks and invisible characters; the ref keeps only a tag or host.
	h.apply(map[string]any{"name": "林", "email": "lin@example.com", "platform": "netease",
		"source": " 小红书\u200b上\n刷到的\u202e ", "ref": " xhs-1210<script>\n "}, nil)
	// Applying again: the new answer wins, the first link stays.
	h.apply(map[string]any{"name": "林", "email": "lin@example.com", "platform": "netease",
		"source": "播客《声东击西》", "ref": "github.com"}, nil)
	s := newWaitlistStore(h.relay.dataDir)
	byEmail := map[string]WaitlistEntry{}
	for _, e := range s.entries {
		byEmail[e.Email] = e
	}
	if e := byEmail["old@example.com"]; e.Source != "" || e.Ref != "" {
		t.Fatalf("old page entry %+v", e)
	}
	if e := byEmail["lin@example.com"]; e.Source != "播客《声东击西》" || e.Ref != "xhs-1210script" {
		t.Fatalf("entry %+v", e)
	}
	if got := plainText(" 小红书\u200b上\n刷到的\u202e "); got != "小红书上 刷到的" {
		t.Fatalf("plainText %q", got)
	}
	// Re-applying without a source (an old page) keeps the answer already given.
	h.apply(map[string]any{"name": "林", "email": "lin@example.com", "platform": "qq"}, nil)
	if e := newWaitlistStore(h.relay.dataDir).entries; e[len(e)-1].Source != "播客《声东击西》" {
		t.Fatalf("source lost %+v", e)
	}
}

func TestWaitlistCORSAndRateLimit(t *testing.T) {
	h := setup(t)
	q, _ := http.NewRequest(http.MethodOptions, h.api.URL+"/v1/waitlist", nil)
	q.Header.Set("Origin", "https://fanwai.xyz")
	q.Header.Set("Access-Control-Request-Method", "POST")
	q.Header.Set("Access-Control-Request-Headers", "content-type")
	res, err := http.DefaultClient.Do(q)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != 204 || res.Header.Get("Access-Control-Allow-Origin") != "https://fanwai.xyz" ||
		!strings.Contains(res.Header.Get("Access-Control-Allow-Methods"), "POST") || !strings.Contains(strings.ToLower(res.Header.Get("Access-Control-Allow-Headers")), "content-type") {
		t.Fatalf("preflight %d %v", res.StatusCode, res.Header)
	}
	q.Header.Set("Origin", "https://evil.example")
	res, _ = http.DefaultClient.Do(q)
	res.Body.Close()
	if res.StatusCode != 403 || res.Header.Get("Access-Control-Allow-Origin") != "" {
		t.Fatalf("foreign preflight %d %v", res.StatusCode, res.Header)
	}
	if status, _, _ := h.apply(map[string]any{"name": "a", "email": "a@example.com", "platform": "apple"}, map[string]string{"Origin": "https://evil.example"}); status != 403 {
		t.Fatal("foreign origin accepted", status)
	}
	// Form posts (no JSON) are not accepted: a cross-site form cannot skip the preflight.
	raw, _ := json.Marshal(map[string]any{"name": "a", "email": "a@example.com", "platform": "apple"})
	res, _ = http.Post(h.api.URL+"/v1/waitlist", "text/plain", bytes.NewReader(raw))
	io.Copy(io.Discard, res.Body)
	res.Body.Close()
	if res.StatusCode != 415 {
		t.Fatal("text/plain accepted", res.StatusCode)
	}
	for i := 0; i < 7; i++ {
		status, out, _ := h.apply(map[string]any{"name": "a", "email": fmt.Sprintf("p%d@example.com", i), "platform": "other"}, map[string]string{"X-Forwarded-For": "203.0.113.5"})
		if i < waitlistPerHour && status != 200 || i >= waitlistPerHour && (status != 429 || !strings.Contains(fmt.Sprint(out), "提交太频繁，请稍后再试")) {
			t.Fatalf("submission %d: %d %v", i, status, out)
		}
	}
	if status, _, _ := h.apply(map[string]any{"name": "b", "email": "b@example.com", "platform": "other"}, map[string]string{"X-Forwarded-For": "203.0.113.6"}); status != 200 {
		t.Fatal("another address was limited too", status)
	}
}
