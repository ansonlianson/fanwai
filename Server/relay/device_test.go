package main

import (
	"crypto/ecdsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// The app's side of the contract, against a relay that trusts a test root instead of Apple's.
type phone struct {
	h       *harness
	kit     *attestKit
	keyID   string
	key     *ecdsa.PrivateKey
	counter uint32
	token   string
}

func (h *harness) phone(kit *attestKit) *phone {
	h.relay.attestRoots = kit.roots
	h.relay.attestNow = time.Now
	return &phone{h: h, kit: kit}
}

func (p *phone) challenge() string {
	p.h.t.Helper()
	status, out, header := p.h.post(p.h.api, "/v1/device/challenge", "", nil, map[string]any{})
	c, _ := out["challenge"].(string)
	raw, err := base64.RawURLEncoding.DecodeString(c)
	if status != 200 || err != nil || len(raw) != 32 || header.Get("Cache-Control") != "no-store" {
		p.h.t.Fatalf("challenge: %d %v", status, out)
	}
	return c
}

// Makes a new key and registers it; returns the reply.
func (p *phone) register(o attestOptions, legacy string) (int, map[string]any) {
	p.h.t.Helper()
	c := p.challenge()
	cdh := sha256.Sum256([]byte(c))
	keyID, object, key := p.kit.attest(p.h.t, cdh[:], o)
	p.keyID, p.key, p.counter = base64.StdEncoding.EncodeToString(keyID), key, 0
	return p.send(object, c, legacy)
}

func (p *phone) send(object []byte, challenge, legacy string) (int, map[string]any) {
	p.h.t.Helper()
	body := map[string]any{"keyId": p.keyID, "attestation": base64.StdEncoding.EncodeToString(object), "challenge": challenge, "build": "0.5.68(89)"}
	if legacy != "" {
		body["legacyToken"] = legacy
	}
	status, out, _ := p.h.post(p.h.api, "/v1/device/register", "", nil, body)
	if t, _ := out["token"].(string); status == 200 {
		p.token = t
	}
	return status, out
}

func (p *phone) refresh() (int, map[string]any) {
	p.h.t.Helper()
	c := p.challenge()
	clientData, _ := json.Marshal(map[string]string{"challenge": c, "keyId": p.keyID})
	p.counter++
	status, out, _ := p.h.post(p.h.api, "/v1/device/refresh", "", nil, map[string]any{"keyId": p.keyID, "challenge": c,
		"clientData": base64.StdEncoding.EncodeToString(clientData), "assertion": base64.StdEncoding.EncodeToString(assertion(p.h.t, p.key, defaultAppID, p.counter, clientData))})
	if t, _ := out["token"].(string); status == 200 {
		p.token = t
	}
	return status, out
}

func (p *phone) lookup(query string) (int, map[string]any) {
	status, out, _ := p.h.post(p.h.api, "/ds/v1/tools/search", p.token, song(query, "r"), map[string]any{"query": query})
	return status, out
}

func TestRegisterLookUpRefreshAndExpire(t *testing.T) {
	h := setup(t)
	p := h.phone(newAttestKit(t))
	status, out := p.register(attestOptions{extensions: cborMap{{"apple_validation_category_01", []byte{2, 0, 0, 0}}}}, "")
	id, _ := out["usageID"].(string)
	expires, err := time.Parse(time.RFC3339, out["expiresAt"].(string))
	if status != 200 || !strings.HasPrefix(p.token, "fws_") || len(p.token) != 68 || !strings.HasPrefix(id, "FWU-") || out["exempt"] != false ||
		err != nil || expires.Sub(time.Now()) < 23*time.Hour || expires.Sub(time.Now()) > 25*time.Hour {
		t.Fatalf("register: %d %v", status, out)
	}
	if status, out := p.lookup("first"); status != 200 {
		t.Fatalf("lookup with a session: %d %v", status, out)
	}
	if status, out, _ := h.post(h.api, "/v1/trial/pass", p.token, nil, nil); status != 200 || out["usageID"] != id {
		t.Fatalf("pass status: %d %v", status, out)
	}
	h.relay.mu.Lock()
	pass := h.relay.state.Passes[id]
	key := h.relay.state.Keys[p.keyID]
	h.relay.mu.Unlock()
	if pass.Source != "attest" || pass.Key != p.keyID || key == nil || key.Pass != id || key.Category != "2" || key.Environment != "production" || key.Build != "0.5.68(89)" {
		t.Fatalf("stored %+v %+v", pass, key)
	}
	receipt, err := os.ReadFile(h.relay.receiptPath(p.keyID))
	if err != nil || string(receipt) != base64.StdEncoding.EncodeToString([]byte("test receipt")) {
		t.Fatalf("receipt %q %v", receipt, err)
	}
	first := p.token
	if status, out := p.refresh(); status != 200 || out["usageID"] != id || p.token == first {
		t.Fatalf("refresh: %d %v", status, out)
	}
	if status, _ := p.lookup("after-refresh"); status != 200 {
		t.Fatal("refreshed token")
	}
	// The old one still works until it expires (requests in flight during a refresh).
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", first, song("old", "r"), map[string]any{"query": "old"}); status != 200 {
		t.Fatal("earlier session cut short", status)
	}
	h.relay.mu.Lock()
	for _, s := range h.relay.state.Sessions {
		s.Expires = time.Now().Add(-time.Second)
	}
	h.relay.mu.Unlock()
	if status, out := p.lookup("expired"); status != 401 || errType(out) != "token_expired" {
		t.Fatalf("expired session: %d %v", status, out)
	}
	// A session this relay has no record of (lost in a restore) is renewed by the app like an expired one.
	if status, out, _ := h.post(h.api, "/ds/v1/tools/search", "fws_"+strings.Repeat("0", 64), song("x", "r"), map[string]any{"query": "x"}); status != 401 || errType(out) != "token_expired" {
		t.Fatalf("unknown session: %d %v", status, out)
	}
	if status, _ := p.refresh(); status != 200 {
		t.Fatal("refresh after expiry", status)
	}
	if status, _ := p.lookup("back"); status != 200 {
		t.Fatal("lookup after refresh")
	}
	// Nothing secret on disk.
	_ = h.relay.save()
	raw, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "state.json"))
	if strings.Contains(string(raw), p.token) || strings.Contains(string(raw), first) {
		t.Fatal("a session token was written down")
	}
}

