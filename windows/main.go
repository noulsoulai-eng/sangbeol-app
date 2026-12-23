package main

import (
	"embed"
	"io/fs"
	"net"
	"net/http"
	"sync/atomic"
	"time"
)

//go:embed web
var webFS embed.FS

const addr = "127.0.0.1:17123"

var lastPing atomic.Int64

func noCache(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		lastPing.Store(time.Now().Unix())
		h.ServeHTTP(w, r)
	})
}

func handler() http.Handler {
	sub, _ := fs.Sub(webFS, "web")
	mux := http.NewServeMux()
	mux.HandleFunc("/ping", func(w http.ResponseWriter, r *http.Request) {
		lastPing.Store(time.Now().Unix())
		w.WriteHeader(204)
	})
	mux.Handle("/", noCache(http.FileServer(http.FS(sub))))
	return mux
}

// serve starts the local server. ok=false means the port is taken;
// alreadyRunning reports whether our own app answers on it.
func serve() (ok bool, alreadyRunning bool) {
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		c := http.Client{Timeout: 2 * time.Second}
		resp, e := c.Get("http://" + addr + "/ping")
		if e == nil {
			resp.Body.Close()
			return false, resp.StatusCode == 204
		}
		return false, false
	}
	lastPing.Store(time.Now().Unix())
	go http.Serve(ln, handler())
	return true, false
}

// waitIdle blocks until the page has not pinged for the given time.
func waitIdle(idle time.Duration) {
	for {
		time.Sleep(15 * time.Second)
		if time.Since(time.Unix(lastPing.Load(), 0)) > idle {
			return
		}
	}
}

func main() { run() }
