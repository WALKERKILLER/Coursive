package main

import (
	"context"
	"errors"
	"flag"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/walkerkiller/coursive/daemon/internal/relay"
)

// runRelay serves devices that cannot reach each other. It needs no storage.
// Guide: docs/tutorials/self-hosted-relay.md
func runRelay(args []string) {
	flags := flag.NewFlagSet("relay", flag.ExitOnError)
	addr := flags.String("listen", "127.0.0.1:8787", "host:port behind an HTTPS proxy")
	_ = flags.Parse(args)
	key := os.Getenv("COURSIVE_RELAY_KEY")
	if len(key) < 16 {
		log.Fatal("set COURSIVE_RELAY_KEY to a random text of at least 16 characters")
	}
	listener, err := net.Listen("tcp", *addr)
	if err != nil {
		log.Fatal(err)
	}
	server := &http.Server{Handler: &relay.Server{Key: key}, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: time.Minute}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() {
		<-ctx.Done()
		_ = server.Close()
	}()
	log.Printf("Coursive relay listening on %s", listener.Addr())
	if err := server.Serve(listener); !errors.Is(err, http.ErrServerClosed) {
		log.Fatal(err)
	}
}
