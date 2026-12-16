package iam

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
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
	err = k.db.QueryRowContext(ctx,
		`EXEC dbo.sp_IssueAPIKey @ProjectID=@project, @KeyPrefix=@prefix, @KeyHash=@hash,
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
	var rpm int
	var expiresAt sql.NullTime
	err := k.db.QueryRowContext(ctx, `SELECT RateLimitPerMin, ExpiresAt FROM dbo.APIKeys WHERE KeyID=@id`,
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
		`EXEC dbo.sp_RotateAPIKey @OldKeyID=@id, @NewKeyPrefix=@prefix, @NewKeyHash=@hash,
			@NewRateLimitPerMin=@rpm, @NewExpiresAt=@expiry`, sql.Named("id", id),
		sql.Named("prefix", prefix), sql.Named("hash", HashKey(secret)), sql.Named("rpm", rpm), sql.Named("expiry", expiry),
	).Scan(new(any), &replacement, new(any), new(any), new(any), new(any), new(any))
	if err != nil {
		return 0, "", err
	}
	return replacement, secret, nil
}

func (k *Keys) Revoke(ctx context.Context, id int64) error {
	_, err := k.db.ExecContext(ctx, "EXEC dbo.sp_RevokeAPIKey @KeyID=@id", sql.Named("id", id))
	return err
}
