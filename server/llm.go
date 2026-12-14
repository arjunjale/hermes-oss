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

// The AI backend: a model on your own NVIDIA GPU, served by anything that speaks the OpenAI
// chat-completions API with JSON-schema output (Ollama, vLLM, llama.cpp's server). Set
// HERMES_LLM_URL (e.g. http://ollama:11434/v1) and HERMES_LLM_MODEL. Nothing leaves the
// machine. Gemini (gemini.go) is an optional cloud alternative, used only when no local
// model is set.

func (app *App) localOn() bool  { return app.cfg.LLMURL != "" }
func (app *App) geminiOn() bool { return app.cfg.GeminiKey != "" }

// aiReady: some model is reachable.
func (app *App) aiReady() bool { return app.localOn() || app.geminiOn() }

// aiBackend names the model in use, for the admin page and logs.
func (app *App) aiBackend() string {
	switch {
	case app.localOn():
		return "local:" + app.cfg.LLMModel
	case app.geminiOn():
		return "gemini:" + app.aiModel()
	}
	return ""
}

// ai answers with JSON matching schema: the local model if set, else Gemini.
func (app *App) ai(ctx context.Context, system, prompt string, schema any, out any) error {
	if app.localOn() {
		return app.local(ctx, system, prompt, schema, out)
	}
	return app.gemini(ctx, system, prompt, schema, out)
}

// local calls POST {HERMES_LLM_URL}/chat/completions with response_format json_schema, so the
// server constrains decoding to the schema. The answer is still validated by the caller.
func (app *App) local(ctx context.Context, system, prompt string, schema any, out any) error {
	body := map[string]any{
		"model": app.cfg.LLMModel,
		"messages": []any{
			map[string]any{"role": "system", "content": system},
			map[string]any{"role": "user", "content": prompt},
		},
		"response_format": map[string]any{
			"type":        "json_schema",
			"json_schema": map[string]any{"name": "answer", "schema": schema, "strict": true},
		},
		"temperature": 0,
		"max_tokens":  4096,
		"stream":      false,
	}
	raw, _ := json.Marshal(body)
	req, _ := http.NewRequestWithContext(ctx, "POST", strings.TrimRight(app.cfg.LLMURL, "/")+"/chat/completions", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	if app.cfg.LLMKey != "" {
		req.Header.Set("Authorization", "Bearer "+app.cfg.LLMKey)
	}
	// A cold model has to load into VRAM first, so allow longer than a cloud call.
	resp, err := (&http.Client{Timeout: 180 * time.Second}).Do(req)
	if err != nil {
		return fmt.Errorf("the local model is unreachable")
	}
	defer resp.Body.Close()
	var res struct {
		Choices []struct {
			Message struct {
				Content string `json:"content"`
			} `json:"message"`
			FinishReason string `json:"finish_reason"`
		} `json:"choices"`
		Error json.RawMessage `json:"error"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 2<<20)).Decode(&res); err != nil {
		return fmt.Errorf("unreadable answer from the local model (%s)", resp.Status)
	}
	if resp.StatusCode != 200 || len(res.Error) > 0 && string(res.Error) != "null" {
		return fmt.Errorf("local model: %s", firstLineOf(errMessage(res.Error, resp.Status)))
	}
	if len(res.Choices) == 0 {
		return fmt.Errorf("the local model gave no answer")
	}
	c := res.Choices[0]
	if c.FinishReason == "length" {
		return fmt.Errorf("the local model's answer was cut off")
	}
	text := strings.TrimSpace(c.Message.Content)
	// Some servers wrap JSON in a code fence even with a schema; take what's inside.
	if strings.HasPrefix(text, "```") {
		text = strings.TrimPrefix(strings.TrimPrefix(text, "```json"), "```")
		text = strings.TrimSpace(strings.TrimSuffix(strings.TrimSpace(text), "```"))
	}
	if err := json.Unmarshal([]byte(text), out); err != nil {
		return fmt.Errorf("the local model's answer didn't match the expected shape")
	}
	return nil
}

// errMessage pulls a message out of an OpenAI-style error ({"message": ...} or a string).
func errMessage(raw json.RawMessage, fallback string) string {
	var obj struct {
		Message string `json:"message"`
	}
	if json.Unmarshal(raw, &obj) == nil && obj.Message != "" {
		return obj.Message
	}
	var s string
	if json.Unmarshal(raw, &s) == nil && s != "" {
		return s
	}
	return fallback
}
