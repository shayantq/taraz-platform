package iam

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log/slog"
	"net/mail"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"taraz/demo/internal/core"
)

var ErrNoSession = errors.New("session is absent or expired")

// Identity stores credentials and sessions in SQL Server. The semaphore bounds concurrent Argon2id work per API process.
type Identity struct {
	db        *sql.DB
	gate      chan struct{}
	dummySalt [16]byte
}

func NewIdentity(db *sql.DB) *Identity {
	i := &Identity{db: db, gate: make(chan struct{}, 2)}
	rand.Read(i.dummySalt[:])
	return i
}

func tokenDigest(token string) ([]byte, bool) {
	raw, err := base64.RawURLEncoding.DecodeString(token)
	if err != nil || len(raw) != 32 || base64.RawURLEncoding.EncodeToString(raw) != token {
		return nil, false
	}
	digest := sha256.Sum256([]byte(token))
	return digest[:], true
}

func sessionToken() (string, []byte, error) {
	var random [32]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", nil, err
	}
	token := base64.RawURLEncoding.EncodeToString(random[:])
	digest, _ := tokenDigest(token)
	return token, digest, nil
}

func passwordVerifier(password string) ([]byte, []byte, error) {
	var salt [16]byte
	if _, err := rand.Read(salt[:]); err != nil {
		return nil, nil, err
	}
	return salt[:], deriveOperatorPassword(password, salt[:]), nil
}

func (i *Identity) ConfigureOperator(ctx context.Context, email, password string, enabled bool) error {
	email = strings.ToLower(strings.TrimSpace(email))
	salt, hash, err := passwordVerifier(password)
	if err != nil {
		return err
	}
	var id int64
	var oldEmail string
	var oldSalt, oldHash []byte
	var version int
	var active bool
	configure := func(expected any) error {
		return i.db.QueryRowContext(ctx, `EXEC iam.ConfigureOperator @Email=@email,@Salt=@salt,@Hash=@hash,@Enabled=@enabled,@ExpectedVersion=@version`,
			sql.Named("email", email), sql.Named("salt", salt), sql.Named("hash", hash), sql.Named("enabled", enabled), sql.Named("version", expected)).
			Scan(&id, &oldEmail, &oldSalt, &oldHash, &version, &active)
	}
	if err = configure(nil); err != nil {
		if !enabled && errors.Is(err, sql.ErrNoRows) {
			return nil
		}
		return err
	}
	if !enabled {
		return nil
	}
	if active && oldEmail == email && subtle.ConstantTimeCompare(deriveOperatorPassword(password, oldSalt), oldHash) == 1 {
		return nil
	}
	return configure(version)
}

func (i *Identity) authEvent(ctx context.Context, id any, event string) error {
	_, err := i.db.ExecContext(ctx, `EXEC audit.WriteSecurityEvent @ActorID=@id,@EventType=@event,@Allowed=0`,
		sql.Named("id", id), sql.Named("event", event))
	return err
}

