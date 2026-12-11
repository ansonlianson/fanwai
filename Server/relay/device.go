package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

// Session tokens from App Attest (0.5.68), the developer pass, and the cut-off for the old
// open-access credential. Every token is kept as its sha256 only.

const (
	sessionLifetime   = 24 * time.Hour
	challengeLifetime = 5 * time.Minute
	challengesPerHour = 30
	sessionsPerKey    = 4
	// An expired session still answers token_expired (so the app refreshes) for a week.
	sessionKeep = 7 * 24 * time.Hour
)

// One per attested key. The receipt sits next to state.json (attest/<sha256(keyId)>.receipt),
// so the state file that is rewritten every few seconds stays small.
type AttestedKey struct {
	Pass          string    `json:"pass"`
	PublicKey     []byte    `json:"publicKey"` // X9.62 uncompressed, base64 in JSON
	Counter       uint32    `json:"counter"`
	Environment   string    `json:"environment"`
	Category      string    `json:"category,omitempty"`
	BundleVersion string    `json:"bundleVersion,omitempty"`
	Build         string    `json:"build,omitempty"`
	Created       time.Time `json:"created"`
	Refreshed     time.Time `json:"refreshed,omitempty"`
}

type Session struct {
	Pass    string    `json:"pass"`
	Key     string    `json:"key,omitempty"`
	Expires time.Time `json:"expires"`
}

// Passes of the current kind: no song quota, usage per installation, no song titles in the log.
func (p *Pass) isDevice() bool {
	switch p.Source {
	case "open", "attest", "attest-dev", "dev":
		return true
	}
	return false
}

// What the admin page shows: 开发, 旧版 (only the old fwt_ credential) or an attested installation.
func (r *Relay) passKind(p *Pass) string {
	switch {
	case p.Source == "dev" || p.Source == "attest-dev":
		return "dev"
	case p.Key != "":
		if k := r.state.Keys[p.Key]; k != nil && k.Environment == "development" {
			return "dev"
		}
		return "attest"
	case p.Source == "open":
		return "legacy"
	}
	return p.Source
}

type authFailure struct {
	status        int
	kind, message string
}

var (
	errInvalidToken   = &authFailure{401, "invalid_api_key", "服务凭证无效，请重新打开番外"}
	errTokenExpired   = &authFailure{401, "token_expired", "通行证过期了"}
	errUpdateRequired = &authFailure{426, "update_required", "请从 TestFlight 更新番外"}
)

func (f *authFailure) write(w http.ResponseWriter) { fail(w, f.status, f.kind, f.message) }

// legacyOpenUntil: RFC3339, or a Beijing date. Anything else counts as passed: a mistyped
// cut-off stops the old credential rather than leaving it open without anyone noticing.
func legacyClosed(cfg Config, now time.Time) bool {
	s := strings.TrimSpace(cfg.LegacyOpenUntil)
	if s == "" {
		return false
	}
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		if t, err = time.ParseInLocation("2006-01-02", s, beijing); err != nil {
			return true
		}
	}
	return !now.Before(t)
}

// Caller holds mu.
func (r *Relay) authorize(q *http.Request, cfg Config) (*Pass, *authFailure) {
	t := bearer(q)
	switch {
	case strings.HasPrefix(t, "fws_"):
		s := r.state.Sessions[hashToken(t)]
		if s == nil {
			// Not known here (sessions lost in a restore, or issued before one): the app renews it with its
			// attested key, exactly as it renews an expired one. Answering "invalid" left an official install
			// showing 「API Key 用不了」 until its copy of the session ran out, up to a day later.
			return nil, errTokenExpired
		}
		if !time.Now().Before(s.Expires) {
			return nil, errTokenExpired
		}
		if p := r.state.Passes[s.Pass]; p != nil {
			return p, nil
		}
	case strings.HasPrefix(t, "fwd_"):
		if p := r.state.Passes[r.byToken[hashToken(t)]]; p != nil && p.Source == "dev" {
			return p, nil
		}
	case strings.HasPrefix(t, "fwt_"):
		if legacyClosed(cfg, time.Now()) {
			return nil, errUpdateRequired
		}
		if p := r.state.Passes[r.byToken[hashToken(t)]]; p != nil && p.Source != "dev" {
			return p, nil
		}
	}
	return nil, errInvalidToken
}

