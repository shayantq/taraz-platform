package read

import (
	"context"
	"database/sql"
	"encoding/json"
	"strings"
	"time"

	"taraz/demo/internal/core/sqlserver"
)

type Store struct {
	db       *sql.DB
	zone     *time.Location
	renderer *pdfRenderer
}

func New(db *sql.DB, zone *time.Location, browser string) *Store {
	return &Store{db: db, zone: zone, renderer: &pdfRenderer{browser: browser, slot: make(chan struct{}, 1)}}
}

type Collection string

const (
	Organizations Collection = "organizations"
	Projects      Collection = "projects"
	APIKeys       Collection = "keys"
	Models        Collection = "models"
	Ledger        Collection = "ledger"
	Alerts        Collection = "alerts"
	Pricing       Collection = "pricing"
)

type collection struct {
	query   string
	id      string
	parent  string
	orderBy string
}

var collections = map[Collection]collection{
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

func (s *Store) readJSON(ctx context.Context, query string, args ...any) (json.RawMessage, error) {
	return sqlserver.ReadJSON(ctx, s.db, query, args...)
}

func (s *Store) readCollection(ctx context.Context, name Collection, constraint string, args ...any) (json.RawMessage, error) {
	statement, ok := collections[name]
	if !ok {
		return nil, sql.ErrNoRows
	}
	return s.readJSON(ctx, statement.query+constraint+" ORDER BY "+statement.orderBy, args...)
}

func (s *Store) List(ctx context.Context, name Collection) (json.RawMessage, error) {
	return s.readCollection(ctx, name, "")
}

func (s *Store) Item(ctx context.Context, name Collection, id int64) (json.RawMessage, error) {
	if _, ok := collections[name]; !ok {
		return nil, sql.ErrNoRows
	}
	data, err := s.readCollection(ctx, name, " WHERE "+collections[name].id+" = @id", sql.Named("id", id))
	if err != nil {
		return nil, err
	}
	var rows []json.RawMessage
	if err := json.Unmarshal(data, &rows); err != nil {
		return nil, err
	}
	if len(rows) == 0 {
		return nil, sql.ErrNoRows
	}
	return rows[0], nil
}

func (s *Store) Related(ctx context.Context, child Collection, id int64) (json.RawMessage, error) {
	var parent Collection
	switch child {
	case Projects, Ledger:
		parent = Organizations
	case APIKeys:
		parent = Projects
	case Pricing:
		parent = Models
	default:
		return nil, sql.ErrNoRows
	}
	if _, err := s.Item(ctx, parent, id); err != nil {
		return nil, err
	}
	return s.readCollection(ctx, child, " WHERE "+collections[child].parent+" = @id", sql.Named("id", id))
}

func (s *Store) Snapshot(ctx context.Context) (map[string]json.RawMessage, error) {
	names := []Collection{Organizations, Projects, APIKeys, Models, Ledger, Alerts, Pricing}
	statements := make([]string, len(names))
	results := make([]string, len(names))
	targets := make([]any, len(names))
	for i, name := range names {
		entry := collections[name]
		statements[i] = sqlserver.JSONExpression(entry.query + " ORDER BY " + entry.orderBy)
		targets[i] = &results[i]
	}
	if err := s.db.QueryRowContext(ctx, "SELECT "+strings.Join(statements, ", ")).Scan(targets...); err != nil {
		return nil, err
	}
	data := make(map[string]json.RawMessage, len(names))
	for i, name := range names {
		data[string(name)] = json.RawMessage(results[i])
	}
	return data, nil
}

func (s *Store) Archive(ctx context.Context) (int, error) {
	const batch = 500
	total := 0
	for {
		var moved int
		err := s.db.QueryRowContext(ctx, "EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize=@batch",
			sql.Named("batch", batch)).Scan(new(any), new(any), new(any), &moved)
		if err != nil {
			return 0, err
		}
		total += moved
		if moved < batch {
			return total, nil
		}
	}
}
