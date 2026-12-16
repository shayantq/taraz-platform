package sqlserver

import (
	"context"
	"database/sql"
	"errors"
)

func Ready(ctx context.Context, db *sql.DB) error {
	var ready int
	if err := db.QueryRowContext(ctx,
		"SELECT CASE WHEN OBJECT_ID(N'dbo.sp_SaveTarazOrganization', N'P') IS NOT NULL THEN 1 ELSE 0 END",
	).Scan(&ready); err != nil {
		return err
	}
	if ready != 1 {
		return errors.New("database API contract is missing")
	}
	return nil
}
