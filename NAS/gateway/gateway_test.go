package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

const empty = `{"schema":1,"cards":[],"benefits":[]}`
const example = `{
    "schema":1,
    "cards":[{"id":"AAAAAAAA-1111-2222-3333-444444444444","bank":"示例银行","name":"示例卡","network":"银联","type":"credit","lastFour":"1234","expiry":"","annualFee":""}],
    "benefits":[{"id":"BBBBBBBB-1111-2222-3333-444444444444","bank":"示例银行","title":"示例权益","details":"&<>","category":"积分",
        "schedule":{"hasTime":true,"repeatRules":[],"date":800000000.125},"isCompleted":false,"progressUnit":"元","detailsEdited":false,
        "localScheduleOverride":false,"localTitleOverride":false,"isCondensed":false,"linked":true}],
    "spending":{"entries":[{"id":"CCCCCCCC-1111-2222-3333-444444444444","amount":1200,"cardID":"AAAAAAAA-1111-2222-3333-444444444444","scene":"普通消费","currency":"cny",
        "date":800000000,"channel":"微信","counts":true,"memo":"","recipient":"朋友","paymentStatus":"paid"}],"enrolled":[],"remindersEnabled":false}
}`

func service(t *testing.T) *api {
	t.Helper()
	s, err := makeStore(t.TempDir(), "1001")
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	for _, source := range []string{"../www", "../package/app/www", "../../Resources/BankMarks", "../../Resources/NetworkMarks"} {
		files, err := os.ReadDir(source)
		if err != nil {
			t.Fatal(err)
		}
		dest := root
		if strings.HasSuffix(source, "Marks") {
			dest = filepath.Join(root, filepath.Base(source))
			if err = os.Mkdir(dest, 0700); err != nil {
				t.Fatal(err)
			}
		}
		for _, f := range files {
			if !f.Type().IsRegular() {
				continue
			}
			data, err := os.ReadFile(filepath.Join(source, f.Name()))
			if err != nil {
				t.Fatal(err)
			}
			if err = os.WriteFile(filepath.Join(dest, f.Name()), data, 0600); err != nil {
				t.Fatal(err)
			}
		}
	}
	a, err := routes(s, root)
	if err != nil {
		t.Fatal(err)
	}
	return a
}

func TestAccess(t *testing.T) {
	a := service(t)
	for _, item := range []struct {
		path    string
		code    int
		include string
	}{
		{"/", 200, "LookUp Cards"}, {mount + "/bridge.html", 200, "lookupcards-bridge"},
		{mount + "/BankMarks/abc.png", 200, "PNG"}, {mount + "/NetworkMarks/visa.svg", 200, "<svg"}, {mount + "/app.js", 200, "api/sync"}, {mount + "/style.css", 200, "body"},
		{"/api/sync", 200, `"document":null`}, {mount + "/api/sync", 200, `"revision":0`},
		{mount + "/current.json", 404, ""}, {"/previous.json", 404, ""}, {"/../current.json", 404, ""},
	} {
		r := httptest.NewRequest("GET", item.path, nil)
		r.Header.Set("X-LookUpCards-Client", "web")
		for _, uid := range []string{"", "1002", "1001"} {
			w := httptest.NewRecorder()
			r.Header.Set("X-Trim-Userid", uid)
			a.ServeHTTP(w, r)
			if uid != "1001" {
				if w.Code != 403 {
					t.Fatal("owner not enforced", item.path)
				}
			} else if w.Code != item.code || !strings.Contains(w.Body.String(), item.include) {
				t.Fatal("unexpected response", item.path, w.Code)
			}
			if w.Header().Get("Cache-Control") != "private, no-store" || w.Header().Get("Access-Control-Allow-Origin") != "" {
				t.Fatal("unexpected headers")
			}
		}
	}
	for name, values := range map[string][]string{
		"Sec-Fetch-Site": {"cross-site"}, "X-Trim-Userid": {"1001", "1002"},
		"Origin": {"null"}, "X-LookUpCards-Client": {},
	} {
		r := httptest.NewRequest("POST", "/api/sync", strings.NewReader(`{"revision":0,"document":`+empty+`}`))
		r.Header.Set("X-Trim-Userid", "1001")
		r.Header.Set("X-LookUpCards-Client", "macos")
		r.Header.Set("Content-Type", "application/json")
		r.Header.Del(name)
		for _, v := range values {
			r.Header.Add(name, v)
		}
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != 403 {
			t.Fatal("expected 403 for", name, w.Code)
		}
	}
}

