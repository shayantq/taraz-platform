package iam

import (
	"bytes"
	"errors"
	"strings"
	"testing"
	"time"
)

func TestOperatorPasswordCompatibility(t *testing.T) {
	// Legacy credentials can contain whitespace, Unicode, and more than 72 bytes.
	prefix := " " + strings.Repeat("آ", 40)
	password := prefix + " پایان "
	first := NewDemoSessions(" Demo@Taraz.Test ", password)
	second := NewDemoSessions("demo@taraz.test", password)
	if first.passwordSalt == second.passwordSalt || bytes.Equal(first.passwordHash, second.passwordHash) {
		t.Fatal("operator verifiers did not use independent salts")
	}

	now := time.Now()
	for _, input := range []struct{ email, password string }{
		{"demo@taraz.test", prefix + " دیگر "},
		{"demo@taraz.test", strings.TrimSpace(password)},
		{"another@taraz.test", password},
	} {
		token, _, err := first.Authenticate(input.email, input.password, now)
		if !errors.Is(err, ErrCredentials) || token != "" {
			t.Fatalf("incorrect credentials produced a token or unexpected status: %v", err)
		}
	}
	for _, state := range []*DemoSessions{first, second} {
		token, session, err := state.Authenticate(" DEMO@TARAZ.TEST ", password, now)
		if err != nil || token == "" || session.Operator.Email != "demo@taraz.test" {
			t.Fatalf("valid legacy credentials did not create an operator session: %v", err)
		}
	}
}

func TestOperatorPasswordRateLimit(t *testing.T) {
	const email = "demo@taraz.test"
	const password = "sample-operator-phrase"
	state := NewDemoSessions(email, password)
	now := time.Now()
	for attempt := 0; attempt < 20; attempt++ {
		_, _, err := state.Authenticate(email, "incorrect phrase", now)
		if !errors.Is(err, ErrCredentials) {
			t.Fatalf("attempt %d returned %v", attempt+1, err)
		}
	}
	if token, _, err := state.Authenticate(email, password, now); !errors.Is(err, ErrThrottled) || token != "" {
		t.Fatalf("rate limit did not reject a valid password during lockout: %v", err)
	}
	if token, _, err := state.Authenticate(email, password, now.Add(time.Minute)); err != nil || token == "" {
		t.Fatalf("valid login was not restored after lockout: %v", err)
	}
}

func TestAPIKeyHashCompatibility(t *testing.T) {
	// Known SHA-256 vector verifies the lowercase hexadecimal SQL lookup format.
	const expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	if got := HashKey("abc"); got != expected {
		t.Fatalf("API key digest changed: %s", got)
	}
}

func TestScopedKeyPermissions(t *testing.T) {
	for _, scopes := range [][]string{nil, {}, {ScopeInvoke, ScopeInvoke}, {"unknown"}} {
		if _, _, err := keyScopes(scopes); err == nil {
			t.Fatal("accepted invalid key scopes")
		}
	}
	invoke, models, err := keyScopes([]string{ScopeModelsRead})
	if err != nil || invoke || !models {
		t.Fatal("unexpected scope privileges")
	}
}

func TestGeneratedSessionToken(t *testing.T) {
	token, hash, err := sessionToken()
	if err != nil || len(token) != 43 || len(hash) != 32 {
		t.Fatal("invalid session token format")
	}
	if actual, ok := tokenDigest(token); !ok || !bytes.Equal(actual, hash) {
		t.Fatal("session verifier mismatch")
	}
	if _, ok := tokenDigest(token + "="); ok {
		t.Fatal("accepted noncanonical session token")
	}
}
