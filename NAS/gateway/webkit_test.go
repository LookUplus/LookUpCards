package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"sync/atomic"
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
	// The two isolated website stores each expire once. Only the script on
	// this synthetic homepage can renew the session via an HTTP-only cookie.
	type recovery struct{ roots, renewals, checks atomic.Int32 }
	clients := map[string]*recovery{"macos": {}, "web": {}}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Header.Set("X-Trim-Userid", "1234")
		w.Header().Set("Cache-Control", "no-store")
		cookie := func(value string) {
			http.SetCookie(w, &http.Cookie{Name: "testSession", Value: value, Path: "/", HttpOnly: true})
		}
		client := r.Header.Get("X-LookUpCards-Client")
		path := r.URL.Path
		session, _ := r.Cookie("testSession")
		if r.Method == http.MethodGet && path == "/fixture/expire-mobile" {
			cookie("web")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if session != nil {
			if task := clients[session.Value]; task != nil {
				switch {
				case r.Method == http.MethodGet && path == "/":
					task.roots.Add(1)
					w.Header().Set("Content-Type", "text/html; charset=utf-8")
					w.Write([]byte(`<!doctype html><script>fetch('/fixture/renew')</script>`))
				case r.Method == http.MethodGet && path == "/fixture/renew":
					task.renewals.Add(1)
					cookie(session.Value + "-ready")
					w.WriteHeader(http.StatusNoContent)
				default:
					w.Header().Set("Content-Type", "text/plain")
					w.Write([]byte("invalid token"))
				}
				return
			}
			if r.Method == http.MethodGet && path == mount+"/api/session" && session.Value == client+"-ready" && clients[client] != nil {
				clients[client].checks.Add(1)
			}
		}
		if r.Method == http.MethodPost && path == mount+"/api/artwork" && client == "macos" && session == nil {
			cookie("macos")
		}
		api.ServeHTTP(w, r)
	}))
	defer srv.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 65*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, client, srv.URL, os.Getenv("CARDS_WEBKIT_ROOT")+"/icon.png")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := cmd.Run(); err != nil {
		t.Error(err)
	}
	for name, task := range clients {
		if task.roots.Load() != 1 || task.renewals.Load() != 1 || task.checks.Load() < 1 {
			t.Errorf("%s recovery: homepage=%d renewals=%d probes=%d", name, task.roots.Load(), task.renewals.Load(), task.checks.Load())
		}
	}
}
