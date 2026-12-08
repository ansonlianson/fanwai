package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

// Anonymous usage counts (0.5.45, anson 11-30 「留存统计：要做」). What an installation did —
// opened, looked a song up, read the story, followed a relation, came back — never which song,
// never a name, never an IP. Kept 90 days, like feedback.

type UsageEvent struct {
	// ID (0.5.47) lets a resent batch be recognised; older apps send none.
	ID    string            `json:"id,omitempty"`
	Name  string            `json:"name"`
	At    time.Time         `json:"at"`
	Props map[string]string `json:"props,omitempty"`
}

type UsageSubmission struct {
	SchemaVersion  int          `json:"schemaVersion"`
	InstallationID string       `json:"installationID"`
	Version        string       `json:"version"`
	Build          string       `json:"build"`
	Events         []UsageEvent `json:"events"`
}

type storedUsageEvent struct {
	Inst    string            `json:"i"`
	Name    string            `json:"n"`
	At      time.Time         `json:"t"`
	Version string            `json:"v"`
	Props   map[string]string `json:"p,omitempty"`
}

var usageEventNames = map[string]bool{
	"open": true, "lookup_start": true, "lookup_done": true, "story_read": true, "work_open": true,
	"map_open": true, "map_walk": true, "share": true, "star": true, "listen_elsewhere": true,
	"feedback": true, "update_seen": true,
}
var usageInstallation = regexp.MustCompile(`^[0-9a-fA-F-]{16,64}$`)
var usageMu sync.Mutex

// Event IDs already stored, so a batch resent after a lost reply is not counted twice. Kept in
// memory (bounded); exact duplicates that slip through a restart are dropped when reporting.
var usageSeen = map[string]time.Time{}

func usageAlreadySeen(key string, now time.Time) bool {
	if _, ok := usageSeen[key]; ok {
		return true
	}
	if len(usageSeen) > 50000 {
		for k, t := range usageSeen {
			if now.Sub(t) > 48*time.Hour {
				delete(usageSeen, k)
			}
		}
		if len(usageSeen) > 50000 {
			usageSeen = map[string]time.Time{}
		}
	}
	usageSeen[key] = now
	return false
}

func (r *Relay) usageDir() string { return filepath.Join(r.dataDir, "events") }

func validUsage(s *UsageSubmission, now time.Time) error {
	if s.SchemaVersion != 1 || !usageInstallation.MatchString(s.InstallationID) || len(s.Events) == 0 || len(s.Events) > 60 {
		return errors.New("shape")
	}
	if utf8.RuneCountInString(s.Version) > 20 || utf8.RuneCountInString(s.Build) > 12 {
		return errors.New("version")
	}
	for i := range s.Events {
		e := &s.Events[i]
		if !usageEventNames[e.Name] || e.At.Before(now.Add(-30*24*time.Hour)) || e.At.After(now.Add(24*time.Hour)) || len(e.Props) > 8 || len(e.ID) > 40 {
			return errors.New("event")
		}
		for k, v := range e.Props {
			if utf8.RuneCountInString(k) > 24 || utf8.RuneCountInString(v) > 40 {
				return errors.New("prop")
			}
		}
	}
	return nil
}

func (r *Relay) receiveEvents(w http.ResponseWriter, q *http.Request) {
	if q.Method != http.MethodPost {
		fail(w, 405, "method", "请使用 POST")
		return
	}
	q.Body = http.MaxBytesReader(w, q.Body, 48*1024)
	var s UsageSubmission
	if json.NewDecoder(q.Body).Decode(&s) != nil {
		fail(w, 400, "input", "格式不对")
		return
	}
	now := time.Now()
	if err := validUsage(&s, now); err != nil {
		fail(w, 400, "input", "格式不对")
		return
	}
	inst := hashToken("usage|" + strings.ToLower(s.InstallationID))[:24]
	if err := r.appendUsage(inst, s, now); err != nil {
		fail(w, 503, "save", "暂时无法保存")
		return
	}
	writeJSON(w, 200, map[string]any{"received": len(s.Events)})
}

