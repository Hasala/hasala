package auth

import (
	"errors"
	"testing"

	"github.com/salehtl/hasala/server/internal/authtest"
)

func (f *acctFixture) setSignup(p SignupPolicy) {
	f.acct.Signup = p
	f.passkeys.Signup = p
}

func (f *acctFixture) openMember(addr string, s SignupBegun) *member {
	m := &member{f: f, addr: addr, pw: "correct horse battery staple"}
	m.s = f.stretch(addr, m.pw)
	m.acct, m.device = authtest.NewAccount(f.t, s.UserID), authtest.NewDevice(f.t)
	return m
}

func (f *acctFixture) openSignup(addr string) SignupBegun {
	f.t.Helper()
	s, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{Email: addr, DisplayName: "Maya"})
	if err != nil {
		f.t.Fatalf("open signup begin: %v", err)
	}
	if err := f.acct.SignupVerify(bgctx, s.SignupID, f.lastCode(addr)); err != nil {
		f.t.Fatalf("open signup verify: %v", err)
	}
	return s
}

func TestInviteModeStillNeedsACode(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	for _, code := range []string{"", "  - _ "} {
		if _, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: code, Email: f.newAddr(), DisplayName: "Maya"}); !errors.Is(err, ErrNotInvited) {
			t.Fatalf("invite mode, code %q: %v, want ErrNotInvited", code, err)
		}
	}
	if len(f.fake.Sent()) != 0 || f.count(`SELECT count(*) FROM signup_ceremonies`) != 0 {
		t.Fatal("a refused signup left mail or a ceremony")
	}
}

func TestAnOpenSignupWithoutACodeProvesTheAddressAndCreatesTheAccount(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 10})
	addr := f.newAddr()
	s, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: " - ", Email: addr, DisplayName: "Maya"})
	if err != nil {
		t.Fatal(err)
	}
	if s.EmailProven {
		t.Fatal("a signup with no invite proved its address")
	}
	if f.count(`SELECT count(*) FROM signup_ceremonies WHERE id = $1 AND invite_code_hash IS NULL`, s.SignupID) != 1 {
		t.Fatal("the ceremony carries an invite hash")
	}
	m := f.openMember(addr, s)
	if _, err := f.acct.PasswordSignup(bgctx, s.SignupID, m.s, f.passwordBootstrap(m, s)); !errors.Is(err, ErrCodeRejected) {
		t.Fatalf("a password signup before the code: %v", err)
	}
	if err := f.acct.SignupVerify(bgctx, s.SignupID, f.lastCode(addr)); err != nil {
		t.Fatal(err)
	}
	out, err := f.acct.PasswordSignup(bgctx, s.SignupID, m.s, f.passwordBootstrap(m, s))
	if err != nil {
		t.Fatal(err)
	}
	if out.UserID != s.UserID {
		t.Fatalf("account %v, want %v", out.UserID, s.UserID)
	}
	if f.count(`SELECT count(*) FROM users WHERE id = $1 AND NOT review_account AND email_norm = $2`, out.UserID, addr) != 1 {
		t.Fatal("the account is missing or is a review account")
	}
	if f.count(`SELECT count(*) FROM invite_codes`) != 0 {
		t.Fatal("an open signup touched an invite")
	}

	paddr := f.newAddr()
	ps := f.openSignup(paddr)
	r, _, err := f.registerPasskey(ps.SignupID)
	if err != nil {
		t.Fatalf("an open passkey signup: %v", err)
	}
	if r.UserID != ps.UserID || countUsers(t, f.pool) != 2 {
		t.Fatalf("registered %v, %d accounts", r.UserID, countUsers(t, f.pool))
	}
}

func TestAnOpenSignupWithAReviewInviteMakesAReviewAccount(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 10})
	addr := f.newAddr()
	s, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: f.printedInvite(true), Email: addr, DisplayName: "App Review"})
	if err != nil {
		t.Fatal(err)
	}
	if err := f.acct.SignupVerify(bgctx, s.SignupID, f.lastCode(addr)); err != nil {
		t.Fatal(err)
	}
	m := f.openMember(addr, s)
	out, err := f.acct.PasswordSignup(bgctx, s.SignupID, m.s, f.passwordBootstrap(m, s))
	if err != nil {
		t.Fatal(err)
	}
	if f.count(`SELECT count(*) FROM users WHERE id = $1 AND review_account`, out.UserID) != 1 {
		t.Fatal("the account is not a review account")
	}
	if f.count(`SELECT count(*) FROM invite_codes WHERE state = 'redeemed' AND redeemed_by = $1`, out.UserID) != 1 {
		t.Fatal("the invite was not redeemed")
	}
}

func TestAnOpenSignupWithAnUnknownCodeIsRefused(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 10})
	if _, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: "AAAA-BBBB-CCCC-DDDD-EEEE-FFFF", Email: f.newAddr(),
		DisplayName: "Maya"}); !errors.Is(err, ErrNotInvited) {
		t.Fatalf("an unknown code: %v, want ErrNotInvited", err)
	}
	addr := f.newAddr()
	if _, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{Email: addr, DisplayName: "Maya",
		InviteLinkKey: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"}); !errors.Is(err, ErrNotInvited) {
		t.Fatalf("a link key with no code: %v, want ErrNotInvited", err)
	}
	if len(f.fake.Sent()) != 0 {
		t.Fatal("a refused signup mailed something")
	}
	code, lk := f.addressedInvite(addr)
	s, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: code, Email: addr, DisplayName: "Maya", InviteLinkKey: lk})
	if err != nil || !s.EmailProven {
		t.Fatalf("an addressed link invite in open mode: %+v %v", s, err)
	}
}

