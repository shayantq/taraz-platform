package sqlserver

import (
	"context"
	"database/sql"
	"encoding/json"
)

// JSONExpression is called with server-owned SQL fragments. Filter values use named parameters.
func JSONExpression(query string) string {
	return "COALESCE((" + query + " FOR JSON PATH, INCLUDE_NULL_VALUES), N'[]')"
}

func ReadJSON(ctx context.Context, db *sql.DB, query string, args ...any) (json.RawMessage, error) {
	var result string
	err := db.QueryRowContext(ctx, "SELECT "+JSONExpression(query), args...).Scan(&result)
	return json.RawMessage(result), err
}

func Affected(result sql.Result, err error) error {
	if err != nil {
		return err
	}
	count, err := result.RowsAffected()
	if err == nil && count == 0 {
		return sql.ErrNoRows
	}
	return err
}
