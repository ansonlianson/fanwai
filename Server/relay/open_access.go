package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

// A random installation credential is separate from the public support number,
// and from the feedback/star identities. It makes no hardware-attestation claim.
type UsageDay struct {
	Lookups      int     `json:"lookups"`
	Calls        int     `json:"calls"`
	Cached       int     `json:"cached"`
	Success      int     `json:"success"`
	Failed       int     `json:"failed"`
	CallErrors   int     `json:"callErrors"`
	CostCNY      float64 `json:"costCNY"`
	UncertainCNY float64 `json:"uncertainCNY,omitempty"`
}

type SpendReservation struct {
	Pass        string  `json:"pass"`
	Day         string  `json:"day"`
	Amount      float64 `json:"amount"`
	DailyExempt bool    `json:"dailyExempt,omitempty"` // fixed at admission, even across restarts or a change of owner
}

func (r *Relay) usageDay(p *Pass, day string) *UsageDay {
	if p.Usage == nil {
		p.Usage = map[string]*UsageDay{}
	}
	if p.Usage[day] == nil {
		p.Usage[day] = &UsageDay{}
	}
	return p.Usage[day]
}

func usageID() string {
	b := make([]byte, 6)
	if _, err := rand.Read(b); err != nil {
		return ""
	}
	return "FWU-" + strings.ToUpper(hex.EncodeToString(b))
}

func validOpenCredential(token string) bool {
	if !strings.HasPrefix(token, "fwt_") || len(token) != 68 {
		return false
	}
	b, err := hex.DecodeString(token[4:])
	return err == nil && len(b) == 32
}

// The phone stores its random secret before registering. Retrying a lost reply
// therefore restores the same installation without minting another credential.
func (r *Relay) installAccess(w http.ResponseWriter, q *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	if q.Method != http.MethodPost {
		fail(w, 405, "bad_request", "只接受 POST")
		return
	}
	token := bearer(q)
	if !validOpenCredential(token) {
		fail(w, 400, "bad_request", "服务凭证格式不对")
		return
	}
	cfg := r.cfg.get()
	r.mu.Lock()
	p, failure := r.authorize(q, cfg)
	if failure == errUpdateRequired {
		r.mu.Unlock()
		failure.write(w)
		return
	}
	if p != nil {
		if p.Source != "open" {
			r.mu.Unlock()
			fail(w, 409, "credential_conflict", "服务凭证不可复用")
			return
		}
		view := r.passView(p, cfg)
		r.mu.Unlock()
		if err := r.save(); err != nil {
			fail(w, 503, "save", "服务连接尚未完成，请重试")
			return
		}
		writeJSON(w, 200, view)
		return
	}
	// 0.5.68 goes out: installations already registered go on, new ones need the new version.
	if cfg.LegacyRegClosed {
		r.mu.Unlock()
		if clientBuild(q) >= firstAttestBuild {
			// 0.5.68 and later register with App Attest and come here only when that failed for a moment. They are
			// up to date: 「请从 TestFlight 更新番外」 would leave them stuck; a retry is the answer (0.5.70).
			fail(w, 503, "attest_retry", "服务连接尚未完成，请重试")
			return
		}
		errUpdateRequired.write(w)
		return
	}
	// Registration protection is independent of songs listened to or looked up.
	ip := hashToken("open-register|" + clientIP(q))
	r.issuing[ip] = within(r.issuing[ip], time.Hour)
	if len(r.issuing[ip]) >= 120 {
		r.mu.Unlock()
		fail(w, 429, "registration_busy", "服务连接繁忙，请稍后再试")
		return
	}
	if len(r.issuing) > 4096 {
		for key, times := range r.issuing {
			if len(within(times, time.Hour)) == 0 {
				delete(r.issuing, key)
			}
		}
	}
	id := usageID()
	for id != "" && r.state.Passes[id] != nil {
		id = usageID()
	}
	if id == "" {
		r.mu.Unlock()
		fail(w, 503, "unavailable", "暂时无法连接服务")
		return
	}
	p = &Pass{Code: id, Label: id, Source: "open", Created: time.Now(), Devices: []string{hashToken(token)}}
	r.state.Passes[id] = p
	r.byToken[hashToken(token)] = id
	r.issuing[ip] = append(r.issuing[ip], time.Now())
	r.dirty = true
	view := r.passView(p, cfg)
	r.mu.Unlock()
	if err := r.save(); err != nil {
		fail(w, 503, "save", "服务连接尚未完成，请重试")
		return
	}
	writeJSON(w, 200, view)
}

