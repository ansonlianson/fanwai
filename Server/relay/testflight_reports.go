package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

type tfCounts struct {
	Sessions int `json:"sessionCount"`
	Crashes  int `json:"crashCount"`
	Feedback int `json:"feedbackCount"`
}
type tfPerson struct {
	ID, Name, Email, Source, State string
	Builds                         []string
	Internal                       bool
	Week, Month                    *tfCounts
	Note                           tfNote
}
type tfNote struct {
	Label, Interview string
	Exclude          bool
}
type tfFeedback struct {
	ID, Kind, Tester, Email, Comment, Build, Device, OS, Created string
	Screens                                                      []string
}
type tfReports struct {
	rosterMu, feedbackMu, notesMu sync.Mutex
	roster                        []tfPerson
	feedback                      []tfFeedback
	rosterAt, feedbackAt          time.Time
}
type tfSnapshot[T any] struct {
	Rows    []T
	Updated time.Time
	Warning string
}

// Apple may return absolute pagination URLs. The shared client validates each origin before signing.
func tfPages[T any](ctx context.Context, c *ascClient, path string, consume func([]T, []tfIncluded)) error {
	seen := map[string]bool{}
	for path != "" {
		if seen[path] || len(seen) >= 300 {
			return errors.New("Apple 分页未完成")
		}
		seen[path] = true
		var page struct {
			Data     []T
			Included []tfIncluded
			Links    struct{ Next string }
		}
		if err := c.call(ctx, http.MethodGet, path, nil, &page); err != nil {
			return err
		}
		consume(page.Data, page.Included)
		path = page.Links.Next
	}
	return nil
}

type tfIncluded struct {
	ID, Type   string
	Attributes struct {
		Version         string
		IsInternalGroup bool
	}
}
type tfRef struct{ Data struct{ ID string } }
type tfTester struct {
	ID         string
	Attributes struct {
		Email, FirstName, LastName, State, InviteType string
		AppDevices                                    []struct{ AppBuildVersion string }
	}
}
type tfMetric struct {
	Dimensions struct{ BetaTesters tfRef }
	DataPoints []struct{ Values *tfCounts }
}

func (r *Relay) applePeople(ctx context.Context) ([]tfPerson, error) {
	path := "/v1/betaTesters?" + url.Values{"filter[apps]": {ascApp}, "limit": {"200"}}.Encode()
	people := map[string]*tfPerson{}
	err := tfPages(ctx, r.asc, path, func(data []tfTester, _ []tfIncluded) {
		for _, rec := range data {
			a := rec.Attributes
			p := &tfPerson{ID: rec.ID, Email: a.Email, Name: strings.TrimSpace(a.FirstName + " " + a.LastName), State: a.State, Source: a.InviteType}
			if a.InviteType == "PUBLIC_LINK" {
				p.Email = ""
				p.Name = ""
			}
			versions := map[string]bool{}
			for _, device := range a.AppDevices {
				if v := device.AppBuildVersion; v != "" && !versions[v] {
					p.Builds = append(p.Builds, v)
					versions[v] = true
				}
			}
			sort.Strings(p.Builds)
			people[p.ID] = p
		}
	})
	if err != nil {
		return nil, err
	}
	for _, period := range []string{"P7D", "P30D"} {
		path := "/v1/apps/" + ascApp + "/metrics/betaTesterUsages?" + url.Values{"period": {period}, "groupBy": {"betaTesters"}, "limit": {"200"}}.Encode()
		err = tfPages(ctx, r.asc, path, func(rows []tfMetric, _ []tfIncluded) {
			for _, m := range rows {
				p := people[m.Dimensions.BetaTesters.Data.ID]
				if p == nil || len(m.DataPoints) != 1 {
					continue
				}
				if period == "P7D" {
					p.Week = m.DataPoints[0].Values
				} else {
					p.Month = m.DataPoints[0].Values
				}
			}
		})
		if err != nil {
			return nil, err
		}
	}
	var internalGroups []string
	err = tfPages(ctx, r.asc, "/v1/apps/"+ascApp+"/betaGroups?limit=200", func(rows []tfIncluded, _ []tfIncluded) {
		for _, g := range rows {
			if g.Attributes.IsInternalGroup {
				internalGroups = append(internalGroups, g.ID)
			}
		}
	})
	if err != nil {
		return nil, err
	}
	for _, group := range internalGroups {
		err = tfPages(ctx, r.asc, "/v1/betaGroups/"+url.PathEscape(group)+"/betaTesters?limit=200", func(rows []tfTester, _ []tfIncluded) {
			for _, t := range rows {
				if p := people[t.ID]; p != nil {
					p.Internal = true
				}
			}
		})
		if err != nil {
			return nil, err
		}
	}
	rows := make([]tfPerson, 0, len(people))
	for _, p := range people {
		rows = append(rows, *p)
	}
	return rows, nil
}

