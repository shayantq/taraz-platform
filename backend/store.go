package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"regexp"
	"strconv"
	"strings"
)

var (
	digits = regexp.MustCompile(`^[0-9]+$`)
	uuid   = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)
)

func identifier(value string, bits int) (int64, error) {
	if !digits.MatchString(value) {
		return 0, invalidInput
	}
	id, err := strconv.ParseInt(value, 10, bits)
	if err != nil || id <= 0 {
		return 0, invalidInput
	}
	return id, nil
}

func decimal(value string, scale, wholeDigits int) (string, error) {
	whole, fraction, dot := strings.Cut(value, ".")
	if len(whole) > wholeDigits || !digits.MatchString(whole) ||
		(dot && (len(fraction) > scale || !digits.MatchString(fraction))) {
		return "", invalidInput
	}
	return whole + "." + fraction + strings.Repeat("0", scale-len(fraction)), nil
}

type collection struct {
	query   string
	id      string
	parent  string
	orderBy string
}

var collections = map[string]collection{
	"organizations": {
		query: `SELECT CONVERT(varchar(20), OrgID) AS id, OrgName AS name,
			CONVERT(varchar(20), ParentOrgID) AS parentId, Email AS email, COALESCE(Phone, N'') AS phone,
			CONVERT(varchar(32), WalletBalance) AS wallet, CONVERT(varchar(32), MonthlyBudgetCap) AS budget,
			LOWER(Status) AS status, CASE SuspensionReason WHEN 'CreditExhausted' THEN 'credit' WHEN 'Manual' THEN 'manual' END AS suspensionReason,
			CONVERT(varchar(23), JoinedAt, 126) + 'Z' AS createdAt FROM dbo.Organizations`,
		id: "OrgID", orderBy: "OrgID",
	},
	"projects": {
		query: `SELECT CONVERT(varchar(20), ProjectID) AS id, CONVERT(varchar(20), OrgID) AS orgId, ProjectName AS name,
			CONVERT(varchar(32), ProjectBudgetCap) AS budget, IsActive AS active FROM dbo.Projects`,
		id: "ProjectID", parent: "OrgID", orderBy: "ProjectID",
	},
	"keys": {
		query: `SELECT CONVERT(varchar(20), KeyID) AS id, CONVERT(varchar(20), ProjectID) AS projectId,
			COALESCE(DisplayName, CONVERT(nvarchar(160), KeyPrefix)) AS name, KeyPrefix AS prefix, RateLimitPerMin AS rpm,
			CONVERT(varchar(23), ExpiresAt, 126) + 'Z' AS expiresAt, IsRevoked AS revoked,
			CONVERT(varchar(23), CreatedAt, 126) + 'Z' AS createdAt FROM dbo.APIKeys`,
		id: "KeyID", parent: "ProjectID", orderBy: "KeyID",
	},
	"models": {
		query: `SELECT CONVERT(varchar(20), ModelID) AS id, ModelCode AS code, ModelCode AS name, ProviderName AS provider,
			CONVERT(varchar(32), InputCostPer1K) AS inputRate, CONVERT(varchar(32), OutputCostPer1K) AS outputRate,
			IsDeprecated AS deprecated, 'violet' AS tone FROM dbo.AIModels`,
		id: "ModelID", orderBy: "ModelID",
	},
	"ledger": {
		query: `SELECT CONVERT(varchar(20), tx.TransactionID) AS id, CONVERT(varchar(20), tx.OrgID) AS orgId,
			CONVERT(varchar(20), receipt.OriginalUsageLogID) AS logId,
			CASE WHEN tx.Amount <= 0 AND tx.TransactionType <> 'TopUp' THEN 'deduction' ELSE 'top_up' END AS kind,
			tx.TransactionType AS type, CONVERT(varchar(32), ABS(tx.Amount)) AS amount, CONVERT(varchar(32), tx.BalanceAfter) AS balance,
			COALESCE(tx.Description, N'') AS note, CONVERT(varchar(23), tx.RecordedAt, 126) + 'Z' AS createdAt
			FROM dbo.CreditTransactions AS tx LEFT JOIN dbo.RequestReceipts AS receipt
			ON receipt.KeyID = tx.RelatedKeyID AND receipt.RequestID = tx.RequestID`,
		id: "tx.TransactionID", parent: "tx.OrgID", orderBy: "tx.TransactionID DESC",
	},
	"alerts": {
		query: `SELECT CONVERT(varchar(20), AlertID) AS id,
			CASE AlertType WHEN 'PROJECT_80' THEN 'threshold_80' WHEN 'PROJECT_100' THEN 'threshold_100'
				WHEN 'PROJECT_LIMIT_REJECTED' THEN 'project_budget' WHEN 'ORG_LIMIT_REJECTED' THEN 'org_budget'
				WHEN 'ORG_CREDIT_SUSPENDED' THEN 'suspension' END AS kind,
			CONVERT(varchar(20), OrgID) AS orgId, CONVERT(varchar(20), ProjectID) AS projectId,
			CONVERT(char(7), PeriodStart, 126) AS month, CONVERT(varchar(23), CreatedAt, 126) + 'Z' AS createdAt,
			IsRead AS [read], CONVERT(varchar(32), Spend) AS spend, CONVERT(varchar(32), BudgetCap) AS budget
			FROM dbo.QuotaAlerts`,
		id: "AlertID", parent: "OrgID", orderBy: "AlertID DESC",
	},
	"pricing": {
		query: `SELECT CONVERT(varchar(20), AuditID) AS id, CONVERT(varchar(20), ModelID) AS modelId,
			CONVERT(varchar(32), OldInputCost) AS beforeInput, CONVERT(varchar(32), OldOutputCost) AS beforeOutput,
			CONVERT(varchar(32), NewInputCost) AS afterInput, CONVERT(varchar(32), NewOutputCost) AS afterOutput,
			CONVERT(varchar(23), ChangedAt, 126) + 'Z' AS createdAt FROM dbo.PricingAuditLogs`,
		id: "AuditID", parent: "ModelID", orderBy: "AuditID DESC",
	},
}

