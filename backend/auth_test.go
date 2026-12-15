package main

import (
	"bytes"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestOperatorPasswordCompatibility(t *testing.T) {
	// Legacy credentials can contain whitespace, Unicode, and more than 72 bytes.
	prefix := " " + strings.Repeat("آ", 40)
	password := prefix + " پایان "
	first := newSessions(" Demo@Taraz.Test ", password, true)
	second := newSessions("demo@taraz.test", password, true)
	if first.passwordSalt == second.passwordSalt || bytes.Equal(first.passwordHash, second.passwordHash) {
		t.Fatal("operator verifiers did not use independent salts")
	}

	now := time.Now()
	for _, input := range []struct{ email, password string }{
		{"demo@taraz.test", prefix + " دیگر "},
		{"demo@taraz.test", strings.TrimSpace(password)},
		{"another@taraz.test", password},
	} {
		token, _, err := first.signIn(input.email, input.password, now)
		if p, ok := err.(problem); !ok || p.Status != http.StatusUnauthorized || token != "" {
			t.Fatalf("incorrect credentials produced a token or unexpected status: %v", err)
		}
	}
	for _, state := range []*sessions{first, second} {
		token, session, err := state.signIn(" DEMO@TARAZ.TEST ", password, now)
		if err != nil || token == "" || session.Operator.Email != "demo@taraz.test" {
			t.Fatalf("valid legacy credentials did not create an operator session: %v", err)
		}
	}
}

func TestOperatorPasswordRateLimit(t *testing.T) {
	const email = "demo@taraz.test"
	const password = "sample-operator-phrase"
	state := newSessions(email, password, false)
	now := time.Now()
	for attempt := 0; attempt < 20; attempt++ {
		_, _, err := state.signIn(email, "incorrect phrase", now)
		if p, ok := err.(problem); !ok || p.Status != http.StatusUnauthorized {
			t.Fatalf("attempt %d returned %v", attempt+1, err)
		}
	}
	if token, _, err := state.signIn(email, password, now); err == nil || err.Error() != "AUTH_THROTTLED" || token != "" {
		t.Fatalf("rate limit did not reject a valid password during lockout: %v", err)
	}
	if token, _, err := state.signIn(email, password, now.Add(time.Minute)); err != nil || token == "" {
		t.Fatalf("valid login was not restored after lockout: %v", err)
	}
}

func TestAPIKeyHashCompatibility(t *testing.T) {
	// Known SHA-256 vector verifies the lowercase hexadecimal SQL lookup format.
	const expected = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
	if got := keyHash("abc"); got != expected {
		t.Fatalf("API key digest changed: %s", got)
	}
}
