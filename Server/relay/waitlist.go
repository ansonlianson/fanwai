package main

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

// 申请测试 from the homepage (0.5.68). Kept only to send the TestFlight invite: name, email,
// listening platform and an optional note. No IP is stored; its hash lives in memory for an hour.
// Since 12-10 also where the person heard of 番外, in their own words (anson 12-10: 「先暂时用输入的
// 方式让用户自己写」), and the link they arrived by (a ?from= tag or the referring site's host), so
// anson can see which channels bring people.

const (
	waitlistOrigin  = "https://fanwai.xyz"
	waitlistPerHour = 5
	waitlistMax     = 5000
)

type WaitlistEntry struct {
	ID         string          `json:"id"`
	Created    time.Time       `json:"created"`
	Name       string          `json:"name"`
	Email      string          `json:"email"`
	Platform   string          `json:"platform"`
	Note       string          `json:"note"`
	Source     string          `json:"source,omitempty"` // where they heard of 番外, as they wrote it; empty before 12-10
	Ref        string          `json:"ref,omitempty"`    // first link they arrived by: ?from= tag or referring host
	Status     string          `json:"status"`           // pending | approved | declined
	DecidedAt  *time.Time      `json:"decidedAt,omitempty"`
	Invitation *WaitlistInvite `json:"invitation,omitempty"`
}

type waitlistStore struct {
	path    string
	mu      sync.Mutex
	entries []WaitlistEntry
	limits  map[string][]time.Time
	loadErr error
}

var waitlistEmail = regexp.MustCompile(`^[^\s@<>()",;:]+@[^\s@<>()",;:]+\.[^\s@<>()",;:]{2,}$`)
var waitlistPlatforms = map[string]bool{"apple": true, "qq": true, "netease": true, "other": true}

// Typed text keeps no line breaks, control or invisible formatting characters (zero-width,
// text-direction overrides), so it reads the same in the admin as it was meant.
func plainText(s string) string {
	return strings.TrimSpace(strings.Map(func(r rune) rune {
		if r == '\n' || r == '\r' || r == '\t' {
			return ' '
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
			return -1
		}
		return r
	}, s))
}

// A ref is a short tag or host name; anything outside letters, digits and . _ - : / is dropped.
func cleanRef(s string) string {
	var b strings.Builder
	for _, c := range strings.TrimSpace(s) {
		if c < 128 && (c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || strings.ContainsRune("._-:/", c)) {
			b.WriteRune(c)
		}
		if b.Len() >= 80 {
			break
		}
	}
	return b.String()
}

func newWaitlistStore(dir string) *waitlistStore {
	s := &waitlistStore{path: filepath.Join(dir, "waitlist.json"), entries: []WaitlistEntry{}, limits: map[string][]time.Time{}}
	b, err := os.ReadFile(s.path)
	if err == nil {
		s.loadErr = json.Unmarshal(b, &s.entries)
	} else if !os.IsNotExist(err) {
		s.loadErr = err
	}
	if s.entries == nil {
		s.entries = []WaitlistEntry{}
	}
	return s
}

// Lock held. The same write-then-rename as feedback.json: a reply means it is on disk.
func (s *waitlistStore) save() error {
	if s.loadErr != nil {
		return s.loadErr
	}
	b, err := json.MarshalIndent(s.entries, "", " ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp, s.path)
	}
	if err != nil {
		_ = os.Remove(tmp)
	}
	return err
}

