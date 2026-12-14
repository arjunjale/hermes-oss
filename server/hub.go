package main

import (
	"slices"
	"sync"
)

// Hub fans changes out to everyone connected to a trip over SSE. Each subscriber
// gets its own filtered copy (private booking fields, attachments by role).
type Hub struct {
	mu    sync.Mutex
	subs  map[string]map[*Sub]struct{}  // trip id -> subscribers
	rules func(tripID string) viewRules // trip settings that change what people see
}

type Sub struct {
	MemberID string
	Role     string
	ClientID string
	ch       chan Event
	once     sync.Once
}

type Event struct {
	Name string // put | del | presence | reset
	ID   int64  // SSE id (seq) for put/del
	Data any
}

func newHub() *Hub { return &Hub{subs: map[string]map[*Sub]struct{}{}} }

func (h *Hub) Subscribe(tripID string, s *Sub) {
	s.ch = make(chan Event, 256)
	h.mu.Lock()
	if h.subs[tripID] == nil {
		h.subs[tripID] = map[*Sub]struct{}{}
	}
	h.subs[tripID][s] = struct{}{}
	h.mu.Unlock()
	h.presence(tripID)
}

func (h *Hub) Unsubscribe(tripID string, s *Sub) {
	h.mu.Lock()
	delete(h.subs[tripID], s)
	h.mu.Unlock()
	s.close()
	h.presence(tripID)
}

func (s *Sub) close() { s.once.Do(func() { close(s.ch) }) }

// send never blocks: a subscriber that can't keep up is dropped and will
// reconnect with Last-Event-ID, which replays what it missed.
func (h *Hub) send(tripID string, s *Sub, e Event) {
	select {
	case s.ch <- e:
	default:
		h.mu.Lock()
		delete(h.subs[tripID], s)
		h.mu.Unlock()
		s.close()
	}
}

func (h *Hub) snapshot(tripID string) []*Sub {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := make([]*Sub, 0, len(h.subs[tripID]))
	for s := range h.subs[tripID] {
		out = append(out, s)
	}
	return out
}

// Broadcast sends an applied op to every subscriber, as that subscriber may see it.
func (h *Hub) Broadcast(tripID string, a *Applied) {
	var rules viewRules
	if h.rules != nil {
		rules = h.rules(tripID)
	}
	for _, s := range h.snapshot(tripID) {
		h.send(tripID, s, appliedEvent(s.MemberID, s.Role, a, rules))
	}
}

func appliedEvent(memberID, role string, a *Applied, rules viewRules) Event {
	if a.Deleted {
		return Event{Name: "del", ID: a.Seq, Data: map[string]any{"kind": a.Kind, "id": a.ID, "by": a.By, "client": a.ClientID, "op": a.OpID}}
	}
	return Event{Name: "put", ID: a.Seq, Data: map[string]any{
		"kind": a.Kind, "id": a.ID, "data": viewFor(memberID, role, a.Kind, a.Data, rules), "by": a.By, "client": a.ClientID, "op": a.OpID,
	}}
}

// presence tells everyone on a trip who is connected right now.
func (h *Hub) presence(tripID string) {
	subs := h.snapshot(tripID)
	var online []string
	for _, s := range subs {
		if s.MemberID != "" && !slices.Contains(online, s.MemberID) {
			online = append(online, s.MemberID)
		}
	}
	if online == nil {
		online = []string{}
	}
	for _, s := range subs {
		h.send(tripID, s, Event{Name: "presence", Data: map[string]any{"online": online}})
	}
}

// Reset asks every client on a trip to reload (e.g. after an admin import or role change).
func (h *Hub) Reset(tripID string) {
	for _, s := range h.snapshot(tripID) {
		h.send(tripID, s, Event{Name: "reset", Data: map[string]any{}})
	}
}

// ResetAll tells every open page to reload (site settings changed).
func (h *Hub) ResetAll() {
	h.mu.Lock()
	ids := make([]string, 0, len(h.subs))
	for id := range h.subs {
		ids = append(ids, id)
	}
	h.mu.Unlock()
	for _, id := range ids {
		h.Reset(id)
	}
}

func (h *Hub) CloseAll() {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, m := range h.subs {
		for s := range m {
			s.close()
		}
	}
	h.subs = map[string]map[*Sub]struct{}{}
}
