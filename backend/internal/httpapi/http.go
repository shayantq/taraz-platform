package httpapi

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"mime"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	mssql "github.com/microsoft/go-mssqldb"

	"taraz/demo/internal/access"
	"taraz/demo/internal/core"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/org"
	"taraz/demo/internal/read"
)

type problem struct {
	Status    int    `json:"-"`
	Code      string `json:"code"`
	Message   string `json:"message"`
	Retryable bool   `json:"retryable"`
	RequestID string `json:"requestId,omitempty"`
	TraceID   string `json:"traceId,omitempty"`
}

func (p problem) Error() string { return p.Code }

func failure(status int, code, message string) problem {
	return problem{Status: status, Code: code, Message: message}
}

var (
	invalidInput = failure(400, "INVALID_INPUT", "مقادیر درخواست را بررسی کنید.")
	unauthorized = failure(401, "AUTH_REQUIRED", "برای مشاهدهٔ پنل وارد شوید.")
	notFound     = failure(404, "NOT_FOUND", "رکورد یا مسیر موردنظر پیدا نشد.")
	forbidden    = failure(403, "ACCESS_DENIED", "برای این عملیات در سازمان منتخب مجوز ندارید.")
	scopeChanged = failure(409, "SCOPE_CHANGED", "سازمان نشست تغییر کرده است. اطلاعات نشست را دوباره دریافت کنید.")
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
	52401: unauthorized,
	52403: forbidden,
	52409: failure(409, "PLATFORM_CONFLICT", "این تغییر با وضعیت ثبت‌شده سازگار نیست."),
	1205:  unavailable,
	1222:  unavailable,
	547:   invalidInput,
}

