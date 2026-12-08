package main

import (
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
