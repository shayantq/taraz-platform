package main

import (
	"database/sql"
	"errors"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var modelCode = regexp.MustCompile(`^[a-z0-9._-]{1,100}$`)

type receipt struct {
	RequestID       string    `json:"requestId"`
	LogID           string    `json:"usageLogId"`
	OrganizationID  string    `json:"organizationId"`
	ProjectID       string    `json:"projectId"`
	ModelCode       string    `json:"modelCode"`
	Outcome         string    `json:"outcome"`
	SimulatedStatus int       `json:"simulatedStatus"`
	CalculatedCost  string    `json:"calculatedCost"`
	ChargedCost     string    `json:"chargedCost"`
	WalletBalance   string    `json:"walletBalance"`
	PeriodSpend     string    `json:"periodSpend"`
	BudgetCap       string    `json:"budgetCap"`
	Currency        string    `json:"currency"`
	RequestedAt     time.Time `json:"requestedAt"`
	Replayed        bool      `json:"replayed"`
	Log             usageRow  `json:"log"`
}

func validNumber(value *int, limit int) bool {
	return value != nil && *value >= 0 && *value <= limit
}

func (a *api) simulate(w http.ResponseWriter, r *http.Request) {
	requestID := strings.ToLower(r.Header.Get("Idempotency-Key"))
	if !uuid.MatchString(requestID) {
		fail(w, invalidInput, "")
		return
	}
	scheme, secret, separated := strings.Cut(r.Header.Get("Authorization"), " ")
	if !separated || !strings.EqualFold(scheme, "Bearer") || secret == "" || len(secret) > 256 ||
		strings.ContainsAny(secret, " \t\r\n") {
		fail(w, sqlProblems[50001], requestID)
		return
	}
	var input struct {
		ModelCode                      string
		PromptTokens, CompletionTokens *int
		LatencyMs, SimulatedStatus     *int
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, requestID)
		return
	}
	if !modelCode.MatchString(input.ModelCode) || !validNumber(input.PromptTokens, 1_000_000) ||
		!validNumber(input.CompletionTokens, 1_000_000) || !validNumber(input.LatencyMs, 120_000) ||
		input.SimulatedStatus == nil || (*input.SimulatedStatus != 200 && (*input.SimulatedStatus < 400 || *input.SimulatedStatus > 599)) {
		fail(w, invalidInput, requestID)
		return
	}
	result := receipt{RequestID: requestID}
	var logID, orgID, projectID int64
	err := a.db.QueryRowContext(r.Context(), `EXEC dbo.sp_ProcessAPIRequest
		@KeyHash=@hash, @ModelCode=@model, @PromptTokens=@prompt, @CompletionTokens=@completion,
		@LatencyMs=@latency, @StatusCode=@status, @RequestID=@request`,
		sql.Named("hash", keyHash(secret)), sql.Named("model", input.ModelCode), sql.Named("prompt", *input.PromptTokens),
		sql.Named("completion", *input.CompletionTokens), sql.Named("latency", *input.LatencyMs),
		sql.Named("status", *input.SimulatedStatus), sql.Named("request", requestID),
	).Scan(new(any), &logID, &orgID, &projectID, &result.ModelCode, &result.Outcome, &result.SimulatedStatus,
		&result.CalculatedCost, &result.ChargedCost, &result.WalletBalance, &result.PeriodSpend,
		&result.BudgetCap, &result.Currency, &result.RequestedAt, &result.Replayed)
	if err != nil {
		if r.Context().Err() != nil || errors.Is(err, sql.ErrNoRows) {
			err = responseLost
		}
		fail(w, err, requestID)
		return
	}
	rows, err := a.loadUsage(r.Context(), " WHERE h.UsageLogID=@id", sql.Named("take", 1), sql.Named("id", logID))
	if err != nil || len(rows) != 1 {
		fail(w, responseLost, requestID)
		return
	}
	result.LogID = strconv.FormatInt(logID, 10)
	result.OrganizationID, result.ProjectID = strconv.FormatInt(orgID, 10), strconv.FormatInt(projectID, 10)
	result.RequestedAt = result.RequestedAt.UTC()
	result.Log = rows[0]
	if r.Header.Get("X-Taraz-Simulate-Response-Loss") == "1" && !result.Replayed {
		fail(w, responseLost, requestID)
		return
	}
	writeJSON(w, 200, result)
}
