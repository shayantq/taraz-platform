package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"mime"
	"net/http"
	"net/url"
	"strings"
	"time"

	mssql "github.com/microsoft/go-mssqldb"
)

type problem struct {
	Status    int    `json:"-"`
	Code      string `json:"code"`
	Message   string `json:"message"`
	Retryable bool   `json:"retryable"`
	RequestID string `json:"requestId,omitempty"`
}

func (p problem) Error() string { return p.Code }

func failure(status int, code, message string) problem {
	return problem{Status: status, Code: code, Message: message}
}

var (
	invalidInput = failure(400, "INVALID_INPUT", "مقادیر درخواست را بررسی کنید.")
	unauthorized = failure(401, "AUTH_REQUIRED", "برای مشاهدهٔ پنل وارد شوید.")
	notFound     = failure(404, "NOT_FOUND", "رکورد یا مسیر موردنظر پیدا نشد.")
	unavailable  = problem{Status: 503, Code: "SERVICE_UNAVAILABLE", Message: "سرویس موقتاً در دسترس نیست. دوباره تلاش کنید.", Retryable: true}
	responseLost = problem{Status: 504, Code: "RESPONSE_LOST", Message: "نتیجهٔ ثبت روشن نیست. رسید را با همان شناسه بررسی کنید.", Retryable: true}
)

var sqlProblems = map[int32]problem{
	50000: invalidInput,
	50001: failure(401, "KEY_INVALID", "کلید مصرف پیدا نشد."),
	50002: failure(401, "KEY_REVOKED", "این کلید ابطال شده است."),
	50003: failure(401, "KEY_EXPIRED", "این کلید منقضی شده است."),
	50004: failure(403, "SCOPE_INACTIVE", "سازمان یا پروژه فعال نیست."),
	50005: failure(422, "MODEL_UNAVAILABLE", "مدل برای درخواست‌های تازه در دسترس نیست."),
	50006: problem{Status: 429, Code: "RATE_LIMITED", Message: "سقف درخواست این کلید در دقیقه پر شده است.", Retryable: true},
	50007: failure(402, "CREDIT_INSUFFICIENT", "موجودی کیف پول برای این درخواست کافی نیست."),
	50008: failure(409, "PROJECT_BUDGET_EXCEEDED", "بودجهٔ پروژه برای این درخواست کافی نیست."),
	50009: failure(409, "ORG_BUDGET_EXCEEDED", "بودجهٔ سازمان برای این درخواست کافی نیست."),
	50010: failure(409, "IDEMPOTENCY_CONFLICT", "این شناسه برای ورودی دیگری ثبت شده است."),
	50101: notFound,
	50102: failure(409, "ORG_INACTIVE", "سازمان بسته امکان شارژ ندارد."),
	50103: failure(409, "KEY_CONFLICT", "صدور کلید کامل نشد. دوباره تلاش کنید."),
	52101: unavailable,
	52102: failure(409, "INVALID_PARENT", "این والد در ساختار سازمان‌ها چرخه ایجاد می‌کند."),
	52103: failure(409, "DUPLICATE_EMAIL", "این ایمیل برای سازمان دیگری ثبت شده است."),
	52032: unavailable,
	1205:  unavailable,
	1222:  unavailable,
	547:   invalidInput,
}

func asProblem(err error) problem {
	var p problem
	if errors.As(err, &p) {
		return p
	}
	if errors.Is(err, sql.ErrNoRows) {
		return notFound
	}
	if errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled) {
		return unavailable
	}
	var sqlError mssql.Error
	if errors.As(err, &sqlError) {
		if public, ok := sqlProblems[sqlError.Number]; ok {
			return public
		}
		slog.Error("SQL operation failed", "number", sqlError.Number)
	} else {
		slog.Error("API operation failed", "type", fmt.Sprintf("%T", err))
	}
	return failure(500, "INTERNAL_ERROR", "در پردازش درخواست خطایی رخ داد.")
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func fail(w http.ResponseWriter, err error, requestID string) {
	p := asProblem(err)
	p.RequestID = requestID
	if p.Code == "RATE_LIMITED" || p.Code == "AUTH_THROTTLED" {
		w.Header().Set("Retry-After", "60")
	}
	writeJSON(w, p.Status, map[string]problem{"error": p})
}

