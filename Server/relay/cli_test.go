package main

import (
	"bytes"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"testing"
)

// The `fanwai` command against a running relay's loopback admin.
func TestCommandLine(t *testing.T) {
	h := setup(t)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	h.relay.admin(mux)
	srv := &http.Server{Handler: mux}
	go srv.Serve(ln)
	t.Cleanup(func() { srv.Close() })
	t.Setenv("FANWAI_ADMIN", ln.Addr().String())
	run := func(args ...string) (int, string) {
		t.Helper()
		r, w, _ := os.Pipe()
		stdout := os.Stdout
		os.Stdout = w
		code := cli(args)
		w.Close()
		os.Stdout = stdout
		var out bytes.Buffer
		io.Copy(&out, r)
		return code, out.String()
	}
	code, out := run("devpass", "模拟器", "iPhone", "17")
	token := ""
	for _, line := range strings.Split(out, "\n") {
		if strings.HasPrefix(line, "fwd_") {
			token = line
		}
	}
	if code != 0 || len(token) != 68 || !strings.Contains(out, "免上限") {
		t.Fatalf("devpass: %d %q", code, out)
	}
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", token, song("cli", "r"), map[string]any{"query": "cli"}); status != 200 {
		t.Fatal("printed developer pass does not work", status)
	}
	code, out = run("list")
	if code != 0 || !strings.Contains(out, "开发") || !strings.Contains(out, "模拟器 iPhone 17") || !strings.Contains(out, "免上限") {
		t.Fatalf("list: %d %q", code, out)
	}
	id := strings.Fields(out)[0]
	if code, out = run("disable", strings.ToLower(id)); code != 0 {
		t.Fatalf("disable: %q", out)
	}
	if status, _, _ := h.post(h.api, "/ds/v1/tools/search", token, song("cli2", "r"), map[string]any{"query": "cli2"}); status != 403 {
		t.Fatal("disabled developer pass still works", status)
	}
	if code, _ = run("new", "x"); code != 2 {
		t.Fatal("体验码 command still exists")
	}
	h.apply(map[string]any{"name": "a", "email": "gone@example.com", "platform": "apple"}, nil)
	if code, out = run("forget", "gone@example.com"); code != 0 || !strings.Contains(out, "已删除") {
		t.Fatalf("forget: %d %q", code, out)
	}
	if code, _ = run("stats"); code != 0 {
		t.Fatal("stats")
	}
}