func TestAttestationRejections(t *testing.T) {
	h := setup(t)
	p := h.phone(newAttestKit(t))
	if status, out := p.register(attestOptions{appID: "ABCDE12345.com.someone.fanwai"}, ""); status != 403 || errType(out) != "attestation_rejected" || !strings.Contains(fmt.Sprint(out), "app id") {
		t.Fatalf("GitHub build: %d %v", status, out)
	}
	if status, out := p.register(attestOptions{nonce: make([]byte, 32)}, ""); status != 403 || !strings.Contains(fmt.Sprint(out), "nonce") {
		t.Fatalf("bad nonce: %d %v", status, out)
	}
	if status, out := p.register(attestOptions{counter: 3}, ""); status != 403 || !strings.Contains(fmt.Sprint(out), "counter") {
		t.Fatalf("non-zero counter: %d %v", status, out)
	}
	// A challenge works once, and only one the relay handed out.
	c := p.challenge()
	cdh := sha256.Sum256([]byte(c))
	keyID, object, key := p.kit.attest(t, cdh[:], attestOptions{})
	p.keyID, p.key, p.counter = base64.StdEncoding.EncodeToString(keyID), key, 0
	if status, _ := p.send(object, c, ""); status != 200 {
		t.Fatal("first use", status)
	}
	if status, out := p.send(object, c, ""); status != 403 || !strings.Contains(fmt.Sprint(out), "challenge") {
		t.Fatalf("challenge reuse: %d %v", status, out)
	}
	if status, out := p.send(object, "made-up", ""); status != 403 {
		t.Fatalf("made-up challenge: %d %v", status, out)
	}
	if status, out, _ := h.post(h.api, "/v1/device/register", "", nil, map[string]any{"keyId": "short", "attestation": "", "challenge": c}); status != 400 || errType(out) != "bad_request" {
		t.Fatalf("malformed: %d %v", status, out)
	}
	// Counter replay on refresh.
	if status, _ := p.refresh(); status != 200 {
		t.Fatal("refresh")
	}
	p.counter-- // the same counter again
	if status, out := p.refresh(); status != 403 || !strings.Contains(fmt.Sprint(out), "counter") {
		t.Fatalf("replayed counter: %d %v", status, out)
	}
	// clientData must name the same key and challenge.
	c2 := p.challenge()
	clientData, _ := json.Marshal(map[string]string{"challenge": c2, "keyId": base64.StdEncoding.EncodeToString(make([]byte, 32))})
	if status, _, _ := h.post(h.api, "/v1/device/refresh", "", nil, map[string]any{"keyId": p.keyID, "challenge": c2,
		"clientData": base64.StdEncoding.EncodeToString(clientData), "assertion": base64.StdEncoding.EncodeToString(assertion(t, p.key, defaultAppID, 99, clientData))}); status != 400 {
		t.Fatal("clientData for another key", status)
	}
	// An unknown key: the app makes a new one.
	stranger := h.phone(p.kit)
	stranger.keyID = base64.StdEncoding.EncodeToString(make([]byte, 32))
	stranger.key = p.key
	if status, out := stranger.refresh(); status != 404 || errType(out) != "unknown_key" {
		t.Fatalf("unknown key: %d %v", status, out)
	}
	// Thirty challenges per address per hour.
	for i := 0; i < 40; i++ {
		status, out, _ := h.post(h.api, "/v1/device/challenge", "", map[string]string{"X-Forwarded-For": "203.0.113.9"}, map[string]any{})
		if i < challengesPerHour && status != 200 || i >= challengesPerHour && (status != 429 || errType(out) != "registration_busy") {
			t.Fatalf("challenge %d: %d %v", i, status, out)
		}
	}
}

