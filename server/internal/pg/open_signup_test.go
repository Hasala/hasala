package pg_test

import (
	"bytes"
	"testing"

	"github.com/google/uuid"

	"github.com/salehtl/hasala/server/internal/pg"
	"github.com/salehtl/hasala/server/internal/pgtest"
)

func TestDownTo39IsWhat00039Left(t *testing.T) { downIsWhatUpLeft(t, 39) }

func TestASignupMayCarryNoInviteAndTheDownDropsOnlyThose(t *testing.T) {
	dsn, _ := pgtest.NewEmpty(t)
	pool, err := pg.Open(bg, dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	if err := pg.Migrate(bg, pool); err != nil {
		t.Fatal(err)
	}
	insert := `INSERT INTO signup_ceremonies (id, user_id, invite_code_hash, email_norm, email_tag, display_name,
		email_proven, signup_nonce, created_at, expires_at)
		VALUES ($1, $2, $3, 'a@example.test', $4, 'A', true, $5, now(), now() + interval '10 minutes')`
	tag := bytes.Repeat([]byte{1}, 32)
	mustExec(t, pool, insert, "open", uuid.New(), nil, tag, bytes.Repeat([]byte{2}, 32))
	mustExec(t, pool, insert, "invited", uuid.New(), bytes.Repeat([]byte{3}, 32), tag, bytes.Repeat([]byte{4}, 32))
	_, err = pool.Exec(bg, insert, "short", uuid.New(), []byte{5}, tag, bytes.Repeat([]byte{6}, 32))
	if code, constraint := sqlState(err); code != "23514" || constraint != "signup_ceremonies_sizes" {
		t.Fatalf("a 1-byte invite hash: %v, want the size check", err)
	}
	if err := pg.MigrateDownTo(bg, pool, 39); err != nil {
		t.Fatalf("down to 39: %v", err)
	}
	var ids []string
	rows, err := pool.Query(bg, `SELECT id FROM signup_ceremonies ORDER BY id`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			t.Fatal(err)
		}
		ids = append(ids, id)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	if len(ids) != 1 || ids[0] != "invited" {
		t.Fatalf("after the Down: %v, want only the invited signup", ids)
	}
	_, err = pool.Exec(bg, insert, "open2", uuid.New(), nil, tag, bytes.Repeat([]byte{7}, 32))
	if code, _ := sqlState(err); code != "23502" {
		t.Fatalf("a signup with no invite after the Down: %v, want not-null", err)
	}
	if err := pg.Migrate(bg, pool); err != nil {
		t.Fatalf("up again: %v", err)
	}
}
