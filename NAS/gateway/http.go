package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

const mount = "/app/lookupcards"

type resource struct {
	contentType string
	data        []byte
}
type api struct {
	s         *store
	resources map[string]resource
}

func routes(s *store, root string) (*api, error) {
	assets := map[string]resource{}
	for name, kind := range map[string]string{
		"index.html": "text/html; charset=utf-8", "bridge.html": "text/html; charset=utf-8",
		"style.css": "text/css; charset=utf-8", "app.js": "text/javascript; charset=utf-8",
		"sw.js": "text/javascript; charset=utf-8", "recovery.js": "text/javascript; charset=utf-8",
		"NetworkMarks/amex.svg": "image/svg+xml", "NetworkMarks/jcb.svg": "image/svg+xml",
		"NetworkMarks/visa.svg": "image/svg+xml", "NetworkMarks/mastercard.svg": "image/svg+xml",
		"NetworkMarks/unionpay.svg": "image/svg+xml",
		"manifest.webmanifest":      "application/manifest+json", "icon.png": "image/png",
	} {
		data, err := os.ReadFile(filepath.Join(root, name))
		if err != nil {
			return nil, err
		}
		assets["/"+name] = resource{kind, data}
	}
	marks, err := os.ReadDir(filepath.Join(root, "BankMarks"))
	if err != nil {
		return nil, err
	}
	safe := regexp.MustCompile(`^[a-z0-9-]+[.]png$`)
	for _, mark := range marks {
		if !safe.MatchString(mark.Name()) || !mark.Type().IsRegular() {
			return nil, rejected
		}
		name := "BankMarks/" + mark.Name()
		data, err := os.ReadFile(filepath.Join(root, name))
		if err != nil {
			return nil, err
		}
		assets["/"+name] = resource{"image/png", data}
	}
	return &api{s, assets}, nil
}

func respond(w http.ResponseWriter, status int, result any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(result)
}
func fail(w http.ResponseWriter, status int, message string) {
	respond(w, status, map[string]string{"error": message})
}

func (a *api) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Referrer-Policy", "same-origin")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cross-Origin-Resource-Policy", "same-origin")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; connect-src 'self'; style-src 'self'; script-src 'self'; worker-src 'self'; manifest-src 'self'; img-src 'self' data:; frame-src 'self'; frame-ancestors 'self'; form-action 'none'; base-uri 'none'")
	uid := r.Header.Values("X-Trim-Userid")
	if len(uid) != 1 || uid[0] != a.s.owner {
		fail(w, 403, "请使用获准的飞牛账号登录。")
		return
	}
	path := r.URL.EscapedPath()
	if path == mount {
		path = "/"
	} else if strings.HasPrefix(path, mount+"/") {
		path = strings.TrimPrefix(path, mount)
	}
	if path == "/" {
		path = "/index.html"
	}
	if res, ok := a.resources[path]; ok {
		if r.Method != "GET" && r.Method != "HEAD" {
			fail(w, 405, "仅支持读取。")
			return
		}
		if res.contentType == "image/svg+xml" {
			// Bundled artwork uses inline SVG paint rules. Do not relax the HTML policy.
			w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
		}
		w.Header().Set("Content-Type", res.contentType)
		w.Header().Set("Content-Length", strconv.Itoa(len(res.data)))
		if r.Method == "GET" {
			w.Write(res.data)
		}
		return
	}

	if path != "/api/sync" && path != "/api/session" && path != "/api/artwork" && !strings.HasPrefix(path, "/api/artwork/") {
		fail(w, 404, "页面不存在。")
		return
	}
	client := r.Header.Get("X-LookUpCards-Client")
	// No CORS, HTML form mutations or cross-site subresource requests.
	source := r.Header.Get("Sec-Fetch-Site")
	image := strings.HasPrefix(path, "/api/artwork/")
	if (!image && (len(r.Header.Values("X-LookUpCards-Client")) != 1 || (client != "web" && client != "macos"))) ||
		(source != "" && source != "same-origin") || r.Header.Get("Origin") == "null" {
		fail(w, 403, "请从应用内操作。")
		return
	}
	// A successful probe only proves the gateway authenticated the owner. It
	// never reads a profile or thumbnail, even on the first launch.
	if path == "/api/session" {
		if r.Method != http.MethodGet {
			w.Header().Set("Allow", http.MethodGet)
			fail(w, http.StatusMethodNotAllowed, "仅支持读取。")
			return
		}
		w.Header().Set("X-LookUpCards-Session", "active")
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if image || path == "/api/artwork" {
		a.artwork(w, r, path, client)
		return
	}
	change := r.Method == "POST"
	if r.Method != "GET" && !change {
		fail(w, 405, "不支持该操作。")
		return
	}
	snap := a.s.snapshot()

	if !change {
		if snap.Revision > 0 && r.URL.Query().Get("revision") == strconv.FormatInt(snap.Revision, 10) {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		respond(w, 200, snap)
		return
	}
	media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || media != "application/json" {
		fail(w, 415, "请求应为 JSON。")
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxRequest))
	if err != nil {
		fail(w, 413, "提交的内容过大或未完整传输。")
		return
	}
	var request struct {
		Revision *int64          `json:"revision"`
		Document json.RawMessage `json:"document"`
	}
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&request) != nil || decoder.Decode(&struct{}{}) != io.EOF || request.Revision == nil {
		fail(w, 400, "提交的数据不完整。")
		return
	}
	if *request.Revision != snap.Revision {
		conflict(w)
		return
	}

	if len(request.Document) > maxDoc {
		fail(w, 413, "同步资料超过 8 MB。")
		return
	}
	if !uniqueJSON(data) || (client == "web" && !allowedWebEdit(snap.Document, request.Document)) {
		fail(w, 422, "请检查同步资料或在 Mac 上修改关联提醒。")
		return
	}
	if r.Context().Err() != nil {
		return
	}
	snap, err = a.s.commit(snap.Revision, request.Document)
	switch {
	case errors.Is(err, stale):
		conflict(w)
	case errors.Is(err, rejected):
		fail(w, 422, "同步资料格式无效。请检查各项输入。")
	case err != nil:
		fail(w, 503, "保存失败，原有资料未改动。")
	default:
		respond(w, 200, snap)
	}
}
func conflict(w http.ResponseWriter) {
	fail(w, 409, "另一台设备已更新资料。请保留输入并重新载入。")
}
