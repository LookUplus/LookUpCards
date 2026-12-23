//go:build linux

package main

import (
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"syscall"
	"time"
)

// fnOS owns the reverse proxy. Do not let a regular local user inject an identity
// via a direct Unix connection, even if they can traverse the installed app path.
type gatewayListener struct{ *net.UnixListener }

func (l gatewayListener) Accept() (net.Conn, error) {
	for {
		c, err := l.AcceptUnix()
		if err != nil {
			return nil, err
		}
		control, err := c.SyscallConn()
		var peer *syscall.Ucred
		if err == nil {
			err = control.Control(func(fd uintptr) {
				peer, _ = syscall.GetsockoptUcred(int(fd), syscall.SOL_SOCKET, syscall.SO_PEERCRED)
			})
		}
		if err == nil && peer != nil && peer.Uid < 1000 {
			return c, nil
		}
		c.Close()
	}
}
func main() {
	owner := os.Getenv("LOOKUPCARDS_OWNER")
	dir := os.Getenv("LOOKUPCARDS_DATA")
	if !regexp.MustCompile("^[1-9][0-9]{0,9}$").MatchString(owner) || !filepath.IsAbs(dir) {
		os.Exit(1)
	}
	syscall.Umask(0077)
	s, err := makeStore(filepath.Join(dir, "sync"), owner)
	if err != nil {
		os.Exit(3)
	}
	handler, err := routes(s, "www")
	if err != nil {
		os.Exit(4)
	}
	l, err := net.ListenUnix("unix", &net.UnixAddr{Name: "app.sock", Net: "unix"})
	if err != nil {
		os.Exit(5)
	}
	defer l.Close()
	if os.Chmod("app.sock", 0666) != nil {
		os.Exit(6)
	}
	srv := &http.Server{Handler: handler, ReadHeaderTimeout: 8 * time.Second, ReadTimeout: 35 * time.Second,
		WriteTimeout: 55 * time.Second, IdleTimeout: 40 * time.Second, MaxHeaderBytes: 32768, ErrorLog: log.New(io.Discard, "", 0)}
	if srv.Serve(gatewayListener{l}) != nil {
		os.Exit(7)
	}
}
