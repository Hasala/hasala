package auth

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"

	"github.com/salehtl/hasala/server/internal/invites"
)

var ErrSignupFull = errors.New("auth: open signup has reached its account limit")

type SignupPolicy struct {
	Open        bool
	MaxAccounts int
}

func (p SignupPolicy) Mode() string {
	if p.Open {
		return "open"
	}
	return "invite"
}

func uninvited(code string, linkKey []byte) bool {
	return invites.Normalize(code) == "" && linkKey == nil
}

func (p SignupPolicy) room(ctx context.Context, q querier) error {
	if !p.Open {
		return ErrNotInvited
	}
	var n int64
	if err := q.QueryRow(ctx, `SELECT count(*) FROM users`).Scan(&n); err != nil {
		return fmt.Errorf("auth: open signup: count: %w", err)
	}
	if n >= int64(p.MaxAccounts) {
		return ErrSignupFull
	}
	return nil
}

func (p SignupPolicy) claimRoomTx(ctx context.Context, tx pgx.Tx) error {
	if !p.Open {
		return ErrNotInvited
	}
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('hasala/open_signup'))`); err != nil {
		return fmt.Errorf("auth: open signup: lock: %w", err)
	}
	return p.room(ctx, tx)
}