func (r *Relay) appendUsage(inst string, s UsageSubmission, now time.Time) error {
	usageMu.Lock()
	defer usageMu.Unlock()
	dir := r.usageDir()
	if err := os.MkdirAll(dir, 0o750); err != nil {
		return err
	}
	byDay := map[string][]byte{}
	for _, e := range s.Events {
		if e.ID != "" && usageAlreadySeen(inst+"|"+e.ID, now) {
			continue
		}
		line, _ := json.Marshal(storedUsageEvent{Inst: inst, Name: e.Name, At: e.At.UTC(), Version: s.Version, Props: e.Props})
		day := e.At.In(time.Local).Format("2006-01-02")
		byDay[day] = append(append(byDay[day], line...), '\n')
	}
	for day, data := range byDay {
		f, err := os.OpenFile(filepath.Join(dir, day+".jsonl"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o640)
		if err != nil {
			return err
		}
		_, werr := f.Write(data)
		cerr := f.Close()
		if werr != nil {
			return werr
		}
		if cerr != nil {
			return cerr
		}
	}
	// Keep 90 days.
	entries, _ := os.ReadDir(dir)
	cutoff := now.AddDate(0, 0, -90).Format("2006-01-02")
	for _, entry := range entries {
		if name := strings.TrimSuffix(entry.Name(), ".jsonl"); name < cutoff {
			_ = os.Remove(filepath.Join(dir, entry.Name()))
		}
	}
	return nil
}

type retentionCohort struct {
	Day      string `json:"day"`
	Installs int    `json:"installs"`
	D1       int    `json:"d1"`
	D7       int    `json:"d7"`
	Back7    int    `json:"back7"`
	Age      int    `json:"age"` // whole days since that day: under 1 the next day is still to come, under 7 the week
}
type retentionLast struct {
	Inst       string   `json:"inst"`
	First      string   `json:"first"`
	Last       string   `json:"last"`
	Days       int      `json:"days"`
	Lookups    int      `json:"lookups"`
	Version    string   `json:"version"`
	LastSeen   []string `json:"lastSeen"`
	LastLookup string   `json:"lastLookup"` // failed | story | cards | empty | waiting | none | unknown
	Steps      []string `json:"steps"`      // the last few events in plain Chinese, oldest first
}
type retentionReport struct {
	Installs     int               `json:"installs"`
	Active7      int               `json:"active7"`
	LookedUp     int               `json:"lookedUp"`  // installations with a finished lookup
	ReadStory    int               `json:"readStory"` // installations that opened a story
	CameBack     int               `json:"cameBack"`  // installations seen on more than one day
	Cohorts      []retentionCohort `json:"cohorts"`
	Funnel       []map[string]any  `json:"funnel"`
	Outcomes     map[string]int    `json:"outcomes"`
	Entries      map[string]int    `json:"entries"`
	Churned      []retentionLast   `json:"churned"`
	ChurnedTotal int               `json:"churnedTotal"`
	ChurnedEnded map[string]int    `json:"churnedEnded"` // lastLookup -> installations, over all that went quiet
	Generated    time.Time         `json:"generated"`
}

// What an installation did, as anson reads it: 查歌 → 查到故事（等了 15–40 秒）→ 读故事.
func usageStep(e storedUsageEvent) string {
	p := e.Props
	switch e.Name {
	case "open":
		switch p["entry"] {
		case "island":
			return "从灵动岛打开"
		case "widget":
			return "从小组件打开"
		case "link":
			return "从链接打开"
		}
		return "打开番外"
	case "lookup_start":
		return "查歌"
	case "lookup_done":
		s := map[string]string{"failed": "查歌出错", "story": "查到故事", "cards": "只找到相关作品", "empty": "什么都没找到"}[p["result"]]
		if s == "" {
			s = "查完"
		}
		if t := usageWait(p["time"]); t != "" {
			s += "（" + t + "）"
		}
		return s
	case "story_read":
		if p["scope"] == "wider" {
			return "读故事（放宽范围）"
		}
		return "读故事"
	case "work_open":
		return "打开作品"
	case "map_open":
		return "打开线索"
	case "map_walk":
		if n := p["steps"]; n != "" {
			return "在线索里走了 " + n + " 步"
		}
		return "在线索里走"
	case "share":
		return "分享"
	case "star":
		if p["on"] == "0" {
			return "取消收藏"
		}
		return "收藏"
	case "listen_elsewhere":
		switch p["platform"] {
		case "netease":
			return "去网易云听"
		case "qq":
			return "去 QQ 音乐听"
		case "apple":
			return "去 Apple Music 听"
		}
		return "去别处听"
	case "feedback":
		return "提交反馈"
	case "update_seen":
		return "看了更新说明"
	}
	return e.Name
}

func usageWait(t string) string {
	switch {
	case t == "":
		return ""
	case t == "instant":
		return "马上出结果"
	case strings.HasPrefix(t, "<"):
		return "等了不到 " + strings.TrimSuffix(t[1:], "s") + " 秒"
	case strings.HasPrefix(t, ">"):
		return "等了 " + strings.TrimSuffix(t[1:], "s") + " 秒以上"
	}
	if a, b, ok := strings.Cut(strings.TrimSuffix(t, "s"), "-"); ok {
		return "等了 " + a + "–" + b + " 秒"
	}
	return ""
}

// Repeats in a row read as one step: 打开线索 ×4.
func usageSteps(events []storedUsageEvent) []string {
	var out []string
	var counts []int
	for _, e := range events {
		s := usageStep(e)
		if n := len(out); n > 0 && out[n-1] == s {
			counts[n-1]++
			continue
		}
		out, counts = append(out, s), append(counts, 1)
	}
	for i, n := range counts {
		if n > 1 {
			out[i] += " ×" + strconv.Itoa(n)
		}
	}
	return out
}

func describeUsage(e storedUsageEvent) string {
	text := e.Name
	keys := make([]string, 0, len(e.Props))
	for k := range e.Props {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		text += " " + k + "=" + e.Props[k]
	}
	return text
}

// Retention from the last 60 days of events, computed on demand (small data, no index).
func (r *Relay) retention(now time.Time) (retentionReport, error) {
	usageMu.Lock()
	defer usageMu.Unlock()
	type install struct {
		first, last string
		days        map[string]bool
		names       map[string]int
		version     string
		recent      []storedUsageEvent // the latest few by time, oldest first
		lastStart   time.Time
		lastDone    time.Time
		lastResult  string
	}
	installs := map[string]*install{}
	outcomes, entries := map[string]int{}, map[string]int{}
	for i := 59; i >= 0; i-- {
		day := now.AddDate(0, 0, -i).Format("2006-01-02")
		f, err := os.Open(filepath.Join(r.usageDir(), day+".jsonl"))
		if err != nil {
			continue
		}
		scanner := bufio.NewScanner(f)
		scanner.Buffer(make([]byte, 64*1024), 64*1024)
		seenLines := map[string]bool{}
		for scanner.Scan() {
			// Before 0.5.47 a resent batch was stored again: identical lines count once.
			raw := scanner.Text()
			if seenLines[raw] {
				continue
			}
			seenLines[raw] = true
			var e storedUsageEvent
			if json.Unmarshal(scanner.Bytes(), &e) != nil {
				continue
			}
			p := installs[e.Inst]
			if p == nil {
				p = &install{first: day, days: map[string]bool{}, names: map[string]int{}}
				installs[e.Inst] = p
			}
			if day < p.first {
				p.first = day
			}
			if day > p.last {
				p.last = day
			}
			p.days[day] = true
			p.names[e.Name]++
			p.version = e.Version
			// Batches arrive out of order; keep the latest few by when they happened.
			at := sort.Search(len(p.recent), func(i int) bool { return p.recent[i].At.After(e.At) })
			p.recent = append(p.recent, storedUsageEvent{})
			copy(p.recent[at+1:], p.recent[at:])
			p.recent[at] = e
			if len(p.recent) > 8 {
				p.recent = p.recent[len(p.recent)-8:]
			}
			if e.Name == "lookup_done" {
				outcomes[e.Props["result"]]++
				if !e.At.Before(p.lastDone) {
					p.lastDone, p.lastResult = e.At, e.Props["result"]
				}
			}
			if e.Name == "lookup_start" && e.At.After(p.lastStart) {
				p.lastStart = e.At
			}
			if e.Name == "open" && e.Props["entry"] != "" {
				entries[e.Props["entry"]]++
			}
		}
		_ = f.Close()
	}
	report := retentionReport{Installs: len(installs), Outcomes: outcomes, Entries: entries, Generated: now, ChurnedEnded: map[string]int{}}
	todayDate, _ := time.Parse("2006-01-02", now.Format("2006-01-02"))
	week := now.AddDate(0, 0, -6).Format("2006-01-02")
	cohorts := map[string]*retentionCohort{}
	steps := []string{"打开", "查过一首", "读了故事", "点开关联", "第二天以后又回来"}
	counts := make([]int, len(steps))
	for id, p := range installs {
		if p.last >= week {
			report.Active7++
		}
		first, _ := time.ParseInLocation("2006-01-02", p.first, time.Local)
		c := cohorts[p.first]
		if c == nil {
			c = &retentionCohort{Day: p.first}
			cohorts[p.first] = c
		}
		c.Installs++
		if day, err := time.Parse("2006-01-02", p.first); err == nil {
			c.Age = int(todayDate.Sub(day).Hours() / 24)
		}
		if p.names["lookup_done"] > 0 {
			report.LookedUp++
		}
		if p.names["story_read"] > 0 {
			report.ReadStory++
		}
		if len(p.days) > 1 {
			report.CameBack++
		}
		if p.days[first.AddDate(0, 0, 1).Format("2006-01-02")] {
			c.D1++
		}
		if p.days[first.AddDate(0, 0, 7).Format("2006-01-02")] {
			c.D7++
		}
		back := false
		for d := 1; d <= 7; d++ {
			if p.days[first.AddDate(0, 0, d).Format("2006-01-02")] {
				back = true
			}
		}
		if back {
			c.Back7++
		}
		counts[0]++
		if p.names["lookup_done"] > 0 {
			counts[1]++
			if p.names["story_read"] > 0 {
				counts[2]++
				if p.names["work_open"]+p.names["map_walk"] > 0 {
					counts[3]++
					if len(p.days) > 1 {
						counts[4]++
					}
				}
			}
		}
		// Gone quiet: first seen at least 3 days ago and nothing for 3 days.
		if p.last <= now.AddDate(0, 0, -3).Format("2006-01-02") {
			last := retentionLast{Inst: id[:8], First: p.first, Last: p.last, Days: len(p.days), Lookups: p.names["lookup_done"], Version: p.version}
			for _, e := range p.recent {
				last.LastSeen = append(last.LastSeen, e.At.In(time.Local).Format("01-02 15:04")+" "+describeUsage(e))
			}
			last.Steps = usageSteps(p.recent)
			switch {
			case p.lastStart.IsZero() && p.lastDone.IsZero():
				last.LastLookup = "none"
			case p.lastStart.After(p.lastDone):
				last.LastLookup = "waiting"
			case p.lastResult == "":
				last.LastLookup = "unknown"
			default:
				last.LastLookup = p.lastResult
			}
			report.ChurnedTotal++
			report.ChurnedEnded[last.LastLookup]++
			report.Churned = append(report.Churned, last)
		}
	}
	for _, c := range cohorts {
		report.Cohorts = append(report.Cohorts, *c)
	}
	sort.Slice(report.Cohorts, func(i, j int) bool { return report.Cohorts[i].Day > report.Cohorts[j].Day })
	if len(report.Cohorts) > 30 {
		report.Cohorts = report.Cohorts[:30]
	}
	// Problems first (出错, 没等到结果, 没查过), then the most recent.
	rank := map[string]int{"failed": 0, "waiting": 1, "none": 2, "empty": 3, "cards": 4, "unknown": 5, "story": 6}
	sort.Slice(report.Churned, func(i, j int) bool {
		a, b := report.Churned[i], report.Churned[j]
		if rank[a.LastLookup] != rank[b.LastLookup] {
			return rank[a.LastLookup] < rank[b.LastLookup]
		}
		if a.Last != b.Last {
			return a.Last > b.Last
		}
		return a.Inst < b.Inst
	})
	if len(report.Churned) > 50 {
		report.Churned = report.Churned[:50]
	}
	for i, name := range steps {
		report.Funnel = append(report.Funnel, map[string]any{"step": name, "installs": counts[i]})
	}
	return report, nil
}

func (r *Relay) manageRetention(w http.ResponseWriter) {
	report, err := r.retention(time.Now())
	if err != nil {
		fail(w, 503, "read", "暂时无法读取")
		return
	}
	writeJSON(w, 200, report)
}
