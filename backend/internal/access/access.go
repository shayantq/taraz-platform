package access

import (
	"context"
	"database/sql"
	"errors"
	"slices"
	"time"

	"taraz/demo/internal/core"
)

const (
	WorkspaceRead = "workspace.read"
	MembersManage = "members.manage"
	KeysManage    = "keys.manage"
	KeysRevoke    = "keys.revoke"
	GatewayTest   = "gateway.test"
	FinanceRead   = "finance.read"
	AuditRead     = "audit.read"
)

var ErrDenied = errors.New("permission denied")

func Permitted(actor core.Actor, permission string) bool {
	return actor.UserID > 0 && (actor.Operator || (actor.TenantID > 0 && actor.OrgID > 0 && slices.Contains(actor.Permissions, permission)))
}

// OrgPredicate binds resource ownership and current permission in SQL. column is a server-owned SQL identifier.
func OrgPredicate(actor core.Actor, column, permission string) (string, []any, error) {
	if !Permitted(actor, permission) {
		return "", nil, ErrDenied
	}
	if actor.Operator {
		return "1=1", nil, nil
	}
	return column + `=@actorOrg AND EXISTS (SELECT 1 FROM [access].PermissionsFor(@actorUser,@actorTenant,@actorOrg) WHERE Permission=@actorPermission)`,
		[]any{sql.Named("actorOrg", actor.OrgID), sql.Named("actorUser", actor.UserID), sql.Named("actorTenant", actor.TenantID), sql.Named("actorPermission", permission)}, nil
}

type GatewayGrant struct {
	Enabled       *bool      `json:"enabled"`
	KeysEnabled   *bool      `json:"keysEnabled"`
	InvokeEnabled *bool      `json:"invokeEnabled"`
	ValidUntil    *time.Time `json:"validUntil"`
}

type Store struct{ db *sql.DB }

func New(db *sql.DB) *Store { return &Store{db: db} }

func (s *Store) SetGatewayGrant(ctx context.Context, tenant int64, input GatewayGrant) error {
	if input.Enabled == nil || input.KeysEnabled == nil || input.InvokeEnabled == nil {
		return core.ErrInvalidInput
	}
	_, err := s.db.ExecContext(ctx, `EXEC [access].SetGatewayGrant @ActorID=@actor,@TenantID=@tenant,@Enabled=@enabled,
		@ValidUntil=@until,@KeysEnabled=@keys,@InvokeEnabled=@invoke`, sql.Named("actor", core.ActorFrom(ctx).UserID),
		sql.Named("tenant", tenant), sql.Named("enabled", *input.Enabled), sql.Named("until", input.ValidUntil),
		sql.Named("keys", *input.KeysEnabled), sql.Named("invoke", *input.InvokeEnabled))
	return err
}
