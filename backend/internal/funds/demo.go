package funds

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"time"

	mssql "github.com/microsoft/go-mssqldb"

	"taraz/demo/internal/core"
	"taraz/demo/internal/meter"
)

type DemoCommand struct {
	Session                                   [32]byte
	Action, RequestID, CommandID, ReferenceID string
	KeyHash, Scenario, Amount                 string
	ProjectID                                 *int64
	Usage                                     meter.Simulation
}

func optionalID(value string) any {
	if value == "" {
		return nil
	}
	return value
}

func (s *Store) Demo(ctx context.Context, cmd DemoCommand) (json.RawMessage, error) {
	args := []any{sql.Named("session", cmd.Session[:]), sql.Named("org", core.ActorFrom(ctx).OrgID)}
	var query string
	switch cmd.Action {
	case "run":
		query = `EXEC funds.RunDemo @session,@org,@request,@hash,@model,@input,@outputTokens,@scenario,@trace`
		args = append(args, sql.Named("request", cmd.RequestID), sql.Named("hash", cmd.KeyHash),
			sql.Named("model", cmd.Usage.ModelCode), sql.Named("input", cmd.Usage.PromptTokens),
			sql.Named("outputTokens", cmd.Usage.CompletionTokens), sql.Named("scenario", cmd.Scenario), sql.Named("trace", optionalID(core.TraceID(ctx))))
	case "read":
		query = `EXEC funds.ReadDemo @session,@org,@request`
		args = append(args, sql.Named("request", cmd.RequestID))
	case "recon":
		query = `EXEC recon.CheckDemo @session,@org`
	case "cap", "refund", "propose", "approve":
		query = `EXEC funds.ChangeDemo @session,@org,@command,@action,@request,@amount,@project,@reference,@trace`
		args = append(args, sql.Named("command", cmd.CommandID), sql.Named("action", cmd.Action),
			sql.Named("request", optionalID(cmd.RequestID)), sql.Named("amount", cmd.Amount),
			sql.Named("project", cmd.ProjectID), sql.Named("reference", optionalID(cmd.ReferenceID)), sql.Named("trace", optionalID(core.TraceID(ctx))))
	default:
		return nil, core.ErrInvalidInput
	}
	for retry := 0; ; retry++ {
		var result string
		err := s.db.QueryRowContext(ctx, query, args...).Scan(&result)
		var dbErr mssql.Error
		if retry >= 2 || !errors.As(err, &dbErr) || dbErr.Number != 1205 {
			return json.RawMessage(result), err
		}
		// A committed reservation is replayed as status, never dispatched twice.
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(time.Duration(retry+1) * 25 * time.Millisecond):
		}
	}
}