// Caller holds mu. Both settled spend and requests already sent upstream count.
func (r *Relay) budgetTotals() (day, month, pendingDay, pendingMonth float64) {
	todayKey := today()
	monthKey := todayKey[:7]
	for date, d := range r.state.Days {
		if date == todayKey {
			day += d.CostCNY
		}
		if strings.HasPrefix(date, monthKey) {
			month += d.CostCNY
		}
	}
	for _, hold := range r.state.Reservations {
		if hold.Day == todayKey {
			pendingDay += hold.Amount
		}
		if strings.HasPrefix(hold.Day, monthKey) {
			pendingMonth += hold.Amount
		}
	}
	return
}

// Daily spend follows the authenticated pass and its outstanding reservations.
// A provider call belongs to the Beijing day on which its reservation was made.
func (r *Relay) personalBudgetReached(cfg Config, p *Pass, day string, additional float64) bool {
	if cfg.DailyCostCNY <= 0 || p.Exempt {
		return false
	}
	var spent float64
	if u := p.Usage[day]; u != nil {
		spent = u.CostCNY
	}
	for _, hold := range r.state.Reservations {
		if hold.Pass == p.Code && hold.Day == day {
			spent += hold.Amount
		}
	}
	return spent+additional > cfg.DailyCostCNY+1e-9
}

func (r *Relay) monthReached(cfg Config, additional float64) bool {
	if cfg.MonthlyCostCNY <= 0 {
		return false
	}
	_, month, _, pending := r.budgetTotals()
	return month+pending+additional > cfg.MonthlyCostCNY+1e-9
}

func (r *Relay) searchBudgetPaused(cfg Config, p *Pass) bool {
	return r.personalBudgetReached(cfg, p, today(), toolCost) || (cfg.BudgetMode != "alert" && r.monthReached(cfg, toolCost))
}

func reservationCost(kind string, payload []byte, cfg Config) float64 {
	if kind != "chat" {
		return toolCost
	}
	// Input bytes conservatively bound tokens; use peak miss/output prices even
	// off-peak and with cache hits. The proxy also bounds request and output size.
	return float64(len(payload)+1024)*2/1e6 + float64(cfg.MaxTokens)*8/1e6
}

func (r *Relay) reserveSpend(w http.ResponseWriter, a *admitted, kind string, payload []byte, cfg Config) (string, bool) {
	amount := reservationCost(kind, payload, cfg)
	r.mu.Lock()
	count := 0
	for _, hold := range r.state.Reservations {
		if hold.Pass == a.pass.Code {
			count++
		}
	}
	limit := 8
	if a.pass.Testing {
		limit = 16
	}
	if len(r.state.Reservations) >= 64 || count >= limit {
		r.mu.Unlock()
		fail(w, 503, "service_busy", "查找繁忙，请稍后重试")
		return "", false
	}
	exempt := a.pass.Exempt
	day := today()
	if r.personalBudgetReached(cfg, a.pass, day, amount) {
		r.mu.Unlock()
		fail(w, 429, "personal_daily_budget", "今日查询额度已用完，请在「设置」中联系作者。")
		return "", false
	}
	if cfg.BudgetMode != "alert" && r.monthReached(cfg, amount) {
		r.mu.Unlock()
		fail(w, 503, "service_budget", "查找暂时暂停，请稍后重试")
		return "", false
	}
	id := usageID()
	if id == "" {
		r.mu.Unlock()
		fail(w, 503, "service_busy", "查找繁忙，请稍后重试")
		return "", false
	}
	if r.state.Reservations == nil {
		r.state.Reservations = map[string]SpendReservation{}
	}
	r.state.Reservations[id] = SpendReservation{Pass: a.pass.Code, Day: day, Amount: amount, DailyExempt: exempt}
	a.reservation = id
	r.dirty = true
	r.mu.Unlock()
	// No paid request leaves until its reservation has reached durable storage.
	if err := r.save(); err != nil {
		r.mu.Lock()
		delete(r.state.Reservations, id)
		r.dirty = true
		r.mu.Unlock()
		fail(w, 503, "service_busy", "查找暂时不可用，请稍后重试")
		return "", false
	}
	return id, true
}

