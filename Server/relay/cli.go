package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"
)

// The `fanwai` command on the server: it talks to the running relay on 127.0.0.1.
//
//	fanwai devpass <备注>                    发一张开发者通行证（免上限，只显示这一次）
//	fanwai disable|enable <使用编号>         暂停 / 恢复一个安装
//	fanwai list                              所有安装：编号、类型、近 7 天花费、最近使用
//	fanwai stats                             总花费、每天的次数
//	fanwai off | on                          关 / 开整个官方服务
//	fanwai cap <每天次数> [每天上限元]       旧码每日总首数、每个编号每日金额
//	fanwai log [YYYY-MM-DD]                  当天每首歌：花费、有没有查到故事
//	fanwai forget <邮箱>                     按对方要求删掉一条测试申请
func cli(args []string) int {
	admin := "http://" + env("FANWAI_ADMIN", "127.0.0.1:8788")
	call := func(path string, body any) ([]byte, int) {
		data, _ := json.Marshal(body)
		resp, err := http.Post(admin+path, "application/json", bytes.NewReader(data))
		if err != nil {
			fmt.Fprintln(os.Stderr, "relay is not running:", err)
			return nil, 0
		}
		defer resp.Body.Close()
		out, _ := io.ReadAll(resp.Body)
		return out, resp.StatusCode
	}
	num := func(i, fallback int) int {
		if len(args) > i {
			if v, err := strconv.Atoi(args[i]); err == nil {
				return v
			}
		}
		return fallback
	}
	if len(args) == 0 {
		args = []string{"help"}
	}
	switch args[0] {
	case "devpass":
		if len(args) < 2 {
			fmt.Println("fanwai devpass <备注>")
			return 2
		}
		out, status := call("/admin/devpass", map[string]any{"note": strings.Join(args[1:], " ")})
		var made struct {
			Token   string `json:"token"`
			UsageID string `json:"usageID"`
		}
		if status != 200 || json.Unmarshal(out, &made) != nil || made.Token == "" {
			fmt.Println(string(out))
			return 1
		}
		fmt.Printf("开发者通行证 %s（免上限）。下面这串只显示这一次：\n%s\n作废：fanwai disable %s\n", made.UsageID, made.Token, made.UsageID)
	case "forget":
		if len(args) < 2 {
			fmt.Println("fanwai forget <邮箱>")
			return 2
		}
		out, status := call("/admin/waitlist-delete", map[string]any{"email": args[1]})
		if status != 200 {
			fmt.Println(strings.TrimSpace(string(out)))
			return 1
		}
		fmt.Println("已删除 " + args[1] + " 的测试申请")
	case "disable", "enable":
		if len(args) < 2 {
			fmt.Println("fanwai " + args[0] + " <使用编号>")
			return 2
		}
		out, status := call("/admin/installation-update", map[string]any{"id": strings.ToUpper(strings.TrimSpace(args[1])), "disabled": args[0] == "disable"})
		if status != 200 {
			fmt.Println("没有这个使用编号：", strings.TrimSpace(string(out)))
			return 1
		}
		fmt.Println(map[string]string{"disable": "已暂停 ", "enable": "已恢复 "}[args[0]] + strings.ToUpper(args[1]))
	case "list":
		out, status := call("/admin/installations", nil)
		var list []struct {
			ID       string               `json:"id"`
			Note     string               `json:"note"`
			Kind     string               `json:"kind"`
			Exempt   bool                 `json:"exempt"`
			Disabled bool                 `json:"disabled"`
			LastUsed time.Time            `json:"lastUsed"`
			Build    string               `json:"build"`
			Usage    map[string]*UsageDay `json:"usage"`
		}
		if status != 200 || json.Unmarshal(out, &list) != nil {
			fmt.Println(string(out))
			return 1
		}
		week := map[string]bool{}
		for i := 0; i < 7; i++ {
			week[time.Now().In(beijing).AddDate(0, 0, -i).Format("2006-01-02")] = true
		}
		kinds := map[string]string{"dev": "开发", "legacy": "旧版", "attest": "新版"}
		for _, p := range list {
			cost := 0.0
			for day, u := range p.Usage {
				if week[day] {
					cost += u.CostCNY
				}
			}
			last := "未用过"
			if !p.LastUsed.IsZero() && p.LastUsed.Year() > 1 {
				last = p.LastUsed.In(beijing).Format("01-02 15:04")
			}
			flags := ""
			if p.Exempt {
				flags += "  免上限"
			}
			if p.Disabled {
				flags += "  已暂停"
			}
			fmt.Printf("%s  %-4s 近7天 ¥%6.2f  %s  %-10s %s%s\n", p.ID, kinds[p.Kind], cost, last, p.Build, p.Note, flags)
		}
	case "stats":
		out, _ := call("/admin/stats", nil)
		var s struct {
			Enabled      bool            `json:"enabled"`
			Paused       string          `json:"paused"`
			DailySongs   int             `json:"dailySongs"`
			DailyCostCNY float64         `json:"dailyCostCNY"`
			Passes       int             `json:"passes"`
			SongsUsed    int             `json:"songsUsed"`
			SongsGranted int             `json:"songsGranted"`
			CostCNY      float64         `json:"costCNY"`
			Days         map[string]*Day `json:"days"`
		}
		if json.Unmarshal(out, &s) != nil {
			return 1
		}
		state := "开着"
		if !s.Enabled {
			state = "关着"
		} else if s.Paused != "" {
			state = "暂停中（" + s.Paused + "）"
		}
		fmt.Printf("官方服务：%s    每个编号每日 ¥%.0f，旧版体验码每日 %d 首\n", state, s.DailyCostCNY, s.DailySongs)
		fmt.Printf("记录 %d 条，旧版体验码已用 %d / 发出 %d 首，累计估算花费 ¥%.2f\n", s.Passes, s.SongsUsed, s.SongsGranted, s.CostCNY)
		days := make([]string, 0, len(s.Days))
		for d := range s.Days {
			days = append(days, d)
		}
		sort.Strings(days)
		for _, d := range days {
			v := s.Days[d]
			fmt.Printf("%s  %3d 首  ¥%.2f  模型 %d 次  搜索 %d 次  读网页 %d 次  用缓存 %d 次\n", d, v.Songs, v.CostCNY, v.Chat, v.Search, v.Fetch, v.Cached)
		}
	case "off", "on":
		out, status := call("/admin/config", map[string]any{"enabled": args[0] == "on"})
		if status != 200 {
			fmt.Println(string(out))
			return 1
		}
		fmt.Println("官方服务已" + map[string]string{"on": "打开", "off": "关闭"}[args[0]])
	case "cap":
		body := map[string]any{}
		if len(args) > 1 {
			body["dailySongs"] = num(1, 150)
		}
		if len(args) > 2 {
			if v, err := strconv.ParseFloat(args[2], 64); err == nil {
				body["dailyCostCNY"] = v
			}
		}
		out, _ := call("/admin/config", body)
		var c Config
		_ = json.Unmarshal(out, &c)
		fmt.Printf("旧版每日 %d 首，每个编号每日 ¥%.0f\n", c.DailySongs, c.DailyCostCNY)
	case "log":
		day := today()
		if len(args) > 1 {
			day = args[1]
		}
		return printLog(filepath.Join(env("FANWAI_DATA", "/var/lib/fanwai"), "log", day+".jsonl"))
	default:
		fmt.Println("fanwai devpass|disable|enable|list|stats|off|on|cap|log|forget")
		return 2
	}
	return 0
}

