package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

const ascApp = "6839552479"
const ascGroup = "8005e4a9-7875-4db7-9f36-69b4b017a5f5"
const ascOrigin = "https://api.appstoreconnect.apple.com"

type WaitlistInvite struct {
	NeedsReconcile bool       `json:"needsReconcile,omitempty"`
	Status         string     `json:"status"`
	Mode           string     `json:"mode,omitempty"`
	Phase          string     `json:"phase,omitempty"`
	TesterID       string     `json:"testerID,omitempty"`
	AppID          string     `json:"appID"`
	GroupID        string     `json:"groupID"`
	Updated        time.Time  `json:"updated"`
	SentAt         *time.Time `json:"sentAt,omitempty"`
	Error          string     `json:"error,omitempty"`
}

type ascClient struct {
	key           *ecdsa.PrivateKey
	issuer, keyID string
	http          *http.Client
	base          string
	problem       string
}

func newASCClient() *ascClient {
	c := &ascClient{issuer: strings.TrimSpace(os.Getenv("FANWAI_ASC_ISSUER_ID")), keyID: strings.TrimSpace(os.Getenv("FANWAI_ASC_KEY_ID")), base: ascOrigin,
		http: &http.Client{Timeout: 20 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
	b, err := os.ReadFile(os.Getenv("FANWAI_ASC_KEY_FILE"))
	if err != nil || c.issuer == "" || c.keyID == "" {
		c.problem = "自动邀请尚未配置"
		return c
	}
	block, _ := pem.Decode(b)
	if block == nil {
		c.problem = "邀请凭据无法读取"
		return c
	}
	k, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		c.problem = "邀请凭据无法读取"
		return c
	}
	c.key, _ = k.(*ecdsa.PrivateKey)
	if c.key == nil || c.key.Curve != elliptic.P256() {
		c.problem = "邀请凭据无法读取"
	}
	return c
}

func (c *ascClient) token() (string, error) {
	if c.problem != "" {
		return "", errors.New(c.problem)
	}
	enc := base64.RawURLEncoding.EncodeToString
	h, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": c.keyID, "typ": "JWT"})
	now := time.Now().Unix()
	p, _ := json.Marshal(map[string]any{"iss": c.issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"})
	unsigned := enc(h) + "." + enc(p)
	hash := sha256.Sum256([]byte(unsigned))
	r, s, err := ecdsa.Sign(rand.Reader, c.key, hash[:])
	if err != nil {
		return "", errors.New("邀请凭据暂时不可用")
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	return unsigned + "." + enc(sig), nil
}

type ascError struct {
	status    int
	uncertain bool
}

func (e *ascError) Error() string {
	switch e.status {
	case 401:
		return "Apple 凭据失效，请联系管理员"
	case 403:
		return "Apple 权限不足，请联系管理员"
	case 429:
		return "Apple 请求较多，请稍后重试"
	case 409:
		return "Apple 记录有冲突，请先同步状态"
	}
	if e.uncertain {
		return "Apple 回执未确认，请先同步状态"
	}
	return "Apple 暂时无法处理，请稍后重试"
}
func (c *ascClient) call(ctx context.Context, method, path string, body any, out any) error {
	// Never send a token to a pagination URL outside Apple's API.
	u, err := url.Parse(path)
	base, _ := url.Parse(c.base)
	if err != nil {
		return errors.New("Apple 分页地址无效")
	}
	u = base.ResolveReference(u)
	if u.Scheme != base.Scheme || u.Host != base.Host || u.User != nil || !strings.HasPrefix(u.Path, "/v1/") {
		return errors.New("Apple 分页地址无效")
	}
	token, err := c.token()
	if err != nil {
		return err
	}
	var raw []byte
	if body != nil {
		raw, err = json.Marshal(body)
		if err != nil {
			return errors.New("邀请数据无效")
		}
	}
	q, err := http.NewRequestWithContext(ctx, method, u.String(), bytes.NewReader(raw))
	if err != nil {
		return errors.New("邀请请求无效")
	}
	q.Header.Set("Authorization", "Bearer "+token)
	q.Header.Set("Content-Type", "application/json")
	resp, err := c.http.Do(q)
	if err != nil {
		return &ascError{uncertain: method != http.MethodGet}
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return &ascError{status: resp.StatusCode, uncertain: method != http.MethodGet && resp.StatusCode >= 500}
	}
	if out != nil {
		if json.NewDecoder(io.LimitReader(resp.Body, 2<<20)).Decode(out) != nil {
			return &ascError{uncertain: method != http.MethodGet}
		}
	}
	return nil
}

type ascResource struct {
	ID         string `json:"id"`
	Type       string `json:"type"`
	Attributes struct {
		Email           string `json:"email"`
		State           string `json:"state"`
		IsInternalGroup bool   `json:"isInternalGroup"`
	} `json:"attributes"`
	Relationships struct {
		App struct {
			Data struct {
				ID string `json:"id"`
			} `json:"data"`
		} `json:"app"`
	} `json:"relationships"`
}
type ascList struct {
	Data  []ascResource `json:"data"`
	Links struct {
		Next string `json:"next"`
	} `json:"links"`
}

func (c *ascClient) validateGroup(ctx context.Context) error {
	var d struct {
		Data ascResource `json:"data"`
	}
	if err := c.call(ctx, "GET", "/v1/betaGroups/"+ascGroup+"?include=app", nil, &d); err != nil {
		return err
	}
	if d.Data.ID != ascGroup || d.Data.Attributes.IsInternalGroup || d.Data.Relationships.App.Data.ID != ascApp {
		return errors.New("邀请目标组不匹配，请联系管理员")
	}
	return nil
}
func (c *ascClient) find(ctx context.Context, email string) (*ascResource, bool, error) {
	// Apple returns state:null without filter[apps]. Query our app first;
	// a team-wide fallback only locates an existing account for group assignment.
	for _, scoped := range []bool{true, false} {
		values := url.Values{"filter[email]": {email}, "limit": {"200"}}
		if scoped {
			values.Set("filter[apps]", ascApp)
		}
		path := "/v1/betaTesters?" + values.Encode()
		seen := map[string]bool{}
		for path != "" {
			if seen[path] || len(seen) > 50 {
				return nil, false, errors.New("Apple 分页异常")
			}
			seen[path] = true
			var d ascList
			if err := c.call(ctx, "GET", path, nil, &d); err != nil {
				return nil, false, err
			}
			for _, e := range d.Data {
				if strings.EqualFold(strings.TrimSpace(e.Attributes.Email), email) {
					member, err := c.member(ctx, e.ID)
					return &e, member, err
				}
			}
			path = d.Links.Next
		}
	}
	return nil, false, nil
}
func (c *ascClient) member(ctx context.Context, id string) (bool, error) {
	path := "/v1/betaTesters/" + url.PathEscape(id) + "/betaGroups?limit=200"
	seen := map[string]bool{}
	for path != "" {
		if seen[path] || len(seen) > 50 {
			return false, errors.New("Apple 分页异常")
		}
		seen[path] = true
		var d ascList
		if err := c.call(ctx, "GET", path, nil, &d); err != nil {
			return false, err
		}
		for _, g := range d.Data {
			if g.ID == ascGroup {
				return true, nil
			}
		}
		path = d.Links.Next
	}
	return false, nil
}
func invitationState(state string) string {
	switch state {
	case "INVITED":
		return "invited"
	case "ACCEPTED":
		return "accepted"
	case "INSTALLED":
		return "installed"
	}
	return "pending"
}
func inviteDone(s string) bool {
	return s == "invited" || s == "accepted" || s == "installed" || s == "submitted"
}
func inviteBusy(s string) bool { return s == "queued" || s == "processing" }

// Every queue and phase change reaches disk before an Apple write. Immutable
// invitation replacements keep snapshots safe while HTTP handlers render them.
func (s *waitlistStore) changeInvite(id string, fn func(*WaitlistEntry) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	for i, e := range s.entries {
		if e.ID == id {
			before := e
			if e.Invitation != nil {
				v := *e.Invitation
				e.Invitation = &v
			}
			if err := fn(&e); err != nil {
				return err
			}
			s.entries[i] = e
			if err := s.save(); err != nil {
				s.entries[i] = before
				return err
			}
			return nil
		}
	}
	return os.ErrNotExist
}
func (r *Relay) queueInvites(ids []string, mode string) (int, error) {
	if r.asc == nil || r.asc.problem != "" {
		return 0, errors.New("自动邀请尚未配置")
	}
	if len(ids) == 0 || len(ids) > 100 {
		return 0, errors.New("每次请选择 1–100 位申请者")
	}
	s := r.waitlist
	s.mu.Lock()
	defer s.mu.Unlock()
	before := append([]WaitlistEntry(nil), s.entries...)
	n := 0
	seen := map[string]bool{}
	for _, id := range ids {
		if seen[id] {
			continue
		}
		seen[id] = true
		found := false
		for i, e := range s.entries {
			if e.ID != id {
				continue
			}
			found = true
			v := WaitlistInvite{AppID: ascApp, GroupID: ascGroup}
			if e.Invitation != nil {
				v = *e.Invitation
			}
			if inviteBusy(v.Status) {
				break
			}
			if mode == "sync" {
				if e.Status != "approved" {
					break
				}
			} else {
				if mode == "invite" && (inviteDone(v.Status) || v.Status == "uncertain" || v.NeedsReconcile || v.SentAt != nil) {
					break
				}
				if mode == "reinvite" && (e.Status != "approved" || v.Status == "accepted" || v.Status == "installed") {
					break
				}
				e.Status = "approved"
				now := time.Now()
				e.DecidedAt = &now
			}
			v.Status = "queued"
			v.Mode = mode
			if mode != "sync" {
				v.Phase = "checking"
				v.Error = ""
			}
			v.Updated = time.Now()
			e.Invitation = &v
			s.entries[i] = e
			n++
			break
		}
		if !found {
			s.entries = before
			return 0, errors.New("有申请已被移除，请刷新后再试")
		}
	}
	if n > 0 {
		if err := s.save(); err != nil {
			s.entries = before
			return 0, errors.New("没有保存成功，请重试")
		}
	}
	return n, nil
}

func (r *Relay) inviteWorker(ctx context.Context) {
	// An interrupted write is reconciled read-only, never blindly replayed.
	s := r.waitlist
	s.mu.Lock()
	before := append([]WaitlistEntry(nil), s.entries...)
	for i, e := range s.entries {
		if e.Invitation != nil && e.Invitation.Status == "processing" {
			v := *e.Invitation
			v.Status = "queued"
			if v.Phase != "checking" {
				v.Mode = "sync"
				v.NeedsReconcile = true
				v.Error = "上次邀请回执未确认"
			}
			e.Invitation = &v
			s.entries[i] = e
		}
	}
	if err := s.save(); err != nil {
		s.entries = before
	}
	s.mu.Unlock()
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		}
		if ctx.Err() == nil {
			var entry *WaitlistEntry
			s.mu.Lock()
			for _, e := range s.entries {
				if e.Invitation != nil && e.Invitation.Status == "queued" {
					copy := e
					entry = &copy
					break
				}
			}
			s.mu.Unlock()
			if entry == nil {
				continue
			}
			r.processInvite(ctx, *entry)
		}
	}
}
func (r *Relay) processInvite(parent context.Context, e WaitlistEntry) {
	ctx, cancel := context.WithTimeout(parent, 90*time.Second)
	defer cancel()
	v := *e.Invitation
	v.Status = "processing"
	v.Updated = time.Now()
	save := func() error {
		return r.waitlist.changeInvite(e.ID, func(x *WaitlistEntry) error {
			if x.Status != "approved" {
				return errors.New("申请尚未通过")
			}
			copy := v
			x.Invitation = &copy
			return nil
		})
	}
	if save() != nil {
		return
	}
	finish := func(status, msg string) {
		if status == "invited" || status == "accepted" || status == "installed" {
			v.NeedsReconcile = false
		}
		v.Status = status
		v.Error = msg
		v.Updated = time.Now()
		_ = save()
	}
	failInvite := func(err error) {
		var ae *ascError
		if (errors.As(err, &ae) && ae.uncertain) || v.NeedsReconcile || v.SentAt != nil {
			v.NeedsReconcile = true
			finish("uncertain", err.Error())
		} else {
			finish("failed", err.Error())
		}
	}
	if err := r.asc.validateGroup(ctx); err != nil {
		failInvite(err)
		return
	}
	tester, member, err := r.asc.find(ctx, e.Email)
	if err != nil {
		failInvite(err)
		return
	}
	oldUncertain := v.NeedsReconcile || (v.Phase != "" && v.Phase != "checking") || v.Error != ""
	v.Phase = "checking"
	if tester != nil {
		v.TesterID = tester.ID
	}
	if tester != nil && member && tester.Attributes.State == "" && v.Mode != "reinvite" {
		v.NeedsReconcile = true
		finish("uncertain", "Apple 尚未返回邀请状态，请稍后同步")
		return
	}
	if v.Mode == "sync" {
		if tester != nil && member && invitationState(tester.Attributes.State) != "pending" {
			finish(invitationState(tester.Attributes.State), "")
		} else if oldUncertain || v.SentAt != nil {
			v.NeedsReconcile = true
			finish("uncertain", "Apple 尚未确认邀请，请稍后同步")
		} else {
			finish("pending", "")
		}
		return
	}
	if tester != nil && member && v.Mode != "reinvite" && inviteDone(invitationState(tester.Attributes.State)) {
		finish(invitationState(tester.Attributes.State), "")
		return
	}
	if tester != nil && member && v.Mode == "reinvite" && (tester.Attributes.State == "ACCEPTED" || tester.Attributes.State == "INSTALLED") {
		finish(invitationState(tester.Attributes.State), "")
		return
	}
	var method, path string
	var body any
	ref := func(typ, id string) map[string]string { return map[string]string{"type": typ, "id": id} }
	switch {
	case tester == nil:
		v.Phase = "creating"
		method = "POST"
		path = "/v1/betaTesters"
		body = map[string]any{"data": map[string]any{"type": "betaTesters", "attributes": map[string]string{"email": e.Email, "firstName": e.Name}, "relationships": map[string]any{"betaGroups": map[string]any{"data": []any{ref("betaGroups", ascGroup)}}}}}
	case !member:
		v.Phase = "joining"
		method = "POST"
		path = "/v1/betaGroups/" + ascGroup + "/relationships/betaTesters"
		body = map[string]any{"data": []any{ref("betaTesters", tester.ID)}}
	default:
		v.Phase = "sending"
		method = "POST"
		path = "/v1/betaTesterInvitations"
		body = map[string]any{"data": map[string]any{"type": "betaTesterInvitations", "relationships": map[string]any{"app": map[string]any{"data": ref("apps", ascApp)}, "betaTester": map[string]any{"data": ref("betaTesters", tester.ID)}}}}
	}
	if save() != nil {
		return
	} // No mutation without a durable intent.
	var created struct {
		Data ascResource `json:"data"`
	}
	var out any
	if v.Phase == "creating" {
		out = &created
	}
	if err := r.asc.call(ctx, method, path, body, out); err != nil {
		failInvite(err)
		return
	}
	now := time.Now()
	v.SentAt = &now
	if created.Data.ID != "" {
		v.TesterID = created.Data.ID
	}
	// A group assignment may itself send Apple's standard invitation. Do not
	// immediately call resend, even if the read model has not caught up yet.
	v.NeedsReconcile = false
	v.Status = "submitted"
	v.Error = ""
	v.Updated = now
	if save() != nil {
		return
	}
	tester, member, err = r.asc.find(ctx, e.Email)
	if err == nil && tester != nil && member {
		v.TesterID = tester.ID
		if st := invitationState(tester.Attributes.State); st != "pending" {
			finish(st, "")
			return
		}
	}
	finish("submitted", "Apple 已接收，请稍后同步确认")
}

func (r *Relay) inviteAdmin(mux *http.ServeMux) {
	for _, a := range []string{"invite", "sync", "reinvite"} {
		mode := a
		mux.HandleFunc("/admin/waitlist-"+a, func(w http.ResponseWriter, q *http.Request) {
			var b struct {
				IDs []string `json:"ids"`
			}
			if q.Method != "POST" || json.NewDecoder(io.LimitReader(q.Body, 8192)).Decode(&b) != nil {
				fail(w, 400, "input", "请检查选择")
				return
			}
			n, err := r.queueInvites(b.IDs, mode)
			if err != nil {
				fail(w, 400, "invite", err.Error())
				return
			}
			writeJSON(w, 200, map[string]any{"queued": n})
		})
	}
}