func (r *Relay) finishReservation(id string, a *admitted, _ float64, uncertain bool) {
	r.mu.Lock()
	defer r.mu.Unlock()
	hold, ok := r.state.Reservations[id]
	if !ok {
		return
	} // Successful settlement already removed it under this lock.
	delete(r.state.Reservations, id)
	if uncertain {
		r.addUncertain(hold)
	} else if a.pass.isDevice() {
		r.usageDay(a.pass, hold.Day).CallErrors++
	}
	r.dirty = true
}

func (r *Relay) addUncertain(hold SpendReservation) {
	d := r.state.Days[hold.Day]
	if d == nil {
		d = &Day{}
		r.state.Days[hold.Day] = d
	}
	d.CostCNY += hold.Amount
	if hold.DailyExempt {
		d.DailyExemptCostCNY += hold.Amount
	}
	d.UncertainCNY += hold.Amount
	if p := r.state.Passes[hold.Pass]; p != nil {
		p.CostCNY += hold.Amount
		u := r.usageDay(p, hold.Day)
		u.CostCNY += hold.Amount
		if p.isDevice() {
			u.UncertainCNY += hold.Amount
			u.CallErrors++
		}
	}
}

func (r *Relay) recoverReservations() {
	// An interrupted request may have been charged by the provider. Conservatively
	// book its upper bound, visibly as uncertain; a restart never frees that spend.
	for id, hold := range r.state.Reservations {
		r.addUncertain(hold)
		delete(r.state.Reservations, id)
		r.dirty = true
	}
	if r.state.Reservations == nil {
		r.state.Reservations = map[string]SpendReservation{}
	}
}

func (r *Relay) recordOutcome(id string, success bool, build string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	p := r.state.Passes[id]
	if p == nil {
		return
	}
	u := r.usageDay(p, today())
	if success {
		u.Success++
	} else {
		u.Failed++
	}
	if len(build) <= 48 {
		p.Build = build
	}
	p.LastUsed = time.Now()
	r.dirty = true
}

func (r *Relay) sweepUsage() {
	r.mu.Lock()
	defer r.mu.Unlock()
	defer r.sweepSessions(time.Now()) // after the passes below, still under the lock
	cut := time.Now().In(beijing).AddDate(0, 0, -logDays).Format("2006-01-02")
	for id, p := range r.state.Passes {
		for day := range p.Usage {
			if day < cut {
				delete(p.Usage, day)
				r.dirty = true
			}
		}
		last := p.LastUsed
		if last.IsZero() {
			last = p.Created
		}
		// Developer passes and exempt installations are anson's own; they stay.
		if p.isDevice() && p.Source != "dev" && !p.Exempt && time.Since(last) > logDays*24*time.Hour {
			active := false
			for _, hold := range r.state.Reservations {
				if hold.Pass == id {
					active = true
				}
			}
			if !active {
				for _, hash := range p.Devices {
					delete(r.byToken, hash)
				}
				delete(r.state.Passes, id)
				r.dirty = true
			}
		}
	}
}

type sharedCall struct {
	done  chan struct{}
	reply *managementReply
	at    time.Time
	size  int
}