// One line per lookup: who, which song, calls, cost, and what the app said it found.
func printLog(path string) int {
	data, err := os.ReadFile(path)
	if err != nil {
		fmt.Println("这天没有记录")
		return 0
	}
	type song struct {
		at, pass, title, found string
		chat, search, fetch    int
		cached                 int
		cost                   float64
		failed                 int
	}
	songs := map[string]*song{}
	var order []string
	for _, line := range strings.Split(string(data), "\n") {
		var e map[string]any
		if json.Unmarshal([]byte(line), &e) != nil {
			continue
		}
		id, _ := e["song"].(string)
		pass, _ := e["pass"].(string)
		if id == "" {
			continue
		}
		key := pass + "|" + id
		s := songs[key]
		if s == nil {
			t, _ := e["t"].(string)
			if parsed, err := time.Parse("2006-01-02T15:04:05.000", t); err == nil {
				t = parsed.Format("15:04")
			}
			s = &song{at: t, pass: pass, found: "（App 没回报结果）"}
			songs[key] = s
			order = append(order, key)
		}
		if title, _ := e["title"].(string); title != "" {
			s.title = title
		}
		status, _ := e["status"].(float64)
		switch e["e"] {
		case "chat", "search", "fetch":
			if e["cached"] == true {
				s.cached++
			} else if status >= 200 && status < 300 {
				switch e["e"] {
				case "chat":
					s.chat++
				case "search":
					s.search++
				default:
					s.fetch++
				}
			} else {
				s.failed++
			}
			if c, ok := e["cost"].(float64); ok {
				s.cost += c
			}
		case "outcome":
			cards, _ := e["cards"].(float64)
			story := "没有故事"
			if e["story"] == true {
				story = "有故事"
			}
			s.found = fmt.Sprintf("%d 张卡，%s", int(cards), story)
			if f, _ := e["failed"].(string); f != "" {
				s.found = "失败：" + f
			}
		}
	}
	for _, key := range order {
		s := songs[key]
		fmt.Printf("%s  %-12s %-36s ¥%.3f  模型 %d  搜索 %d  网页 %d  缓存 %d  失败 %d  %s\n",
			s.at, s.pass, s.title, s.cost, s.chat, s.search, s.fetch, s.cached, s.failed, s.found)
	}
	return 0
}