// Caller holds mu.
func (r *Relay) passOf(q *http.Request) *Pass {
	p, _ := r.authorize(q, r.cfg.get())
	return p
}

func newSecret(prefix string) (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return prefix + hex.EncodeToString(b), nil
}

func decodeB64(s string) ([]byte, error) {
	if b, err := base64.StdEncoding.DecodeString(s); err == nil {
		return b, nil
	}
	return base64.RawStdEncoding.DecodeString(s)
}

func deviceRequest(w http.ResponseWriter, q *http.Request, limit int64, into any) bool {
	w.Header().Set("Cache-Control", "no-store")
	if q.Method != http.MethodPost {
		fail(w, 405, "bad_request", "只接受 POST")
		return false
	}
	if json.NewDecoder(io.LimitReader(q.Body, limit)).Decode(into) != nil {
		fail(w, 400, "bad_request", "请求格式不对")
		return false
	}
	return true
}

func (r *Relay) deviceChallenge(w http.ResponseWriter, q *http.Request) {
	var body struct{}
	if !deviceRequest(w, q, 1024, &body) {
		return
	}
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		fail(w, 503, "unavailable", "暂时无法连接服务")
		return
	}
	challenge := base64.RawURLEncoding.EncodeToString(raw)
	ip := hashToken("challenge|" + clientIP(q))
	now := time.Now()
	r.mu.Lock()
	defer r.mu.Unlock()
	r.challengeIPs[ip] = within(r.challengeIPs[ip], time.Hour)
	if len(r.challengeIPs[ip]) >= challengesPerHour {
		fail(w, 429, "registration_busy", "服务连接繁忙，请稍后再试")
		return
	}
	if len(r.challenges) > 4096 {
		for c, exp := range r.challenges {
			if now.After(exp) {
				delete(r.challenges, c)
			}
		}
		for k, times := range r.challengeIPs {
			if len(within(times, time.Hour)) == 0 {
				delete(r.challengeIPs, k)
			}
		}
	}
	if len(r.challenges) >= 50000 {
		fail(w, 429, "registration_busy", "服务连接繁忙，请稍后再试")
		return
	}
	r.challengeIPs[ip] = append(r.challengeIPs[ip], now)
	r.challenges[challenge] = now.Add(challengeLifetime)
	writeJSON(w, 200, map[string]any{"challenge": challenge})
}

// One-time: a challenge is gone after its first use, whatever the outcome.
func (r *Relay) takeChallenge(c string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	exp, ok := r.challenges[c]
	delete(r.challenges, c)
	return ok && time.Now().Before(exp)
}

func rejectAttestation(w http.ResponseWriter, reason string) {
	fail(w, 403, "attestation_rejected", "设备验证未通过（"+reason+"）")
}

// Caller holds mu. Older sessions of the same key beyond the newest few are dropped.
func (r *Relay) issueSession(p *Pass, keyID string) (string, time.Time, error) {
	token, err := newSecret("fws_")
	if err != nil {
		return "", time.Time{}, err
	}
	expires := time.Now().Add(sessionLifetime).UTC().Truncate(time.Second)
	if keyID != "" {
		type held struct {
			hash    string
			expires time.Time
		}
		var mine []held
		for h, s := range r.state.Sessions {
			if s.Key == keyID {
				mine = append(mine, held{h, s.Expires})
			}
		}
		if len(mine) >= sessionsPerKey {
			sort.Slice(mine, func(i, j int) bool { return mine[i].expires.Before(mine[j].expires) })
			for _, old := range mine[:len(mine)-sessionsPerKey+1] {
				delete(r.state.Sessions, old.hash)
			}
		}
	}
	r.state.Sessions[hashToken(token)] = &Session{Pass: p.Code, Key: keyID, Expires: expires}
	r.dirty = true
	return token, expires, nil
}