func TestSync(t *testing.T) {
	a := service(t)
	post := func(client string, base int64, doc string, expected int) Snapshot {
		t.Helper()
		r := httptest.NewRequest("POST", mount+"/api/sync", strings.NewReader(fmt.Sprintf(`{"revision":%d,"document":%s}`, base, doc)))
		r.Header.Set("X-Trim-Userid", "1001")
		r.Header.Set("X-LookUpCards-Client", client)
		r.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		a.ServeHTTP(w, r)
		if w.Code != expected {
			t.Fatal(client, "expected", expected, "got", w.Code, w.Body.String())
		}
		var result Snapshot
		if expected == 200 && (json.Unmarshal(w.Body.Bytes(), &result) != nil || result.Revision <= base || result.UpdatedAt <= 0) {
			t.Fatal("bad snapshot")
		}
		return result
	}
	first := post("macos", 0, example, 200)
	post("web", 0, example, 409)
	for _, pair := range [][2]string{
		{"1234", "1234567890123456"}, {"1234", "5678"}, {`"linked":true`, `"linked":false`},
		{"800000000.125", "800000001"}, {`"isCompleted":false`, `"isCompleted":true`},
		{`"schema":1`, `"schema":1,"schema":1`}, {`"schema":1`, `"schema":2`},
		{"普通消费", "未知场景"}, {`"amount":1200`, `"amount":-10`},
		{`"cardID":"AAAAAAAA`, `"cardID":"F0000000`},
		{`"remindersEnabled":false`, `"remindersEnabled":true`},
		{`"lastFour":`, `"sourceID":"demo","lastFour":`},
		{`"memo":`, `"receiptFingerprint":"demo","memo":`},
		{`"details":`, `"reminderID":"demo","details":`},
	} {
		post("web", first.Revision, strings.Replace(example, pair[0], pair[1], 1), 422)
	}
	second := post("web", first.Revision, strings.Replace(example, "示例权益", "新权益", 1), 200)
	r := httptest.NewRequest("GET", fmt.Sprintf("/api/sync?revision=%d", second.Revision), nil)
	r.Header.Set("X-Trim-Userid", "1001")
	r.Header.Set("X-LookUpCards-Client", "macos")
	w := httptest.NewRecorder()
	a.ServeHTTP(w, r)
	if w.Code != 204 || w.Body.Len() != 0 {
		t.Fatal("poll obsolete")
	}
	reopened, err := makeStore(a.s.dir, "1001")
	if err != nil || reopened.current.Revision != second.Revision {
		t.Fatal("reopen", err)
	}
	if _, err = makeStore(a.s.dir, "1002"); err == nil {
		t.Fatal("owner not pinned")
	}
	for _, name := range []string{"current.json", "previous.json"} {
		path := filepath.Join(a.s.dir, name)
		info, err := os.Stat(path)
		if err != nil || info.Mode().Perm() != 0600 {
			t.Fatal("file mode", err)
		}
		data, err := os.ReadFile(path)
		if err != nil || strings.Contains(string(data), "新权益") != (name == "current.json") {
			t.Fatal("backup", err)
		}
	}
	current := filepath.Join(a.s.dir, "current.json")
	if err = os.WriteFile(current, []byte("{"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = makeStore(a.s.dir, "1001"); err == nil {
		t.Fatal("corruption accepted")
	}
	if err = os.Remove(current); err != nil {
		t.Fatal(err)
	}
	if _, err = makeStore(a.s.dir, "1001"); err == nil {
		t.Fatal("missing current accepted")
	}
}

func TestConcurrentEdits(t *testing.T) {
	s := service(t).s
	var wait sync.WaitGroup
	var results [8]error
	for i := range results {
		wait.Add(1)
		go func() { defer wait.Done(); _, results[i] = s.commit(0, []byte(empty)) }()
	}
	wait.Wait()
	success := 0
	for _, err := range results {
		if err == nil {
			success++
		} else if err != stale {
			t.Fatal(err)
		}
	}
	if success != 1 {
		t.Fatal("concurrent commits", success)
	}
}

// Use a store without a profile. Neither an available snapshot nor an API
// revision should be necessary to prove that the owner has an active session.
func TestSession(t *testing.T) {
	a := &api{s: &store{owner: "1001"}}
	for _, tc := range []struct {
		verb, client, uid string
		change            map[string][]string
		status            int
	}{
		{"GET", "web", "1001", nil, 204},
		{"GET", "macos", "1001", nil, 204},
		{"GET", "macos", "1001", map[string][]string{"Sec-Fetch-Site": {"same-origin"}}, 204},
		{"GET", "web", "", nil, 403},
		{"GET", "macos", "1002", nil, 403},
		{"GET", "other", "1001", nil, 403},
		{"GET", "", "1001", nil, 403},
		{"GET", "web", "1001", map[string][]string{"X-Trim-Userid": {"1001", "1001"}}, 403},
		{"GET", "web", "1001", map[string][]string{"X-LookUpCards-Client": {"web", "macos"}}, 403},
		{"GET", "web", "1001", map[string][]string{"Sec-Fetch-Site": {"cross-site"}}, 403},
		{"GET", "web", "1001", map[string][]string{"Origin": {"null"}}, 403},
		{"POST", "web", "1001", nil, 405},
		{"POST", "macos", "1001", nil, 405},
		{"HEAD", "macos", "1001", nil, 405},
	} {
		for _, path := range []string{"/api/session", mount + "/api/session"} {
			req := httptest.NewRequest(tc.verb, path, nil)
			if tc.client != "" {
				req.Header.Set("X-LookUpCards-Client", tc.client)
			}
			if tc.uid != "" {
				req.Header.Set("X-Trim-Userid", tc.uid)
			}
			for key, values := range tc.change {
				req.Header.Del(key)
				for _, value := range values {
					req.Header.Add(key, value)
				}
			}
			w := httptest.NewRecorder()
			a.ServeHTTP(w, req)
			if w.Code != tc.status || w.Header().Get("Cache-Control") != "private, no-store" || w.Header().Get("Access-Control-Allow-Origin") != "" {
				t.Fatalf("%s %+v returned %d", path, tc, w.Code)
			}
			marker := w.Header().Get("X-LookUpCards-Session")
			if tc.status == 204 {
				if marker != "active" || w.Body.Len() != 0 {
					t.Fatal("session probe should only return the active header")
				}
			} else if marker != "" {
				t.Fatal("failed probe returned an active header")
			}
		}
	}
}

func TestRecoveryAssets(t *testing.T) {
	a := service(t)
	for _, name := range []string{"sw.js", "recovery.js"} {
		for _, uid := range []string{"1001", "1002"} {
			req := httptest.NewRequest("GET", mount+"/"+name, nil)
			req.Header.Set("X-Trim-Userid", uid)
			w := httptest.NewRecorder()
			a.ServeHTTP(w, req)
			if uid != "1001" {
				if w.Code != 403 {
					t.Fatal("recovery assets require the profile owner")
				}
				continue
			}
			if w.Code != 200 || w.Body.Len() == 0 || w.Header().Get("Content-Type") != "text/javascript; charset=utf-8" || w.Header().Get("Cache-Control") != "private, no-store" || w.Header().Get("Service-Worker-Allowed") != "" {
				t.Fatal("unexpected recovery asset response", name)
			}
		}
	}
	req := httptest.NewRequest("GET", mount+"/", nil)
	req.Header.Set("X-Trim-Userid", "1001")
	w := httptest.NewRecorder()
	a.ServeHTTP(w, req)
	policy := w.Header().Get("Content-Security-Policy")
	for _, want := range []string{"default-src 'none';", "frame-src 'self';", "frame-ancestors 'self';", "script-src 'self';", "worker-src 'self';", "connect-src 'self';", "form-action 'none';"} {
		if !strings.Contains(policy, want) {
			t.Fatalf("missing CSP directive %s", want)
		}
	}
}
