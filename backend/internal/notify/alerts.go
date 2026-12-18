package notify

import (
	"context"
	"database/sql"
)

type Alerts struct{ db *sql.DB }

func New(db *sql.DB) *Alerts { return &Alerts{db: db} }

func (a *Alerts) MarkRead(ctx context.Context, id int64) error {
	_, err := a.db.ExecContext(ctx, "EXEC notify.MarkAlertRead @AlertID=@id", sql.Named("id", id))
	return err
}
