package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type ascFixture struct {
	mu                               sync.Mutex
	exists, member                   bool
	state                            string
	creates, joins, sends, failWrite int
	badGroup                         bool
}

func setupASC(t *testing.T) (*Relay, *ascFixture) {
	t.Helper()
	r := setup(t).relay
	f := &ascFixture{}
	k, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, q *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		parts := strings.Split(strings.TrimPrefix(q.Header.Get("Authorization"), "Bearer "), ".")
		if len(parts) != 3 {
			t.Error("missing JWT")
			w.WriteHeader(401)
			return
		}
		signature, _ := base64.RawURLEncoding.DecodeString(parts[2])
		if len(signature) != 64 {
			t.Error("ES256 signature length")
		}
		resource := func() map[string]any {
			return map[string]any{"type": "betaTesters", "id": "tester1", "attributes": map[string]string{"email": "listener@example.com", "state": f.state}}
		}
		if q.Method == "POST" && f.failWrite != 0 {
			status := f.failWrite
			f.failWrite = 0
			if status >= 500 {
				f.exists = true
				f.member = true
				f.state = "INVITED"
			}
			w.WriteHeader(status)
			return
		}
		switch {
		case q.Method == "GET" && strings.HasPrefix(q.URL.Path, "/v1/betaGroups/"):
			app := ascApp
			if f.badGroup {
				app = "other-app"
			}
			json.NewEncoder(w).Encode(map[string]any{"data": map[string]any{"id": ascGroup, "attributes": map[string]bool{"isInternalGroup": false}, "relationships": map[string]any{"app": map[string]any{"data": map[string]string{"id": app}}}}})
		case q.Method == "GET" && q.URL.Path == "/v1/betaTesters":
			rows := []any{}
			if f.exists {
				row := resource()
				if q.URL.Query().Get("filter[apps]") != ascApp {
					row["attributes"].(map[string]string)["state"] = ""
				}
				rows = append(rows, row)
			}
			json.NewEncoder(w).Encode(map[string]any{"data": rows})
		case q.Method == "GET" && q.URL.Path == "/v1/betaTesters/tester1/betaGroups":
			rows := []any{}
			if f.member {
				rows = append(rows, map[string]string{"id": ascGroup})
			}
			json.NewEncoder(w).Encode(map[string]any{"data": rows})
		case q.Method == "POST" && q.URL.Path == "/v1/betaTesters":
			f.creates++
			f.exists = true
			f.member = true
			f.state = "INVITED"
			json.NewEncoder(w).Encode(map[string]any{"data": resource()})
		case q.Method == "POST" && q.URL.Path == "/v1/betaGroups/"+ascGroup+"/relationships/betaTesters":
			f.joins++
			f.member = true
			f.state = "INVITED"
			w.WriteHeader(204)
		case q.Method == "POST" && q.URL.Path == "/v1/betaTesterInvitations":
			f.sends++
			f.state = "INVITED"
			w.WriteHeader(201)
		default:
			t.Errorf("unexpected API %s %s", q.Method, q.URL.Path)
			w.WriteHeader(404)
		}
	}))
	t.Cleanup(web.Close)
	r.asc = &ascClient{key: k, issuer: "issuer", keyID: "key", http: web.Client(), base: web.URL}
	r.waitlist.entries = []WaitlistEntry{{ID: "WL-1", Email: "listener@example.com", Name: "听众", Status: "pending", Created: time.Now()}}
	return r, f
}
func runInvite(t *testing.T, r *Relay, mode string) WaitlistInvite {
	t.Helper()
	n, err := r.queueInvites([]string{"WL-1"}, mode)
	if err != nil || n != 1 {
		t.Fatalf("queue %d %v", n, err)
	}
	r.waitlist.mu.Lock()
	e := r.waitlist.entries[0]
	r.waitlist.mu.Unlock()
	r.processInvite(context.Background(), e)
	return *r.waitlist.entries[0].Invitation
}
func TestASCInviteCreatesOnceAndPersists(t *testing.T) {
	r, f := setupASC(t)
	v := runInvite(t, r, "invite")
	if v.Status != "invited" || v.TesterID != "tester1" || f.creates != 1 || f.sends != 0 {
		t.Fatalf("invite %#v creates %d sends %d", v, f.creates, f.sends)
	}
	if n, err := r.queueInvites([]string{"WL-1"}, "invite"); n != 0 || err != nil {
		t.Fatal(n, err)
	}
	reloaded := newWaitlistStore(r.dataDir)
	if len(reloaded.entries) != 1 || reloaded.entries[0].Status != "approved" || reloaded.entries[0].Invitation.Status != "invited" {
		t.Fatal("lost persistent result")
	}
}
func TestASCExistingJoinAndNotInvited(t *testing.T) {
	for _, member := range []bool{false, true} {
		t.Run(map[bool]string{false: "join", true: "send"}[member], func(t *testing.T) {
			r, f := setupASC(t)
			f.exists = true
			f.member = member
			f.state = "NOT_INVITED"
			v := runInvite(t, r, "invite")
			if v.Status != "invited" || f.creates != 0 {
				t.Fatal(v, f.creates)
			}
			if member && f.sends != 1 || !member && f.joins != 1 {
				t.Fatal("wrong action", f.sends, f.joins)
			}
		})
	}
}
func TestASCAlreadyInstalledAndReadOnlySync(t *testing.T) {
	r, f := setupASC(t)
	f.exists = true
	f.member = true
	f.state = "INSTALLED"
	if v := runInvite(t, r, "invite"); v.Status != "installed" {
		t.Fatal(v)
	}
	if v := runInvite(t, r, "sync"); v.Status != "installed" {
		t.Fatal(v)
	}
	if f.creates+f.sends+f.joins != 0 {
		t.Fatal("duplicate invitation")
	}
}
func TestASCSyncMissingNeverInvites(t *testing.T) {
	r, f := setupASC(t)
	r.waitlist.entries[0].Status = "approved"
	if v := runInvite(t, r, "sync"); v.Status != "pending" {
		t.Fatal(v)
	}
	if f.creates+f.sends+f.joins != 0 {
		t.Fatal("sync wrote to Apple")
	}
}
func TestASCUncertainReconcilesBeforeRetry(t *testing.T) {
	r, f := setupASC(t)
	f.failWrite = 503
	v := runInvite(t, r, "invite")
	if v.Status != "uncertain" {
		t.Fatal(v)
	}
	if n, _ := r.queueInvites([]string{"WL-1"}, "invite"); n != 0 {
		t.Fatal("uncertain blindly retried")
	}
	v = runInvite(t, r, "sync")
	if v.Status != "invited" || f.creates+f.sends+f.joins != 0 {
		t.Fatal("reconciliation resent", v)
	}
}
func TestASCFailedWriteCanRetry(t *testing.T) {
	r, f := setupASC(t)
	f.failWrite = 429
	if v := runInvite(t, r, "invite"); v.Status != "failed" {
		t.Fatal(v)
	}
	if v := runInvite(t, r, "invite"); v.Status != "invited" || f.creates != 1 {
		t.Fatal(v)
	}
}
func TestASCRestartReadOnlyRecovery(t *testing.T) {
	r, f := setupASC(t)
	f.exists = true
	f.member = true
	f.state = "INVITED"
	r.waitlist.entries[0].Status = "approved"
	r.waitlist.entries[0].Invitation = &WaitlistInvite{Status: "processing", Phase: "creating", Mode: "invite", AppID: ascApp, GroupID: ascGroup}
	if err := r.waitlist.save(); err != nil {
		t.Fatal(err)
	}
	r.waitlist = newWaitlistStore(r.dataDir)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { defer close(done); r.inviteWorker(ctx) }()
	defer func() { cancel(); <-done }()
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		r.waitlist.mu.Lock()
		status := r.waitlist.entries[0].Invitation.Status
		r.waitlist.mu.Unlock()
		if status == "invited" {
			f.mu.Lock()
			defer f.mu.Unlock()
			if f.creates+f.sends+f.joins != 0 {
				t.Fatal("replayed write")
			}
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("did not recover")
}
func TestASCRejectsWrongGroupAndForeignPagination(t *testing.T) {
	r, f := setupASC(t)
	f.badGroup = true
	if v := runInvite(t, r, "invite"); v.Status != "failed" || f.creates != 0 {
		t.Fatal(v)
	}
	if err := r.asc.call(context.Background(), "GET", "https://other.invalid/v1/betaTesters", nil, nil); err == nil {
		t.Fatal("foreign page accepted")
	}
}
func TestASCQueueAtomicAndSaveFailure(t *testing.T) {
	r, _ := setupASC(t)
	if _, err := r.queueInvites([]string{"WL-1", "missing"}, "invite"); err == nil || r.waitlist.entries[0].Status != "pending" {
		t.Fatal("partial batch")
	}
	r.waitlist.path = filepath.Join(t.TempDir(), "missing", "waitlist.json")
	if _, err := r.queueInvites([]string{"WL-1"}, "invite"); err == nil || r.waitlist.entries[0].Invitation != nil {
		t.Fatal("save failure accepted")
	}
}
func TestASCQueueSurvivesRestartAndProtectsDecision(t *testing.T) {
	r, _ := setupASC(t)
	if _, err := r.queueInvites([]string{"WL-1"}, "invite"); err != nil {
		t.Fatal(err)
	}
	if _, err := r.decideWaitlist("WL-1", "declined"); err == nil {
		t.Fatal("changed processing decision")
	}
	s := newWaitlistStore(r.dataDir)
	if s.entries[0].Invitation.Status != "queued" {
		t.Fatal("queue lost")
	}
	b, _ := os.ReadFile(s.path)
	if strings.Contains(string(b), "PRIVATE KEY") {
		t.Fatal("credential stored in queue")
	}
}

func TestASCManagementPermissions(t *testing.T) {
	t.Setenv("FANWAI_ADMIN_PASSWORD_HASH", hashToken("test-password"))
	r, _ := setupASC(t)
	web := httptest.NewServer(r.routes())
	defer web.Close()
	origin := "https://" + web.Listener.Addr().String()
	call := func(action, body, source string, cookie *http.Cookie) *http.Response {
		q, _ := http.NewRequest("POST", web.URL+"/manage/api/"+action, strings.NewReader(body))
		q.Header.Set("Content-Type", "application/json")
		q.Header.Set("Origin", source)
		if cookie != nil {
			q.AddCookie(cookie)
		}
		resp, err := web.Client().Do(q)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}
	for _, action := range []string{"waitlist-invite", "waitlist-sync", "waitlist-reinvite"} {
		resp := call(action, `{"ids":["WL-1"]}`, origin, nil)
		resp.Body.Close()
		if resp.StatusCode != 401 {
			t.Fatal("unauthenticated", action, resp.StatusCode)
		}
	}
	login := call("login", `{"password":"test-password"}`, origin, nil)
	login.Body.Close()
	cookie := login.Cookies()[0]
	for _, test := range []struct {
		action, body, source string
		want                 int
	}{
		{"waitlist-invite", `{"ids":["WL-1"]}`, "https://elsewhere.invalid", 403},
		{"waitlist-invite", `{"ids":["WL-1"],"groupID":"other-group"}`, origin, 400},
		{"waitlist-invite", `{"ids":[1]}`, origin, 400},
		{"waitlist-invite", `{"ids":[]}`, origin, 400},
		{"waitlist-invite", `{"ids":["WL-1"]}`, origin, 200},
	} {
		resp := call(test.action, test.body, test.source, cookie)
		resp.Body.Close()
		if resp.StatusCode != test.want {
			t.Fatal(test.body, resp.StatusCode, test.want)
		}
	}
}
