package httpapi

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"taraz/demo/internal/access"
	"taraz/demo/internal/core"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/iam"
)

type financialSessions struct {
	sessions
	actor core.Actor
}

func (s financialSessions) LookupRequest(_ context.Context, token string) (iam.Session, error) {
	if token != "session-token" {
		return iam.Session{}, iam.ErrNoSession
	}
	return iam.Session{Actor: s.actor}, nil
}

func TestFinancialRoutes(t *testing.T) {
	const id = "00000000-0000-0000-0000-000000000001"
	const base = "/api/v2/financial/"
	const payload = `{"modelCode":"demo","promptTokens":1,"completionTokens":2,"scenario":"unknown"}`
	actor := core.Actor{OrgID: 12, TenantID: 5, UserID: 4, Permissions: []string{access.GatewayTest}}
	for _, tc := range []struct {
		name, method, path, body, scope string
		want                            int
	}{
		{"dispatch", "POST", "simulations", payload, "12", 202},
		{"status without key or subscription", "GET", "operations/" + id, "", "12", 202},
		{"scope mismatch", "GET", "operations/" + id, "", "13", 403},
		{"no prompt", "POST", "simulations", strings.TrimSuffix(payload, "}") + `,"prompt":"secret"}`, "12", 400},
		{"cache not priced", "POST", "simulations", strings.Replace(payload, "unknown", "cache", 1), "12", 400},
		{"no rounded input", "POST", "changes/refund", `{"requestId":"` + id + `","amount":"0.005"}`, "12", 400},
		{"no public evidence", "POST", "changes/settle", `{"amount":"1"}`, "12", 400},
		{"no self-supplied actor", "POST", "changes/cap", `{"actorId":"4","amount":"1"}`, "12", 400},
	} {
		t.Run(tc.name, func(t *testing.T) {
			session := financialSessions{actor: actor}
			if tc.method == "GET" {
				session.actor.Permissions = nil
			}
			calls := 0
			api := New(Dependencies{Sessions: session, DemoFinance: func(ctx context.Context, cmd funds.DemoCommand) (json.RawMessage, error) {
				calls++
				if cmd.Session != sha256.Sum256([]byte("session-token")) || cmd.RequestID != id || core.ActorFrom(ctx).OrgID != 12 {
					t.Fatal("session binding lost")
				}
				if tc.method == "GET" && (cmd.Action != "read" || cmd.KeyHash != "") {
					t.Fatal("status dispatched")
				}
				if tc.method == "POST" && (cmd.Action != "run" || cmd.KeyHash != iam.HashKey("demo-key")) {
					t.Fatal("key binding lost")
				}
				return json.RawMessage(`{"state":"Unknown"}`), nil
			}})
			req := httptest.NewRequest(tc.method, base+tc.path, strings.NewReader(tc.body))
			req.AddCookie(&http.Cookie{Name: sessionCookie, Value: "session-token"})
			req.Header.Set("X-Taraz-Organization", tc.scope)
			if tc.method == "POST" {
				req.Header.Set("Content-Type", "application/json")
				req.Header.Set("Idempotency-Key", id)
				req.Header.Set("Authorization", "Bearer demo-key")
			}
			res := httptest.NewRecorder()
			api.ServeHTTP(res, req)
			if res.Code != tc.want || (tc.want >= 400 && calls != 0) {
				t.Fatalf("status %d calls %d", res.Code, calls)
			}
			if tc.want == 202 && (calls != 1 || res.Header().Get("Location") != base+"operations/"+id) {
				t.Fatal("missing recovery location")
			}
		})
	}
}
