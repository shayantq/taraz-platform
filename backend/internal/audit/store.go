package audit

import (
	"context"
	"database/sql"
	"encoding/json"

	"taraz/demo/internal/core"
)

type Store struct{ db *sql.DB }

func New(db *sql.DB) *Store { return &Store{db: db} }

func nullableID(id int64) any {
	if id == 0 {
		return nil
	}
	return id
}

func (s *Store) Record(ctx context.Context, actor core.Actor, event string, allowed bool) error {
	var trace any
	if value := core.TraceID(ctx); value != "" {
		trace = value
	}
	_, err := s.db.ExecContext(ctx, `EXEC audit.WriteSecurityEvent @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@EventType=@event,@Allowed=@allowed,@Trace=@trace`,
		sql.Named("actor", nullableID(actor.UserID)), sql.Named("tenant", nullableID(actor.TenantID)), sql.Named("org", nullableID(actor.OrgID)),
		sql.Named("event", event), sql.Named("allowed", allowed), sql.Named("trace", trace))
	return err
}

func (s *Store) OrganizationEvents(ctx context.Context) (json.RawMessage, error) {
	actor := core.ActorFrom(ctx)
	var result string
	err := s.db.QueryRowContext(ctx, `EXEC audit.ListOrganizationEvents @ActorID=@actor,@TenantID=@tenant,@OrgID=@org`,
		sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID)).Scan(&result)
	return json.RawMessage(result), err
}
