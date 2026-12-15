package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"net/http"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/argon2"
)

const (
	sessionCookie = "taraz_session"
	sessionTTL    = 4 * time.Hour

	operatorPasswordMemoryKiB = 19 * 1024
	operatorPasswordPasses    = 2
	operatorPasswordLanes     = 1
	operatorPasswordHashBytes = 32
)

type operator struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Email string `json:"email"`
}

type operatorSession struct {
	Operator operator  `json:"operator"`
	Expires  time.Time `json:"expiresAt"`
}

type sessions struct {
	mu           sync.Mutex
	active       map[[32]byte]time.Time
	email        [32]byte
	passwordSalt [16]byte
	passwordHash []byte
	operator     operator
	secure       bool
	windowStart  time.Time
	attempts     int
}

func newSessions(email, password string, secure bool) *sessions {
	email = strings.ToLower(strings.TrimSpace(email))
	var salt [16]byte
	rand.Read(salt[:])
	return &sessions{
		active: make(map[[32]byte]time.Time), secure: secure,
		email:        sha256.Sum256([]byte(email)),
		passwordSalt: salt,
		passwordHash: deriveOperatorPassword(password, salt[:]),
		operator:     operator{ID: "operator-demo", Name: "مدیر دمو", Email: email},
	}
}

func deriveOperatorPassword(password string, salt []byte) []byte {
	return argon2.IDKey([]byte(password), salt, operatorPasswordPasses, operatorPasswordMemoryKiB,
		operatorPasswordLanes, operatorPasswordHashBytes)
}

func (s *sessions) signIn(email, password string, now time.Time) (string, operatorSession, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if now.Sub(s.windowStart) >= time.Minute {
		s.windowStart, s.attempts = now, 0
	}
	if s.attempts >= 20 {
		return "", operatorSession{}, failure(429, "AUTH_THROTTLED", "تعداد تلاش‌های ورود زیاد است. یک دقیقه بعد دوباره امتحان کنید.")
	}
	gotEmail := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(email))))
	gotPassword := deriveOperatorPassword(password, s.passwordSalt[:])
	if subtle.ConstantTimeCompare(gotEmail[:], s.email[:])&subtle.ConstantTimeCompare(gotPassword, s.passwordHash) != 1 {
		s.attempts++
		return "", operatorSession{}, failure(401, "AUTH_INVALID", "ایمیل یا رمز عبور دمو درست نیست.")
	}
	for key, expiry := range s.active {
		if !expiry.After(now) {
			delete(s.active, key)
		}
	}
	var random [32]byte
	if _, err := rand.Read(random[:]); err != nil {
		return "", operatorSession{}, err
	}
	token := base64.RawURLEncoding.EncodeToString(random[:])
	expiry := now.Add(sessionTTL)
	s.active[sha256.Sum256([]byte(token))] = expiry
	return token, operatorSession{Operator: s.operator, Expires: expiry}, nil
}

func (s *sessions) current(r *http.Request) (operatorSession, bool) {
	cookie, err := r.Cookie(sessionCookie)
	if err != nil {
		return operatorSession{}, false
	}
	digest := sha256.Sum256([]byte(cookie.Value))
	s.mu.Lock()
	defer s.mu.Unlock()
	expiry, ok := s.active[digest]
	if !ok || !expiry.After(time.Now()) {
		delete(s.active, digest)
		return operatorSession{}, false
	}
	return operatorSession{Operator: s.operator, Expires: expiry}, true
}

func (s *sessions) clear(r *http.Request) {
	if cookie, err := r.Cookie(sessionCookie); err == nil {
		s.mu.Lock()
		delete(s.active, sha256.Sum256([]byte(cookie.Value)))
		s.mu.Unlock()
	}
}

func (s *sessions) setCookie(w http.ResponseWriter, token string, age int) {
	http.SetCookie(w, &http.Cookie{
		Name: sessionCookie, Value: token, Path: "/api/", MaxAge: age,
		HttpOnly: true, Secure: s.secure, SameSite: http.SameSiteStrictMode,
	})
}
