package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// Gemini, an optional cloud backend for the AI features (D28), used when no local model is set.
// A cheap configuration: Flash-Lite, minimal thinking, a small answer budget, and structured
// output (responseJsonSchema) so the answer always has the expected shape.

func (app *App) aiModel() string {
	if m := app.siteStr("aiModel"); m != "" {
		return m
	}
	return "gemini-3.5-flash-lite"
}

func (app *App) gemini(ctx context.Context, system, prompt string, schema any, out any) error {
	body := map[string]any{
		"systemInstruction": map[string]any{"parts": []any{map[string]any{"text": system}}},
		"contents":          []any{map[string]any{"role": "user", "parts": []any{map[string]any{"text": prompt}}}},
		"generationConfig": map[string]any{
			"responseMimeType":   "application/json",
			"responseJsonSchema": schema,
			"maxOutputTokens":    4096,
			"thinkingConfig":     map[string]any{"thinkingLevel": "minimal"},
		},
	}
	raw, _ := json.Marshal(body)
	base := app.cfg.GeminiURL
	if base == "" {
		base = "https://generativelanguage.googleapis.com/v1beta"
	}
	req, _ := http.NewRequestWithContext(ctx, "POST", base+"/models/"+app.aiModel()+":generateContent", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("x-goog-api-key", app.cfg.GeminiKey) // a header, never in the URL (it would end up in logs)
	resp, err := (&http.Client{Timeout: 90 * time.Second}).Do(req)
	if err != nil {
		return fmt.Errorf("Gemini unreachable")
	}
	defer resp.Body.Close()
	var res struct {
		Candidates []struct {
			Content struct {
				Parts []struct {
					Text string `json:"text"`
				} `json:"parts"`
			} `json:"content"`
			FinishReason string `json:"finishReason"`
		} `json:"candidates"`
		Error *struct {
			Message string `json:"message"`
		} `json:"error"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 2<<20)).Decode(&res); err != nil {
		return fmt.Errorf("unreadable answer from Gemini")
	}
	if res.Error != nil || resp.StatusCode != 200 {
		msg := resp.Status
		if res.Error != nil {
			msg = res.Error.Message
		}
		return fmt.Errorf("Gemini: %s", firstLineOf(msg))
	}
	if len(res.Candidates) == 0 || len(res.Candidates[0].Content.Parts) == 0 {
		return fmt.Errorf("Gemini gave no answer")
	}
	c := res.Candidates[0]
	if c.FinishReason != "" && c.FinishReason != "STOP" {
		return fmt.Errorf("Gemini stopped early (%s)", strings.ToLower(c.FinishReason))
	}
	var text strings.Builder
	for _, p := range c.Content.Parts {
		text.WriteString(p.Text)
	}
	if err := json.Unmarshal([]byte(text.String()), out); err != nil {
		return fmt.Errorf("Gemini's answer didn't match the expected shape")
	}
	return nil
}

func firstLineOf(s string) string {
	s = strings.TrimSpace(s)
	if i := strings.IndexByte(s, '\n'); i >= 0 {
		s = s[:i]
	}
	if len(s) > 200 {
		s = s[:200]
	}
	return s
}
