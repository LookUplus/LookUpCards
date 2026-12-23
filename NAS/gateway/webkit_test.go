package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"testing"
	"time"
)

// Only the test binary exposes a random loopback port. All data is synthetic.
func TestWebKitEndToEnd(t *testing.T) {
	client := os.Getenv("CARDS_WEBKIT_CLIENT")
	if client == "" {
		t.Skip("Run NAS/tests/webkit/check.sh on a Mac")
	}
	store, err := makeStore(t.TempDir(), "1234")
	if err != nil {
		t.Fatal(err)
	}
	api, err := routes(store, os.Getenv("CARDS_WEBKIT_ROOT"))
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Header.Set("X-Trim-Userid", "1234")
		api.ServeHTTP(w, r)
	}))
	defer srv.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 65*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, client, srv.URL, os.Getenv("CARDS_WEBKIT_ROOT")+"/icon.png")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		t.Fatal(err)
	}
}
