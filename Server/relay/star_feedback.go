package main

import (
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// Automatic collection signals have independent storage and rate limits. A
// saved work is a candidate; only an authenticated reviewer selects Best case.
type StarContext struct {
	Surface         string           `json:"surface"`
	OriginalID      string           `json:"originalID"`
	Root            *FeedbackWork    `json:"root,omitempty"`
	Path            []FeedbackWork   `json:"path"`
	Relation        string           `json:"relation"`
	Detail          string           `json:"detail"`
	StoryVisibility string           `json:"storyVisibility"`
	Sources         []FeedbackSource `json:"sources"`
}
type StarSubmission struct {
	SchemaVersion  int              `json:"schemaVersion"`
	ID             string           `json:"id"`
	InstallationID string           `json:"installationID"`
	Sequence       int64            `json:"sequence"`
	Action         string           `json:"action"`
	HappenedAt     time.Time        `json:"happenedAt"`
	Context        StarContext      `json:"context"`
	Snapshot       FeedbackSnapshot `json:"snapshot"`
}
type StarEvent struct {
	ID               string    `json:"id"`
	InstallationHash string    `json:"installationHash"`
	Sequence         int64     `json:"sequence"`
	Action           string    `json:"action"`
	HappenedAt       time.Time `json:"happenedAt"`
	ReceivedAt       time.Time `json:"receivedAt"`
	CaseID           string    `json:"caseID"`
	WorkID           string    `json:"workID"`
	Digest           string    `json:"digest"`
}
type StarCase struct {
	ID           string           `json:"id"`
	CreatedAt    time.Time        `json:"createdAt"`
	UpdatedAt    time.Time        `json:"updatedAt"`
	Status       string           `json:"status"`
	InternalNote string           `json:"internalNote"`
	BestCase     bool             `json:"bestCase"`
	ReviewedAt   *time.Time       `json:"reviewedAt,omitempty"`
	Snapshot     FeedbackSnapshot `json:"snapshot"`
	Context      StarContext      `json:"context"`
}
type starData struct {
	Cases  map[string]StarCase `json:"cases"`
	Events []StarEvent         `json:"events"`
}
type starStore struct {
	mu      sync.Mutex
	path    string
	data    starData
	limits  map[string][]time.Time
	loadErr error
}

func newStarStore(dir string) *starStore {
	s := &starStore{path: filepath.Join(dir, "star-feedback.json"), data: starData{Cases: map[string]StarCase{}, Events: []StarEvent{}}, limits: map[string][]time.Time{}}
	raw, e := os.ReadFile(s.path)
	if e == nil {
		s.loadErr = json.Unmarshal(raw, &s.data)
	} else if !os.IsNotExist(e) {
		s.loadErr = e
	}
	if s.data.Cases == nil {
		s.data.Cases = map[string]StarCase{}
	}
	return s
}
func (s *starStore) save(next starData) error {
	if s.loadErr != nil {
		return s.loadErr
	}
	raw, e := json.Marshal(next)
	if e != nil {
		return e
	}
	if len(raw) > 64<<20 {
		return errors.New("star capacity")
	}
	f, e := os.OpenFile(s.path+".tmp", os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0600)
	if e != nil {
		return e
	}
	if _, e = f.Write(raw); e == nil {
		e = f.Sync()
	}
	closeErr := f.Close()
	if e == nil {
		e = closeErr
	}
	if e == nil {
		e = os.Rename(s.path+".tmp", s.path)
	}
	if e != nil {
		_ = os.Remove(s.path + ".tmp")
		return e
	}
	s.data = next
	return nil
}
func (s *starStore) allow(key string, now time.Time, max int) bool {
	// Keep only a bounded hour of rate-limit hashes, never raw IPs on disk.
	if len(s.limits) > 4096 {
		for k, v := range s.limits {
			if len(v) == 0 || now.Sub(v[len(v)-1]) > time.Hour {
				delete(s.limits, k)
			}
		}
	}
	recent := []time.Time{}
	for _, at := range s.limits[key] {
		if now.Sub(at) < time.Hour {
			recent = append(recent, at)
		}
	}
	if len(recent) >= max {
		s.limits[key] = recent
		return false
	}
	if len(s.limits) >= 8192 {
		if _, ok := s.limits[key]; !ok {
			return false
		}
	}
	s.limits[key] = append(recent, now)
	return true
}
func (s *starStore) retained(now time.Time) starData {
	next := starData{Cases: map[string]StarCase{}, Events: []StarEvent{}}
	for _, e := range s.data.Events {
		if now.Sub(e.ReceivedAt) < 90*24*time.Hour {
			next.Events = append(next.Events, e)
			if c, ok := s.data.Cases[e.CaseID]; ok {
				next.Cases[c.ID] = c
			}
		}
	}
	return next
}
func sanitizeStar(in *StarSubmission) error {
	if in.SchemaVersion != 1 || !feedbackUUID.MatchString(in.ID) || !feedbackUUID.MatchString(in.InstallationID) || in.Sequence <= 0 || in.Sequence > 9007199254740991 || in.HappenedAt.IsZero() || (in.Action != "save" && in.Action != "unsave") {
		return errors.New("schema")
	}
	in.ID = strings.ToLower(in.ID)
	in.InstallationID = strings.ToLower(in.InstallationID)
	tmp := FeedbackSubmission{SchemaVersion: 1, ID: in.ID, InstallationID: in.InstallationID, SubmittedAt: in.HappenedAt, Snapshot: in.Snapshot}
	if e := sanitizeFeedback(&tmp); e != nil {
		return e
	}
	in.Snapshot = tmp.Snapshot
	c := &in.Context
	switch c.Surface {
	case "relation-map", "playback-options", "work-page", "collection", "other":
	default:
		return errors.New("surface")
	}
	switch c.StoryVisibility {
	case "shown", "notShown", "unknown":
	default:
		return errors.New("visibility")
	}
	if len(c.Path) > 16 || len(c.Sources) > 12 || utf8.RuneCountInString(c.Detail) > 2000 {
		return errors.New("size")
	}
	c.OriginalID = feedbackText(c.OriginalID, 240)
	c.Relation = feedbackText(c.Relation, 120)
	c.Detail = feedbackText(c.Detail, 2000)
	if c.Root != nil {
		sanitizeFeedbackWork(c.Root)
	}
	for i := range c.Path {
		sanitizeFeedbackWork(&c.Path[i])
	}
	for i := range c.Sources {
		v := &c.Sources[i]
		v.Title = feedbackText(v.Title, 500)
		v.URL = feedbackURL(v.URL)
		v.Quote = feedbackText(v.Quote, 2000)
	}
	return nil
}
func starKey(in StarSubmission) string {
	raw, _ := json.Marshal(struct {
		Result  string
		Context StarContext
	}{feedbackFingerprint(in.Snapshot), in.Context})
	return "star-" + hashToken(string(raw))[:32]
}
func (r *Relay) receiveStar(w http.ResponseWriter, q *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if q.Method != "POST" {
		fail(w, 405, "method", "请使用 POST")
		return
	}
	if !strings.HasPrefix(q.Header.Get("Content-Type"), "application/json") {
		fail(w, 415, "content", "请使用 JSON")
		return
	}
	if o := q.Header.Get("Origin"); o != "" && o != "https://fanwai.xyz" && o != "https://api.fanwai.xyz" {
		fail(w, 403, "origin", "不支持的来源")
		return
	}
	s := r.stars
	now := time.Now().UTC()
	ip := clientIP(q)
	if host, _, e := net.SplitHostPort(ip); e == nil {
		ip = host
	}
	s.mu.Lock()
	allowed := s.allow("ip:"+hashToken(ip), now, 1200)
	s.mu.Unlock()
	if !allowed {
		w.Header().Set("Retry-After", "3600")
		fail(w, 429, "limit", "请稍后同步")
		return
	}
	q.Body = http.MaxBytesReader(w, q.Body, 160<<10)
	var in StarSubmission
	dec := json.NewDecoder(q.Body)
	dec.DisallowUnknownFields()
	if dec.Decode(&in) != nil || dec.Decode(&struct{}{}) != io.EOF || sanitizeStar(&in) != nil {
		fail(w, 400, "input", "请更新后重试")
		return
	}
	raw, _ := json.Marshal(in)
	digest := hashToken(string(raw))
	install := hashToken(in.InstallationID)
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.loadErr != nil {
		fail(w, 503, "save", "收藏案例暂时无法保存")
		return
	}
	next := s.retained(now)
	for _, e := range next.Events {
		if e.ID == in.ID {
			if e.Digest != digest {
				fail(w, 409, "id", "事件编号重复")
				return
			}
			writeJSON(w, 200, map[string]any{"id": in.ID, "received": true})
			return
		}
		if e.InstallationHash == install && e.Sequence == in.Sequence {
			fail(w, 409, "sequence", "事件顺序重复")
			return
		}
	}
	if !s.allow("install:"+install, now, 300) {
		w.Header().Set("Retry-After", "3600")
		fail(w, 429, "limit", "请稍后同步")
		return
	}
	key := starKey(in)
	c, exists := next.Cases[key]
	if len(next.Events) >= 50000 || !exists && len(next.Cases) >= 4096 {
		fail(w, 503, "capacity", "收藏案例暂时无法保存")
		return
	}
	if !exists {
		c = StarCase{ID: key, CreatedAt: now, Status: "new", Snapshot: in.Snapshot, Context: in.Context}
	}
	c.UpdatedAt = now
	next.Cases[key] = c
	next.Events = append(next.Events, StarEvent{ID: in.ID, InstallationHash: install, Sequence: in.Sequence, Action: in.Action, HappenedAt: in.HappenedAt, ReceivedAt: now, CaseID: key, WorkID: in.Snapshot.Subject.ID, Digest: digest})
	if s.save(next) != nil {
		fail(w, 503, "save", "收藏案例暂时无法保存")
		return
	}
	writeJSON(w, 200, map[string]any{"id": in.ID, "received": true})
}
func starLatest(data starData) map[string]StarEvent {
	out := map[string]StarEvent{}
	for _, e := range data.Events {
		key := e.InstallationHash + "|" + e.WorkID
		if prior, ok := out[key]; !ok || e.Sequence > prior.Sequence {
			out[key] = e
		}
	}
	return out
}
func starSummary(c StarCase, events []StarEvent, latest map[string]StarEvent) map[string]any {
	saves, removes, active := 0, 0, 0
	for _, e := range events {
		if e.CaseID == c.ID {
			if e.Action == "save" {
				saves++
			} else {
				removes++
			}
		}
	}
	for _, e := range latest {
		if e.CaseID == c.ID && e.Action == "save" {
			active++
		}
	}
	return map[string]any{"id": c.ID, "kind": "star", "createdAt": c.CreatedAt, "updatedAt": c.UpdatedAt, "subject": c.Snapshot.Subject, "reasons": []string{}, "note": c.Context.Detail, "version": c.Snapshot.App.Version, "build": c.Snapshot.App.Build, "status": c.Status, "reports": saves + removes, "saves": saves, "removes": removes, "activeInstallations": active, "bestCase": c.BestCase, "context": c.Context}
}
func starDetail(c StarCase, data starData) map[string]any {
	result := starSummary(c, data.Events, starLatest(data))
	result["snapshot"] = c.Snapshot
	result["internalNote"] = c.InternalNote
	result["reviewedAt"] = c.ReviewedAt
	// Include transitions for this work, even when a later cancellation captured a
	// different result. Latest state follows sequence, never arrival or wall clock.
	events := []StarEvent{}
	for _, e := range data.Events {
		if e.WorkID == c.Snapshot.Subject.ID {
			events = append(events, e)
		}
	}
	sort.Slice(events, func(i, j int) bool {
		if events[i].InstallationHash == events[j].InstallationHash {
			return events[i].Sequence < events[j].Sequence
		}
		return events[i].InstallationHash < events[j].InstallationHash
	})
	result["events"] = events
	result["reports"] = []FeedbackRevision{}
	return result
}
func (r *Relay) manageStars(w http.ResponseWriter, q *http.Request, action string) {
	var in struct {
		ID           string `json:"id"`
		Status       string `json:"status"`
		InternalNote string `json:"internalNote"`
		BestCase     *bool  `json:"bestCase,omitempty"`
	}
	dec := json.NewDecoder(q.Body)
	dec.DisallowUnknownFields()
	if dec.Decode(&in) != nil || dec.Decode(&struct{}{}) != io.EOF {
		fail(w, 400, "input", "请检查输入")
		return
	}
	s := r.stars
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.loadErr != nil {
		fail(w, 503, "save", "收藏案例暂时无法读取")
		return
	}
	data := s.retained(time.Now().UTC())
	if action == "star-list" {
		list := []map[string]any{}
		latest := starLatest(data)
		for _, c := range data.Cases {
			list = append(list, starSummary(c, data.Events, latest))
		}
		sort.Slice(list, func(i, j int) bool { return list[i]["updatedAt"].(time.Time).After(list[j]["updatedAt"].(time.Time)) })
		writeJSON(w, 200, list)
		return
	}
	c, ok := data.Cases[in.ID]
	if !ok {
		fail(w, 404, "not_found", "没有这条收藏案例")
		return
	}
	if action == "star-update" {
		if in.Status != "new" && in.Status != "done" && in.Status != "wontfix" || utf8.RuneCountInString(in.InternalNote) > 2000 {
			fail(w, 400, "input", "请检查状态或备注")
			return
		}
		c.Status = in.Status
		c.InternalNote = feedbackText(in.InternalNote, 2000)
		if in.BestCase != nil {
			c.BestCase = *in.BestCase
			at := time.Now().UTC()
			c.ReviewedAt = &at
		}
		c.UpdatedAt = time.Now().UTC()
		data.Cases[c.ID] = c
		if s.save(data) != nil {
			fail(w, 503, "save", "暂时无法保存处理记录")
			return
		}
	}
	writeJSON(w, 200, starDetail(c, data))
}
func (s *starStore) sweep() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.loadErr != nil {
		return
	}
	next := s.retained(time.Now().UTC())
	if len(next.Events) != len(s.data.Events) {
		_ = s.save(next)
	}
}
