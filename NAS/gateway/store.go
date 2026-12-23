package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sync"
	"time"
)

const maxDoc = 8 << 20
const maxRequest = 10 << 20

var rejected = errors.New("invalid response")

type Snapshot struct {
	Revision  int64           `json:"revision"`
	UpdatedAt int64           `json:"updatedAt"`
	Document  json.RawMessage `json:"document"`
}
type record struct {
	Owner string `json:"owner"`
	Snapshot
}

type store struct {
	mu         sync.RWMutex
	current    Snapshot
	artwork    artworkFile
	dir, owner string
}

func makeStore(dir, owner string) (*store, error) {
	s := &store{dir: dir, owner: owner}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	if err := os.Chmod(dir, 0700); err != nil {
		return nil, err
	}
	data, err := os.ReadFile(filepath.Join(dir, "current.json"))
	if os.IsNotExist(err) {
		if _, e := os.Stat(filepath.Join(dir, "previous.json")); !os.IsNotExist(e) {
			return nil, rejected
		}
		return s, nil
	}
	var r record
	if err != nil || len(data) > maxRequest || !uniqueJSON(data) || json.Unmarshal(data, &r) != nil || r.Owner != owner ||
		r.Revision <= 0 || r.Revision > 9007199254740990 || !validDocument(r.Document) || r.UpdatedAt <= 0 {
		return nil, rejected
	}
	s.current = r.Snapshot
	s.loadArtwork()
	return s, nil
}
func (s *store) snapshot() Snapshot {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.current
}

var stale = errors.New("stale revision")

// Fully persist a new snapshot before making it visible. One previous revision is
// retained inside the owner's private app directory, not under the web root.
func (s *store) commit(base int64, doc json.RawMessage) (Snapshot, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.current.Revision != base {
		return Snapshot{}, stale
	}
	if base >= 9007199254740990 || !validDocument(doc) {
		return Snapshot{}, rejected
	}
	now := time.Now().UnixMilli()
	rev := base + 1
	if base == 0 {
		rev = now
	}
	next := Snapshot{rev, now, doc}
	data, err := serialize(record{s.owner, next})
	if err != nil {
		return Snapshot{}, err
	}
	temp, err := os.CreateTemp(s.dir, ".new-*")
	if err != nil {
		return Snapshot{}, err
	}
	defer os.Remove(temp.Name())
	if _, err = temp.Write(data); err == nil {
		err = temp.Sync()
	}
	closeErr := temp.Close()
	if err != nil {
		return Snapshot{}, err
	}
	if closeErr != nil {
		return Snapshot{}, closeErr
	}
	live := filepath.Join(s.dir, "current.json")
	if base != 0 {
		prev := filepath.Join(s.dir, ".last")
		if err = os.Remove(prev); err != nil && !os.IsNotExist(err) {
			return Snapshot{}, err
		}
		if err = os.Link(live, prev); err != nil {
			return Snapshot{}, err
		}
		if err = os.Rename(prev, filepath.Join(s.dir, "previous.json")); err != nil {
			return Snapshot{}, err
		}
	}
	// Prune before replacing the profile so a crash cannot resurrect an old
	// thumbnail if a card is later re-added under the same UUID.
	if err = s.pruneArtwork(doc); err != nil {
		return Snapshot{}, err
	}
	if err = os.Rename(temp.Name(), live); err != nil {
		return Snapshot{}, err
	}
	s.current = next
	s.syncDirectory()
	return next, nil
}
func (s *store) syncDirectory() {
	if directory, e := os.Open(s.dir); e == nil {
		_ = directory.Sync()
		_ = directory.Close()
	}
}

// Keep Unicode and URL punctuation intact. Escaping HTML inside large notes
// would risk producing a response exceeding the wire limit.
func serialize(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	err := enc.Encode(v)
	return buf.Bytes(), err
}
