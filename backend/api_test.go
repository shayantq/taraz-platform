package main

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/xuri/excelize/v2"
)

func TestSessionAndMutationOrigin(t *testing.T) {
	a := &api{sessions: newSessions("demo@taraz.test", "local-test-password", false), zone: time.UTC}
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
	a := &api{sessions: newSessions("demo@taraz.test", "local-test-password", false)}
	token, _, err := a.sessions.signIn("demo@taraz.test", "local-test-password", time.Now())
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

func TestWorkbookAndPrintSummary(t *testing.T) {
	rows := []usageRow{{
		RequestID: "88d1c2aa-f93e-4c5c-ae92-e14cd72a7881", OrgName: "تیم آوند", ProjectName: "<پشتیبانی>",
		ModelCode: "gpt-demo-mini", Input: 1500, Output: 250, InputRate: "100.0000", OutputRate: "400.0000",
		Calculated: "250.0000", Charged: "250.00", Status: 200, RequestedAt: "2026-11-28T10:20:00Z",
	}}
	report := buildUsageReport(usageFilter{org: 1, to: time.Now()}, rows, time.UTC)
	if report.Total != "250.00" || report.Tokens != 1750 {
		t.Fatalf("unexpected totals: %s, %d", report.Total, report.Tokens)
	}
	payload, err := renderWorkbook(report)
	if err != nil {
		t.Fatal(err)
	}
	workbook, err := excelize.OpenReader(bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	defer workbook.Close()
	sheet := "تاریخچه مصرف"
	if value, err := workbook.GetCellValue(sheet, "M7"); err != nil || value != "250.00" {
		t.Errorf("charge = %q, error %v", value, err)
	}
	if value, err := workbook.GetCellValue(sheet, "A7"); err != nil || value != rows[0].RequestID {
		t.Errorf("request ID = %q, error %v", value, err)
	}
	var output bytes.Buffer
	if err := reportTemplate.Execute(&output, report); err != nil {
		t.Fatal(err)
	}
	if html := output.String(); !strings.Contains(html, "۲۵۰٫۰۰") || !strings.Contains(html, "&lt;پشتیبانی&gt;") ||
		!strings.Contains(html, `dir="rtl"`) {
		t.Fatal("printed report is missing the exact total, escaping or direction")
	}
}