// Concurrent duplicates and a lost-response retry share one upstream answer.
// Only bounded, short-lived response bodies remain in memory; never on disk.
func (r *Relay) deduplicate(kind string, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, q *http.Request) {
		if q.Method != http.MethodPost {
			next(w, q)
			return
		}
		r.mu.Lock()
		p := r.passOf(q)
		open := p != nil && p.isDevice() && !p.Disabled
		code := ""
		if open {
			code = p.Code
		}
		r.mu.Unlock()
		if !open {
			next(w, q)
			return
		}
		raw, err := io.ReadAll(io.LimitReader(q.Body, 600_000))
		if err != nil || len(raw) >= 600_000 {
			fail(w, 413, "bad_request", "请求太大")
			return
		}
		q.Body = io.NopCloser(bytes.NewReader(raw))
		// By installation, not token: a session refreshed mid-lookup still finds its answer.
		key := hashToken(code + "|" + kind + "|" + q.Header.Get("X-Fanwai-Song") + "|" + string(raw))
		r.mu.Lock()
		r.forgetOldReplies()
		if old := r.flights[key]; old != nil {
			r.mu.Unlock()
			select {
			case <-old.done:
				copyReply(w, old.reply)
			case <-q.Context().Done():
			}
			return
		}
		call := &sharedCall{done: make(chan struct{})}
		r.flights[key] = call
		r.mu.Unlock()
		reply := &managementReply{header: http.Header{}, status: 200}
		// The phone may leave mid-call (the app is suspended, the network drops). The answer is
		// still finished and kept, so the same lookup asking again on return gets it at once
		// instead of paying for it twice (REQ-1202 #1, option B).
		next(reply, q.WithContext(context.WithoutCancel(q.Context())))
		r.mu.Lock()
		call.reply = reply
		call.at = time.Now()
		call.size = reply.body.Len()
		if reply.status < 200 || reply.status >= 300 || reply.body.Len() > 512_000 {
			delete(r.flights, key)
		}
		close(call.done)
		r.mu.Unlock()
		copyReply(w, reply)
	}
}

// How long a lookup's answers are kept for the same lookup to ask again: a lookup paused when the
// phone left continues on return within 30 minutes (the app's own limit). Bounded in count and size.
const (
	replyKeep      = 30 * time.Minute
	replyKeepCount = 400
	replyKeepBytes = 48 << 20
)

// Caller holds r.mu.
func (r *Relay) forgetOldReplies() {
	type kept struct {
		key string
		at  time.Time
		n   int
	}
	var done []kept
	total := 0
	for k, old := range r.flights {
		if old.at.IsZero() {
			continue
		}
		if time.Since(old.at) > replyKeep {
			delete(r.flights, k)
			continue
		}
		done = append(done, kept{k, old.at, old.size})
		total += old.size
	}
	if len(done) < replyKeepCount && total < replyKeepBytes {
		return
	}
	sort.Slice(done, func(i, j int) bool { return done[i].at.Before(done[j].at) })
	count := len(done)
	for _, d := range done {
		if count < replyKeepCount && total < replyKeepBytes {
			break
		}
		delete(r.flights, d.key)
		total -= d.n
		count--
	}
}

func copyReply(w http.ResponseWriter, reply *managementReply) {
	for k, values := range reply.header {
		for _, v := range values {
			w.Header().Add(k, v)
		}
	}
	w.WriteHeader(reply.status)
	_, _ = w.Write(reply.body.Bytes())
}

// Caller holds mu.
func (r *Relay) publicInstallation(p *Pass) map[string]any {
	return map[string]any{"id": p.Code, "note": p.Note, "testing": p.Testing, "review": p.Review, "disabled": p.Disabled,
		"created": p.Created, "lastUsed": p.LastUsed, "build": p.Build, "usage": p.Usage, "costCNY": p.CostCNY,
		"exempt": p.Exempt, "kind": r.passKind(p)}
}

