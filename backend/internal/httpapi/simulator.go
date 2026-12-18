package httpapi

import (
	"database/sql"
	"errors"
	"net/http"
	"strings"

	"taraz/demo/internal/core"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/meter"
	"taraz/demo/internal/read"
)

func (a *api) simulate(w http.ResponseWriter, r *http.Request) {
	requestID := strings.ToLower(r.Header.Get("Idempotency-Key"))
	if !core.ValidUUID(requestID) {
		fail(w, invalidInput, "")
		return
	}
	scheme, secret, separated := strings.Cut(r.Header.Get("Authorization"), " ")
	if !separated || !strings.EqualFold(scheme, "Bearer") || secret == "" || len(secret) > 256 ||
		strings.ContainsAny(secret, " \t\r\n") {
		fail(w, sqlProblems[50001], requestID)
		return
	}
	var input meter.SimulationInput
	if err := decode(w, r, &input); err != nil {
		fail(w, err, requestID)
		return
	}
	usage, err := input.Validate()
	if err != nil {
		fail(w, err, requestID)
		return
	}
	result, logID, err := a.Funds.ApplySimulation(r.Context(), iam.HashKey(secret), requestID, usage)
	if err != nil {
		if r.Context().Err() != nil || errors.Is(err, sql.ErrNoRows) {
			err = responseLost
		}
		fail(w, err, requestID)
		return
	}
	log, err := a.Read.UsageByID(r.Context(), logID)
	if err != nil || r.Header.Get("X-Taraz-Simulate-Response-Loss") == "1" && !result.Replayed {
		fail(w, responseLost, requestID)
		return
	}
	writeJSON(w, http.StatusOK, struct {
		funds.SimulationReceipt
		Log read.UsageRow `json:"log"`
	}{result, log})
}
