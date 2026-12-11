package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
	"unicode/utf8"
)

func feedbackFixture() FeedbackSubmission {
	now := time.Now().UTC()
	return FeedbackSubmission{SchemaVersion: 1, ID: "11111111-1111-4111-8111-111111111111", InstallationID: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", SubmittedAt: now, Reasons: []string{"relation"}, Note: "关联作品不对", Snapshot: FeedbackSnapshot{
		CapturedAt: now, Subject: FeedbackWork{ID: "itunes:song:123", Title: "测试歌曲", Creator: "测试艺人", Kind: "song", ArtworkURL: "https://example.org/cover.jpg"},
		Story: &FeedbackStory{Body: "当时屏幕上的故事", Sources: []FeedbackSource{{Title: "访谈", URL: "https://example.org/story", Quote: "用于核对的原文"}}},
		Cards: []FeedbackCard{{Work: FeedbackWork{ID: "local:film", Title: "关联电影", Kind: "film"}, Relation: "配乐出自", Detail: "来自电影配乐", Visible: true, Path: []string{"itunes:song:123", "local:film"}, Sources: []FeedbackSource{{Title: "作品条目", URL: "https://example.org/film", Quote: "原作证据"}}}},
		Page:  FeedbackPage{State: "ready", Phase: "done", ReadURLs: []string{}}, App: FeedbackApp{Version: "0.5.39", Build: "59", SystemVersion: "27.0", ProcessorVersion: "fixture"}, Platform: "apple"}}
}
func feedbackPost(h *harness, in any) (int, map[string]any) {
	status, out, _ := h.post(h.api, "/v1/feedback", "", map[string]string{"Content-Type": "application/json"}, in)
	return status, out
}
func TestFeedbackDurabilityDedupAndTrialIsolation(t *testing.T) {
	h := setup(t)
	code, _ := h.pass("unchanged", 10)
	before, _ := json.Marshal(h.relay.state)
	cfg, _ := json.Marshal(h.relay.cfg.get())
	in := feedbackFixture()
	status, out := feedbackPost(h, in)
	if status != 200 || out["received"] != true {
		t.Fatalf("receive %d %v", status, out)
	}
	in.Note = "重试不应覆盖原文"
	feedbackPost(h, in)
	in.ID = "22222222-2222-4222-8222-222222222222"
	in.Note = "第二次补充"
	feedbackPost(h, in)
	if len(h.relay.feedback.cases) != 1 || len(h.relay.feedback.cases[0].Reports) != 2 || h.relay.feedback.cases[0].Reports[0].Note != "关联作品不对" {
		t.Fatal("retry/merge history")
	}
	in.ID = "33333333-3333-4333-8333-333333333333"
	in.Snapshot.Story.Body = "更新后的另一份结果"
	feedbackPost(h, in)
	if len(h.relay.feedback.cases) != 2 {
		t.Fatal("different result was merged")
	}
	in.ID = "44444444-4444-4444-8444-444444444444"
	in.InstallationID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
	feedbackPost(h, in)
	if len(h.relay.feedback.cases) != 3 {
		t.Fatal("two installations were merged")
	}
	reload := newFeedbackStore(h.relay.dataDir)
	if reload.loadErr != nil || len(reload.cases) != 3 || reload.cases[0].Snapshot.Cards[0].Sources[0].Quote != "原作证据" {
		t.Fatal("snapshot did not persist")
	}
	after, _ := json.Marshal(h.relay.state)
	afterCfg, _ := json.Marshal(h.relay.cfg.get())
	if !bytes.Equal(before, after) || !bytes.Equal(cfg, afterCfg) || h.used(code) != 0 || h.fake.chat != 0 || h.fake.search != 0 || h.fake.fetch != 0 {
		t.Fatal("feedback touched quota/model")
	}
}
func TestFeedbackManagementAuthenticationAndHandling(t *testing.T) {
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("feedback-test-password"))
	h := setup(t)
	in := feedbackFixture()
	feedbackPost(h, in)
	router := h.relay.routes()
	call := func(action string, body any, cookie *http.Cookie, origin string) *httptest.ResponseRecorder {
		raw, _ := json.Marshal(body)
		q := httptest.NewRequest("POST", "https://fanwai.xyz/manage/api/"+action, bytes.NewReader(raw))
		q.Header.Set("Origin", origin)
		q.Header.Set("Content-Type", "application/json")
		if cookie != nil {
			q.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, q)
		return w
	}
	for _, action := range []string{"feedback-list", "feedback-detail", "feedback-update"} {
		if call(action, map[string]any{"id": in.ID}, nil, "https://fanwai.xyz").Code != 401 {
			t.Fatal("public feedback management", action)
		}
	}
	login := call("login", map[string]any{"password": "feedback-test-password"}, nil, "https://fanwai.xyz")
	if login.Code != 200 {
		t.Fatal("login")
	}
	cookie := login.Result().Cookies()[0]
	if call("feedback-update", map[string]any{"id": in.ID, "status": "done"}, cookie, "https://evil.example").Code != 403 {
		t.Fatal("cross site")
	}
	update := call("feedback-update", map[string]any{"id": in.ID, "status": "done", "internalNote": "已定位到关系类型，59 修复"}, cookie, "https://fanwai.xyz")
	if update.Code != 200 {
		t.Fatal("update", update.Body.String())
	}
	detail := call("feedback-detail", map[string]any{"id": in.ID}, cookie, "https://fanwai.xyz")
	var c FeedbackCase
	if json.Unmarshal(detail.Body.Bytes(), &c) != nil || c.Status != "done" || c.Snapshot.Story.Body != in.Snapshot.Story.Body || c.InternalNote == "" {
		t.Fatal("detail")
	}
	reload := newFeedbackStore(h.relay.dataDir)
	if reload.cases[0].Status != "done" || reload.cases[0].InternalNote != c.InternalNote {
		t.Fatal("handling not persisted")
	}
	in.ID = "22222222-2222-4222-8222-222222222222"
	feedbackPost(h, in)
	list := call("feedback-list", map[string]any{}, cookie, "https://fanwai.xyz")
	var summaries []map[string]any
	json.Unmarshal(list.Body.Bytes(), &summaries)
	if list.Code != 200 || len(summaries) != 1 || summaries[0]["status"] != "new" || summaries[0]["reports"] != float64(2) {
		t.Fatal("new revision not reopened")
	}

}
func TestFeedbackSanitizesOnlyAllowedSnapshotFields(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	in.Note = "sk-notarealtestkey123 user@example.org Bearer fixtureToken123456"
	in.Snapshot.Subject.SourceURL = "https://user:pass@example.org/song?id=12&token=private#secret"
	in.Snapshot.Subject.ArtworkURL = "file:///private/device.jpg"
	in.Snapshot.Story.Sources[0].URL = "https://example.org/a?api_key=secret&v=good"
	in.Snapshot.Story.Sources[0].Quote = "Bearer testSecretToken1234"
	if status, _ := feedbackPost(h, in); status != 200 {
		t.Fatal("sanitized receive", status)
	}
	b, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "feedback.json"))
	for _, secret := range []string{"notarealtestkey123", "user@example.org", "fixtureToken123456", "testSecretToken1234", "user:pass", "token=private", "file:///", "api_key"} {
		if bytes.Contains(b, []byte(secret)) {
			t.Fatal("retained private field", secret)
		}
	}
	if !bytes.Contains(b, []byte("id=12")) {
		t.Fatal("lost safe identity")
	}
	raw, _ := json.Marshal(in)
	var extra map[string]any
	json.Unmarshal(raw, &extra)
	extra["apiKey"] = "fixture-only"
	if status, _ := feedbackPost(h, extra); status != 400 {
		t.Fatal("unknown credential field allowed")
	}
	// A note over the limit is cut to it, never refused: a refused report stays at the head of the app's queue.
	long := in
	long.ID = "33333333-3333-4333-8333-333333333333"
	long.Note = strings.Repeat("字", 480) + strings.Repeat("👨‍👩‍👧", 10)
	if status, _ := feedbackPost(h, long); status != 200 {
		t.Fatal("long note refused", status)
	}
	for _, c := range newFeedbackStore(h.relay.dataDir).cases {
		for _, r := range c.Reports {
			if utf8.RuneCountInString(r.Note) > 500 {
				t.Fatal("long note kept whole")
			}
		}
	}
	in.Note = ""
	in.Reasons = []string{"invented"}
	if status, _ := feedbackPost(h, in); status != 400 {
		t.Fatal("unknown reason")
	}
	in.Reasons = nil
	in.ID = "not-uuid"
	if status, _ := feedbackPost(h, in); status != 400 {
		t.Fatal("invalid id")
	}
}