// Match only direct invitations for this app. A conflicting ID or email leaves the record unlinked.
func matchApplicant(p tfPerson, entries []WaitlistEntry) (string, bool) {
	if p.Source == "PUBLIC_LINK" || p.Email == "" {
		return "", false
	}
	var match *WaitlistEntry
	for i := range entries {
		e := &entries[i]
		if e.Status != "approved" || !strings.EqualFold(strings.TrimSpace(e.Email), strings.TrimSpace(p.Email)) {
			continue
		}
		if v := e.Invitation; v != nil && ((v.TesterID != "" && v.TesterID != p.ID) || (v.AppID != "" && v.AppID != ascApp)) {
			continue
		}
		if match != nil {
			return "", false
		}
		match = e
	}
	if match == nil {
		return "", false
	}
	return match.Name, true
}

type tfSubmission struct {
	ID         string
	Attributes struct {
		Comment, Email, CreatedDate, DeviceModel, OSVersion string
		Screenshots                                         []struct{ URL string }
	}
	Relationships struct{ Tester, Build tfRef }
}

func (r *Relay) appleFeedback(ctx context.Context) ([]tfFeedback, error) {
	rows := []tfFeedback{}
	for _, kind := range []string{"Screenshot", "Crash"} {
		typ := "betaFeedback" + kind + "Submissions"
		query := url.Values{"include": {"build,tester"}, "fields[builds]": {"version"}, "fields[betaTesters]": {"inviteType"}, "limit": {"200"}, "sort": {"-createdDate"}}
		path := "/v1/apps/" + ascApp + "/" + typ + "?" + query.Encode()
		err := tfPages(ctx, r.asc, path, func(data []tfSubmission, included []tfIncluded) {
			builds := map[string]string{}
			for _, inc := range included {
				if inc.Type == "builds" {
					builds[inc.ID] = inc.Attributes.Version
				}
			}
			for _, s := range data {
				a := s.Attributes
				f := tfFeedback{ID: s.ID, Kind: kind, Tester: s.Relationships.Tester.Data.ID, Email: a.Email, Comment: a.Comment, Device: a.DeviceModel, OS: a.OSVersion, Created: a.CreatedDate, Build: builds[s.Relationships.Build.Data.ID]}
				for _, img := range a.Screenshots {
					u, err := url.Parse(img.URL)
					if err == nil && u.Scheme == "https" && u.Host != "" && u.User == nil {
						f.Screens = append(f.Screens, img.URL)
					}
				}
				rows = append(rows, f)
			}
		})
		if err != nil {
			return nil, err
		}
	}
	sort.SliceStable(rows, func(i, j int) bool { return rows[i].Created > rows[j].Created })
	return rows, nil
}
func cachedTF[T any](ctx context.Context, mu *sync.Mutex, rows *[]T, at *time.Time, load func(context.Context) ([]T, error)) (tfSnapshot[T], error) {
	mu.Lock()
	defer mu.Unlock()
	if at.IsZero() || time.Since(*at) > 3*time.Minute {
		data, err := load(ctx)
		if err != nil {
			if at.IsZero() {
				return tfSnapshot[T]{}, err
			}
			return tfSnapshot[T]{*rows, *at, err.Error()}, nil
		}
		*rows = data
		*at = time.Now()
	}
	return tfSnapshot[T]{*rows, *at, ""}, nil
}
func (r *Relay) tfNotes() (map[string]tfNote, error) {
	b, err := os.ReadFile(filepath.Join(r.dataDir, "testflight-notes.json"))
	n := map[string]tfNote{}
	if os.IsNotExist(err) {
		return n, nil
	}
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal(b, &n); err != nil || n == nil {
		return nil, errors.New("读取备注失败")
	}
	return n, nil
}
func (r *Relay) writeTFNote(id string, n tfNote) error {
	r.reports.notesMu.Lock()
	defer r.reports.notesMu.Unlock()
	notes, err := r.tfNotes()
	if err != nil {
		return err
	}
	notes[id] = n
	b, err := json.Marshal(notes)
	if err != nil {
		return err
	}
	path := filepath.Join(r.dataDir, "testflight-notes.json")
	if err = os.WriteFile(path+".tmp", b, 0600); err != nil {
		return err
	}
	return os.Rename(path+".tmp", path)
}
func (r *Relay) manageTFReports(w http.ResponseWriter, q *http.Request, action string) {
	if r.asc == nil || r.asc.problem != "" {
		fail(w, 503, "apple", "Apple 尚未连接")
		return
	}
	ctx, cancel := context.WithTimeout(q.Context(), 90*time.Second)
	defer cancel()
	state := &r.reports
	switch action {
	case "tf-people", "tf-note":
		snap, err := cachedTF(ctx, &state.rosterMu, &state.roster, &state.rosterAt, r.applePeople)
		if err != nil {
			fail(w, 503, "apple", err.Error())
			return
		}
		if action == "tf-note" {
			var v struct {
				ID   string
				Note tfNote
			}
			if json.NewDecoder(q.Body).Decode(&v) != nil || utf8.RuneCountInString(v.Note.Label) > 120 || !map[string]bool{"": true, "planned": true, "contacted": true, "done": true}[v.Note.Interview] {
				fail(w, 400, "input", "请检查备注")
				return
			}
			found := false
			for _, p := range snap.Rows {
				if p.ID == v.ID {
					found = true
					break
				}
			}
			if !found {
				fail(w, 404, "tester", "测试员不存在")
				return
			}
			if err := r.writeTFNote(v.ID, v.Note); err != nil {
				fail(w, 503, "save", "备注未保存")
				return
			}
			writeJSON(w, 200, map[string]bool{"ok": true})
			return
		}
		notes, err := r.tfNotes()
		if err != nil {
			fail(w, 503, "notes", "读取备注失败")
			return
		}
		r.waitlist.mu.Lock()
		entries := append([]WaitlistEntry(nil), r.waitlist.entries...)
		r.waitlist.mu.Unlock()
		snap.Rows = append([]tfPerson{}, snap.Rows...)
		for i, p := range snap.Rows {
			p.Note = notes[p.ID]
			if name, ok := matchApplicant(p, entries); ok {
				p.Source = "WAITLIST"
				p.Name = name
			}
			snap.Rows[i] = p
		}
		writeJSON(w, 200, snap)
	case "tf-feedback", "tf-crash":
		snap, err := cachedTF(ctx, &state.feedbackMu, &state.feedback, &state.feedbackAt, r.appleFeedback)
		if err != nil {
			fail(w, 503, "apple", err.Error())
			return
		}
		if action == "tf-feedback" {
			writeJSON(w, 200, snap)
			return
		}
		var in struct{ ID string }
		if json.NewDecoder(q.Body).Decode(&in) != nil {
			fail(w, 400, "input", "缺少反馈编号")
			return
		}
		for _, f := range snap.Rows {
			if f.Kind != "Crash" || f.ID != in.ID {
				continue
			}
			var d struct {
				Data struct{ Attributes struct{ LogText string } }
			}
			err := r.asc.call(ctx, "GET", "/v1/betaFeedbackCrashSubmissions/"+url.PathEscape(f.ID)+"/crashLog", nil, &d)
			if err != nil {
				var upstream *ascError
				if errors.As(err, &upstream) && upstream.status == http.StatusNotFound {
					writeJSON(w, 200, map[string]string{"text": "", "availability": "missing"})
					return
				}
				fail(w, 503, "apple", err.Error())
				return
			}
			writeJSON(w, 200, map[string]string{"text": d.Data.Attributes.LogText})
			return
		}
		fail(w, 404, "feedback", "没有这条崩溃提交")
	}
}
