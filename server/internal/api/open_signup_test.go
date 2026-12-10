package api

import (
	"net/http"
	"testing"
	"time"

	"github.com/salehtl/hasala/server/internal/auth"
)

const signupFullBody = `{"error":"signup_full","detail":"Hasala is not taking new accounts right now."}`

func TestAnInviteServerRefusesASignupWithNoCode(t *testing.T) {
	t.Parallel()
	h := newHarness(t)
	h.accounts()
	w := h.req("POST", "/api/v1/auth/signup/begin", "", SignupBeginRequest{Email: "maya@example.com", DisplayName: "Maya"})
	wantStatus(t, w, http.StatusForbidden)
	if w.Body.String() != `{"error":"not_invited"}` {
		t.Fatalf("no code in invite mode: %s", w.Body.String())
	}
	if m := decodeJSON[MetaResponse](t, h.req(http.MethodGet, "/api/v1/meta", "", nil)); m.Signup != "invite" {
		t.Fatalf("meta signup %q, want invite", m.Signup)
	}
}

func TestAnOpenServerSignsUpWithNoCodeUntilItIsFull(t *testing.T) {
	t.Parallel()
	h := newHarness(t)
	h.srv.Signup = auth.SignupPolicy{Open: true, MaxAccounts: 2}
	keys, fake, _ := h.accounts()
	if m := decodeJSON[MetaResponse](t, h.req(http.MethodGet, "/api/v1/meta", "", nil)); m.Signup != "open" {
		t.Fatalf("meta signup %q, want open", m.Signup)
	}
	a := h.passwordSignupWith(keys, fake, "maya@example.com", "")
	if a.token == "" {
		t.Fatal("no session")
	}
	late := h.verifiedSignup(fake, "late@example.com", "")
	h.userWithoutKeys("filler")
	fake.Reset()
	w := h.req("POST", "/api/v1/auth/signup/begin", "", SignupBeginRequest{Email: "eve@example.com", DisplayName: "Eve"})
	wantStatus(t, w, http.StatusForbidden)
	if w.Body.String() != signupFullBody {
		t.Fatalf("a full begin: %s", w.Body.String())
	}
	if len(fake.Sent()) != 0 {
		t.Fatal("a full begin mailed a code")
	}
	w, _ = h.passwordRegister(late, "late@example.com")
	wantStatus(t, w, http.StatusForbidden)
	if w.Body.String() != signupFullBody {
		t.Fatalf("a full creation: %s", w.Body.String())
	}
	code, err := auth.MintInvite(bg, h.pool, auth.MintOptions{Review: true, Now: time.Now()})
	if err != nil {
		t.Fatal(err)
	}
	h.passwordSignupWith(keys, fake, "review@example.com", code)
	var n int
	if err := h.pool.QueryRow(bg, `SELECT count(*) FROM users WHERE review_account`).Scan(&n); err != nil || n != 1 {
		t.Fatalf("review accounts %d, %v", n, err)
	}
}