func (i *Identity) AuthenticateRequest(ctx context.Context, email, password, source, previous string) (string, Session, error) {
	email = strings.ToLower(strings.TrimSpace(email))
	accountHash, sourceHash := sha256.Sum256([]byte(email)), sha256.Sum256([]byte(source))
	var allowed bool
	err := i.db.QueryRowContext(ctx, `EXEC iam.TakeLoginAttempt @Account=@account,@Source=@source`, sql.Named("account", accountHash[:]), sql.Named("source", sourceHash[:])).Scan(&allowed)
	if err != nil {
		return "", Session{}, err
	}
	if !allowed {
		if err = i.authEvent(ctx, nil, "login.throttled"); err != nil {
			return "", Session{}, err
		}
		return "", Session{}, ErrThrottled
	}
	select {
	case i.gate <- struct{}{}:
	default:
		return "", Session{}, ErrThrottled
	}
	var id int64
	var version int
	var salt, hash []byte
	err = i.db.QueryRowContext(ctx, `EXEC iam.FindCredentials @Email=@email`, sql.Named("email", email)).Scan(&id, &salt, &hash, &version)
	if errors.Is(err, sql.ErrNoRows) {
		salt = i.dummySalt[:]
		hash = make([]byte, operatorPasswordHashBytes)
	} else if err != nil {
		<-i.gate
		return "", Session{}, err
	}
	valid := subtle.ConstantTimeCompare(deriveOperatorPassword(password, salt), hash) == 1 && id > 0
	<-i.gate
	if !valid {
		var actor any
		if id > 0 {
			actor = id
		}
		if err = i.authEvent(ctx, actor, "login.failed"); err != nil {
			return "", Session{}, err
		}
		return "", Session{}, ErrCredentials
	}
	token, digest, err := sessionToken()
	if err != nil {
		return "", Session{}, err
	}
	previousHash, _ := tokenDigest(previous)
	_, err = i.db.ExecContext(ctx, `EXEC iam.StartSession @UserID=@id,@CredentialVersion=@version,@TokenHash=@hash,@PreviousHash=@previous`,
		sql.Named("id", id), sql.Named("version", version), sql.Named("hash", digest), sql.Named("previous", previousHash))
	if err != nil {
		return "", Session{}, err
	}
	session, err := i.LookupRequest(ctx, token)
	if err != nil {
		return "", Session{}, err
	}
	return token, session, nil
}

func (i *Identity) CleanExpired(ctx context.Context) {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			cleanup, cancel := context.WithTimeout(ctx, 5*time.Second)
			_, err := i.db.ExecContext(cleanup, "EXEC iam.CleanExpiredAuthentication")
			cancel()
			if err != nil && ctx.Err() == nil {
				slog.Warn("authentication cleanup failed")
			}
		}
	}
}

func (i *Identity) LookupRequest(ctx context.Context, token string) (Session, error) {
	digest, valid := tokenDigest(token)
	if !valid {
		return Session{}, ErrNoSession
	}
	var session Session
	var tenant, org sql.NullInt64
	var role sql.NullString
	var permissions string
	err := i.db.QueryRowContext(ctx, `EXEC iam.LookupSession @TokenHash=@hash`, sql.Named("hash", digest)).Scan(
		&session.Actor.UserID, &session.Operator.Email, &session.Operator.Name, &session.PlatformOperator, &session.Expires, &tenant, &org, &role, &permissions)
	if errors.Is(err, sql.ErrNoRows) {
		return Session{}, ErrNoSession
	}
	if err != nil {
		return Session{}, err
	}
	session.Actor.Operator = session.PlatformOperator
	session.Operator.ID = strconv.FormatInt(session.Actor.UserID, 10)
	if session.PlatformOperator {
		session.Operator.ID = "operator-demo"
	}
	if tenant.Valid && org.Valid && role.Valid {
		session.Actor.TenantID, session.Actor.OrgID = tenant.Int64, org.Int64
		session.Actor.Permissions = []string{}
		if permissions != "" {
			session.Actor.Permissions = strings.Split(permissions, ",")
		}
		session.Scope = &Scope{TenantID: strconv.FormatInt(tenant.Int64, 10), OrgID: strconv.FormatInt(org.Int64, 10), Role: role.String, Permissions: session.Actor.Permissions}
	}
	session.Expires = session.Expires.UTC()
	return session, nil
}

func (i *Identity) RevokeRequest(ctx context.Context, token string) error {
	digest, valid := tokenDigest(token)
	if !valid {
		return nil
	}
	_, err := i.db.ExecContext(ctx, `EXEC iam.EndSession @TokenHash=@hash`, sql.Named("hash", digest))
	return err
}

func (i *Identity) SwitchScope(ctx context.Context, previous string, org int64) (string, Session, error) {
	oldHash, valid := tokenDigest(previous)
	if !valid {
		return "", Session{}, ErrNoSession
	}
	token, digest, err := sessionToken()
	if err != nil {
		return "", Session{}, err
	}
	_, err = i.db.ExecContext(ctx, `EXEC iam.SwitchSessionScope @TokenHash=@old,@NewHash=@new,@OrgID=@org`,
		sql.Named("old", oldHash), sql.Named("new", digest), sql.Named("org", org))
	if err != nil {
		return "", Session{}, err
	}
	session, err := i.LookupRequest(ctx, token)
	return token, session, err
}

