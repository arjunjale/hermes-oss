package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// fakeLLM stands in for a local OpenAI-compatible server (Ollama, vLLM): it answers
// /v1/chat/completions with whatever `answer` returns and records the last request.
func fakeLLM(t *testing.T, h *harness, answer func(prompt string) any) *map[string]any {
	t.Helper()
	var last map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/chat/completions" || r.Header.Get("Authorization") != "Bearer local-key" {
			http.Error(w, `{"error":{"message":"not found"}}`, 404)
			return
		}
		json.NewDecoder(r.Body).Decode(&last)
		msgs := last["messages"].([]any)
		prompt := msgs[len(msgs)-1].(map[string]any)["content"].(string)
		out, _ := json.Marshal(answer(prompt))
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{
			"message": map[string]any{"role": "assistant", "content": string(out)}, "finish_reason": "stop",
		}}})
	}))
	t.Cleanup(srv.Close)
	h.app.cfg.LLMURL = srv.URL + "/v1/"
	h.app.cfg.LLMModel = "test-model"
	h.app.cfg.LLMKey = "local-key"
	return &last
}

func TestParseBookingWithLocalModel(t *testing.T) {
	h := newHarness(t)
	var seen string
	last := fakeLLM(t, h, func(p string) any {
		seen = p
		return map[string]any{
			"type": "flight", "title": "JL 61 · LAX to HND", "provider": "JAL", "confirmation": "ABC123",
			"startDate": "2027-03-19", "startTime": "11:30", "endDate": "2027-03-20", "endTime": "25:99",
			"place": "Haneda Airport", "city": "Tokyo", "cost": 950.5, "currency": "usd",
			"travelers": []string{"Maya Chen", "leo", "Nobody"}, "notes": "",
		}
	})
	if c := can(h, "maya@example.com"); c["readBookings"] == true {
		t.Fatal("reading pasted text is the owner's only")
	}
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/parse-booking", "maya@example.com", map[string]string{"text": "Your JAL booking ABC123"}); code != 403 {
		t.Fatalf("editor parse: %d", code)
	}
	if c := can(h, "owner@example.com"); c["readBookings"] != true || c["askAI"] != true {
		t.Fatalf("caps with a local model: %v", c)
	}
	code, out := h.do("POST", "/api/t/"+h.slug+"/parse-booking", "owner@example.com", map[string]string{"text": "Your JAL booking ABC123 is confirmed for Maya and Leo..."})
	if code != 200 {
		t.Fatalf("parse: %d %v", code, out)
	}
	if out["type"] != "flight" || out["confirmation"] != "ABC123" || out["startTime"] != "11:30" {
		t.Fatalf("draft: %v", out)
	}
	if out["endTime"] != "" {
		t.Fatal("an invalid time from the model must be dropped")
	}
	if _, ok := out["cost"]; ok {
		t.Fatal("a cost with a bad currency code must be dropped")
	}
	tr, _ := out["travelers"].([]any)
	if len(tr) != 2 || tr[0] != "m2" || tr[1] != "m3" {
		t.Fatalf("travelers mapped to members: %v", tr)
	}
	if !strings.Contains(seen, "Pasted text") || !strings.Contains(seen, "Members: ") || !strings.Contains(seen, "Maya") || !strings.Contains(seen, "Leo") {
		t.Fatalf("prompt: %s", seen)
	}
	// Viewers can't, and nothing was saved.
	if code, _ := h.do("POST", "/api/t/"+h.slug+"/parse-booking", "mom@example.com", map[string]string{"text": strings.Repeat("x", 40)}); code != 403 {
		t.Fatalf("viewer parse: %d", code)
	}
	rf := (*last)["response_format"].(map[string]any)
	if (*last)["model"] != "test-model" || rf["type"] != "json_schema" || rf["json_schema"].(map[string]any)["schema"] == nil {
		t.Fatalf("structured request: %v", *last)
	}
}

func TestAskTravelWithLocalModel(t *testing.T) {
	h := newHarness(t)
	var pairs []map[string]string
	fakeLLM(t, h, func(p string) any {
		legs := []map[string]any{}
		for _, pr := range pairs {
			legs = append(legs, map[string]any{"from": pr["from"], "to": pr["to"], "mode": "train", "minutes": 33, "note": "JR line"})
		}
		legs = append(legs, map[string]any{"from": "x", "to": "y", "mode": "train", "minutes": 5, "note": "not asked for"})
		return map[string]any{"legs": legs}
	})
	// Two plans with places on day 2.
	a, b := h.itemID("Senso-ji and Nakamise"), h.itemID("Akihabara arcades")
	pairs = []map[string]string{{"from": a, "to": b}}
	code, out := h.do("POST", "/api/t/"+h.slug+"/ask-travel", "maya@example.com", map[string]any{"pairs": pairs})
	if code != 200 || out["updated"].(float64) != 1 {
		t.Fatalf("ask: %d %v", code, out)
	}
	leg, _ := h.app.store.Entity(h.app.mustTrip(h.slug).ID, "leg", a+">"+b)
	if leg["source"] != "ai" || leg["minutes"].(float64) != 33 {
		t.Fatalf("leg: %v", leg)
	}
}

func TestLocalModelErrors(t *testing.T) {
	h := newHarness(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(404)
		w.Write([]byte(`{"error":{"message":"model \"nope\" not found, try pulling it first"}}`))
	}))
	t.Cleanup(srv.Close)
	h.app.cfg.LLMURL = srv.URL
	var out map[string]any
	err := h.app.local(t.Context(), "s", "p", map[string]any{"type": "object"}, &out)
	if err == nil || !strings.Contains(err.Error(), "not found") {
		t.Fatalf("error passed through: %v", err)
	}
}