func TestLegacyInstallationKeepsItsNumberAndExemption(t *testing.T) {
	h := setup(t)
	legacy := "fwt_" + strings.Repeat("4", 64)
	id := h.open(legacy)
	h.post(h.admin, "/admin/installation-update", "", nil, map[string]any{"id": id, "exempt": true, "note": "anson"})
	p := h.phone(newAttestKit(t))
	status, out := p.register(attestOptions{}, legacy)
	if status != 200 || out["usageID"] != id || out["exempt"] != true {
		t.Fatalf("bind: %d %v", status, out)
	}
	h.relay.mu.Lock()
	pass := h.relay.state.Passes[id]
	kind := h.relay.passKind(pass)
	h.relay.mu.Unlock()
	if pass.Key != p.keyID || pass.Note != "anson" || kind != "attest" {
		t.Fatalf("bound pass %+v %s", pass, kind)
	}
	// Exempt: a tiny daily cap does not stop it.
	_ = h.relay.cfg.update(func(c *Config) { c.DailyCostCNY = toolCost })
	for _, q := range []string{"a", "b", "c"} {
		if status, out := p.lookup(q); status != 200 {
			t.Fatalf("exempt lookup %s: %d %v", q, status, out)
		}
	}
	// The same key again after a lost reply: the same installation, and no second installation.
	count := func() int { h.relay.mu.Lock(); defer h.relay.mu.Unlock(); return len(h.relay.state.Passes) }
	before := count()
	if status, out := p.reattest(legacy); status != 200 || out["usageID"] != id || count() != before {
		t.Fatalf("same key again: %d %v", status, out)
	}
	// The old installation has a key now: another new key with the same old credential gets a new number.
	other := h.phone(p.kit)
	if status, out := other.register(attestOptions{}, legacy); status != 200 || out["usageID"] == id {
		t.Fatalf("second key with a used credential: %d %v", status, out)
	}
	// A registered key cannot be claimed with another installation's credential.
	another := "fwt_" + strings.Repeat("5", 64)
	h.open(another)
	if status, out := p.reattest(another); status != 409 || errType(out) != "key_taken" {
		t.Fatalf("key taken: %d %v", status, out)
	}
}

