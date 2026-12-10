package bootstrap

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// Run by ios-ipa.yml against the shipping JS bundle in a fresh WebKit data store.
func TestWebKitHost(t *testing.T) {
	assets, launcher := os.Getenv("COURSIVE_TEST_HOST_ASSETS"), os.Getenv("COURSIVE_TEST_WEBKIT")
	if assets == "" || launcher == "" {
		t.Skip("requires bundled assistant and WebKit smoke launcher")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 90*time.Second)
	defer cancel()
	ready := make(chan Ready, 1)
	var config WebHostConfig
	opts := Options{Library: t.TempDir(), DataDir: t.TempDir(), Addr: "127.0.0.1:0", WebAssets: assets, WebConfig: func(value WebHostConfig) { config = value }}
	agentDir := filepath.Join(opts.DataDir, "agent")
	if err := os.MkdirAll(agentDir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(agentDir, "models-dev.json"), []byte("{}"), 0600); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() { done <- Run(ctx, opts, func(r Ready) { ready <- r }) }()
	var native Ready
	select {
	case err := <-done:
		t.Fatal(err)
	case native = <-ready:
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	defer func() { cancel(); <-done }()
	call := func(method, path string, request any) (int, map[string]any) {
		t.Helper()
		body, err := json.Marshal(request)
		if err != nil {
			t.Fatal(err)
		}
		req, err := http.NewRequestWithContext(ctx, method, config.Origin+path, bytes.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Authorization", "Bearer "+config.Token)
		req.Header.Set("X-Coursive-Settings", native.SettingsKey)
		req.Header.Set("Content-Type", "application/json")
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		out := map[string]any{}
		if err = json.NewDecoder(res.Body).Decode(&out); err != nil {
			t.Fatal(path, err)
		}
		return res.StatusCode, out
	}
	start := func() func() {
		t.Helper()
		args, _ := json.Marshal(config)
		cmd := exec.CommandContext(ctx, launcher)
		cmd.Stdin = bytes.NewReader(args)
		cmd.Stderr = os.Stderr
		out, err := cmd.StdoutPipe()
		if err != nil {
			t.Fatal(err)
		}
		if err := cmd.Start(); err != nil {
			t.Fatal(err)
		}
		var stopOnce sync.Once
		stop := func() { stopOnce.Do(func() { cmd.Process.Kill(); cmd.Wait() }) }
		wasm := make(chan bool, 1)
		go func() { scan := bufio.NewScanner(out); wasm <- scan.Scan() && scan.Text() == "wasm-ready" }()
		for i := 0; i < 110; i++ {
			status, info := call("GET", "/api/agent/status", nil)
			if status == 200 && info["status"].(map[string]any)["state"] == "ready" {
				select {
				case ok := <-wasm:
					if !ok {
						stop()
						t.Fatal("WebKit did not execute bundled QuickJS")
					}
				case <-time.After(30 * time.Second):
					stop()
					t.Fatal("QuickJS worker timed out")
				}
				return stop
			}
			time.Sleep(250 * time.Millisecond)
		}
		stop()
		t.Fatal("bundled assistant did not report ready")
		return nil
	}
	stop := start()
	defer func() { stop() }()
	status, prefs := call("GET", "/agent/prefs", nil)
	if status != 200 {
		stop()
		t.Fatal("preferences", status, prefs)
	}
	status, _ = call("PUT", "/agent/prefs", map[string]string{"thinking": "low"})
	stop()
	if status != 200 {
		t.Fatal("failed to save preferences", status)
	}
	waitOffline := func() {
		t.Helper()
		for i := 0; i < 40; i++ {
			_, data := call("GET", "/api/agent/status", nil)
			if data["status"].(map[string]any)["state"] != "ready" {
				return
			}
			time.Sleep(100 * time.Millisecond)
		}
		t.Fatal("host did not disconnect")
	}
	waitOffline()
	stop = start()
	status, prefs = call("GET", "/agent/prefs", nil)
	if status != 200 || prefs["thinking"] != "low" {
		t.Fatalf("preferences after recovery: %d %v", status, prefs)
	}
	providerURL := modelFixture(t)
	discoveryStatus, discovery := call("POST", "/agent/discover", map[string]string{"base_url": providerURL, "api": "openai-completions"})
	modelList, _ := json.Marshal(discovery["models"])
	if discoveryStatus != 200 || !strings.Contains(string(modelList), "fixture") {
		t.Fatal("model discovery", discoveryStatus, discovery["error"])
	}
	for _, protocol := range []string{"openai-completions", "openai-responses", "anthropic-messages", "google-generative-ai"} {
		t.Run(protocol, func(t *testing.T) {
			status, response := call("PUT", "/api/assistant/providers/"+protocol, map[string]any{"base_url": providerURL, "api": protocol, "api_key": "fixture-token", "models": []map[string]string{{"id": "fixture"}}})
			if status != 200 {
				t.Fatalf("configure: %d %v", status, response["error"])
			}
			status, response = call("POST", "/agent/providers/"+protocol+"/test", map[string]string{"model": "fixture"})
			if status != 200 || response["reply"] != "fixture-ok" {
				t.Fatalf("reply: %d %v", status, response)
			}
		})
	}
	status, _ = call("PUT", "/agent/prefs", map[string]any{"provider": "openai-completions", "model": "fixture", "autoTitle": false})
	if status != 200 {
		t.Fatal("select model", status)
	}
	req, err := http.NewRequestWithContext(ctx, "POST", config.Origin+"/agent/chat", strings.NewReader(`{"message":"test message"}`))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+config.Token)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	body, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil || res.StatusCode != 200 || !strings.Contains(string(body), "fixture-ok") || !strings.Contains(string(body), `"type":"done"`) {
		t.Fatalf("chat: %d %s %v", res.StatusCode, body, err)
	}
	for _, event := range []string{`"type":"thinking"`, `"type":"tool_start"`, `"type":"tool_end"`, `"type":"text"`} {
		if !strings.Contains(string(body), event) {
			t.Fatalf("missing SSE event %s: %s", event, body)
		}
	}
	first := strings.SplitN(string(body), "\n", 2)[0]
	var session struct {
		ID string `json:"session_id"`
	}
	if err = json.Unmarshal([]byte(strings.TrimPrefix(first, "data: ")), &session); err != nil || session.ID == "" {
		t.Fatal("missing conversation ID", err)
	}
	stop()
	waitOffline()
	stop = start()
	status, history := call("GET", "/agent/sessions/"+session.ID, nil)
	contents, _ := json.Marshal(history["messages"])
	if status != 200 || !strings.Contains(string(contents), "fixture-ok") {
		t.Fatal("conversation did not recover", status, history["error"])
	}
}
