package iam

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"strconv"
	"strings"
	"time"

	"taraz/demo/internal/core"
)

type Keys struct{ db *sql.DB }

func NewKeys(db *sql.DB) *Keys { return &Keys{db: db} }

type KeyDraft struct {
	Name      string
	RPM       int32
	ExpiresAt *time.Time
	Scopes    []string
}

func HashKey(secret string) string {
	// API keys are generated with 256 random bits. SQL Server uses this digest for indexed lookup.
	hash := sha256.Sum256([]byte(secret))
	return hex.EncodeToString(hash[:])
}

func createKey() (string, string, error) {
	var random [32]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", "", err
	}
	secret := "tz_key_" + base64.RawURLEncoding.EncodeToString(random[:])
	return secret, secret[:17], nil
}

func (k *Keys) Issue(ctx context.Context, project int64, input KeyDraft, now time.Time) (int64, string, error) {
	name := strings.TrimSpace(input.Name)
	if name == "" || !core.Within(name, 160) || input.RPM < 1 || (input.ExpiresAt != nil && !input.ExpiresAt.After(now)) {
		return 0, "", core.ErrInvalidInput
	}
	var expiry any
	if input.ExpiresAt != nil {
		expiry = input.ExpiresAt.UTC()
	}
	secret, prefix, err := createKey()
	if err != nil {
		return 0, "", err
	}
	var id int64
	actor := core.ActorFrom(ctx)
	if !actor.Operator {
		invoke, models, err := keyScopes(input.Scopes)
		if err != nil {
			return 0, "", err
		}
		err = k.db.QueryRowContext(ctx, `EXEC iam.MutateGatewayKey @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,
			@Action='issue',@ID=@project,@Prefix=@prefix,@Hash=@hash,@RPM=@rpm,@ExpiresAt=@expiry,@Name=@name,@InvokeAllowed=@invoke,@ModelsReadAllowed=@models`,
			sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("project", project),
			sql.Named("prefix", prefix), sql.Named("hash", HashKey(secret)), sql.Named("rpm", input.RPM), sql.Named("expiry", expiry),
			sql.Named("name", name), sql.Named("invoke", invoke), sql.Named("models", models)).Scan(&id)
		if err != nil {
			return 0, "", err
		}
		return id, secret, nil
	}
	if len(input.Scopes) > 0 {
		return 0, "", core.ErrInvalidInput
	}
	err = k.db.QueryRowContext(ctx,
		`EXEC iam.IssueKey @ProjectID=@project, @KeyPrefix=@prefix, @KeyHash=@hash,
			@RateLimitPerMin=@rpm, @ExpiresAt=@expiry, @DisplayName=@name`,
		sql.Named("project", project), sql.Named("prefix", prefix), sql.Named("hash", HashKey(secret)),
		sql.Named("rpm", input.RPM), sql.Named("expiry", expiry), sql.Named("name", name),
	).Scan(&id, new(any), new(any), new(any), new(any), new(any))
	if err != nil {
		return 0, "", err
	}
	return id, secret, nil
}

func (k *Keys) Rotate(ctx context.Context, id int64) (int64, string, error) {
	actor := core.ActorFrom(ctx)
	if !actor.Operator {
		secret, prefix, err := createKey()
		if err != nil {
			return 0, "", err
		}
		var replacement int64
		err = k.db.QueryRowContext(ctx, `EXEC iam.MutateGatewayKey @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@Action='rotate',@ID=@id,@Prefix=@prefix,@Hash=@hash`,
			sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("id", id),
			sql.Named("prefix", prefix), sql.Named("hash", HashKey(secret))).Scan(&replacement)
		if err != nil {
			return 0, "", err
		}
		return replacement, secret, nil
	}
	var rpm int
	var expiresAt sql.NullTime
	err := k.db.QueryRowContext(ctx, `SELECT RateLimitPerMin, ExpiresAt FROM iam.KeyMetadata WHERE KeyID=@id`,
		sql.Named("id", id)).Scan(&rpm, &expiresAt)
	if err != nil {
		return 0, "", err
	}
	var expiry any
	if expiresAt.Valid {
		expiry = expiresAt.Time.UTC()
	}
	secret, prefix, err := createKey()
	if err != nil {
		return 0, "", err
	}
	var replacement int64
	err = k.db.QueryRowContext(ctx,
		`EXEC iam.RotateKey @OldKeyID=@id, @NewKeyPrefix=@prefix, @NewKeyHash=@hash,
			@NewRateLimitPerMin=@rpm, @NewExpiresAt=@expiry`, sql.Named("id", id),
		sql.Named("prefix", prefix), sql.Named("hash", HashKey(secret)), sql.Named("rpm", rpm), sql.Named("expiry", expiry),
	).Scan(new(any), &replacement, new(any), new(any), new(any), new(any), new(any))
	if err != nil {
		return 0, "", err
	}
	return replacement, secret, nil
}

func (k *Keys) Revoke(ctx context.Context, id int64) error {
	actor := core.ActorFrom(ctx)
	if !actor.Operator {
		_, err := k.db.ExecContext(ctx, `EXEC iam.MutateGatewayKey @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@Action='revoke',@ID=@id`,
			sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("id", id))
		return err
	}
	_, err := k.db.ExecContext(ctx, "EXEC iam.RevokeKey @KeyID=@id", sql.Named("id", id))
	return err
}

const (
	ScopeInvoke     = "gateway:invoke"
	ScopeModelsRead = "models:read"
)

func keyScopes(scopes []string) (invoke, models bool, err error) {
	for _, scope := range scopes {
		switch scope {
		case ScopeInvoke:
			if invoke {
				return false, false, core.ErrInvalidInput
			}
			invoke = true
		case ScopeModelsRead:
			if models {
				return false, false, core.ErrInvalidInput
			}
			models = true
		default:
			return false, false, core.ErrInvalidInput
		}
	}
	if !invoke && !models {
		return false, false, core.ErrInvalidInput
	}
	return invoke, models, nil
}

type GatewayAdmission struct {
	KeyID     string `json:"keyId"`
	ProjectID string `json:"projectId"`
	RateLimit int    `json:"rateLimitPerMin"`
}

func (k *Keys) CheckGateway(ctx context.Context, secret, scope string) (GatewayAdmission, error) {
	if scope != ScopeInvoke && scope != ScopeModelsRead {
		return GatewayAdmission{}, core.ErrInvalidInput
	}
	actor := core.ActorFrom(ctx)
	var result GatewayAdmission
	var id, project int64
	err := k.db.QueryRowContext(ctx, `EXEC iam.CheckGatewayKey @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@Hash=@hash,@Scope=@scope`,
		sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("hash", HashKey(secret)), sql.Named("scope", scope)).
		Scan(&id, &project, &result.RateLimit)
	if err != nil {
		return GatewayAdmission{}, err
	}
	result.KeyID = strconv.FormatInt(id, 10)
	result.ProjectID = strconv.FormatInt(project, 10)
	return result, nil
}
