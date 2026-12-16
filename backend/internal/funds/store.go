package funds

import (
	"context"
	"database/sql"
	"strconv"
	"strings"
	"time"

	"taraz/demo/internal/core"
	"taraz/demo/internal/meter"
)

type Store struct{ db *sql.DB }

func New(db *sql.DB) *Store { return &Store{db: db} }

type TopUpInput struct{ Amount, Description string }

type TopUpReceipt struct {
	ID            string    `json:"id"`
	WalletBalance string    `json:"walletBalance"`
	Status        string    `json:"status"`
	RecordedAt    time.Time `json:"recordedAt"`
	Replayed      bool      `json:"replayed"`
}

func (s *Store) TopUp(ctx context.Context, orgID int64, operation string, input TopUpInput) (TopUpReceipt, error) {
	amount, err := core.Decimal(input.Amount, 2, 16)
	note := strings.TrimSpace(input.Description)
	if !core.ValidUUID(operation) || err != nil || strings.Trim(amount, "0.") == "" || !core.Within(note, 320) {
		return TopUpReceipt{}, core.ErrInvalidInput
	}
	var txID int64
	var receipt TopUpReceipt
	err = s.db.QueryRowContext(ctx,
		`EXEC dbo.sp_TopUpOrganizationCredit @OrgID=@org, @Amount=@amount, @Description=@note, @OperationID=@operation`,
		sql.Named("org", orgID), sql.Named("amount", amount), sql.Named("note", note), sql.Named("operation", operation),
	).Scan(new(any), new(any), &txID, &receipt.WalletBalance, &receipt.Status, &receipt.RecordedAt, &receipt.Replayed)
	if err != nil {
		return TopUpReceipt{}, err
	}
	receipt.ID = strconv.FormatInt(txID, 10)
	receipt.Status = strings.ToLower(receipt.Status)
	receipt.RecordedAt = receipt.RecordedAt.UTC()
	return receipt, nil
}

type SimulationReceipt struct {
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
}

// ApplySimulation delegates the whole legacy debit and receipt transaction to SQL Server.
func (s *Store) ApplySimulation(ctx context.Context, keyHash, requestID string, input meter.Simulation) (SimulationReceipt, int64, error) {
	result := SimulationReceipt{RequestID: requestID}
	var logID, orgID, projectID int64
	err := s.db.QueryRowContext(ctx, `EXEC dbo.sp_ProcessAPIRequest
		@KeyHash=@hash, @ModelCode=@model, @PromptTokens=@prompt, @CompletionTokens=@completion,
		@LatencyMs=@latency, @StatusCode=@status, @RequestID=@request`,
		sql.Named("hash", keyHash), sql.Named("model", input.ModelCode), sql.Named("prompt", input.PromptTokens),
		sql.Named("completion", input.CompletionTokens), sql.Named("latency", input.LatencyMs),
		sql.Named("status", input.Status), sql.Named("request", requestID),
	).Scan(new(any), &logID, &orgID, &projectID, &result.ModelCode, &result.Outcome, &result.SimulatedStatus,
		&result.CalculatedCost, &result.ChargedCost, &result.WalletBalance, &result.PeriodSpend,
		&result.BudgetCap, &result.Currency, &result.RequestedAt, &result.Replayed)
	if err != nil {
		return SimulationReceipt{}, 0, err
	}
	result.LogID = strconv.FormatInt(logID, 10)
	result.OrganizationID, result.ProjectID = strconv.FormatInt(orgID, 10), strconv.FormatInt(projectID, 10)
	result.RequestedAt = result.RequestedAt.UTC()
	return result, logID, nil
}