// What register and refresh answer, read under the lock.
type sessionGrant struct {
	token   string
	expires time.Time
	usageID string
	exempt  bool
}

// Caller holds mu.
func (r *Relay) grant(p *Pass, keyID string) (sessionGrant, *authFailure) {
	token, expires, err := r.issueSession(p, keyID)
	if err != nil {
		return sessionGrant{}, errUnavailable
	}
	return sessionGrant{token, expires, p.Code, p.Exempt}, nil
}

func (r *Relay) sessionReply(w http.ResponseWriter, g sessionGrant) {
	if err := r.save(); err != nil {
		fail(w, 503, "save", "服务连接尚未完成，请重试")
		return
	}
	writeJSON(w, 200, map[string]any{"token": g.token, "expiresAt": g.expires.Format(time.RFC3339), "usageID": g.usageID, "exempt": g.exempt})
}

func (r *Relay) receiptPath(keyID string) string {
	sum := sha256.Sum256([]byte(keyID))
	return filepath.Join(r.dataDir, "attest", hex.EncodeToString(sum[:])+".receipt")
}

func (r *Relay) writeReceipt(keyID string, receipt []byte) error {
	if len(receipt) == 0 {
		return nil
	}
	p := r.receiptPath(keyID)
	if err := os.MkdirAll(filepath.Dir(p), 0o750); err != nil {
		return err
	}
	tmp := p + ".tmp"
	if err := os.WriteFile(tmp, []byte(base64.StdEncoding.EncodeToString(receipt)), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, p)
}

func (r *Relay) deviceRegister(w http.ResponseWriter, q *http.Request) {
	var b struct {
		KeyID       string `json:"keyId"`
		Attestation string `json:"attestation"`
		Challenge   string `json:"challenge"`
		LegacyToken string `json:"legacyToken"`
		Build       string `json:"build"`
	}
	if !deviceRequest(w, q, 128<<10, &b) {
		return
	}
	keyID, err1 := decodeB64(b.KeyID)
	object, err2 := decodeB64(b.Attestation)
	if err1 != nil || err2 != nil || len(keyID) != 32 || len(object) == 0 || b.Challenge == "" || len(b.Challenge) > 128 ||
		utf8.RuneCountInString(b.Build) > 48 || len(b.LegacyToken) > 80 {
		fail(w, 400, "bad_request", "请求格式不对")
		return
	}
	if !r.takeChallenge(b.Challenge) {
		rejectAttestation(w, "challenge")
		return
	}
	cfg := r.cfg.get()
	clientDataHash := sha256.Sum256([]byte(b.Challenge))
	res, err := verifyAttestation(object, keyID, clientDataHash[:], cfg.AppID, r.attestRoots, r.attestNow())
	if err != nil {
		var reason attestError
		if !errors.As(err, &reason) {
			reason = "format"
		}
		go r.event(map[string]any{"e": "attest", "ok": false, "why": string(reason)})
		rejectAttestation(w, string(reason))
		return
	}
	id := base64.StdEncoding.EncodeToString(keyID)
	if err := r.writeReceipt(id, res.Receipt); err != nil {
		fail(w, 503, "save", "服务连接尚未完成，请重试")
		return
	}
	g, failure := r.bindKey(id, res, b.LegacyToken, b.Build)
	if failure != nil {
		failure.write(w)
		return
	}
	r.sessionReply(w, g)
}

var (
	errKeyTaken    = &authFailure{409, "key_taken", "这把钥匙已经登记在别的设备上"}
	errUnavailable = &authFailure{503, "unavailable", "暂时无法连接服务"}
)