func TestFeedbackRemovesInstallationCredentialsBeforeSaving(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	current := "fwt_" + strings.Repeat("ab", 32)
	legacy := "fwt_" + strings.Repeat("cd", 24)
	in.Note = "查歌时" + current + "，另一次是" + legacy
	in.Snapshot.SystemLog = []string{"lookup " + current}
	in.Snapshot.Subject.SourceURL = "https://example.org/song/" + legacy
	in.Snapshot.Subject.ArtworkURL = "https://" + current + ".example.org/art"
	in.Snapshot.Story.Sources[0].URL = "https://example.org/song?id=42&v=" + current
	if status, _ := feedbackPost(h, in); status != http.StatusOK {
		t.Fatalf("feedback returned %d", status)
	}
	records := newFeedbackStore(h.relay.dataDir)
	if records.loadErr != nil || len(records.cases) != 1 {
		t.Fatal("expected one saved case")
	}
	c := records.cases[0]
	if c.Reports[0].Note != "查歌时[已隐去]，另一次是[已隐去]" ||
		c.Snapshot.SystemLog[0] != "lookup [已隐去]" ||
		c.Snapshot.Subject.SourceURL != "" || c.Snapshot.Subject.ArtworkURL != "" ||
		c.Snapshot.Story.Sources[0].URL != "https://example.org/song?id=42" {
		t.Fatal("saved feedback did not redact installation credentials or preserve the safe song identifier")
	}
}
func TestFeedbackStorageFailureNeverAcknowledgesOrOverwrites(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	path := h.relay.feedback.path
	if err := os.Mkdir(path+".tmp", 0700); err != nil {
		t.Fatal(err)
	}
	if status, out := feedbackPost(h, in); status != 503 || out["received"] == true || len(h.relay.feedback.cases) != 0 {
		t.Fatal("acknowledged a failed save")
	}
	os.Remove(path + ".tmp")
	if status, _ := feedbackPost(h, in); status != 200 {
		t.Fatal("retry after save failure")
	}
	corrupt := []byte("{broken feedback storage")
	os.WriteFile(path, corrupt, 0600)
	h.relay.feedback = newFeedbackStore(h.relay.dataDir)
	if status, _ := feedbackPost(h, in); status != 503 {
		t.Fatal("corruption acknowledged")
	}
	h.relay.feedback.sweep()
	after, _ := os.ReadFile(path)
	if !bytes.Equal(after, corrupt) {
		t.Fatal("corrupted file overwritten")
	}
}
func TestFeedbackConcurrentRetryAndResultIdentity(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	var wg sync.WaitGroup
	codes := make(chan int, 12)
	for i := 0; i < 12; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			raw, _ := json.Marshal(in)
			res, err := http.Post(h.api.URL+"/v1/feedback", "application/json", bytes.NewReader(raw))
			if err != nil {
				codes <- 0
				return
			}
			res.Body.Close()
			codes <- res.StatusCode
		}()
	}
	wg.Wait()
	close(codes)
	for code := range codes {
		if code != 200 {
			t.Fatal("concurrent receive", code)
		}
	}
	if len(h.relay.feedback.cases) != 1 || len(h.relay.feedback.cases[0].Reports) != 1 {
		t.Fatal("concurrent retry duplicated")
	}
	in.InstallationID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
	if status, _ := feedbackPost(h, in); status != 409 {
		t.Fatal("id collision returned someone else's receipt")
	}
	in.InstallationID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
	in.ID = "22222222-2222-4222-8222-222222222222"
	in.Snapshot.Page.LastEvent = "http-503"
	feedbackPost(h, in)
	if len(h.relay.feedback.cases) != 2 {
		t.Fatal("changed error state merged")
	}
}
func TestFeedbackRetentionAndRateLimit(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	feedbackPost(h, in)
	h.relay.feedback.cases[0].CreatedAt = time.Now().Add(-91 * 24 * time.Hour)
	h.relay.feedback.save()
	h.relay.feedback.sweep()
	if len(newFeedbackStore(h.relay.dataDir).cases) != 0 {
		t.Fatal("old feedback retained")
	}
	for i := 0; i < 30; i++ {
		in.ID = fmt.Sprintf("%08x-1111-4111-8111-111111111111", i+100)
		in.InstallationID = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
		if status, _ := feedbackPost(h, in); status != 200 {
			t.Fatal("too early limit", i, status)
		}
	}
	in.ID = "99999999-9999-4999-8999-999999999999"
	if status, _ := feedbackPost(h, in); status != 429 {
		t.Fatal("installation limit")
	}
}

