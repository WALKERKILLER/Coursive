// daemon is the Coursive daemon: source plugins for course platforms, a
// high-throughput downloader, transcription and the library index.
// The Flutter app starts it and talks to it over a token-protected local API.
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"

	"github.com/walkerkiller/coursive/daemon/internal/agentenv"
	"github.com/walkerkiller/coursive/daemon/internal/bootstrap"
	"github.com/walkerkiller/coursive/daemon/internal/rootfs"
)

func defaultDataDir() string {
	name := "coursive"
	if d := os.Getenv("XDG_DATA_HOME"); d != "" {
		return filepath.Join(d, name)
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "share", name)
}

func defaultLibrary() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Coursive")
}

// unpack is how the Android app installs its Linux workspace:
// daemon unpack <archive.tar.gz> <dir> [sha256]. It prints "PROGRESS <bytes>"
// lines and runs without the guest, straight from the app's library folder.
func unpack(args []string) {
	if len(args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: daemon unpack <archive.tar.gz> <dir> [sha256]")
		os.Exit(2)
	}
	f, err := os.Open(args[0])
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer f.Close()
	want := ""
	if len(args) > 2 {
		want = args[2]
	}
	var last int64
	err = rootfs.Unpack(f, args[1], want, func(n int64) {
		if n-last >= 1<<20 {
			last = n
			fmt.Printf("PROGRESS %d\n", n)
		}
	})
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	fmt.Println("DONE")
}

// prune is how release packaging slims the bundled agent:
// daemon prune <node_modules>... deletes declarations and source maps
// with the same rule as the in-app runtime setup.
func prune(dirs []string) {
	var freed int64
	for _, d := range dirs {
		freed += agentenv.PruneModules(d)
	}
	fmt.Printf("freed %d MB\n", freed>>20)
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "canvas-files" {
		if err := canvasFiles(os.Args[2:]); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "package-info" {
		json.NewEncoder(os.Stdout).Encode(map[string]string{"data": defaultDataDir(), "library": defaultLibrary()})
		return
	}

	if len(os.Args) > 1 && os.Args[1] == "unpack" {
		unpack(os.Args[2:])
		return
	}
	if len(os.Args) > 1 && os.Args[1] == "prune" {
		prune(os.Args[2:])
		return
	}
	dataDir := flag.String("data", defaultDataDir(), "private state (source plugins, keys, agent config)")
	libRoot := flag.String("library", "", "library root (courses, notes, library.db)")
	addr := flag.String("addr", "127.0.0.1:0", "listen address")
	node := flag.String("node", "", "node binary for the agent host")
	agentScript := flag.String("agent", "", "agent host entry script")
	watchStdin := flag.Bool("exit-on-stdin-eof", false, "exit when the parent closes stdin")
	flag.Parse()

	slog.SetDefault(slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelInfo})))
	if err := run(*dataDir, *libRoot, *addr, *node, *agentScript, *watchStdin); err != nil {
		slog.Error("daemon failed", "err", err)
		os.Exit(1)
	}
}

func run(dataDir, libRoot, addr, node, agentScript string, watchStdin bool) error {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	if watchStdin {
		go func() {
			io.Copy(io.Discard, os.Stdin)
			slog.Info("parent closed stdin, shutting down")
			stop()
		}()
	}
	opts := bootstrap.Options{DataDir: dataDir, Library: libRoot, DefaultLibrary: defaultLibrary(), Addr: addr, Node: node, AgentScript: agentScript, Token: os.Getenv("COURSIVE_TOKEN")}
	return bootstrap.Run(ctx, opts, func(info bootstrap.Ready) {
		data, _ := json.Marshal(info)
		fmt.Printf("COURSIVE_READY %s\n", data)
		os.Stdout.Sync()
	})
}