func (r *Relay) openAdmin(mux *http.ServeMux) {
	mux.HandleFunc("/admin/installations", func(w http.ResponseWriter, q *http.Request) {
		cfg := r.cfg.get()
		r.mu.Lock()
		defer r.mu.Unlock()
		list := []map[string]any{}
		for _, p := range r.state.Passes {
			if p.isDevice() {
				view := r.publicInstallation(p)
				view["dailyBudgetExempt"] = p.Exempt
				view["searchBudgetPaused"] = r.searchBudgetPaused(cfg, p)
				inFlight := 0
				for _, hold := range r.state.Reservations {
					if hold.Pass == p.Code {
						inFlight++
					}
				}
				view["inFlight"] = inFlight
				list = append(list, view)
			}
		}
		sort.Slice(list, func(i, j int) bool { return list[i]["lastUsed"].(time.Time).After(list[j]["lastUsed"].(time.Time)) })
		writeJSON(w, 200, list)
	})
	mux.HandleFunc("/admin/installation-update", func(w http.ResponseWriter, q *http.Request) {
		var b struct {
			ID       string  `json:"id"`
			Note     *string `json:"note"`
			Testing  *bool   `json:"testing"`
			Review   *bool   `json:"review"`
			Disabled *bool   `json:"disabled"`
			Exempt   *bool   `json:"exempt"`
		}
		if json.NewDecoder(io.LimitReader(q.Body, 8192)).Decode(&b) != nil || (b.Note != nil && len(*b.Note) > 240) {
			fail(w, 400, "input", "请检查输入")
			return
		}
		r.mu.Lock()
		defer r.mu.Unlock()
		p := r.state.Passes[b.ID]
		if p == nil || !p.isDevice() {
			fail(w, 404, "not_found", "没有这个使用编号")
			return
		}
		if b.Note != nil {
			p.Note = strings.TrimSpace(*b.Note)
		}
		if b.Testing != nil {
			p.Testing = *b.Testing
		}
		if b.Review != nil {
			p.Review = *b.Review
		}
		if b.Disabled != nil {
			p.Disabled = *b.Disabled
		}
		if b.Exempt != nil {
			p.Exempt = *b.Exempt
		}
		r.dirty = true
		writeJSON(w, 200, r.publicInstallation(p))
	})
	mux.HandleFunc("/admin/budget", func(w http.ResponseWriter, q *http.Request) {
		cfg := r.cfg.get()
		balance, checked := r.deepseekBalance() // before the state lock: it may wait on the network
		var checkedAt any
		if !checked.IsZero() {
			checkedAt = checked.UTC().Format(time.RFC3339)
		}
		r.mu.Lock()
		defer r.mu.Unlock()
		d, m, pd, pm := r.budgetTotals()
		writeJSON(w, 200, map[string]any{"dailyBudgetScope": "per_pass", "mode": cfg.BudgetMode, "dailyCostCNY": cfg.DailyCostCNY, "monthlyCostCNY": cfg.MonthlyCostCNY,
			"daySpent": d, "dayExemptSpent": r.day().DailyExemptCostCNY, "monthSpent": m, "dayReserved": pd, "monthReserved": pm, "inFlight": len(r.state.Reservations), "reached": r.monthReached(cfg, toolCost),
			"paused": cfg.BudgetMode != "alert" && r.monthReached(cfg, toolCost), "enabled": cfg.Enabled,
			"balanceCNY": balance, "balanceCheckedAt": checkedAt, "weekSpentCNY": r.weekSpent(),
			"note": fmt.Sprintf("费用为估算；在途预留 %d 个调用，超时及重启的不确定费用保守计入。", len(r.state.Reservations))})
	})
}

// The first build that registers with App Attest: 0.5.68 (89).
const firstAttestBuild = 89

// iOS's own User-Agent for the app's requests: "<name>/<build> CFNetwork/<version> Darwin/<version>".
var userAgentBuild = regexp.MustCompile(`^[^/\s]+/(\d+) CFNetwork/`)

// clientBuild is the build number of the app that sent q, or 0 when the User-Agent does not say.
func clientBuild(q *http.Request) int {
	m := userAgentBuild.FindStringSubmatch(q.Header.Get("User-Agent"))
	if m == nil {
		return 0
	}
	n, _ := strconv.Atoi(m[1])
	return n
}