func TestAFullOpenSignupIsRefusedAtBeginButNotWithAnInvite(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.passwordMember("Maya")
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 1})
	f.fake.Reset()
	if _, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{Email: f.newAddr(), DisplayName: "Eve"}); !errors.Is(err, ErrSignupFull) {
		t.Fatalf("a full open signup: %v, want ErrSignupFull", err)
	}
	if len(f.fake.Sent()) != 0 || f.count(`SELECT count(*) FROM signup_ceremonies WHERE invite_code_hash IS NULL`) != 0 {
		t.Fatal("a refused signup left mail or a ceremony")
	}
	addr := f.newAddr()
	s, err := f.acct.SignupBegin(bgctx, SignupBeginRequest{InviteCode: f.printedInvite(true), Email: addr, DisplayName: "App Review"})
	if err != nil {
		t.Fatalf("an invited signup when full: %v", err)
	}
	if err := f.acct.SignupVerify(bgctx, s.SignupID, f.lastCode(addr)); err != nil {
		t.Fatal(err)
	}
	if _, _, err := f.registerPasskey(s.SignupID); err != nil {
		t.Fatalf("an invited account when full: %v", err)
	}
	if n := countUsers(t, f.pool); n != 2 {
		t.Fatalf("%d accounts, want 2", n)
	}
}

func TestAnOpenSignupThatFillsUpBeforeCreationIsRefused(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 1})
	paddr := f.newAddr()
	pw := f.openSignup(paddr)
	pk := f.openSignup(f.newAddr())
	id, opts, _, err := f.passkeys.BeginRegistration(bgctx, pk.SignupID, authtest.AuthorityPub(t))
	if err != nil {
		t.Fatal(err)
	}
	f.passwordMember("Maya")
	if _, err := f.passkeys.FinishRegistrationSession(bgctx, id, authtest.New(t).Create(t, opts), f.sessions); !errors.Is(err, ErrSignupFull) {
		t.Fatalf("a passkey signup after the limit: %v, want ErrSignupFull", err)
	}
	m := f.openMember(paddr, pw)
	hashes := f.keys.HashCount()
	if _, err := f.acct.PasswordSignup(bgctx, pw.SignupID, m.s, f.passwordBootstrap(m, pw)); !errors.Is(err, ErrSignupFull) {
		t.Fatalf("a password signup after the limit: %v, want ErrSignupFull", err)
	}
	if f.keys.HashCount() != hashes {
		t.Fatal("a full signup ran a PBKDF2")
	}
	if n := countUsers(t, f.pool); n != 1 {
		t.Fatalf("%d accounts, want 1", n)
	}
}

func TestTwoOpenSignupsForTheLastPlaceYieldOneAccount(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.passwordMember("Maya")
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 2})
	type begun struct {
		s SignupBegun
		m *member
	}
	var both []begun
	for range 2 {
		addr := f.newAddr()
		s := f.openSignup(addr)
		both = append(both, begun{s, f.openMember(addr, s)})
	}
	holder, err := f.pool.Begin(bgctx)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = holder.Rollback(bgctx) })
	if _, err := holder.Exec(bgctx, `SELECT pg_advisory_xact_lock(hashtext('hasala/open_signup'))`); err != nil {
		t.Fatal(err)
	}
	errs := make(chan error, len(both))
	for _, b := range both {
		bootstrap := f.passwordBootstrap(b.m, b.s)
		go func() {
			_, err := f.acct.PasswordSignup(bgctx, b.s.SignupID, b.m.s, bootstrap)
			errs <- err
		}()
	}
	waitForLockWaiters(t, f.count, 2)
	if err := holder.Rollback(bgctx); err != nil {
		t.Fatal(err)
	}
	var ok, full int
	for range both {
		switch err := <-errs; {
		case err == nil:
			ok++
		case errors.Is(err, ErrSignupFull):
			full++
		default:
			t.Fatalf("a racing signup: %v", err)
		}
	}
	if ok != 1 || full != 1 {
		t.Fatalf("%d created, %d full; want one of each", ok, full)
	}
	if n := countUsers(t, f.pool); n != 2 {
		t.Fatalf("%d accounts, want 2", n)
	}
}

func TestAnOpenSignupIsRefusedAtCreationAfterTheModeReturnsToInvite(t *testing.T) {
	t.Parallel()
	f := newAcctFixture(t)
	f.setSignup(SignupPolicy{Open: true, MaxAccounts: 10})
	paddr := f.newAddr()
	pw := f.openSignup(paddr)
	pk := f.openSignup(f.newAddr())
	id, opts, _, err := f.passkeys.BeginRegistration(bgctx, pk.SignupID, authtest.AuthorityPub(t))
	if err != nil {
		t.Fatal(err)
	}
	f.setSignup(SignupPolicy{MaxAccounts: 10})
	if _, err := f.passkeys.FinishRegistrationSession(bgctx, id, authtest.New(t).Create(t, opts), f.sessions); !errors.Is(err, ErrNotInvited) {
		t.Fatalf("a passkey signup with no invite in invite mode: %v, want ErrNotInvited", err)
	}
	if _, _, err := f.registerPasskey(pk.SignupID); !errors.Is(err, ErrNotInvited) {
		t.Fatalf("a passkey begin with no invite in invite mode: %v, want ErrNotInvited", err)
	}
	m := f.openMember(paddr, pw)
	if _, err := f.acct.PasswordSignup(bgctx, pw.SignupID, m.s, f.passwordBootstrap(m, pw)); !errors.Is(err, ErrCodeRejected) {
		t.Fatalf("a password signup with no invite in invite mode: %v, want ErrCodeRejected", err)
	}
	if n := countUsers(t, f.pool); n != 0 {
		t.Fatalf("%d accounts", n)
	}
}
