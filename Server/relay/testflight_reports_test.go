package main

import (
	"net/http/httptest"
	"os"
	"testing"
)

func TestApplicantMatchRespectsInviteIdentity(t *testing.T) {
	p := tfPerson{ID: "tester-a", Source: "EMAIL", Email: "TEST@example.com"}
	e := WaitlistEntry{Name: "同名", Email: "test@example.com", Status: "approved", Invitation: &WaitlistInvite{AppID: ascApp, TesterID: p.ID}}
	if name, ok := matchApplicant(p, []WaitlistEntry{e}); !ok || name != e.Name {
		t.Fatal("verified invite not matched")
	}
	cases := []struct {
		name string
		edit func(*tfPerson, *WaitlistEntry)
	}{
		{"anonymous", func(p *tfPerson, e *WaitlistEntry) { p.Source = "PUBLIC_LINK" }},
		{"wrong id", func(p *tfPerson, e *WaitlistEntry) { p.ID = "tester-b" }},
		{"wrong email", func(p *tfPerson, e *WaitlistEntry) { p.Email = "other@example.com" }},
		{"pending", func(p *tfPerson, e *WaitlistEntry) { e.Status = "pending" }},
	}
	for _, c := range cases {
		other, entry := p, e
		c.edit(&other, &entry)
		if _, ok := matchApplicant(other, []WaitlistEntry{entry}); ok {
			t.Error(c.name)
		}
	}
}
func TestTFNotesReopenAndReadFailure(t *testing.T) {
	r := Relay{dataDir: t.TempDir()}
	n := tfNote{Label: "旧测试员", Interview: "planned"}
	if err := r.writeTFNote("tester-a", n); err != nil {
		t.Fatal(err)
	}
	reopened := Relay{dataDir: r.dataDir}
	m, err := reopened.tfNotes()
	if err != nil || m["tester-a"] != n {
		t.Fatal("note was lost", err)
	}
	if err = os.WriteFile(r.dataDir+"/testflight-notes.json", []byte("invalid"), 0600); err != nil {
		t.Fatal(err)
	}
	if err = r.writeTFNote("tester-b", tfNote{}); err == nil {
		t.Fatal("damaged notes got replaced")
	}
}
func TestTFReportActionsRequireLogin(t *testing.T) {
	h := setup(t)
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("test"))
	handler := h.relay.management()
	for _, action := range []string{"tf-people", "tf-feedback", "tf-note", "tf-crash"} {
		q := httptest.NewRequest("POST", "https://fanwai.xyz/manage/api/"+action, nil)
		q.Header.Set("Origin", "https://fanwai.xyz")
		q.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, q)
		if w.Code != 401 {
			t.Fatalf("%s %d", action, w.Code)
		}
	}
}