// An old credential whose installation has no key yet hands its number, usage and exemption to
// the key. Otherwise the key gets a new installation. The same key again (a lost reply) gets
// the same installation, unless the old credential names a different one.
func (r *Relay) bindKey(id string, res *attestResult, legacyToken, build string) (sessionGrant, *authFailure) {
	dev := res.Environment == "development"
	r.mu.Lock()
	defer r.mu.Unlock()
	var legacy *Pass
	if strings.HasPrefix(legacyToken, "fwt_") {
		if p := r.state.Passes[r.byToken[hashToken(legacyToken)]]; p != nil && p.Source == "open" {
			legacy = p
		}
	}
	if k := r.state.Keys[id]; k != nil {
		p := r.state.Passes[k.Pass]
		if p == nil || (legacy != nil && legacy != p) {
			return sessionGrant{}, errKeyTaken
		}
		return r.grant(p, id)
	}
	p, bound := legacy, legacy != nil && legacy.Key == ""
	if !bound {
		code := usageID()
		for code != "" && r.state.Passes[code] != nil {
			code = usageID()
		}
		if code == "" {
			return sessionGrant{}, errUnavailable
		}
		p = &Pass{Code: code, Label: code, Source: "attest", Created: time.Now()}
		if dev {
			p.Source = "attest-dev"
		}
		r.state.Passes[code] = p
	}
	if dev {
		p.Exempt = true // only anson's team can sign a development build
	}
	p.Key = id
	if build != "" {
		p.Build = build
	}
	r.state.Keys[id] = &AttestedKey{Pass: p.Code, PublicKey: res.PublicKey, Environment: res.Environment, Category: res.Category,
		BundleVersion: res.BundleVersion, Build: build, Created: time.Now()}
	r.dirty = true
	go r.event(map[string]any{"e": "attest", "ok": true, "pass": p.Label, "env": res.Environment, "category": res.Category, "bound": bound})
	return r.grant(p, id)
}

func (r *Relay) deviceRefresh(w http.ResponseWriter, q *http.Request) {
	var b struct {
		KeyID      string `json:"keyId"`
		Challenge  string `json:"challenge"`
		ClientData string `json:"clientData"`
		Assertion  string `json:"assertion"`
	}
	if !deviceRequest(w, q, 16<<10, &b) {
		return
	}
	keyID, err1 := decodeB64(b.KeyID)
	clientData, err2 := decodeB64(b.ClientData)
	object, err3 := decodeB64(b.Assertion)
	var cd struct {
		Challenge string `json:"challenge"`
		KeyID     string `json:"keyId"`
	}
	if err1 != nil || err2 != nil || err3 != nil || len(keyID) != 32 || len(object) == 0 || b.Challenge == "" ||
		json.Unmarshal(clientData, &cd) != nil {
		fail(w, 400, "bad_request", "请求格式不对")
		return
	}
	cdKey, err := decodeB64(cd.KeyID)
	if cd.Challenge != b.Challenge || err != nil || string(cdKey) != string(keyID) {
		fail(w, 400, "bad_request", "请求格式不对")
		return
	}
	id := base64.StdEncoding.EncodeToString(keyID)
	if !r.takeChallenge(b.Challenge) {
		rejectAttestation(w, "challenge")
		return
	}
	r.mu.Lock()
	k := r.state.Keys[id]
	var point []byte
	var stored uint32
	if k != nil {
		point, stored = k.PublicKey, k.Counter
	}
	r.mu.Unlock()
	if k == nil {
		fail(w, 404, "unknown_key", "设备钥匙未登记")
		return
	}
	counter, err := verifyAssertion(object, clientData, r.cfg.get().AppID, point, stored)
	if err != nil {
		var reason attestError
		if !errors.As(err, &reason) {
			reason = "format"
		}
		rejectAttestation(w, string(reason))
		return
	}
	r.mu.Lock()
	k = r.state.Keys[id]
	var p *Pass
	if k != nil {
		p = r.state.Passes[k.Pass]
	}
	if k == nil || p == nil {
		delete(r.state.Keys, id)
		r.mu.Unlock()
		fail(w, 404, "unknown_key", "设备钥匙未登记")
		return
	}
	if counter <= k.Counter { // a concurrent refresh already used this counter
		r.mu.Unlock()
		rejectAttestation(w, "counter")
		return
	}
	k.Counter, k.Refreshed = counter, time.Now()
	g, failure := r.grant(p, id)
	r.mu.Unlock()
	if failure != nil {
		failure.write(w)
		return
	}
	r.sessionReply(w, g)
}