func (i *Identity) ListScopes(ctx context.Context) (json.RawMessage, error) {
	var result string
	err := i.db.QueryRowContext(ctx, `EXEC iam.ListScopes @UserID=@id`, sql.Named("id", core.ActorFrom(ctx).UserID)).Scan(&result)
	return json.RawMessage(result), err
}

type UserDraft struct{ Email, Name, Password string }

func validEmail(email string) bool {
	parsed, err := mail.ParseAddress(email)
	return err == nil && parsed.Address == email && len(email) <= 254 && core.Within(email, 254)
}

func (i *Identity) CreateUser(ctx context.Context, input UserDraft) (int64, error) {
	email, name := strings.ToLower(strings.TrimSpace(input.Email)), strings.TrimSpace(input.Name)
	if !validEmail(email) || name == "" || !core.Within(name, 160) || utf8.RuneCountInString(input.Password) < 15 || len(input.Password) > 1000 {
		return 0, core.ErrInvalidInput
	}
	select {
	case i.gate <- struct{}{}:
	default:
		return 0, ErrThrottled
	}
	salt, hash, err := passwordVerifier(input.Password)
	<-i.gate
	if err != nil {
		return 0, err
	}
	var id int64
	err = i.db.QueryRowContext(ctx, `EXEC iam.CreateUser @ActorID=@actor,@Email=@email,@Name=@name,@Salt=@salt,@Hash=@hash`,
		sql.Named("actor", core.ActorFrom(ctx).UserID), sql.Named("email", email), sql.Named("name", name), sql.Named("salt", salt), sql.Named("hash", hash)).Scan(&id)
	return id, err
}

type MembershipDraft struct {
	Email, Role string
	Active      *bool
}

func (i *Identity) SetMembership(ctx context.Context, org int64, input MembershipDraft) error {
	email := strings.ToLower(strings.TrimSpace(input.Email))
	if !validEmail(email) || input.Active == nil {
		return core.ErrInvalidInput
	}
	switch input.Role {
	case "admin", "developer", "finance", "viewer":
	default:
		return core.ErrInvalidInput
	}
	actor := core.ActorFrom(ctx)
	var actorOrg any
	if actor.OrgID > 0 {
		actorOrg = actor.OrgID
	}
	_, err := i.db.ExecContext(ctx, `EXEC iam.SetOrganizationMember @ActorID=@actor,@ActorOrgID=@actorOrg,@OrgID=@org,@Email=@email,@Role=@role,@Active=@active`,
		sql.Named("actor", actor.UserID), sql.Named("actorOrg", actorOrg), sql.Named("org", org), sql.Named("email", email), sql.Named("role", input.Role), sql.Named("active", *input.Active))
	return err
}

type TeamMembershipDraft struct {
	UserID string
	Active *bool
}

func (i *Identity) SetTeamMember(ctx context.Context, team int64, input TeamMembershipDraft) error {
	user, err := core.Identifier(input.UserID, 32)
	if err != nil || input.Active == nil {
		return core.ErrInvalidInput
	}
	actor := core.ActorFrom(ctx)
	_, err = i.db.ExecContext(ctx, `EXEC iam.SetTeamMember @ActorID=@actor,@TenantID=@tenant,@OrgID=@org,@TeamID=@team,@UserID=@user,@Active=@active`,
		sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID), sql.Named("team", team), sql.Named("user", user), sql.Named("active", *input.Active))
	return err
}

func (i *Identity) OrganizationAccess(ctx context.Context) (map[string]json.RawMessage, error) {
	actor := core.ActorFrom(ctx)
	var members, teams string
	err := i.db.QueryRowContext(ctx, `EXEC iam.ListOrganizationAccess @ActorID=@actor,@TenantID=@tenant,@OrgID=@org`,
		sql.Named("actor", actor.UserID), sql.Named("tenant", actor.TenantID), sql.Named("org", actor.OrgID)).Scan(&members, &teams)
	return map[string]json.RawMessage{"members": json.RawMessage(members), "teams": json.RawMessage(teams)}, err
}
