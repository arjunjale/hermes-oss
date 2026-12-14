package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// fakeGemini answers generateContent with whatever `answer` returns, and records the request.
func fakeGemini(t *testing.T, h *harness, answer func(prompt string) any) *map[string]any {
	t.Helper()
	var last map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("x-goog-api-key") != "test-key" || strings.Contains(r.URL.RawQuery, "key=") {
			http.Error(w, `{"error":{"message":"bad key"}}`, 403)
			return
		}
		if !strings.HasSuffix(r.URL.Path, "/models/gemini-3.5-flash-lite:generateContent") {
			http.Error(w, `{"error":{"message":"wrong model"}}`, 404)
			return
		}
		json.NewDecoder(r.Body).Decode(&last)
		prompt := last["contents"].([]any)[0].(map[string]any)["parts"].([]any)[0].(map[string]any)["text"].(string)
		out, _ := json.Marshal(answer(prompt))
		json.NewEncoder(w).Encode(map[string]any{"candidates": []any{map[string]any{
			"content": map[string]any{"parts": []any{map[string]any{"text": string(out)}}}, "finishReason": "STOP",
		}}})
	}))
	t.Cleanup(srv.Close)
	h.app.cfg.GeminiKey = "test-key"
	h.app.cfg.GeminiURL = srv.URL
	return &last
}

func TestParseBookingWithGemini(t *testing.T) {
	h := newHarness(t)
	last := fakeGemini(t, h, func(string) any {
		return map[string]any{
			"type": "restaurant", "title": "Dinner at Sushi Saito", "provider": "Omakase", "confirmation": "OM-1",
			"startDate": "2027-03-22", "startTime": "19:00", "endDate": "2027-03-22", "endTime": "21:00",
			"place": "Sushi Saito", "city": "Tokyo", "cost": nil, "currency": "", "travelers": []string{"Priya"}, "notes": "",
			"kind": "food", "isBooking": true, "from": "", "to": "", "startTz": "Asia/Tokyo", "endTz": "Mars/Olympus", "durationMin": 120, "link": "javascript:alert(1)",
			"details": []map[string]string{{"label": "Table", "value": "Counter 3"}, {"label": "", "value": "dropped"}},
		}
	})
	if c := can(h, "owner@example.com"); c["readBookings"] != true || c["askAI"] != true {
		t.Fatalf("caps with Gemini: %v", c)
	}
	code, out := h.do("POST", "/api/t/"+h.slug+"/parse-booking", "owner@example.com", map[string]string{"text": "Your table at Sushi Saito is booked for Priya on March 22 at 7pm."})
	if code != 200 || out["title"] != "Dinner at Sushi Saito" || out["type"] != "restaurant" || out["kind"] != "food" || out["durationMin"].(float64) != 120 {
		t.Fatalf("parse: %d %v", code, out)
	}
	if d, _ := out["details"].(map[string]any); len(d) != 1 || d["Table"] != "Counter 3" {
		t.Fatalf("details: %v", out["details"])
	}
	if out["startTz"] != "Asia/Tokyo" || out["endTz"] != "" || out["link"] != nil {
		t.Fatalf("zones and links are checked: %v", out)
	}
	gc := (*last)["generationConfig"].(map[string]any)
	if gc["responseMimeType"] != "application/json" || gc["responseJsonSchema"] == nil || gc["thinkingConfig"].(map[string]any)["thinkingLevel"] != "minimal" {
		t.Fatalf("cheap structured config: %v", gc)
	}
}

func TestAskTravelWithGemini(t *testing.T) {
	h := newHarness(t)
	a, b := h.itemID("Senso-ji and Nakamise"), h.itemID("Akihabara arcades")
	fakeGemini(t, h, func(string) any {
		return map[string]any{"legs": []any{map[string]any{"from": a, "to": b, "mode": "transit", "minutes": 21, "note": "Ginza line"}}}
	})
	code, out := h.do("POST", "/api/t/"+h.slug+"/ask-travel", "maya@example.com", map[string]any{"pairs": []map[string]string{{"from": a, "to": b}}})
	if code != 200 || out["updated"].(float64) != 1 {
		t.Fatalf("ask: %d %v", code, out)
	}
	leg, _ := h.app.store.Entity(h.app.mustTrip(h.slug).ID, "leg", a+">"+b)
	if leg["source"] != "ai" || leg["minutes"].(float64) != 21 {
		t.Fatalf("leg: %v", leg)
	}
}
