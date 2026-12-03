package server

import (
	"bufio"
	"context"
	"io"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

type agentProcessTest struct {
	t      *testing.T
	ctx    context.Context
	cmd    *exec.Cmd
	input  io.WriteCloser
	output *bufio.Reader
}

func startAgentProcessTest(t *testing.T, receiver *Server, script string) *agentProcessTest {
	t.Helper()
	node, err := exec.LookPath("node")
	if err != nil {
		t.Skip("cross-runtime regression requires Node")
	}
	if receiver.HostKey == "" {
		receiver.HostKey = "host-fixture"
	}
	api := httptest.NewServer(receiver.Handler())
	t.Cleanup(api.Close)
	ctx, cancel := context.WithTimeout(t.Context(), 30*time.Second)
	cmd := exec.CommandContext(ctx, node, "--input-type=module", "-e",
		script, filepath.Join(receiver.Data.Roots.Data, "agent"))
	cmd.Dir = filepath.Join("..", "..", "..", "agent")
	cmd.Env = append(os.Environ(), "COURSIVE_URL="+api.URL, "COURSIVE_TOKEN="+receiver.Token, "COURSIVE_HOST_KEY="+receiver.HostKey)
	cmd.Stderr = os.Stderr
	t.Cleanup(func() {
		cancel()
		if cmd.Process != nil && cmd.ProcessState == nil {
			_ = cmd.Wait()
		}
	})
	in, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	return &agentProcessTest{t, ctx, cmd, in, bufio.NewReader(out)}
}

func (p *agentProcessTest) expect(stage string) {
	p.t.Helper()
	line, err := p.output.ReadString('\n')
	if err != nil || line != stage+"\n" {
		p.t.Fatalf("expect Node stage %s: %q, %v", stage, line, err)
	}
}

func (p *agentProcessTest) resume() {
	p.t.Helper()
	if _, err := io.WriteString(p.input, "continue\n"); err != nil {
		p.t.Fatal(err)
	}
}

func (p *agentProcessTest) wait() {
	p.t.Helper()
	_ = p.input.Close()
	if err := p.cmd.Wait(); err != nil {
		p.t.Fatal(err)
	}
}
