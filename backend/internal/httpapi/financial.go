package httpapi

import (
	"crypto/sha256"
	"encoding/json"
	"net/http"
	"strconv"
	"strings"

	"taraz/demo/internal/access"
	"taraz/demo/internal/core"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/meter"
)

func (a *api) financialRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v2/financial/simulations", a.permitted(access.GatewayTest, a.runFinancialDemo))
	mux.HandleFunc("GET /api/v2/financial/operations/{requestId}", a.withSession("identity", a.financialStatus))
	mux.HandleFunc("GET /api/v2/financial/reconciliation", a.withSession("identity", a.reconcile))
	mux.HandleFunc("POST /api/v2/financial/changes/{action}", a.withSession("identity", a.financialChange))
}

func (a *api) financialResult(w http.ResponseWriter, r *http.Request, cmd funds.DemoCommand) {
	actor := core.ActorFrom(r.Context())
	if actor.Operator || actor.OrgID <= 0 || actor.TenantID <= 0 || r.Header.Get("X-Taraz-Organization") != strconv.FormatInt(actor.OrgID, 10) {
		fail(w, forbidden, cmd.RequestID)
		return
	}
	cmd.Session = sha256.Sum256([]byte(requestToken(r)))
	result, err := a.DemoFinance(r.Context(), cmd)
	if err != nil {
		fail(w, err, cmd.RequestID)
		return
	}
	var receipt struct{ State string }
	if err = json.Unmarshal(result, &receipt); err != nil {
		fail(w, unavailable, cmd.RequestID)
		return
	}
	switch receipt.State {
	case "Unknown", "Held", "Dispatching", "Review":
		w.Header().Set("Location", "/api/v2/financial/operations/"+cmd.RequestID)
		writeJSON(w, http.StatusAccepted, result)
	default:
		writeJSON(w, http.StatusOK, result)
	}
}

func (a *api) runFinancialDemo(w http.ResponseWriter, r *http.Request) {
	id := r.Header.Get("Idempotency-Key")
	if !core.ValidUUID(id) {
		fail(w, invalidInput, "")
		return
	}
	scheme, key, ok := strings.Cut(r.Header.Get("Authorization"), " ")
	if !ok || !strings.EqualFold(scheme, "Bearer") || len(key) == 0 || len(key) > 256 || strings.ContainsAny(key, " \t\r\n") {
		fail(w, forbidden, id)
		return
	}
	var input struct {
		ModelCode, Scenario            string
		PromptTokens, CompletionTokens *int
	}
	if err := decode(w, r, &input); err != nil {
		fail(w, err, id)
		return
	}
	switch input.Scenario {
	case "success", "partial", "failure", "unknown", "overage", "held":
	default:
		fail(w, invalidInput, id)
		return
	}
	usage, err := meter.ValidateTokens(input.ModelCode, input.PromptTokens, input.CompletionTokens)
	if err != nil {
		fail(w, err, id)
		return
	}
	a.financialResult(w, r, funds.DemoCommand{Action: "run", RequestID: id, KeyHash: iam.HashKey(key), Usage: usage, Scenario: input.Scenario})
}

func (a *api) financialStatus(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("requestId")
	if !core.ValidUUID(id) {
		fail(w, invalidInput, "")
		return
	}
	a.financialResult(w, r, funds.DemoCommand{Action: "read", RequestID: id})
}

func (a *api) reconcile(w http.ResponseWriter, r *http.Request) {
	a.financialResult(w, r, funds.DemoCommand{Action: "recon"})
}

func (a *api) financialChange(w http.ResponseWriter, r *http.Request) {
	var input struct{ Amount, ProjectID, RequestID, ReferenceID string }
	if err := decode(w, r, &input); err != nil {
		fail(w, err, "")
		return
	}
	amount, err := core.Decimal(input.Amount, 2, 16)
	cmd := funds.DemoCommand{Action: r.PathValue("action"), CommandID: r.Header.Get("Idempotency-Key"), Amount: amount, RequestID: input.RequestID, ReferenceID: input.ReferenceID}
	if err != nil || !core.ValidUUID(cmd.CommandID) || (input.ReferenceID != "" && !core.ValidUUID(input.ReferenceID)) ||
		(cmd.Action == "approve") != (input.ReferenceID != "") {
		fail(w, invalidInput, "")
		return
	}
	switch cmd.Action {
	case "cap":
		if cmd.RequestID != "" {
			fail(w, invalidInput, "")
			return
		}
		if input.ProjectID != "" {
			project, err := core.Identifier(input.ProjectID, 32)
			if err != nil {
				fail(w, err, "")
				return
			}
			cmd.ProjectID = &project
		}
	case "refund", "propose", "approve":
		if !core.ValidUUID(cmd.RequestID) || input.ProjectID != "" {
			fail(w, invalidInput, "")
			return
		}
	default:
		fail(w, invalidInput, "")
		return
	}
	a.financialResult(w, r, cmd)
}