func decode(w http.ResponseWriter, r *http.Request, payload any) error {
	mediaType, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || mediaType != "application/json" {
		return failure(415, "INVALID_INPUT", "بدنه باید JSON باشد.")
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(payload); err != nil {
		return invalidInput
	}
	if decoder.Decode(new(any)) != io.EOF {
		return invalidInput
	}
	return nil
}

type api struct {
	db       *sql.DB
	zone     *time.Location
	sessions *sessions
	renderer *pdfRenderer
}

func (a *api) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", a.health)
	mux.HandleFunc("POST /api/v1/sessions", a.signIn)
	mux.HandleFunc("GET /api/v1/sessions/current", a.currentSession)
	mux.HandleFunc("DELETE /api/v1/sessions/current", a.signOut)
	mux.HandleFunc("GET /api/v1/dashboard/snapshot", a.authenticated(a.snapshot))
	mux.HandleFunc("GET /api/v1/organizations", a.authenticated(a.list("organizations")))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}", a.authenticated(a.item("organizations", "orgId")))
	mux.HandleFunc("POST /api/v1/organizations", a.authenticated(a.saveOrganization))
	mux.HandleFunc("PATCH /api/v1/organizations/{orgId}", a.authenticated(a.saveOrganization))
	mux.HandleFunc("POST /api/v1/organizations/{orgId}/top-ups", a.authenticated(a.topUp))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}/ledger", a.authenticated(a.related("ledger", "orgId", "organizations")))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}/projects", a.authenticated(a.related("projects", "orgId", "organizations")))
	mux.HandleFunc("POST /api/v1/organizations/{orgId}/projects", a.authenticated(a.saveProject))
	mux.HandleFunc("GET /api/v1/projects/{projectId}", a.authenticated(a.item("projects", "projectId")))
	mux.HandleFunc("PATCH /api/v1/projects/{projectId}", a.authenticated(a.saveProject))
	mux.HandleFunc("GET /api/v1/projects/{projectId}/keys", a.authenticated(a.related("keys", "projectId", "projects")))
	mux.HandleFunc("POST /api/v1/projects/{projectId}/keys", a.authenticated(a.issueKey))
	mux.HandleFunc("POST /api/v1/keys/{keyId}/rotate", a.authenticated(a.rotateKey))
	mux.HandleFunc("POST /api/v1/keys/{keyId}/revoke", a.authenticated(a.revokeKey))
	mux.HandleFunc("GET /api/v1/models", a.authenticated(a.list("models")))
	mux.HandleFunc("GET /api/v1/models/{modelId}/pricing-history", a.authenticated(a.related("pricing", "modelId", "models")))
	mux.HandleFunc("PATCH /api/v1/models/{modelId}/pricing", a.authenticated(a.updateModel))
	mux.HandleFunc("POST /api/v1/simulator/requests", a.authenticated(a.simulate))
	mux.HandleFunc("GET /api/v1/reports/usage-logs", a.authenticated(a.usage))
	mux.HandleFunc("GET /api/v1/reports/projects/{projectId}/usage", a.authenticated(a.projectUsage))
	mux.HandleFunc("GET /api/v1/reports/usage-logs/export/{format}", a.authenticated(a.exportUsage))
	mux.HandleFunc("GET /api/v1/dashboard/{section}", a.authenticated(a.dashboardReport))
	mux.HandleFunc("POST /api/v1/alerts/{alertId}/read", a.authenticated(a.markAlertRead))
	mux.HandleFunc("POST /api/v1/maintenance/archive", a.authenticated(a.archive))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		if !a.validOrigin(r) {
			fail(w, failure(403, "ORIGIN_MISMATCH", "مبدأ درخواست مجاز نیست."), "")
			return
		}
		handler, pattern := mux.Handler(r)
		if pattern == "" {
			fail(w, notFound, "")
			return
		}
		timeout := 12 * time.Second
		if strings.HasSuffix(pattern, "/export/{format}") {
			timeout = 55 * time.Second
		}
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		if pattern == "GET /healthz" {
			handler.ServeHTTP(w, r.WithContext(ctx))
			return
		}
		started := time.Now()
		res := &statusWriter{ResponseWriter: w, status: 200}
		mux.ServeHTTP(res, r.WithContext(ctx))
		slog.Info("request", "route", pattern, "status", res.status, "duration_ms", time.Since(started).Milliseconds())
	})
}

type statusWriter struct {
	http.ResponseWriter
	status int
}

func (w *statusWriter) WriteHeader(code int) {
	w.status = code
	w.ResponseWriter.WriteHeader(code)
}

func (a *api) validOrigin(r *http.Request) bool {
	if r.Method == http.MethodGet || r.Method == http.MethodHead {
		return true
	}
	origin := r.Header.Get("Origin")
	if origin == "" {
		return r.Header.Get("Sec-Fetch-Site") != "cross-site"
	}
	parsed, err := url.Parse(origin)
	scheme := "http"
	if a.sessions.secure {
		scheme = "https"
	}
	return err == nil && parsed.User == nil && parsed.Path == "" && parsed.RawQuery == "" && parsed.Fragment == "" &&
		parsed.Scheme == scheme && strings.EqualFold(parsed.Host, r.Host)
}

func (a *api) authenticated(fn http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if _, ok := a.sessions.current(r); !ok {
			fail(w, unauthorized, "")
			return
		}
		fn(w, r)
	}
}

func (a *api) health(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	var ready int
	err := a.db.QueryRowContext(ctx, "SELECT CASE WHEN OBJECT_ID(N'dbo.sp_SaveTarazOrganization', N'P') IS NOT NULL THEN 1 ELSE 0 END").Scan(&ready)
	if err != nil || ready != 1 {
		fail(w, unavailable, "")
		return
	}
	writeJSON(w, 200, map[string]string{"status": "ok"})
}

func (a *api) signIn(w http.ResponseWriter, r *http.Request) {
	var input struct{ Email, Password string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	if len(input.Email) > 254 || len(input.Password) > 1000 {
		fail(w, invalidInput, "")
		return
	}
	token, session, err := a.sessions.signIn(input.Email, input.Password, time.Now().UTC())
	if err != nil {
		fail(w, err, "")
		return
	}
	a.sessions.clear(r)
	a.sessions.setCookie(w, token, int(sessionTTL.Seconds()))
	writeJSON(w, 201, session)
}

func (a *api) currentSession(w http.ResponseWriter, r *http.Request) {
	session, ok := a.sessions.current(r)
	if !ok {
		fail(w, unauthorized, "")
		return
	}
	writeJSON(w, 200, session)
}

func (a *api) signOut(w http.ResponseWriter, r *http.Request) {
	a.sessions.clear(r)
	a.sessions.setCookie(w, "", -1)
	w.WriteHeader(http.StatusNoContent)
}