// jsonSelect is called with server-owned SQL fragments. Filter values use named parameters.
func jsonSelect(query string) string {
	return "COALESCE((" + query + " FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')"
}

func (a *api) readJSON(ctx context.Context, query string, args ...any) (json.RawMessage, error) {
	var result string
	err := a.db.QueryRowContext(ctx, "SELECT "+jsonSelect(query), args...).Scan(&result)
	return json.RawMessage(result), err
}

func (a *api) readCollection(ctx context.Context, name, constraint string, args ...any) (json.RawMessage, error) {
	statement := collections[name]
	return a.readJSON(ctx, statement.query+constraint+" ORDER BY "+statement.orderBy, args...)
}

func (a *api) snapshotData(ctx context.Context) (map[string]json.RawMessage, error) {
	names := []string{"organizations", "projects", "keys", "models", "ledger", "alerts", "pricing"}
	statements := make([]string, len(names))
	results := make([]string, len(names))
	targets := make([]any, len(names))
	for i, name := range names {
		entry := collections[name]
		statements[i] = jsonSelect(entry.query + " ORDER BY " + entry.orderBy)
		targets[i] = &results[i]
	}
	if err := a.db.QueryRowContext(ctx, "SELECT "+strings.Join(statements, ", ")).Scan(targets...); err != nil {
		return nil, err
	}
	data := make(map[string]json.RawMessage, len(names))
	for i, name := range names {
		data[name] = json.RawMessage(results[i])
	}
	return data, nil
}

type pageResponse struct {
	Items      any     `json:"items"`
	NextCursor *string `json:"nextCursor"`
}

func affected(result sql.Result, err error) error {
	if err != nil {
		return err
	}
	count, err := result.RowsAffected()
	if err == nil && count == 0 {
		return sql.ErrNoRows
	}
	return err
}