// A developer pass: exempt, never swept, works in the simulator. The token is shown once.
func (r *Relay) newDevPass(note string) (string, *Pass, error) {
	token, err := newSecret("fwd_")
	if err != nil {
		return "", nil, err
	}
	r.mu.Lock()
	code := usageID()
	for code != "" && r.state.Passes[code] != nil {
		code = usageID()
	}
	if code == "" {
		r.mu.Unlock()
		return "", nil, errors.New("random")
	}
	p := &Pass{Code: code, Label: code, Source: "dev", Exempt: true, Note: note, Created: time.Now(), Devices: []string{hashToken(token)}}
	r.state.Passes[code] = p
	r.byToken[hashToken(token)] = code
	r.dirty = true
	view := *p
	r.mu.Unlock()
	if err := r.save(); err != nil {
		return "", nil, err
	}
	return token, &view, nil
}

// Caller holds mu. Expired sessions go after a week; keys and sessions of a removed pass go with it.
func (r *Relay) sweepSessions(now time.Time) {
	for h, s := range r.state.Sessions {
		if now.Sub(s.Expires) > sessionKeep || r.state.Passes[s.Pass] == nil {
			delete(r.state.Sessions, h)
			r.dirty = true
		}
	}
	for id, k := range r.state.Keys {
		if r.state.Passes[k.Pass] == nil {
			delete(r.state.Keys, id)
			_ = os.Remove(r.receiptPath(id))
			r.dirty = true
		}
	}
}

// The one operator-configured exempt number (dailyBudgetExemptUsageID) becomes Pass.Exempt on
// first start. The config key is cleared only after the state carrying the flag is on disk.
func (r *Relay) migrateExemption() {
	cfg := r.cfg.get()
	if cfg.DailyBudgetExemptID == "" {
		return
	}
	r.mu.Lock()
	p := r.state.Passes[cfg.DailyBudgetExemptID]
	if p != nil && !p.Exempt {
		p.Exempt = true
		r.dirty = true
	}
	r.mu.Unlock()
	if p == nil {
		// 12-08: the key was cleared although no pass carried that number, and the exemption was lost without a
		// trace. Keep it until the number exists.
		log.Printf("exemption: no pass %q yet; dailyBudgetExemptUsageID kept", cfg.DailyBudgetExemptID)
		return
	}
	if err := r.save(); err != nil {
		return
	}
	log.Printf("exemption: %q is exempt; dailyBudgetExemptUsageID cleared", cfg.DailyBudgetExemptID)
	_ = r.cfg.update(func(c *Config) { c.DailyBudgetExemptID = "" })
}

func (r *Relay) deviceAdmin(mux *http.ServeMux) {
	mux.HandleFunc("/admin/devpass", func(w http.ResponseWriter, q *http.Request) {
		var b struct {
			Note string `json:"note"`
		}
		if json.NewDecoder(io.LimitReader(q.Body, 4096)).Decode(&b) != nil || strings.TrimSpace(b.Note) == "" || utf8.RuneCountInString(b.Note) > 80 {
			fail(w, 400, "input", "请写一句备注，最多 80 个字")
			return
		}
		token, p, err := r.newDevPass(strings.TrimSpace(b.Note))
		if err != nil {
			fail(w, 503, "save", "没有保存成功，请重试")
			return
		}
		writeJSON(w, 200, map[string]any{"token": token, "usageID": p.Code, "note": p.Note})
	})
}