// The same key attested again (the app lost the reply and tries once more).
func (p *phone) reattest(legacy string) (int, map[string]any) {
	p.h.t.Helper()
	c := p.challenge()
	cdh := sha256.Sum256([]byte(c))
	_, object, _ := p.kit.attest(p.h.t, cdh[:], attestOptions{reuse: p.key})
	return p.send(object, c, legacy)
}

func TestDevelopmentKeysAndDeveloperPassesAreExempt(t *testing.T) {
	h := setup(t)
	p := h.phone(newAttestKit(t))
	status, out := p.register(attestOptions{aaguid: aaguidDevelopment}, "")
	if status != 200 || out["exempt"] != true {
		t.Fatalf("development build: %d %v", status, out)
	}
	h.relay.mu.Lock()
	if pass := h.relay.state.Passes[out["usageID"].(string)]; pass.Source != "attest-dev" || h.relay.passKind(pass) != "dev" {
		t.Fatalf("dev pass %+v", pass)
	}
	h.relay.mu.Unlock()
	status, made, _ := h.post(h.admin, "/admin/devpass", "", nil, map[string]any{"note": "模拟器"})
	token, _ := made["token"].(string)
	if status != 200 || !strings.HasPrefix(token, "fwd_") || len(token) != 68 {
		t.Fatalf("devpass: %d %v", status, made)
	}
	_ = h.relay.cfg.update(func(c *Config) {
		c.DailyCostCNY = toolCost
		c.LegacyOpenUntil = time.Now().Add(-time.Hour).Format(time.RFC3339)
	})
	for _, q := range []string{"a", "b", "c"} {
		if status, out, _ := h.post(h.api, "/ds/v1/tools/search", token, song(q, "r"), map[string]any{"query": q}); status != 200 {
			t.Fatalf("developer pass %s: %d %v", q, status, out)
		}
	}
	// Revoked from the admin like any installation.
	h.post(h.admin, "/admin/installation-update", "", nil, map[string]any{"id": made["usageID"], "disabled": true})
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", token, song("d", "r"), map[string]any{"query": "d"}); status != 403 {
		t.Fatal("disabled developer pass still works", status)
	}
	// It cannot pose as the old credential.
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", "fwt_"+token[4:], song("e", "r"), map[string]any{"query": "e"}); status == 200 {
		t.Fatal("prefix swap")
	}
	raw, _ := os.ReadFile(filepath.Join(h.relay.dataDir, "state.json"))
	if strings.Contains(string(raw), token) {
		t.Fatal("developer token written down")
	}
}