// 0.5.45: a report carries what the lookup searched and read, and it survives a reload.
func TestFeedbackKeepsSearchTrace(t *testing.T) {
	h := setup(t)
	in := feedbackFixture()
	in.Snapshot.Trace = &FeedbackTrace{Queries: []string{"Love Talkin' 山下達郎 インタビュー"}, FetchedURLs: []string{"https://example.org/a?api_key=secret"},
		SelectedSourceURLs: []string{"https://example.org/b"}, StoryOutcome: "present", RelationRejections: map[string]int{"noQuote": 2}}
	if status, out := feedbackPost(h, in); status != 200 || out["received"] != true {
		t.Fatalf("receive %d %v", status, out)
	}
	reload := newFeedbackStore(h.relay.dataDir)
	got := reload.cases[0].Snapshot.Trace
	if got == nil || len(got.Queries) != 1 || got.RelationRejections["noQuote"] != 2 || strings.Contains(got.FetchedURLs[0], "secret") {
		t.Fatalf("trace not kept or not cleaned: %+v", got)
	}
	if reload.cases[0].Snapshot.Story == nil || reload.cases[0].Snapshot.Story.Body == "" {
		t.Fatal("story text dropped")
	}
}

// 0.5.45 anonymous usage: accepted, stored per day under a hashed installation, and the
// retention report counts the funnel and who went quiet.
func TestUsageEventsAndRetention(t *testing.T) {
	h := setup(t)
	now := time.Now()
	three := now.AddDate(0, 0, -5)
	post := func(id string, at time.Time, names ...string) int {
		events := []map[string]any{}
		for _, n := range names {
			events = append(events, map[string]any{"name": n, "at": at.UTC().Format(time.RFC3339), "props": map[string]string{"result": "story"}})
		}
		status, _, _ := h.post(h.api, "/v1/events", "", map[string]string{"Content-Type": "application/json"},
			map[string]any{"schemaVersion": 1, "installationID": id, "version": "0.5.45", "build": "65", "events": events})
		return status
	}
	if post("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", three, "open", "lookup_done", "story_read", "work_open") != 200 {
		t.Fatal("events rejected")
	}
	if post("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", three.AddDate(0, 0, 1), "open") != 200 {
		t.Fatal("second day rejected")
	}
	if post("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", now, "open") != 200 {
		t.Fatal("other install rejected")
	}
	// An event name this relay does not take is left out, and the batch it came in is still answered 200: the
	// app drops a refused batch, good events included.
	if post("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", now, "song_title_leak") != 200 {
		t.Fatal("a batch with an unknown event was refused")
	}
	stored, _ := filepath.Glob(filepath.Join(h.relay.usageDir(), "*.jsonl"))
	for _, file := range stored {
		if day, _ := os.ReadFile(file); bytes.Contains(day, []byte("song_title_leak")) {
			t.Fatal("unknown event stored")
		}
	}
	report, err := h.relay.retention(now)
	if err != nil || report.Installs != 2 {
		t.Fatalf("installs %+v %v", report, err)
	}
	if report.Funnel[4]["installs"].(int) != 1 || report.Funnel[1]["installs"].(int) != 1 {
		t.Fatalf("funnel %+v", report.Funnel)
	}
	if len(report.Churned) != 1 || report.Churned[0].Lookups != 1 {
		t.Fatalf("churned %+v", report.Churned)
	}
	files, _ := os.ReadDir(filepath.Join(h.relay.dataDir, "events"))
	for _, f := range files {
		data, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "events", f.Name()))
		if strings.Contains(string(data), "aaaaaaaa-aaaa") {
			t.Fatal("raw installation id stored")
		}
	}
}