func waitlistCORS(w http.ResponseWriter, q *http.Request) bool {
	w.Header().Set("Vary", "Origin")
	origin := q.Header.Get("Origin")
	if origin == "" {
		return true
	}
	if origin != waitlistOrigin {
		return false
	}
	w.Header().Set("Access-Control-Allow-Origin", waitlistOrigin)
	w.Header().Set("Access-Control-Allow-Methods", "POST, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
	w.Header().Set("Access-Control-Max-Age", "86400")
	return true
}

type waitlistInput struct {
	Name     string `json:"name"`
	Email    string `json:"email"`
	Platform string `json:"platform"`
	Note     string `json:"note"`
	Source   string `json:"source"`
	Ref      string `json:"ref"`
}

func (in *waitlistInput) clean() string {
	in.Name = strings.TrimSpace(in.Name)
	in.Email = strings.ToLower(strings.TrimSpace(in.Email))
	in.Platform = strings.TrimSpace(in.Platform)
	in.Note = strings.TrimSpace(in.Note)
	in.Source = plainText(in.Source)
	in.Ref = cleanRef(in.Ref)
	switch {
	case in.Name == "" || utf8.RuneCountInString(in.Name) > 40 || strings.ContainsAny(in.Name, "\r\n"):
		return "称呼要填，最多 40 个字"
	case len(in.Email) > 254 || !waitlistEmail.MatchString(in.Email):
		return "邮箱格式不对"
	case !waitlistPlatforms[in.Platform]:
		return "请选平时用什么听歌"
	case utf8.RuneCountInString(in.Note) > 300:
		return "想说的话最多 300 字"
	// Optional for the relay: a page loaded before 12-10 sends no source and must still work.
	case utf8.RuneCountInString(in.Source) > 40:
		return "「从哪里知道番外」最多写 40 个字"
	}
	return ""
}

func (r *Relay) receiveWaitlist(w http.ResponseWriter, q *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if !waitlistCORS(w, q) {
		fail(w, 403, "origin", "不支持的来源")
		return
	}
	if q.Method == http.MethodOptions {
		w.WriteHeader(204)
		return
	}
	if q.Method != http.MethodPost {
		fail(w, 405, "bad_request", "只接受 POST")
		return
	}
	if !strings.HasPrefix(q.Header.Get("Content-Type"), "application/json") {
		fail(w, 415, "bad_request", "请使用 JSON")
		return
	}
	var in waitlistInput
	if json.NewDecoder(io.LimitReader(q.Body, 8192)).Decode(&in) != nil {
		fail(w, 400, "bad_request", "请求格式不对")
		return
	}
	if problem := in.clean(); problem != "" {
		fail(w, 400, "bad_request", problem)
		return
	}
	s := r.waitlist
	ip := hashToken("waitlist|" + clientIP(q))
	now := time.Now()
	s.mu.Lock()
	defer s.mu.Unlock()
	s.limits[ip] = within(s.limits[ip], time.Hour)
	if len(s.limits[ip]) >= waitlistPerHour {
		fail(w, 429, "rate_limited", "提交太频繁，请稍后再试")
		return
	}
	if len(s.limits) > 4096 {
		for k, times := range s.limits {
			if len(within(times, time.Hour)) == 0 {
				delete(s.limits, k)
			}
		}
	}
	s.limits[ip] = append(s.limits[ip], now)
	before := append([]WaitlistEntry(nil), s.entries...)
	found := false
	for i := range s.entries {
		if s.entries[i].Email == in.Email {
			e := &s.entries[i]
			e.Name, e.Platform, e.Note = in.Name, in.Platform, in.Note
			if in.Source != "" {
				e.Source = in.Source
			}
			if e.Ref == "" {
				e.Ref = in.Ref // the first link they came by
			}
			found = true
		}
	}
	if !found {
		if len(s.entries) >= waitlistMax {
			fail(w, 503, "full", "申请太多了，请稍后再试")
			return
		}
		id := usageID()
		if id == "" {
			fail(w, 503, "unavailable", "暂时无法保存，请稍后再试")
			return
		}
		s.entries = append(s.entries, WaitlistEntry{ID: strings.Replace(id, "FWU-", "WL-", 1), Created: now, Name: in.Name,
			Email: in.Email, Platform: in.Platform, Note: in.Note, Source: in.Source, Ref: in.Ref, Status: "pending"})
	}
	if err := s.save(); err != nil {
		s.entries = before
		fail(w, 503, "save", "暂时无法保存，请稍后再试")
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (r *Relay) waitlistAdmin(mux *http.ServeMux) {
	r.inviteAdmin(mux)
	mux.HandleFunc("/admin/waitlist", func(w http.ResponseWriter, q *http.Request) {
		s := r.waitlist
		s.mu.Lock()
		list := append([]WaitlistEntry(nil), s.entries...)
		s.mu.Unlock()
		sort.SliceStable(list, func(i, j int) bool { return list[i].Created.After(list[j].Created) })
		writeJSON(w, 200, map[string]any{"entries": list, "testflightURL": r.cfg.get().TestflightURL, "invitationReady": r.asc != nil && r.asc.problem == ""})
	})
	mux.HandleFunc("/admin/waitlist-update", func(w http.ResponseWriter, q *http.Request) {
		var b struct {
			ID     string `json:"id"`
			Status string `json:"status"`
		}
		if json.NewDecoder(io.LimitReader(q.Body, 4096)).Decode(&b) != nil || (b.Status != "pending" && b.Status != "approved" && b.Status != "declined") {
			fail(w, 400, "input", "请检查输入")
			return
		}
		entry, err := r.decideWaitlist(b.ID, b.Status)
		if errors.Is(err, os.ErrNotExist) {
			fail(w, 404, "not_found", "没有这条申请")
			return
		}
		if err != nil {
			fail(w, 503, "save", "没有保存成功，请重试")
			return
		}
		writeJSON(w, 200, entry)
	})
	// Deletion on request (the privacy page promises it). Loopback only: `fanwai forget <邮箱>`.
	mux.HandleFunc("/admin/waitlist-delete", func(w http.ResponseWriter, q *http.Request) {
		var b struct {
			Email string `json:"email"`
		}
		if json.NewDecoder(io.LimitReader(q.Body, 4096)).Decode(&b) != nil || strings.TrimSpace(b.Email) == "" {
			fail(w, 400, "input", "请写邮箱")
			return
		}
		email := strings.ToLower(strings.TrimSpace(b.Email))
		s := r.waitlist
		s.mu.Lock()
		defer s.mu.Unlock()
		before := s.entries
		kept := make([]WaitlistEntry, 0, len(s.entries))
		for _, e := range s.entries {
			if e.Email != email {
				kept = append(kept, e)
			}
		}
		if len(kept) == len(before) {
			fail(w, 404, "not_found", "没有这个邮箱的申请")
			return
		}
		s.entries = kept
		if err := s.save(); err != nil {
			s.entries = before
			fail(w, 503, "save", "没有保存成功，请重试")
			return
		}
		writeJSON(w, 200, map[string]any{"deleted": len(before) - len(kept)})
	})
}

func (r *Relay) decideWaitlist(id, status string) (WaitlistEntry, error) {
	s := r.waitlist
	s.mu.Lock()
	defer s.mu.Unlock()
	for i := range s.entries {
		if s.entries[i].ID != id {
			continue
		}
		old := s.entries[i]
		if old.Invitation != nil && inviteBusy(old.Invitation.Status) {
			return WaitlistEntry{}, errors.New("邀请正在处理中")
		}
		e := &s.entries[i]
		e.Status = status
		if status == "pending" {
			e.DecidedAt = nil
		} else {
			now := time.Now()
			e.DecidedAt = &now
		}
		if err := s.save(); err != nil {
			s.entries[i] = old
			return WaitlistEntry{}, err
		}
		return *e, nil
	}
	return WaitlistEntry{}, os.ErrNotExist
}
