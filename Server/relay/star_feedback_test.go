package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func starFixture() StarSubmission {
	f := feedbackFixture()
	return StarSubmission{SchemaVersion: 1, ID: f.ID, InstallationID: f.InstallationID, Sequence: 1, Action: "save", HappenedAt: f.SubmittedAt,
		Snapshot: f.Snapshot, Context: StarContext{Surface: "relation-map", OriginalID: f.Snapshot.Subject.ID,
			Root: &f.Snapshot.Cards[0].Work, Path: []FeedbackWork{f.Snapshot.Cards[0].Work, f.Snapshot.Subject}, Relation: "配乐出自", Detail: "当时卡片的说明", StoryVisibility: "notShown", Sources: f.Snapshot.Story.Sources}}
}
func starPost(h *harness, in any) (int, map[string]any) {
	status, body, _ := h.post(h.api, "/v1/star-events", "", map[string]string{"Content-Type": "application/json"}, in)
	return status, body
}
func starManager(h *harness) func(string, any, *http.Cookie, string) *httptest.ResponseRecorder {
	router := h.relay.routes()
	return func(action string, body any, cookie *http.Cookie, origin string) *httptest.ResponseRecorder {
		raw, _ := json.Marshal(body)
		q := httptest.NewRequest("POST", "https://fanwai.xyz/manage/api/"+action, bytes.NewReader(raw))
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("Origin", origin)
		if cookie != nil {
			q.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		router.ServeHTTP(w, q)
		return w
	}
}
func TestStarRetryChangedContentAndOutOfOrderCancellation(t *testing.T) {
	h := setup(t)
	code, _ := h.pass("isolation", 10)
	before, _ := json.Marshal(h.relay.state)
	cfg, _ := json.Marshal(h.relay.cfg.get())
	in := starFixture()
	if status, body := starPost(h, in); status != 200 || body["received"] != true {
		t.Fatalf("save %d %v", status, body)
	}
	if status, _ := starPost(h, in); status != 200 {
		t.Fatal("retry was not acknowledged")
	}
	firstKey := starKey(in)
	conflict := in
	conflict.Action = "unsave"
	if status, _ := starPost(h, conflict); status != 409 {
		t.Fatal("same UUID mutation accepted")
	}
	cancel := starFixture()
	cancel.ID = "33333333-3333-4333-8333-333333333333"
	cancel.Sequence = 3
	cancel.Action = "unsave"
	cancel.Snapshot.Story.Body = "后来显示的另一份内容"
	if status, _ := starPost(h, cancel); status != 200 {
		t.Fatal("cancel", status)
	}
	late := starFixture()
	late.ID = "22222222-2222-4222-8222-222222222222"
	late.Sequence = 2
	late.HappenedAt = time.Now().Add(24 * time.Hour) // Clock skew cannot defeat the sequence.
	if status, _ := starPost(h, late); status != 200 {
		t.Fatal("late save", status)
	}
	data := h.relay.stars.data
	if len(data.Events) != 3 || len(data.Cases) != 2 {
		t.Fatal("retry/changed result versions", len(data.Events), len(data.Cases))
	}
	if data.Cases[firstKey].Snapshot.Story.Body != "当时屏幕上的故事" {
		t.Fatal("frozen result overwritten")
	}
	for _, e := range starLatest(data) {
		if e.Action != "unsave" || e.Sequence != 3 {
			t.Fatal("arrival order overwrote newer cancellation")
		}
	}
	if starSummary(data.Cases[firstKey], data.Events, starLatest(data))["activeInstallations"] != 0 {
		t.Fatal("cancel still active")
	}
	reloaded := newStarStore(h.relay.dataDir)
	if reloaded.loadErr != nil || len(reloaded.data.Events) != 3 {
		t.Fatal("restart lost transitions")
	}
	after, _ := json.Marshal(h.relay.state)
	afterCfg, _ := json.Marshal(h.relay.cfg.get())
	if !bytes.Equal(before, after) || !bytes.Equal(cfg, afterCfg) || h.used(code) != 0 || h.fake.chat != 0 || h.fake.search != 0 || h.fake.fetch != 0 || len(h.relay.feedback.cases) != 0 {
		t.Fatal("star touched trial/model/manual feedback")
	}
}
func TestStarManagementBestCasePermissionsAndPersistence(t *testing.T) {
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("u30-test-password"))
	h := setup(t)
	in := starFixture()
	starPost(h, in)
	call := starManager(h)
	key := starKey(in)
	for _, action := range []string{"star-list", "star-detail", "star-update"} {
		if call(action, map[string]any{"id": key}, nil, "https://fanwai.xyz").Code != 401 {
			t.Fatal("public management", action)
		}
	}
	login := call("login", map[string]string{"password": "u30-test-password"}, nil, "https://fanwai.xyz")
	if login.Code != 200 {
		t.Fatal("login")
	}
	cookie := login.Result().Cookies()[0]
	payload := map[string]any{"id": key, "status": "done", "internalNote": "已核对来源，可作评测案例", "bestCase": true}
	if call("star-update", payload, cookie, "https://evil.example").Code != 403 {
		t.Fatal("cross-origin write allowed")
	}
	response := call("star-update", payload, cookie, "https://fanwai.xyz")
	if response.Code != 200 {
		t.Fatal(response.Body.String())
	}
	var detail map[string]any
	json.Unmarshal(response.Body.Bytes(), &detail)
	if detail["bestCase"] != true || detail["reviewedAt"] == nil || detail["internalNote"] == "" {
		t.Fatal("missing reviewer decision")
	}
	stored := newStarStore(h.relay.dataDir).data.Cases[key]
	if !stored.BestCase || stored.Status != "done" || stored.InternalNote == "" {
		t.Fatal("review did not persist")
	}
	payload["bestCase"] = false
	if call("star-update", payload, cookie, "https://fanwai.xyz").Code != 200 || h.relay.stars.data.Cases[key].BestCase {
		t.Fatal("cannot unmark best")
	}
	listing := call("star-list", map[string]any{}, cookie, "https://fanwai.xyz")
	var list []map[string]any
	json.Unmarshal(listing.Body.Bytes(), &list)
	if len(list) != 1 || list[0]["saves"] != float64(1) || list[0]["activeInstallations"] != float64(1) {
		t.Fatal("summary", listing.Body.String())
	}
	if bytes.Contains(listing.Body.Bytes(), []byte(in.InstallationID)) {
		t.Fatal("raw install ID in export")
	}
}
func TestStarPrivacyStrictContractAndIndependentRateLimit(t *testing.T) {
	h := setup(t)
	in := starFixture()
	in.Context.Detail = "user@example.org sk-notrealkey123456 Bearer fixtureCredential1234 fw_testfixture123456"
	in.Context.Path[0].SourceURL = "https://user:pass@example.org/a?id=1&api_key=private#secret"
	in.Context.Sources[0].URL = "file:///private/local"
	if status, _ := starPost(h, in); status != 200 {
		t.Fatal("sanitization", status)
	}
	raw, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "star-feedback.json"))
	for _, secret := range []string{in.InstallationID, "user@example.org", "notrealkey123456", "fixtureCredential1234", "fw_testfixture123456", "api_key", "user:pass", "file:///"} {
		if bytes.Contains(raw, []byte(secret)) {
			t.Fatal("retained private data", secret)
		}
	}
	b, _ := json.Marshal(in)
	var extra map[string]any
	json.Unmarshal(b, &extra)
	extra["trialCode"] = "never-accept"
	if status, _ := starPost(h, extra); status != 400 {
		t.Fatal("unknown field accepted")
	}
	for n := 2; n <= 32; n++ {
		v := starFixture()
		v.ID = fmt.Sprintf("%08d-1111-4111-8111-111111111111", n)
		v.Sequence = int64(n)
		if status, _ := starPost(h, v); status != 200 {
			t.Fatal("star used manual quota", n, status)
		}
	}
	if status, _ := feedbackPost(h, feedbackFixture()); status != 200 {
		t.Fatal("stars exhausted manual quota")
	}
}
func TestStarRetentionAndCorruptFileFailClosed(t *testing.T) {
	h := setup(t)
	in := starFixture()
	starPost(h, in)
	s := h.relay.stars
	key := starKey(in)
	c := s.data.Cases[key]
	c.BestCase = true
	s.data.Cases[key] = c
	s.data.Events[0].ReceivedAt = time.Now().Add(-91 * 24 * time.Hour)
	s.sweep()
	if len(s.data.Events) != 0 || len(s.data.Cases) != 0 {
		t.Fatal("best flag bypassed retention")
	}
	file := filepath.Join(h.relay.dataDir, "star-feedback.json")
	raw := []byte("corrupt existing records")
	if err := os.WriteFile(file, raw, 0600); err != nil {
		t.Fatal(err)
	}
	h.relay.stars = newStarStore(h.relay.dataDir)
	if status, _ := starPost(h, in); status != 503 {
		t.Fatal("corrupt records overwritten")
	}
	kept, _ := os.ReadFile(file)
	if !bytes.Equal(raw, kept) {
		t.Fatal("file changed after load failure")
	}
}
func TestStarSwiftEncodedContract(t *testing.T) {
	file := os.Getenv("FANWAI_U30_SWIFT_FIXTURE")
	if file == "" {
		t.Skip("set FANWAI_U30_SWIFT_FIXTURE to the verified Swift encoder output")
	}
	raw, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	var in map[string]any
	if err = json.Unmarshal(raw, &in); err != nil {
		t.Fatal(err)
	}
	h := setup(t)
	if status, body := starPost(h, in); status != 200 {
		t.Fatalf("Swift receiver mismatch %d %v", status, body)
	}
	if len(h.relay.stars.data.Events) != 1 {
		t.Fatal("missing real Swift event")
	}
	for _, c := range h.relay.stars.data.Cases {
		if c.Context.Surface != "relation-map" || len(c.Context.Path) != 2 || c.Context.Path[1].Title != "收藏对象" {
			t.Fatal("Swift context lost")
		}
	}
}