func asProblem(err error) problem {
	var p problem
	if errors.As(err, &p) {
		return p
	}
	switch {
	case errors.Is(err, core.ErrInvalidInput):
		return invalidInput
	case errors.Is(err, iam.ErrCredentials):
		return failure(401, "AUTH_INVALID", "ایمیل یا رمز عبور درست نیست.")
	case errors.Is(err, iam.ErrNoSession):
		return unauthorized
	case errors.Is(err, access.ErrDenied):
		return forbidden
	case errors.Is(err, iam.ErrThrottled):
		return failure(429, "AUTH_THROTTLED", "تعداد تلاش‌های ورود زیاد است. یک دقیقه بعد دوباره امتحان کنید.")
	case errors.Is(err, org.ErrDuplicateProject):
		return failure(409, "DUPLICATE_PROJECT_NAME", "این نام برای پروژه‌ای در همین سازمان ثبت شده است.")
	case errors.Is(err, read.ErrEmptyExport):
		return failure(422, "EMPTY_EXPORT", "در این محدوده درخواستی برای خروجی وجود ندارد.")
	case errors.Is(err, read.ErrPDFBusy):
		return problem{Status: 503, Code: "PDF_BUSY", Message: "یک گزارش PDF در حال ساخت است. چند لحظه بعد دوباره امتحان کنید.", Retryable: true}
	}
	var limit read.ExportLimitError
	if errors.As(err, &limit) {
		return failure(422, "EXPORT_TOO_LARGE", "برای خروجی دقیق، بازه یا پروژه را محدودتر کنید. حداکثر این قالب "+limit.FormattedLimit()+" ردیف است.")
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
	p.TraceID = w.Header().Get("X-Trace-ID")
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
	Dependencies
	requestMetrics requestMetrics
	readinessSlot  chan struct{}
	metricsSlot    chan struct{}
}

func New(deps Dependencies) http.Handler {
	return (&api{
		Dependencies: deps, readinessSlot: make(chan struct{}, 1), metricsSlot: make(chan struct{}, 1),
	}).routes()
}

func (a *api) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", a.health)
	mux.HandleFunc("GET /readyz", a.health)
	mux.HandleFunc("GET /livez", a.live)
	mux.HandleFunc("GET /metrics", a.metrics)
	mux.HandleFunc("POST /api/v1/sessions", a.signIn)
	mux.HandleFunc("GET /api/v1/sessions/current", a.currentSession)
	mux.HandleFunc("DELETE /api/v1/sessions/current", a.signOut)
	mux.HandleFunc("GET /api/v1/dashboard/snapshot", a.permitted(access.WorkspaceRead, a.snapshot))
	mux.HandleFunc("GET /api/v1/organizations", a.permitted(access.WorkspaceRead, a.list(read.Organizations)))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}", a.permitted(access.WorkspaceRead, a.item(read.Organizations, "orgId")))
	mux.HandleFunc("POST /api/v1/organizations", a.authenticated(a.saveOrganization))
	mux.HandleFunc("PATCH /api/v1/organizations/{orgId}", a.authenticated(a.saveOrganization))
	mux.HandleFunc("POST /api/v1/organizations/{orgId}/top-ups", a.authenticated(a.topUp))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}/ledger", a.permitted(access.FinanceRead, a.related(read.Ledger, "orgId")))
	mux.HandleFunc("GET /api/v1/organizations/{orgId}/projects", a.permitted(access.WorkspaceRead, a.related(read.Projects, "orgId")))
	mux.HandleFunc("POST /api/v1/organizations/{orgId}/projects", a.authenticated(a.saveProject))
	mux.HandleFunc("GET /api/v1/projects/{projectId}", a.permitted(access.WorkspaceRead, a.item(read.Projects, "projectId")))
	mux.HandleFunc("PATCH /api/v1/projects/{projectId}", a.authenticated(a.saveProject))
	mux.HandleFunc("GET /api/v1/projects/{projectId}/keys", a.permitted(access.WorkspaceRead, a.related(read.APIKeys, "projectId")))
	mux.HandleFunc("POST /api/v1/projects/{projectId}/keys", a.permitted(access.KeysManage, a.issueKey))
	mux.HandleFunc("POST /api/v1/keys/{keyId}/rotate", a.permitted(access.KeysManage, a.rotateKey))
	mux.HandleFunc("POST /api/v1/keys/{keyId}/revoke", a.permitted(access.KeysRevoke, a.revokeKey))
	mux.HandleFunc("GET /api/v1/models", a.permitted(access.WorkspaceRead, a.list(read.Models)))
	mux.HandleFunc("GET /api/v1/models/{modelId}/pricing-history", a.permitted(access.WorkspaceRead, a.related(read.Pricing, "modelId")))
	mux.HandleFunc("PATCH /api/v1/models/{modelId}/pricing", a.authenticated(a.updateModel))
	mux.HandleFunc("POST /api/v1/simulator/requests", a.authenticated(a.simulate))
	mux.HandleFunc("GET /api/v1/reports/usage-logs", a.permitted(access.WorkspaceRead, a.usage))
	mux.HandleFunc("GET /api/v1/reports/projects/{projectId}/usage", a.permitted(access.WorkspaceRead, a.projectUsage))
	mux.HandleFunc("GET /api/v1/reports/usage-logs/export/{format}", a.permitted(access.FinanceRead, a.exportUsage))
	mux.HandleFunc("GET /api/v1/dashboard/{section}", a.permitted(access.WorkspaceRead, a.dashboardReport))
	mux.HandleFunc("POST /api/v1/alerts/{alertId}/read", a.authenticated(a.markAlertRead))
	mux.HandleFunc("POST /api/v1/maintenance/archive", a.authenticated(a.archive))
	a.platformRoutes(mux)
	a.financialRoutes(mux)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ctx, trace := core.WithTrace(r.Context())
		r = r.WithContext(ctx)
		w.Header().Set("X-Trace-ID", trace)
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		handler, pattern := mux.Handler(r)
		if pattern == "GET /healthz" || pattern == "GET /readyz" || pattern == "GET /livez" || pattern == "GET /metrics" {
			handler.ServeHTTP(w, r)
			return
		}
		started := time.Now()
		res := &statusWriter{ResponseWriter: w, status: 200}
		defer func() {
			if status := res.status / 100; status > 0 && status < len(a.requestMetrics.statuses) {
				a.requestMetrics.statuses[status].Add(1)
			}
			slog.Info("request", "route", pattern, "trace_id", trace, "status", res.status, "duration_ms", time.Since(started).Milliseconds())
		}()
		if !a.validOrigin(r) {
			fail(res, failure(403, "ORIGIN_MISMATCH", "مبدأ درخواست مجاز نیست."), "")
			return
		}
		if pattern == "" {
			fail(res, notFound, "")
			return
		}
		timeout := 12 * time.Second
		if strings.HasSuffix(pattern, "/export/{format}") {
			timeout = 55 * time.Second
		}
		ctx, cancel := context.WithTimeout(r.Context(), timeout)
		defer cancel()
		mux.ServeHTTP(res, r.WithContext(ctx))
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
		site := r.Header.Get("Sec-Fetch-Site")
		return site != "cross-site" && site != "same-site"
	}
	parsed, err := url.Parse(origin)
	scheme := "http"
	if a.SecureCookies {
		scheme = "https"
	}
	return err == nil && parsed.User == nil && parsed.Path == "" && parsed.RawQuery == "" && parsed.Fragment == "" &&
		parsed.Scheme == scheme && strings.EqualFold(parsed.Host, r.Host)
}

