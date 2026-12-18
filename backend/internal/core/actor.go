package core

import "context"

// Actor is derived exclusively from an authenticated session. Scope is an explicit organization membership.
type Actor struct {
	UserID      int64
	TenantID    int64
	OrgID       int64
	Operator    bool
	Permissions []string
}

type actorKey struct{}

func WithActor(ctx context.Context, actor Actor) context.Context {
	return context.WithValue(ctx, actorKey{}, actor)
}

func ActorFrom(ctx context.Context) Actor {
	actor, _ := ctx.Value(actorKey{}).(Actor)
	return actor
}
