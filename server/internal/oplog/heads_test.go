package oplog

import (
	"errors"
	"testing"

	"github.com/salehtl/hasala/server/internal/blob"
	"github.com/salehtl/hasala/server/internal/pgtest"
)

const headWriter = "ios-00000000-0000-4000-8000-00000000000a"

func TestOnlyALiveEnrolledWriterOfAKeyedAccountAppends(t *testing.T) {
	pool := pgtest.New(t)
	a := &Appender{Pool: pool}
	u := insertUser(t, pool)

	stranger := "ios-00000000-0000-4000-8000-0000000000ee"
	rows := rowsFor(t, u, stranger, blob.StreamHot, 1, 1)
	if _, err := a.AppendClient(bg, u, stranger, blob.StreamHot, rows, testHeadSig(u, stranger, rows)); !errors.Is(err, ErrUnknownWriter) {
		t.Fatalf("an unenrolled writer: %v", err)
	}
	if _, err := pool.Exec(bg, `UPDATE writers SET revoked_at = now() WHERE user_id = $1 AND writer_id = $2`, u, headWriter); err != nil {
		t.Fatal(err)
	}
	rows = rowsFor(t, u, headWriter, blob.StreamHot, 1, 1)
	if _, err := a.AppendClient(bg, u, headWriter, blob.StreamHot, rows, testHeadSig(u, headWriter, rows)); !errors.Is(err, ErrWriterRevoked) {
		t.Fatalf("a revoked writer: %v", err)
	}
	b := insertUser(t, pool)
	if _, err := pool.Exec(bg, `DELETE FROM account_keys WHERE user_id = $1`, b); err != nil {
		t.Fatal(err)
	}
	rows = rowsFor(t, b, headWriter, blob.StreamHot, 1, 1)
	if _, err := a.AppendClient(bg, b, headWriter, blob.StreamHot, rows, testHeadSig(b, headWriter, rows)); !errors.Is(err, ErrKeysRequired) {
		t.Fatalf("an account without keys: %v", err)
	}
}
