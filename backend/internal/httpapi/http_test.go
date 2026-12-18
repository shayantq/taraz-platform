package httpapi

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"taraz/demo/internal/iam"
)

func TestSessionAndMutationOrigin(t *testing.T) {
	a := &api{Dependencies: Dependencies{Sessions: iam.NewDemoSessions("demo@taraz.test", "local-test-password"), Zone: time.UTC}}
	handler := a.routes()
	login := func(origin string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("POST", "http://taraz.test/api/v1/sessions",
			strings.NewReader(`{"email":"demo@taraz.test","password":"local-test-password"}`))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", origin)
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		return res
	}
	if got := login("http://other.test"); got.Code != 403 {
		t.Fatalf("cross-origin sign-in returned %d", got.Code)
	}
	response := login("http://taraz.test")
	cookies := response.Result().Cookies()
	if response.Code != 201 || len(cookies) != 1 || !cookies[0].HttpOnly || cookies[0].SameSite != http.SameSiteStrictMode {
		t.Fatalf("unexpected session response: %d, %v", response.Code, len(cookies))
	}
	if body := response.Body.String(); !strings.Contains(body, `"operator":{"id":"operator-demo"`) || !strings.Contains(body, `"expiresAt":`) {
		t.Fatal("v1 session response changed")
	}
	for _, tt := range []struct {
		method, path string
		status       int
	}{
		{"GET", "/api/v1/sessions/current", 200},
		{"GET", "/api/v1/reports/usage-logs/export/csv", 404},
		{"DELETE", "/api/v1/sessions/current", 204},
		{"GET", "/api/v1/sessions/current", 401},
	} {
		req := httptest.NewRequest(tt.method, "http://taraz.test"+tt.path, nil)
		req.AddCookie(cookies[0])
		res := httptest.NewRecorder()
		handler.ServeHTTP(res, req)
		if res.Code != tt.status {
			t.Errorf("%s %s = %d, want %d", tt.method, tt.path, res.Code, tt.status)
		}
	}
}

func TestSimulatorValidationBeforeSQL(t *testing.T) {
	a := &api{Dependencies: Dependencies{Sessions: iam.NewDemoSessions("demo@taraz.test", "local-test-password"), Zone: time.UTC}}
	token, _, err := a.Sessions.AuthenticateRequest(context.Background(), "demo@taraz.test", "local-test-password", "test", "")
	if err != nil {
		t.Fatal(err)
	}
	routes := a.routes()
	for _, tt := range []struct {
		name   string
		key    string
		body   string
		status int
	}{
		{"key required with session", "", "{}", 401},
		{"token value cannot be negative", "Bearer test-fixture", `{"modelCode":"gpt-demo-mini","promptTokens":-1,"completionTokens":0,"latencyMs":0,"simulatedStatus":200}`, 400},
		{"unknown JSON field", "Bearer test-fixture", `{"modelCode":"gpt-demo-mini","promptTokens":1,"completionTokens":0,"latencyMs":0,"simulatedStatus":200,"unexpected":true}`, 400},
	} {
		t.Run(tt.name, func(t *testing.T) {
			req := httptest.NewRequest("POST", "http://taraz.test/api/v1/simulator/requests", strings.NewReader(tt.body))
			req.Header.Set("Content-Type", "application/json")
			req.Header.Set("Idempotency-Key", "88d1c2aa-f93e-4c5c-ae92-e14cd72a7881")
			req.Header.Set("Authorization", tt.key)
			req.AddCookie(&http.Cookie{Name: sessionCookie, Value: token})
			res := httptest.NewRecorder()
			routes.ServeHTTP(res, req)
			if res.Code != tt.status {
				t.Errorf("got %d, want %d", res.Code, tt.status)
			}
		})
	}
}
