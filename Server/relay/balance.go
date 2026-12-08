package main

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

// The DeepSeek account balance, read with the relay's own key for the admin page. Prepaid: the
// worst case is the balance running out and lookups pausing, so the page shows how long it lasts.

const (
	balanceEvery = 10 * time.Minute
	balanceRetry = time.Minute
)

type balanceCache struct {
	mu      sync.Mutex
	value   *float64
	checked time.Time
	next    time.Time
}

// Returns the last known balance in yuan (nil when never read) and when it was read.
func (r *Relay) deepseekBalance() (*float64, time.Time) {
	b := &r.balance
	b.mu.Lock()
	defer b.mu.Unlock()
	if time.Now().Before(b.next) {
		return b.value, b.checked
	}
	b.next = time.Now().Add(balanceRetry)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	q, _ := http.NewRequestWithContext(ctx, http.MethodGet, r.upstream+"/user/balance", nil)
	q.Header.Set("Authorization", "Bearer "+r.key)
	q.Header.Set("Accept", "application/json")
	resp, err := r.client.Do(q)
	if err != nil {
		log.Printf("balance: upstream unreachable") // never the error itself: it could quote the request
		return b.value, b.checked
	}
	defer resp.Body.Close()
	var body struct {
		Infos []struct {
			Currency string          `json:"currency"`
			Total    json.RawMessage `json:"total_balance"`
		} `json:"balance_infos"`
	}
	if resp.StatusCode != 200 || json.NewDecoder(io.LimitReader(resp.Body, 64<<10)).Decode(&body) != nil {
		log.Printf("balance: upstream status %d", resp.StatusCode)
		return b.value, b.checked
	}
	for _, info := range body.Infos {
		if info.Currency != "CNY" {
			continue
		}
		if v, err := strconv.ParseFloat(strings.Trim(string(info.Total), `"`), 64); err == nil {
			b.value, b.checked, b.next = &v, time.Now(), time.Now().Add(balanceEvery)
		}
	}
	return b.value, b.checked
}

// Caller holds mu. Estimated spend over the seven whole Beijing days before today.
func (r *Relay) weekSpent() float64 {
	now := time.Now().In(beijing)
	total := 0.0
	for i := 1; i <= 7; i++ {
		if d := r.state.Days[now.AddDate(0, 0, -i).Format("2006-01-02")]; d != nil {
			total += d.CostCNY
		}
	}
	return total
}
