package main

import (
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestRetentionNamesWhatLostDevicesDidLast(t *testing.T) {
	h := setup(t)
	now := time.Now()
	day := func(d int, minute int) string {
		return now.AddDate(0, 0, -d).Add(time.Duration(minute) * time.Minute).UTC().Format(time.RFC3339)
	}
	send := func(inst string, events []map[string]any) {
		t.Helper()
		batch := map[string]any{"schemaVersion": 1, "installationID": inst, "version": "0.5.67", "build": "88", "events": events}
		if status, out, _ := h.post(h.api, "/v1/events", "", map[string]string{"Content-Type": "application/json"}, batch); status != 200 {
			t.Fatalf("events: %d %v", status, out)
		}
	}
	// Failed on the last lookup, five days ago. The batch arrives out of order.
	send("11111111-1111-4111-8111-111111111111", []map[string]any{
		{"name": "lookup_done", "at": day(5, 2), "props": map[string]string{"result": "failed", "time": "15-40s"}},
		{"name": "open", "at": day(5, 0), "props": map[string]string{"entry": "island"}},
		{"name": "lookup_start", "at": day(5, 1)},
	})
	// Never looked anything up: walked the map and left.
	send("22222222-2222-4222-8222-222222222222", []map[string]any{
		{"name": "map_open", "at": day(4, 0)}, {"name": "map_open", "at": day(4, 1)}, {"name": "map_open", "at": day(4, 2)},
		{"name": "map_walk", "at": day(4, 3), "props": map[string]string{"steps": "2"}},
	})
	// Found a story, then started another lookup and did not wait for it.
	send("33333333-3333-4333-8333-333333333333", []map[string]any{
		{"name": "lookup_start", "at": day(6, 0)},
		{"name": "lookup_done", "at": day(6, 1), "props": map[string]string{"result": "story", "time": "<15s"}},
		{"name": "story_read", "at": day(6, 2), "props": map[string]string{"scope": "wider"}},
		{"name": "listen_elsewhere", "at": day(5, 0), "props": map[string]string{"platform": "netease"}},
		{"name": "lookup_start", "at": day(5, 1)},
	})
	// Came back the next day and today: not lost.
	send("44444444-4444-4444-8444-444444444444", []map[string]any{
		{"name": "open", "at": day(1, 0)}, {"name": "lookup_done", "at": day(1, 1), "props": map[string]string{"result": "cards"}},
		{"name": "open", "at": day(0, -1)},
	})
	r, err := h.relay.retention(now)
	if err != nil {
		t.Fatal(err)
	}
	if r.Installs != 4 || r.LookedUp != 3 || r.ReadStory != 1 || r.CameBack != 2 || r.ChurnedTotal != 3 {
		t.Fatalf("totals %+v", r)
	}
	if r.ChurnedEnded["failed"] != 1 || r.ChurnedEnded["none"] != 1 || r.ChurnedEnded["waiting"] != 1 {
		t.Fatalf("ended %+v", r.ChurnedEnded)
	}
	got := map[string]retentionLast{}
	for _, c := range r.Churned {
		got[c.LastLookup] = c
	}
	if r.Churned[0].LastLookup != "failed" || r.Churned[1].LastLookup != "waiting" || r.Churned[2].LastLookup != "none" {
		t.Fatalf("order: problems first %+v", r.Churned)
	}
	want := map[string]string{
		"failed":  "从灵动岛打开 → 查歌 → 查歌出错（等了 15–40 秒）",
		"none":    "打开线索 ×3 → 在线索里走了 2 步",
		"waiting": "查歌 → 查到故事（等了不到 15 秒） → 读故事（放宽范围） → 去网易云听 → 查歌",
	}
	for k, steps := range want {
		if s := strings.Join(got[k].Steps, " → "); s != steps {
			t.Errorf("%s: %q", k, s)
		}
	}
	ages := map[int]bool{}
	for _, c := range r.Cohorts {
		ages[c.Age] = true
	}
	if !ages[1] || !ages[4] || !ages[5] || !ages[6] {
		t.Fatalf("cohort ages %+v", r.Cohorts)
	}
}

// 12-10: the series behind the retention charts — daily / weekly active, the N-day table and
// the curve over new devices (the first data day holds devices from before the statistics).
func TestRetentionSeriesAndCurve(t *testing.T) {
	h := setup(t)
	y, m, d := time.Now().Date()
	noon := time.Date(y, m, d, 12, 0, 0, 0, time.Local)
	at := func(days int) string { return noon.AddDate(0, 0, -days).UTC().Format(time.RFC3339) }
	send := func(inst string, days ...int) {
		t.Helper()
		var events []map[string]any
		for _, n := range days {
			events = append(events, map[string]any{"name": "open", "at": at(n)})
		}
		batch := map[string]any{"schemaVersion": 1, "installationID": inst, "version": "0.5.70", "build": "97", "events": events}
		if status, out, _ := h.post(h.api, "/v1/events", "", map[string]string{"Content-Type": "application/json"}, batch); status != 200 {
			t.Fatalf("events: %d %v", status, out)
		}
	}
	send("aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", 6)    // first data day: from before the statistics
	send("bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", 5, 4) // back on day 1
	send("cccccccc-cccc-4ccc-8ccc-cccccccccccc", 5, 0) // back on day 5
	send("dddddddd-dddd-4ddd-8ddd-dddddddddddd", 1, 0) // back on day 1, today
	r, err := h.relay.retention(noon)
	if err != nil {
		t.Fatal(err)
	}
	day := func(n int) string { return noon.AddDate(0, 0, -n).Format("2006-01-02") }
	if r.DataSince != day(6) || len(r.Daily) != 7 || !r.Daily[0].Prestats || r.Daily[0].Active != 1 {
		t.Fatalf("daily %+v since %s", r.Daily, r.DataSince)
	}
	if last := r.Daily[6]; last.Day != day(0) || last.Active != 2 || last.New != 0 || last.Weekly != 4 {
		t.Fatalf("today %+v", last)
	}
	if one := r.Daily[5]; one.Active != 1 || one.New != 1 || one.Weekly != 4 {
		t.Fatalf("yesterday %+v", one)
	}
	cohort := map[string]retentionCohort{}
	for _, c := range r.Cohorts {
		cohort[c.Day] = c
	}
	value := func(p *int) string {
		if p == nil {
			return "-"
		}
		return strconv.Itoa(*p)
	}
	row := func(c retentionCohort) string {
		var parts []string
		for _, p := range c.Retained {
			parts = append(parts, value(p))
		}
		return strings.Join(parts, " ")
	}
	// Day N counts only once it is over: today's day 5 (C) and day 1 (D) are not in yet.
	if c := cohort[day(5)]; c.Installs != 2 || c.Prestats || row(c) != "1 0 0 0 - - - - -" {
		t.Fatalf("cohort day 5: %+v %s", c, row(c))
	}
	if c := cohort[day(1)]; row(c) != "- - - - - - - - -" {
		t.Fatalf("cohort day 1: %s", row(c))
	}
	if !cohort[day(6)].Prestats {
		t.Fatal("first data day not marked")
	}
	want := []retentionPoint{{0, 3, 3}, {1, 2, 1}, {2, 2, 0}, {3, 2, 0}, {4, 2, 0}}
	if len(r.Curve) != len(want) {
		t.Fatalf("curve %+v", r.Curve)
	}
	for i, p := range want {
		if r.Curve[i] != p {
			t.Fatalf("curve[%d] %+v want %+v", i, r.Curve[i], p)
		}
	}
}
