package iam

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"errors"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/argon2"
	"taraz/demo/internal/core"
)

const (
	SessionTTL = 4 * time.Hour

	operatorPasswordMemoryKiB = 19 * 1024
	operatorPasswordPasses    = 2
	operatorPasswordLanes     = 1
	operatorPasswordHashBytes = 32
)

type Operator struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Email string `json:"email"`
}

type Session struct {
	Operator         Operator   `json:"operator"`
	Expires          time.Time  `json:"expiresAt"`
	PlatformOperator bool       `json:"platformOperator"`
	Scope            *Scope     `json:"scope"`
	Actor            core.Actor `json:"-"`
}

type Scope struct {
	TenantID    string   `json:"tenantId"`
	OrgID       string   `json:"orgId"`
	Role        string   `json:"role"`
	Permissions []string `json:"permissions"`
}

var (
	ErrCredentials = errors.New("AUTH_INVALID")
	ErrThrottled   = errors.New("AUTH_THROTTLED")
)

// DemoSessions keeps the single-operator v1 session behavior.
type DemoSessions struct {
	loginMu      sync.Mutex
	mu           sync.Mutex
	active       map[[32]byte]time.Time
	email        [32]byte
	passwordSalt [16]byte
	passwordHash []byte
	operator     Operator
	windowStart  time.Time
	attempts     int
}

func NewDemoSessions(email, password string) *DemoSessions {
	email = strings.ToLower(strings.TrimSpace(email))
	var salt [16]byte
	rand.Read(salt[:])
	return &DemoSessions{
		active:       make(map[[32]byte]time.Time),
		email:        sha256.Sum256([]byte(email)),
		passwordSalt: salt,
		passwordHash: deriveOperatorPassword(password, salt[:]),
		operator:     Operator{ID: "operator-demo", Name: "مدیر دمو", Email: email},
	}
}

func deriveOperatorPassword(password string, salt []byte) []byte {
	return argon2.IDKey([]byte(password), salt, operatorPasswordPasses, operatorPasswordMemoryKiB,
		operatorPasswordLanes, operatorPasswordHashBytes)
}

func (s *DemoSessions) Authenticate(email, password string, now time.Time) (string, Session, error) {
	s.loginMu.Lock()
	defer s.loginMu.Unlock()
	if now.Sub(s.windowStart) >= time.Minute {
		s.windowStart, s.attempts = now, 0
	}
	if s.attempts >= 20 {
		return "", Session{}, ErrThrottled
	}
	gotEmail := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(email))))
	gotPassword := deriveOperatorPassword(password, s.passwordSalt[:])
	if subtle.ConstantTimeCompare(gotEmail[:], s.email[:])&subtle.ConstantTimeCompare(gotPassword, s.passwordHash) != 1 {
		s.attempts++
		return "", Session{}, ErrCredentials
	}
	var random [32]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", Session{}, err
	}
	token := base64.RawURLEncoding.EncodeToString(random[:])
	expiry := now.Add(SessionTTL)
	s.mu.Lock()
	defer s.mu.Unlock()
	for key, expiry := range s.active {
		if !expiry.After(now) {
			delete(s.active, key)
		}
	}
	s.active[sha256.Sum256([]byte(token))] = expiry
	return token, Session{Operator: s.operator, Expires: expiry, PlatformOperator: true, Actor: core.Actor{UserID: 1, Operator: true}}, nil
}

func (s *DemoSessions) Lookup(token string, now time.Time) (Session, bool) {
	digest := sha256.Sum256([]byte(token))
	s.mu.Lock()
	defer s.mu.Unlock()
	expiry, ok := s.active[digest]
	if !ok || !expiry.After(now) {
		delete(s.active, digest)
		return Session{}, false
	}
	return Session{Operator: s.operator, Expires: expiry, PlatformOperator: true, Actor: core.Actor{UserID: 1, Operator: true}}, true
}

func (s *DemoSessions) Revoke(token string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.active, sha256.Sum256([]byte(token)))
}

// The in-memory implementation remains a test adapter for the v1 contract.
func (s *DemoSessions) AuthenticateRequest(_ context.Context, email, password, source, previous string) (string, Session, error) {
	token, session, err := s.Authenticate(email, password, time.Now().UTC())
	if err == nil {
		s.Revoke(previous)
	}
	return token, session, err
}

func (s *DemoSessions) LookupRequest(_ context.Context, token string) (Session, error) {
	session, ok := s.Lookup(token, time.Now())
	if !ok {
		return Session{}, ErrNoSession
	}
	return session, nil
}

func (s *DemoSessions) RevokeRequest(_ context.Context, token string) error {
	s.Revoke(token)
	return nil
}
