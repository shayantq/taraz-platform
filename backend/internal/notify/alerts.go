package notify

import (
	"context"
	"database/sql"

	"taraz/demo/internal/core/sqlserver"
)

type Alerts struct{ db *sql.DB }

func New(db *sql.DB) *Alerts { return &Alerts{db: db} }

func (a *Alerts) MarkRead(ctx context.Context, id int64) error {
	return sqlserver.Affected(a.db.ExecContext(ctx,
		"UPDATE dbo.QuotaAlerts SET IsRead=1 WHERE AlertID=@id", sql.Named("id", id)))
}
