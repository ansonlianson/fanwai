package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// 0.5.47: a batch resent after a lost reply is stored once (event IDs), and identical lines that
// older apps already caused are counted once in the report.
func TestUsageResendIsCountedOnce(t *testing.T) {
	h := setup(t)
	now := time.Now()
	at := now.Add(-time.Hour).UTC().Format(time.RFC3339)
	batch := map[string]any{"schemaVersion": 1, "installationID": "cccccccc-cccc-4ccc-8ccc-cccccccccccc", "version": "0.5.47", "build": "68",
		"events": []map[string]any{
			{"id": "11111111-1111-4111-8111-111111111111", "name": "lookup_done", "at": at, "props": map[string]string{"result": "story"}},
			{"id": "22222222-2222-4222-8222-222222222222", "name": "story_read", "at": at},
		}}
	for i := 0; i < 3; i++ {
		if status, _, _ := h.post(h.api, "/v1/events", "", map[string]string{"Content-Type": "application/json"}, batch); status != 200 {
			t.Fatalf("send %d rejected: %d", i, status)
		}
	}
	lines := 0
	files, _ := os.ReadDir(filepath.Join(h.relay.dataDir, "events"))
	for _, f := range files {
		data, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "events", f.Name()))
		lines += strings.Count(string(data), "\n")
	}
	if lines != 2 {
		t.Fatalf("stored %d lines, want 2", lines)
	}
	// An older app (no IDs) resending: stored twice, reported once.
	old := map[string]any{"schemaVersion": 1, "installationID": "dddddddd-dddd-4ddd-8ddd-dddddddddddd", "version": "0.5.46", "build": "66",
		"events": []map[string]any{{"name": "lookup_done", "at": at, "props": map[string]string{"result": "cards"}}}}
	for i := 0; i < 2; i++ {
		h.post(h.api, "/v1/events", "", map[string]string{"Content-Type": "application/json"}, old)
	}
	report, err := h.relay.retention(now)
	if err != nil {
		t.Fatal(err)
	}
	if report.Outcomes["cards"] != 1 || report.Outcomes["story"] != 1 {
		t.Fatalf("outcomes %+v", report.Outcomes)
	}
}