func (a *api) authenticated(fn http.HandlerFunc) http.HandlerFunc {
	return a.withSession("operator", fn)
}

func (a *api) permitted(permission string, fn http.HandlerFunc) http.HandlerFunc {
	return a.withSession(permission, fn)
}

func (a *api) withSession(permission string, fn http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		session, err := a.sessionFromRequest(r)
		if err != nil {
			fail(w, err, "")
			return
		}
		actor := session.Actor
		r = r.WithContext(core.WithActor(r.Context(), actor))
		if permission != "identity" && !actor.Operator {
			if permission == "operator" || !access.Permitted(actor, permission) {
				a.denied(r, actor)
				fail(w, forbidden, "")
				return
			}
			if r.Header.Get("X-Taraz-Organization") != strconv.FormatInt(actor.OrgID, 10) {
				a.denied(r, actor)
				fail(w, scopeChanged, "")
				return
			}
		}
		res := &statusWriter{ResponseWriter: w, status: 200}
		fn(res, r)
		if res.status == 401 || res.status == 403 || res.status == 404 {
			a.denied(r, actor)
		}
	}
}

func (a *api) denied(r *http.Request, actor core.Actor) {
	if a.Audit != nil {
		if err := a.Audit.Record(r.Context(), actor, "access.denied", false); err != nil {
			slog.Warn("security audit unavailable")
		}
	}
}

func (a *api) health(w http.ResponseWriter, r *http.Request) {
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	if a.Ready == nil || boundedProbe(ctx, a.readinessSlot, a.Ready) != nil {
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
	source, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		source = r.RemoteAddr
	}
	token, session, err := a.Sessions.AuthenticateRequest(r.Context(), input.Email, input.Password, source, requestToken(r))
	if err != nil {
		fail(w, err, "")
		return
	}
	a.setSessionCookie(w, token, int(iam.SessionTTL.Seconds()))
	writeJSON(w, 201, session)
}

func (a *api) currentSession(w http.ResponseWriter, r *http.Request) {
	session, err := a.sessionFromRequest(r)
	if err != nil {
		fail(w, err, "")
		return
	}
	writeJSON(w, 200, session)
}

func (a *api) signOut(w http.ResponseWriter, r *http.Request) {
	if err := a.Sessions.RevokeRequest(r.Context(), requestToken(r)); err != nil {
		fail(w, err, "")
		return
	}
	a.setSessionCookie(w, "", -1)
	w.WriteHeader(http.StatusNoContent)
}

const sessionCookie = "taraz_session"

func requestToken(r *http.Request) string {
	cookie, err := r.Cookie(sessionCookie)
	if err != nil {
		return ""
	}
	return cookie.Value
}

func (a *api) sessionFromRequest(r *http.Request) (iam.Session, error) {
	return a.Sessions.LookupRequest(r.Context(), requestToken(r))
}

func (a *api) setSessionCookie(w http.ResponseWriter, token string, age int) {
	http.SetCookie(w, &http.Cookie{
		Name: sessionCookie, Value: token, Path: "/api/", MaxAge: age,
		HttpOnly: true, Secure: a.SecureCookies, SameSite: http.SameSiteStrictMode,
	})
}
