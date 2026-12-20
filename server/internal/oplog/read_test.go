package oplog

import (
	"bytes"
	"errors"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/salehtl/hasala/server/internal/blob"
	"github.com/salehtl/hasala/server/internal/pgtest"
)

func seedInterleaved(t *testing.T, pool *pgxpool.Pool, u uuid.UUID, n int) {
	t.Helper()
	a := &Appender{Pool: pool}
	for i := 0; i < n; i++ {
		for _, w := range []string{"ios-00000000-0000-4000-8000-00000000000a", "ios-00000000-0000-4000-8000-00000000000b"} {
			c, head, err := a.Head(bg, u, w, blob.StreamHot)
			if err != nil {
				t.Fatal(err)
			}
			rows, _ := chainFrom(t, u, w, blob.StreamHot, c+1, head, 1)
			if _, err := a.AppendClient(bg, u, w, blob.StreamHot, rows, testHeadSig(u, w, rows)); err != nil {
				t.Fatal(err)
			}
		}
	}
}

func writerRows(rows []Row, writer string) []Row {
	var out []Row
	for _, r := range rows {
		if r.WriterID == writer {
			out = append(out, r)
		}
	}
	return out
}

func TestTheByteBudgetIsAppliedByTheDatabaseNotOnlyInGo(t *testing.T) {
	pool := pgtest.New(t)
	u := insertUser(t, pool)
	seedInterleaved(t, pool, u, 6)

	all, err := Read(bg, pool, u, blob.StreamHot, 0, 100, 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	bucket := int64(len(all[0].Blob))

	for _, tc := range []struct {
		budget int64
		want   int
	}{{1, 1}, {bucket, 1}, {2 * bucket, 2}, {100 * bucket, 12}} {
		rows, err := pool.Query(bg, readPageSQL, u, blob.StreamHot, int64(0), 100, tc.budget)
		if err != nil {
			t.Fatal(err)
		}
		n := 0
		for rows.Next() {
			n++
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			t.Fatal(err)
		}
		if n != tc.want {
			t.Fatalf("the database returned %d rows for a %d-byte budget, want %d", n, tc.budget, tc.want)
		}
	}
}

func TestReadAndHashesRejectAnUnknownStream(t *testing.T) {
	pool := pgtest.New(t)
	u := insertUser(t, pool)
	if _, err := Read(bg, pool, u, "warm", 0, 10, 1<<20); err == nil {
		t.Fatal("Read accepted a stream that is not hot")
	}
	if _, err := Hashes(bg, pool, u, "warm", 0, 10); err == nil {
		t.Fatal("Hashes accepted a stream that is not hot")
	}
	if _, err := StreamMaxSeq(bg, pool, u, "warm"); err == nil {
		t.Fatal("StreamMaxSeq accepted a stream that is not hot")
	}
	if _, err := Read(bg, pool, u, "cold", 0, 10, 1<<20); err == nil {
		t.Fatal("Read accepted ledgerd's retired cold stream")
	}
}

func TestHashesCoverEveryRowAndLinkAsAChain(t *testing.T) {
	pool := pgtest.New(t)
	u := insertUser(t, pool)
	seedInterleaved(t, pool, u, 6)

	rows, err := Read(bg, pool, u, blob.StreamHot, 0, 100, 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	hashes, err := Hashes(bg, pool, u, blob.StreamHot, 0, 100)
	if err != nil {
		t.Fatal(err)
	}
	if len(hashes) != len(rows) {
		t.Fatalf("%d hashes for %d rows", len(hashes), len(rows))
	}
	prev := map[string][32]byte{"ios-00000000-0000-4000-8000-00000000000a": blob.ZeroHash, "ios-00000000-0000-4000-8000-00000000000b": blob.ZeroHash}
	for i, h := range hashes {
		if h.Seq != rows[i].Seq || h.WriterID != rows[i].WriterID || h.WriterCounter != rows[i].WriterCounter {
			t.Fatalf("hash %d describes a different row than the log does", i)
		}
		if !bytes.Equal(h.BlobHash, rows[i].BlobHash) {
			t.Fatalf("hash %d is %x, but the row stores %x", i, h.BlobHash, rows[i].BlobHash)
		}
		p := prev[h.WriterID]
		if !bytes.Equal(h.PrevHash, p[:]) {
			t.Fatalf("hash %d links to %x, but %s's list is at %x", i, h.PrevHash, h.WriterID, p)
		}
		prev[h.WriterID] = [32]byte(h.BlobHash)
	}
}

func TestHashesAreScopedToTheUserAndStream(t *testing.T) {
	pool := pgtest.New(t)
	a, b := insertUser(t, pool), insertUser(t, pool)
	seedInterleaved(t, pool, a, 4)
	seedInterleaved(t, pool, b, 4)

	hashes, err := Hashes(bg, pool, a, blob.StreamHot, 0, 100)
	if err != nil {
		t.Fatal(err)
	}
	if len(hashes) != 8 {
		t.Fatalf("got %d hashes for user a, want 8", len(hashes))
	}
	rows, err := Read(bg, pool, b, blob.StreamHot, 0, 100, 1<<20)
	if err != nil {
		t.Fatal(err)
	}
	for _, h := range hashes {
		if h.Stream != blob.StreamHot {
			t.Fatalf("a hot hash list contains a %q row", h.Stream)
		}
		for _, r := range rows {
			if bytes.Equal(h.BlobHash, r.BlobHash) {
				t.Fatalf("user a's hash list contains %x, which is user b's blob", h.BlobHash)
			}
		}
	}
}

func TestStreamMaxSeqIsPerUser(t *testing.T) {
	pool := pgtest.New(t)
	u, other := insertUser(t, pool), insertUser(t, pool)
	seedInterleaved(t, pool, u, 3)
	seedInterleaved(t, pool, other, 9)

	hot, err := StreamMaxSeq(bg, pool, u, blob.StreamHot)
	if err != nil {
		t.Fatal(err)
	}
	if hot != 6 {
		t.Fatalf("max seq is %d, want 6", hot)
	}
	empty := insertUser(t, pool)
	if got, err := StreamMaxSeq(bg, pool, empty, blob.StreamHot); err != nil || got != 0 {
		t.Fatalf("StreamMaxSeq on an empty log = (%d, %v), want (0, nil)", got, err)
	}
}

func TestPartiallyAppliedBatchIsNamedSoTheAPICanTellTheClientWhatToDo(t *testing.T) {
	pool := pgtest.New(t)
	u := insertUser(t, pool)
	a := &Appender{Pool: pool}

	rows, _ := chainFrom(t, u, "ios-00000000-0000-4000-8000-00000000000a", blob.StreamHot, 1, blob.ZeroHash, 3)
	if _, err := a.AppendClient(bg, u, "ios-00000000-0000-4000-8000-00000000000a", blob.StreamHot, rows[:2], testHeadSig(u, "ios-00000000-0000-4000-8000-00000000000a", rows[:2])); err != nil {
		t.Fatal(err)
	}
	_, err := a.AppendClient(bg, u, "ios-00000000-0000-4000-8000-00000000000a", blob.StreamHot, rows[1:], testHeadSig(u, "ios-00000000-0000-4000-8000-00000000000a", rows[1:]))
	if !errors.Is(err, ErrPartiallyApplied) {
		t.Fatalf("a straddling resend returned %v, want ErrPartiallyApplied", err)
	}
	if errors.Is(err, ErrChainBreak) {
		t.Fatalf("a partial resend must not be reported as a chain break: %v", err)
	}
}
