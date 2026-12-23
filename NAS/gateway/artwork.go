package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"image/jpeg"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

const maxThumbnail = 128 << 10

// The profile remains image-free. An owner-scoped, disposable preview cache
// binds each thumbnail to a card UUID and its artwork-defining fields.
type thumbnail struct {
	Binding string `json:"binding"`
	JPEG    []byte `json:"jpeg"`
}
type artworkFile struct {
	Owner   string               `json:"owner"`
	Images  map[string]thumbnail `json:"images"`
	version string
}

func artworkBindings(document []byte) map[string]string {
	var d struct {
		Cards []struct {
			ID, Bank, Network string
			ArtworkID         *int64
		}
	}
	if json.Unmarshal(document, &d) != nil {
		return nil
	}
	keys := make(map[string]string, len(d.Cards))
	for _, c := range d.Cards {
		c.ID = strings.ToUpper(c.ID)
		b, _ := json.Marshal(c)
		keys[c.ID] = fmt.Sprintf("%x", sha256.Sum256(b))
	}
	return keys
}
func validJPEG(data []byte) bool {
	if len(data) > maxThumbnail || !bytes.HasSuffix(data, []byte{0xff, 0xd9}) {
		return false
	}
	cfg, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || cfg.Width < 1 || cfg.Height < 1 || cfg.Width > 640 || cfg.Height > 640 {
		return false
	}
	_, err = jpeg.Decode(bytes.NewReader(data))
	return err == nil
}

func (s *store) loadArtwork() {
	path := filepath.Join(s.dir, "artwork.json")
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > maxRequest || info.Mode().Perm() != 0600 {
		return
	}
	data, err := os.ReadFile(path)
	var cache artworkFile
	if err != nil || !uniqueJSON(data) || json.Unmarshal(data, &cache) != nil || cache.Owner != s.owner {
		return
	}
	for _, image := range cache.Images {
		if !validJPEG(image.JPEG) {
			return
		}
	}
	cache.version = fmt.Sprintf("%x", sha256.Sum256(data))
	s.artwork = cache
	if s.pruneArtwork(s.current.Document) != nil {
		s.artwork = artworkFile{}
	}
}

// Caller holds the same lock used by profile commits. All published byte
// slices are immutable so an HTTP reader can release the lock before sending.
func (s *store) saveArtwork(images map[string]thumbnail) error {
	cache := artworkFile{Owner: s.owner, Images: images}
	data, err := json.Marshal(cache)
	if err != nil || len(data) > maxRequest {
		return rejected
	}
	cache.version = fmt.Sprintf("%x", sha256.Sum256(data))
	if cache.version == s.artwork.version {
		return nil
	}
	f, err := os.CreateTemp(s.dir, ".artwork-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err = f.Write(data); err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	if err = os.Rename(f.Name(), filepath.Join(s.dir, "artwork.json")); err != nil {
		return err
	}
	s.syncDirectory()
	s.artwork = cache
	return nil
}
func (s *store) pruneArtwork(doc []byte) error {
	if len(s.artwork.Images) == 0 {
		return nil
	}
	keys := artworkBindings(doc)
	kept := map[string]thumbnail{}
	for id, img := range s.artwork.Images {
		if key, ok := keys[id]; ok && key == img.Binding {
			kept[id] = img
		}
	}
	if len(kept) == len(s.artwork.Images) {
		return nil
	}
	return s.saveArtwork(kept)
}
func (s *store) replaceArtwork(base int64, payload map[string][]byte) error {
	snap := s.snapshot()
	if base != snap.Revision || base == 0 {
		return stale
	}
	keys := artworkBindings(snap.Document)
	images := make(map[string]thumbnail, len(payload))
	for id, data := range payload {
		binding, ok := keys[id]
		if !ok || !validJPEG(data) {
			return rejected
		}
		images[id] = thumbnail{binding, data}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if base != s.current.Revision {
		return stale
	}
	return s.saveArtwork(images)
}

func (a *api) artwork(w http.ResponseWriter, r *http.Request, path, client string) {
	if path != "/api/artwork" {
		if r.Method != "GET" {
			fail(w, 405, "仅支持读取。")
			return
		}
		id := strings.ToUpper(strings.TrimPrefix(path, "/api/artwork/"))
		a.s.mu.RLock()
		item, ok := a.s.artwork.Images[id]
		a.s.mu.RUnlock()
		if !ok {
			fail(w, 404, "暂无卡面。")
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		w.Header().Set("Content-Length", strconv.Itoa(len(item.JPEG)))
		_, _ = w.Write(item.JPEG)
		return
	}
	if r.Method == "POST" {
		if client != "macos" {
			fail(w, 403, "请在 Mac 上同步卡面。")
			return
		}
		media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if err != nil || media != "application/json" {
			fail(w, 415, "请求应为 JSON。")
			return
		}
		data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxDoc))
		if err != nil {
			fail(w, 413, "卡面超过 8 MB 或未完整传输。")
			return
		}
		var upload struct {
			Revision *int64            `json:"revision"`
			Artwork  map[string][]byte `json:"artwork"`
		}
		d := json.NewDecoder(bytes.NewReader(data))
		d.DisallowUnknownFields()
		if !uniqueJSON(data) || d.Decode(&upload) != nil || upload.Revision == nil || upload.Artwork == nil {
			fail(w, 400, "无效的卡面数据。")
			return
		}
		err = a.s.replaceArtwork(*upload.Revision, upload.Artwork)
		if errors.Is(err, stale) {
			conflict(w)
			return
		}
		if errors.Is(err, rejected) {
			fail(w, 422, "请检查卡片和 JPEG 缩略图。")
			return
		}
		if err != nil {
			fail(w, 503, "未能保存卡面。")
			return
		}
	} else if r.Method != "GET" {
		fail(w, 405, "不支持该操作。")
		return
	}

	a.s.mu.RLock()
	cache := a.s.artwork
	a.s.mu.RUnlock()
	ids := make([]string, 0, len(cache.Images))
	for id := range cache.Images {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	respond(w, 200, map[string]any{"ids": ids, "version": cache.version})
}
