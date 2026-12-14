package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// Hermes edits the "travel people" policy's email list and keeps everything else on it.
func TestEditReusablePolicy(t *testing.T) {
	var put map[string]any
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ok := func(result any) { json.NewEncoder(w).Encode(map[string]any{"success": true, "result": result}) }
		switch {
		case r.Method == "GET" && strings.HasSuffix(r.URL.Path, "/access/policies"):
			ok([]any{map[string]any{"id": "pol1", "name": "Travel People"}})
		case r.Method == "GET" && strings.HasSuffix(r.URL.Path, "/access/policies/pol1"):
			ok(map[string]any{"id": "pol1", "uid": "x", "created_at": "t", "reusable": true, "name": "travel people", "decision": "allow",
				"include": []any{map[string]any{"email": map[string]any{"email": "maya@gmail.com"}}}, "session_duration": "24h"})
		case r.Method == "PUT" && strings.HasSuffix(r.URL.Path, "/access/policies/pol1"):
			json.NewDecoder(r.Body).Decode(&put)
			ok(put)
		default:
			http.Error(w, "unexpected "+r.Method+" "+r.URL.Path, 404)
		}
	}))
	defer srv.Close()
	c := &cloudflare{token: "t", account: "acct", policyName: "travel people", base: srv.URL, client: srv.Client()}
	if err := c.addEmail("leo@gmail.com"); err != nil {
		t.Fatal(err)
	}
	inc, _ := json.Marshal(put["include"])
	if !strings.Contains(string(inc), "maya@gmail.com") || !strings.Contains(string(inc), "leo@gmail.com") {
		t.Fatalf("include: %s", inc)
	}
	if put["name"] != "travel people" || put["decision"] != "allow" || put["session_duration"] != "24h" {
		t.Fatalf("kept the rest of the policy: %v", put)
	}
	for _, k := range []string{"id", "uid", "created_at", "reusable"} {
		if _, sent := put[k]; sent {
			t.Fatalf("read-only field %q sent back", k)
		}
	}
	// Adding someone already there changes nothing.
	put = nil
	if err := c.addEmail("maya@gmail.com"); err != nil || put != nil {
		t.Fatalf("no-op add: %v %v", err, put)
	}
}
