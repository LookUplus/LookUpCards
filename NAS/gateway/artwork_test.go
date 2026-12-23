package main

import (
	"bytes"
	"encoding/json"
	"image"
	"image/jpeg"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestArtwork(t *testing.T) {
	const id = "AAAAAAAA-1111-2222-3333-444444444444"
	const base = mount + "/api/artwork"
	a := service(t)
	snap, err := a.s.commit(0, []byte(example))
	if err != nil {
		t.Fatal(err)
	}
	request := func(method, path, uid, client string, body []byte, status int) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, path, bytes.NewReader(body))
		r.Header.Set("X-Trim-Userid", uid)
		if client != "" {
			r.Header.Set("X-LookUpCards-Client", client)
		}
		r.Header.Set("Content-Type", "application/json")
		r.Header.Set("Sec-Fetch-Site", "same-origin")
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != status || w.Header().Get("Cache-Control") != "private, no-store" {
			t.Fatalf("expected %d got %d", status, w.Code)
		}
		return w
	}
	post := func(client string, revision int64, images map[string][]byte, status int) {
		t.Helper()
		body, err := json.Marshal(map[string]any{"revision": revision, "artwork": images})
		if err != nil {
			t.Fatal(err)
		}
		request("POST", base, "1001", client, body, status)
	}
	encode := func(width, height int) []byte {
		var b bytes.Buffer
		if err := jpeg.Encode(&b, image.NewGray(image.Rect(0, 0, width, height)), nil); err != nil {
			t.Fatal(err)
		}
		return b.Bytes()
	}
	data := encode(80, 50)
	good := map[string][]byte{id: data}
	get := func(status int) {
		t.Helper()
		w := request("GET", base+"/"+id, "1001", "", nil, status)
		if status == 200 && (!bytes.Equal(data, w.Body.Bytes()) || w.Header().Get("Content-Type") != "image/jpeg") {
			t.Fatal("image mismatch")
		}
	}
	get(404)
	post("web", snap.Revision, good, 403)
	post("macos", snap.Revision-1, good, 409)
	post("macos", snap.Revision, good, 200)
	request("GET", base+"/"+id, "1002", "", nil, 403)
	request("GET", base, "1001", "", nil, 403)
	index := request("GET", base, "1001", "web", nil, 200)
	if !strings.Contains(index.Body.String(), id) {
		t.Fatal("missing artwork ID")
	}
	post("macos", snap.Revision, map[string][]byte{"unknown": data}, 422)
	for _, bad := range [][]byte{{1, 2, 3}, encode(641, 1), encode(10, 641), make([]byte, maxThumbnail+1), data[:len(data)-4]} {
		post("macos", snap.Revision, map[string][]byte{id: bad}, 422)
	}
	request("POST", base, "1001", "macos", make([]byte, maxDoc+1), 413)
	get(200)
	if snap.Revision != a.s.snapshot().Revision {
		t.Fatal("profile changed")
	}
	path := filepath.Join(a.s.dir, "artwork.json")
	if info, err := os.Stat(path); err != nil || info.Mode().Perm() != 0600 {
		t.Fatal("private artwork mode")
	}
	a.s, err = makeStore(a.s.dir, "1001")
	if err != nil {
		t.Fatal(err)
	}
	get(200)
	post("macos", snap.Revision, map[string][]byte{}, 200)
	get(404)
	for _, changed := range []string{
		strings.Replace(example, "银联", "Visa", 1),
		strings.Replace(example, "示例银行", "新银行", 1),
		strings.Replace(example, `"lastFour"`, `"artworkID":55,"lastFour"`, 1),
		empty,
	} {
		post("macos", snap.Revision, good, 200)
		get(200)
		snap, err = a.s.commit(snap.Revision, []byte(changed))
		if err != nil {
			t.Fatal(err)
		}
		get(404)
		snap, err = a.s.commit(snap.Revision, []byte(example))
		if err != nil {
			t.Fatal(err)
		}
		get(404)
	}
	post("macos", snap.Revision, good, 200)
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	raw = bytes.Replace(raw, []byte(`"owner":"1001"`), []byte(`"owner":"1002"`), 1)
	if err = os.WriteFile(path, raw, 0600); err != nil {
		t.Fatal(err)
	}
	a.s, err = makeStore(a.s.dir, "1001")
	if err != nil {
		t.Fatal(err)
	}
	get(404)
}