func TestLegacyCutoffAndClosedRegistration(t *testing.T) {
	h := setup(t)
	old := "fwt_" + strings.Repeat("6", 64)
	h.open(old)
	_ = h.relay.cfg.update(func(c *Config) { c.LegacyRegClosed = true })
	if status, _, _ := h.post(h.api, "/v1/trial/device", old, nil, map[string]any{}); status != 200 {
		t.Fatal("a registered installation was turned away", status)
	}
	if status, out, _ := h.post(h.api, "/v1/trial/device", "fwt_"+strings.Repeat("8", 64), nil, map[string]any{}); status != 426 || errType(out) != "update_required" {
		t.Fatalf("new legacy registration: %d %v", status, out)
	}
	// An old build is told to update; 0.5.68 and later (App Attest builds whose attestation just failed) to retry.
	before := len(h.relay.state.Passes)
	for ua, want := range map[string]int{
		"Pianwai/87 CFNetwork/3860.100.1 Darwin/25.0.0":            426,
		"Pianwai/89 CFNetwork/3860.100.1 Darwin/25.0.0":            503,
		"%E7%95%AA%E5%A4%96/95 CFNetwork/3860.100.1 Darwin/25.0.0": 503,
		"curl/8.7.1": 426,
	} {
		status, out, _ := h.post(h.api, "/v1/trial/device", "fwt_"+strings.Repeat("9", 64), map[string]string{"User-Agent": ua}, map[string]any{})
		if status != want {
			t.Fatalf("%s: %d %v", ua, status, out)
		}
	}
	if len(h.relay.state.Passes) != before {
		t.Fatal("a closed registration made a pass", len(h.relay.state.Passes), before)
	}
	for _, c := range []struct {
		until  string
		closed bool
	}{
		{"", false},
		{time.Now().Add(time.Hour).Format(time.RFC3339), false},
		{time.Now().Add(-time.Hour).Format(time.RFC3339), true},
		{time.Now().In(beijing).AddDate(0, 0, 1).Format("2006-01-02"), false},
		{time.Now().In(beijing).Format("2006-01-02"), true},
		{"next tuesday", true},
	} {
		if got := legacyClosed(Config{LegacyOpenUntil: c.until}, time.Now()); got != c.closed {
			t.Errorf("%q: closed=%v", c.until, got)
		}
	}
	p := h.phone(newAttestKit(t))
	p.register(attestOptions{}, old)
	_ = h.relay.cfg.update(func(c *Config) { c.LegacyOpenUntil = time.Now().Add(-time.Minute).Format(time.RFC3339) })
	if status, out, _ := h.post(h.api, "/ds/v1/tools/search", old, song("x", "r"), map[string]any{"query": "x"}); status != 426 || errType(out) != "update_required" {
		t.Fatalf("old credential after the cut-off: %d %v", status, out)
	}
	if status, out, _ := h.post(h.api, "/v1/trial/device", old, nil, map[string]any{}); status != 426 {
		t.Fatalf("old registration after the cut-off: %d %v", status, out)
	}
	if status, _ := p.lookup("y"); status != 200 {
		t.Fatal("the attested session stopped with the old credential")
	}
}

func TestExemptionMigratesFromConfig(t *testing.T) {
	h := setup(t)
	id := h.open("fwt_" + strings.Repeat("9", 64))
	other := h.open("fwt_" + strings.Repeat("a", 64))
	_ = h.relay.save()
	_ = h.relay.cfg.update(func(c *Config) { c.DailyBudgetExemptID = id })
	restarted := newRelay(h.relay.cfg.path, h.relay.dataDir, realKey, h.fake.server.URL)
	if !restarted.state.Passes[id].Exempt || restarted.state.Passes[other].Exempt {
		t.Fatal("exemption not moved to the pass")
	}
	raw, _ := os.ReadFile(h.relay.cfg.path)
	if strings.Contains(string(raw), "dailyBudgetExemptUsageID") {
		t.Fatal("config still names the exempt number")
	}
	// Turning it off in the admin sticks across a restart.
	restarted.state.Passes[id].Exempt = false
	restarted.dirty = true
	_ = restarted.save()
	if again := newRelay(h.relay.cfg.path, h.relay.dataDir, realKey, h.fake.server.URL); again.state.Passes[id].Exempt {
		t.Fatal("migration ran twice")
	}
}

func TestBalanceIsReadWithTheRelayKeyAndCached(t *testing.T) {
	h := setup(t)
	for i := 0; i < 3; i++ {
		status, out, _ := h.post(h.admin, "/admin/budget", "", nil, map[string]any{})
		if status != 200 || out["balanceCNY"] != 123.45 || out["balanceCheckedAt"] == nil {
			t.Fatalf("budget: %d %v", status, out)
		}
	}
	if n := h.fake.balance; n != 1 {
		t.Fatalf("balance read %d times in ten minutes", n)
	}
	h.fake.mu.Lock()
	for _, a := range h.fake.auth {
		if a != "Bearer "+realKey {
			t.Fatalf("upstream saw %q", a)
		}
	}
	h.fake.mu.Unlock()
	// Unknown when the provider does not answer.
	dead := setup(t)
	dead.relay.upstream = "http://127.0.0.1:1"
	if status, out, _ := dead.post(dead.admin, "/admin/budget", "", nil, map[string]any{}); status != 200 || out["balanceCNY"] != nil {
		t.Fatalf("unreachable: %d %v", status, out)
	}
}
