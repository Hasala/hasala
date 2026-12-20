package oplog_test

// The op log's spec, checked against the real Postgres-backed log.
//
// The model below is the whole contract in a few dozen lines: each writer has a
// hash chain, every stored row gets the next seq for its account, a batch that is
// already stored is answered with its seqs and adds nothing, and every way of
// breaking the rules is refused with its own error and stores nothing. rapid then
// drives random sequences of appends, resends, forks, gaps, revocations, key
// changes and reads against both, and shrinks any disagreement to the shortest
// sequence that shows it.

import (
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"errors"
	"fmt"
	"testing"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
	"pgregory.net/rapid"

	"github.com/salehtl/hasala/server/internal/blob"
	"github.com/salehtl/hasala/server/internal/blob/blobtest"
	"github.com/salehtl/hasala/server/internal/keyproto"
	"github.com/salehtl/hasala/server/internal/oplog"
	"github.com/salehtl/hasala/server/internal/oplog/oplogtest"
	"github.com/salehtl/hasala/server/internal/pgtest"
)

var bg = context.Background()

// One stored row, as the model holds it.
type modelRow struct {
	seq     int64
	writer  int
	counter int64
	hash    [32]byte
	size    int
	last    bool // the last row of its batch, which carries the head signature
}

type modelWriter struct {
	id       string
	enrolled bool
	revoked  bool
	chain    [][32]byte // chain[i] is the hash at counter i+1
}

func (w *modelWriter) head() (int64, [32]byte) {
	if len(w.chain) == 0 {
		return 0, blob.ZeroHash
	}
	return int64(len(w.chain)), w.chain[len(w.chain)-1]
}

type sentBatch struct {
	writer int
	rows   []oplog.Row
	sig    []byte
	seqs   []int64
}

type logModel struct {
	writers []*modelWriter
	epoch   int64
	log     []modelRow
	sent    []sentBatch
}

func (m *logModel) nextSeq() int64 { return int64(len(m.log)) + 1 }

// The real side.
type realLog struct {
	pool *pgxpool.Pool
	ap   *oplog.Appender
	user uuid.UUID
}

func seal(t *rapid.T, user uuid.UUID, writer string, counter int64, prev [32]byte, epoch uint32, body string) oplog.Row {
	env := blob.Envelope{UserID: user, Stream: blob.StreamHot, WriterID: writer, WriterCounter: counter}
	s, err := blobtest.Seal3(env, epoch, blobtest.TestEpochKey, prev, []byte(body))
	if err != nil {
		t.Fatalf("seal: %v", err)
	}
	h := blob.Hash(prev, s)
	return oplog.Row{
		WriterCounter: counter, Blob: s.Bytes, SizeBucket: s.SizeBucket,
		BlobHash: append([]byte(nil), h[:]...), PrevHash: append([]byte(nil), prev[:]...),
	}
}

func chain(t *rapid.T, user uuid.UUID, writer string, from int64, prev [32]byte, n int, epoch uint32, salt string) []oplog.Row {
	out := make([]oplog.Row, 0, n)
	for i := 0; i < n; i++ {
		r := seal(t, user, writer, from+int64(i), prev, epoch, fmt.Sprintf(`{"c":%d,"s":%q}`, from+int64(i), salt))
		prev = [32]byte(r.BlobHash)
		out = append(out, r)
	}
	return out
}

func headSig(user uuid.UUID, writer string, rows []oplog.Row, key ed25519.PrivateKey) []byte {
	last := rows[len(rows)-1]
	msg, err := keyproto.HeadMessage(user, uint64(last.WriterCounter), last.BlobHash, writer)
	if err != nil {
		panic(err)
	}
	return ed25519.Sign(key, msg)
}

// What the model says one append call does: the error it expects (nil for none),
// the seqs it answers with, and the rows it stores.
func (m *logModel) expect(w int, rows []oplog.Row, sigOK bool) (error, []int64, []modelRow) {
	wr := m.writers[w]
	switch {
	case !wr.enrolled:
		return oplog.ErrUnknownWriter, nil, nil
	case wr.revoked:
		return oplog.ErrWriterRevoked, nil, nil
	}
	head, headHash := wr.head()
	first := rows[0].WriterCounter
	if first <= head {
		// A resend: every row must already be stored, with the same bytes.
		var seqs []int64
		for _, r := range rows {
			if r.WriterCounter > head {
				return oplog.ErrPartiallyApplied, nil, nil
			}
			if wr.chain[r.WriterCounter-1] != [32]byte(r.BlobHash) {
				return oplog.ErrChainBreak, nil, nil
			}
			for _, l := range m.log {
				if l.writer == w && l.counter == r.WriterCounter {
					seqs = append(seqs, l.seq)
				}
			}
		}
		return nil, seqs, nil
	}
	if first != head+1 || [32]byte(rows[0].PrevHash) != headHash {
		return oplog.ErrChainBreak, nil, nil
	}
	for _, r := range rows {
		e, _ := blob.KeyEpoch(r.Blob)
		if int64(e) != m.epoch {
			return oplog.ErrStaleEpoch, nil, nil
		}
	}
	if !sigOK {
		return oplog.ErrHeadSignature, nil, nil
	}
	var seqs []int64
	var stored []modelRow
	for i, r := range rows {
		s := m.nextSeq() + int64(i)
		seqs = append(seqs, s)
		stored = append(stored, modelRow{seq: s, writer: w, counter: r.WriterCounter, hash: [32]byte(r.BlobHash),
			size: len(r.Blob), last: i == len(rows)-1})
	}
	return nil, seqs, stored
}

// What Read should return, from the model: rows after the cursor in seq order, at
// most limit of them and within the byte budget (the first row always), then on to
// the end of the batch the page stopped inside.
func (m *logModel) page(after int64, limit, maxBytes int) []modelRow {
	var out []modelRow
	total := 0
	i := 0
	for ; i < len(m.log); i++ {
		r := m.log[i]
		if r.seq <= after {
			continue
		}
		if len(out) == limit || (len(out) > 0 && total+r.size > maxBytes) {
			break
		}
		total += r.size
		out = append(out, r)
	}
	for n := len(out); n > 0 && !out[len(out)-1].last && i < len(m.log); i++ {
		out = append(out, m.log[i])
	}
	return out
}

// What Hashes should return: at least limit rows after the cursor, then on to the
// end of the batch the page stopped inside.
func (m *logModel) hashPage(after int64, limit int) []modelRow {
	var out []modelRow
	for _, r := range m.log {
		if r.seq <= after {
			continue
		}
		if len(out) >= limit && out[len(out)-1].last {
			break
		}
		out = append(out, r)
	}
	return out
}

// Signatures that must not pass for a batch: each is wrong in one way.
func badSignature(t *rapid.T, user uuid.UUID, writer string, rows []oplog.Row) []byte {
	key := oplogtest.DWK(writer)
	last := rows[len(rows)-1]
	sign := func(u uuid.UUID, counter int64, hash []byte, w string, k ed25519.PrivateKey) []byte {
		msg, err := keyproto.HeadMessage(u, uint64(counter), hash, w)
		if err != nil {
			t.Fatal(err)
		}
		return ed25519.Sign(k, msg)
	}
	switch rapid.SampledFrom([]string{"none", "zeros", "another key", "over the first row", "over another account", "another writer's head"}).Draw(t, "bad signature") {
	case "none":
		return nil
	case "zeros":
		return make([]byte, 64)
	case "another key":
		return sign(user, last.WriterCounter, last.BlobHash, writer, oplogtest.DWK("someone else"))
	case "over the first row":
		if len(rows) == 1 {
			return sign(user, last.WriterCounter+1, last.BlobHash, writer, key)
		}
		return sign(user, rows[0].WriterCounter, rows[0].BlobHash, writer, key)
	case "over another account":
		return sign(uuid.New(), last.WriterCounter, last.BlobHash, writer, key)
	default:
		return sign(user, last.WriterCounter, last.BlobHash, oplogtest.WID(9999), oplogtest.DWK(oplogtest.WID(9999)))
	}
}

var refusals = []error{oplog.ErrUnknownWriter, oplog.ErrWriterRevoked, oplog.ErrPartiallyApplied,
	oplog.ErrChainBreak, oplog.ErrStaleEpoch, oplog.ErrHeadSignature}

func TestTheOpLogMatchesItsSpec(t *testing.T) {
	pool := pgtest.New(t)
	tt := t // the helpers want a *testing.T
	rapid.Check(t, func(t *rapid.T) {
		user := oplogtest.NewUser(tt, pool)
		real := &realLog{pool: pool, ap: &oplog.Appender{Pool: pool}, user: user}
		m := &logModel{epoch: 1}
		for i := 0; i < 3; i++ {
			m.writers = append(m.writers, &modelWriter{id: oplogtest.WID(1000 + i)})
		}
		salt := 0
		other := uuid.Nil
		pickWriter := func(t *rapid.T) int { return rapid.IntRange(0, len(m.writers)-1).Draw(t, "writer") }

		// Send a batch to both sides and compare what each says.
		send := func(t *rapid.T, what string, w int, rows []oplog.Row, sig []byte, sigOK bool) {
			wantErr, wantSeqs, stored := m.expect(w, rows, sigOK)
			gotSeqs, err := real.ap.AppendClient(bg, user, m.writers[w].id, blob.StreamHot, rows, sig)
			switch {
			case wantErr == nil && err != nil:
				t.Fatalf("%s: the log refused it (%v), the spec accepts it", what, err)
			case wantErr != nil && !errors.Is(err, wantErr):
				t.Fatalf("%s: the log answered %v, the spec wants %v", what, err, wantErr)
			case wantErr == nil && fmt.Sprint(gotSeqs) != fmt.Sprint(wantSeqs):
				t.Fatalf("%s: the log answered seqs %v, the spec wants %v", what, gotSeqs, wantSeqs)
			}
			// A refusal names one reason only: a partly stored batch is not also called a
			// chain break, so the client knows to resend just the rest.
			for _, other := range refusals {
				if other != wantErr && errors.Is(err, other) {
					t.Fatalf("%s: the log answered %v, which also reads as %v", what, err, other)
				}
			}
			var stale *oplog.StaleEpochError
			if wantErr == oplog.ErrStaleEpoch && errors.As(err, &stale) {
				if e, _ := blob.KeyEpoch(rows[0].Blob); stale.Current != m.epoch || stale.Frame != e {
					t.Fatalf("%s: stale epoch says frame %d, current %d; the spec has frame %d, current %d", what, stale.Frame, stale.Current, e, m.epoch)
				}
			}
			if wantErr == nil && len(stored) > 0 {
				m.log = append(m.log, stored...)
				for _, r := range rows {
					m.writers[w].chain = append(m.writers[w].chain, [32]byte(r.BlobHash))
				}
				m.sent = append(m.sent, sentBatch{writer: w, rows: rows, sig: sig, seqs: wantSeqs})
			}
		}

		t.Repeat(map[string]func(*rapid.T){
			"enrol": func(t *rapid.T) {
				w := pickWriter(t)
				if m.writers[w].enrolled {
					t.Skip("already enrolled")
				}
				oplogtest.NewWriter(tt, pool, user, m.writers[w].id)
				m.writers[w].enrolled = true
			},
			"revoke": func(t *rapid.T) {
				w := pickWriter(t)
				if !m.writers[w].enrolled || m.writers[w].revoked {
					t.Skip("not enrolled, or revoked already")
				}
				if _, err := pool.Exec(bg, `UPDATE writers SET revoked_at = now() WHERE user_id = $1 AND writer_id = $2`,
					user, m.writers[w].id); err != nil {
					t.Fatal(err)
				}
				m.writers[w].revoked = true
			},
			"rotate keys": func(t *rapid.T) {
				if m.epoch >= 3 {
					t.Skip("enough epochs")
				}
				if _, err := pool.Exec(bg, `UPDATE account_keys SET current_epoch = current_epoch + 1 WHERE user_id = $1`, user); err != nil {
					t.Fatal(err)
				}
				m.epoch++
			},
			"append": func(t *rapid.T) {
				w := pickWriter(t)
				n := rapid.IntRange(1, 4).Draw(t, "rows")
				// Mostly the current epoch; sometimes one before or after it.
				epoch := m.epoch + int64(rapid.SampledFrom([]int{0, 0, 0, -1, 1}).Draw(t, "epoch shift"))
				if epoch < 1 {
					epoch = 1
				}
				head, prev := m.writers[w].head()
				salt++
				rows := chain(t, user, m.writers[w].id, head+1, prev, n, uint32(epoch), fmt.Sprint(salt))
				sigOK := rapid.IntRange(0, 9).Draw(t, "signature") > 0
				sig := headSig(user, m.writers[w].id, rows, oplogtest.DWK(m.writers[w].id))
				if !sigOK {
					sig = badSignature(t, user, m.writers[w].id, rows)
				}
				send(t, fmt.Sprintf("append %d rows for writer %d at epoch %d", n, w, epoch), w, rows, sig, sigOK)
			},
			"resend a stored batch": func(t *rapid.T) {
				if len(m.sent) == 0 {
					t.Skip("nothing sent")
				}
				b := m.sent[rapid.IntRange(0, len(m.sent)-1).Draw(t, "batch")]
				// A resend may come with or without its signature: it is already stored.
				sig := b.sig
				if rapid.Bool().Draw(t, "drop the signature") {
					sig = nil
				}
				send(t, fmt.Sprintf("resend writer %d's batch at counter %d", b.writer, b.rows[0].WriterCounter), b.writer, b.rows, sig, true)
			},
			"resend part of a stored batch": func(t *rapid.T) {
				if len(m.sent) == 0 {
					t.Skip("nothing sent")
				}
				b := m.sent[rapid.IntRange(0, len(m.sent)-1).Draw(t, "batch")]
				i := rapid.IntRange(0, len(b.rows)-1).Draw(t, "from")
				j := rapid.IntRange(i+1, len(b.rows)).Draw(t, "to")
				send(t, fmt.Sprintf("resend rows %d..%d of writer %d's batch", i, j, b.writer), b.writer, b.rows[i:j], nil, true)
			},
			"fork a stored position": func(t *rapid.T) {
				w := pickWriter(t)
				head, _ := m.writers[w].head()
				if head == 0 {
					t.Skip("empty chain")
				}
				at := rapid.Int64Range(1, head).Draw(t, "counter")
				prev := blob.ZeroHash
				if at > 1 {
					prev = m.writers[w].chain[at-2]
				}
				salt++
				rows := chain(t, user, m.writers[w].id, at, prev, 1, uint32(m.epoch), "fork"+fmt.Sprint(salt))
				send(t, fmt.Sprintf("other bytes at writer %d counter %d", w, at), w, rows, headSig(user, m.writers[w].id, rows, oplogtest.DWK(m.writers[w].id)), true)
			},
			"overlap the head": func(t *rapid.T) {
				w := pickWriter(t)
				head, _ := m.writers[w].head()
				if head == 0 {
					t.Skip("empty chain")
				}
				// The stored head row again, then one new row on top of it.
				var stored []oplog.Row
				for _, b := range m.sent {
					if b.writer == w {
						stored = b.rows
					}
				}
				last := stored[len(stored)-1]
				salt++
				next := chain(t, user, m.writers[w].id, head+1, [32]byte(last.BlobHash), 1, uint32(m.epoch), fmt.Sprint(salt))
				rows := []oplog.Row{last, next[0]}
				send(t, fmt.Sprintf("writer %d resends its head plus one", w), w, rows, headSig(user, m.writers[w].id, rows, oplogtest.DWK(m.writers[w].id)), true)
			},
			"skip a counter": func(t *rapid.T) {
				w := pickWriter(t)
				head, prev := m.writers[w].head()
				rows := chain(t, user, m.writers[w].id, head+2, prev, 1, uint32(m.epoch), "gap")
				send(t, fmt.Sprintf("writer %d skips to counter %d", w, head+2), w, rows, headSig(user, m.writers[w].id, rows, oplogtest.DWK(m.writers[w].id)), true)
			},
			"link to the wrong head": func(t *rapid.T) {
				w := pickWriter(t)
				head, _ := m.writers[w].head()
				wrong := sha256.Sum256([]byte(fmt.Sprint("wrong", salt)))
				rows := chain(t, user, m.writers[w].id, head+1, wrong, 1, uint32(m.epoch), "wrong")
				send(t, fmt.Sprintf("writer %d links counter %d to a hash that is not its head", w, head+1), w, rows, headSig(user, m.writers[w].id, rows, oplogtest.DWK(m.writers[w].id)), true)
			},
			"another account appends": func(t *rapid.T) {
				// Nothing another account does may show in this one.
				if other == uuid.Nil {
					other = oplogtest.NewUser(tt, pool)
					oplogtest.NewWriter(tt, pool, other, m.writers[0].id)
				}
				oplogtest.Append(tt, pool, other, m.writers[0].id, rapid.IntRange(1, 3).Draw(t, "rows"))
			},
			"read hashes": func(t *rapid.T) {
				after := rapid.Int64Range(0, m.nextSeq()).Draw(t, "after")
				limit := rapid.IntRange(1, 6).Draw(t, "limit")
				got, err := oplog.Hashes(bg, pool, user, blob.StreamHot, after, limit)
				if err != nil {
					t.Fatal(err)
				}
				want := m.hashPage(after, limit)
				if len(got) != len(want) {
					t.Fatalf("hashes after %d, limit %d: %d rows, the spec wants %d", after, limit, len(got), len(want))
				}
				for i := range got {
					if got[i].Seq != want[i].seq || [32]byte(got[i].BlobHash) != want[i].hash {
						t.Fatalf("hashes after %d: row %d is seq %d, the spec wants %d", after, i, got[i].Seq, want[i].seq)
					}
				}
			},
			"read a page": func(t *rapid.T) {
				after := rapid.Int64Range(0, m.nextSeq()).Draw(t, "after")
				limit := rapid.IntRange(1, 6).Draw(t, "limit")
				maxBytes := rapid.IntRange(1, 6*4096).Draw(t, "max bytes")
				got, err := oplog.Read(bg, pool, user, blob.StreamHot, after, limit, maxBytes)
				if err != nil {
					t.Fatal(err)
				}
				want := m.page(after, limit, maxBytes)
				if len(got) != len(want) {
					t.Fatalf("read after %d, limit %d, %d bytes: %d rows, the spec wants %d", after, limit, maxBytes, len(got), len(want))
				}
				for i := range got {
					g, w := got[i], want[i]
					if g.Seq != w.seq || g.WriterID != m.writers[w.writer].id || g.WriterCounter != w.counter ||
						[32]byte(g.BlobHash) != w.hash || (g.HeadSig != nil) != w.last {
						t.Fatalf("read after %d: row %d is seq %d %s#%d, the spec wants seq %d writer %d#%d", after, i, g.Seq, g.WriterID, g.WriterCounter, w.seq, w.writer, w.counter)
					}
				}
			},
			"": func(t *rapid.T) {
				// After every step: each writer's stored chain verifies from zero, and the
				// head the log reports is the model's.
				for _, w := range m.writers {
					counter, hash, err := real.ap.Head(bg, user, w.id, blob.StreamHot)
					if err != nil {
						t.Fatal(err)
					}
					wc, wh := w.head()
					if counter != wc || hash != wh {
						t.Fatalf("writer %s head is %d, the spec says %d", w.id, counter, wc)
					}
				}
				rows, err := oplog.Read(bg, pool, user, blob.StreamHot, 0, 10_000, 1<<30)
				if err != nil {
					t.Fatal(err)
				}
				if len(rows) != len(m.log) {
					t.Fatalf("the log holds %d rows, the spec %d", len(rows), len(m.log))
				}
				byWriter := map[string][]oplog.Row{}
				for i, r := range rows {
					if r.Seq != int64(i)+1 {
						t.Fatalf("row %d has seq %d: seqs must run 1, 2, 3 with no gap", i, r.Seq)
					}
					byWriter[r.WriterID] = append(byWriter[r.WriterID], r)
				}
				for id, rs := range byWriter {
					if err := oplog.VerifyChain(rs, 0, blob.ZeroHash); err != nil {
						t.Fatalf("writer %s's stored chain: %v", id, err)
					}
				}
			},
		})
	})
}

// Any chain built by the rules verifies, from zero and from any point inside it;
// any one corruption of it is a chain break.
func TestVerifyChainAcceptsEveryChainAndCatchesEveryCorruption(t *testing.T) {
	rapid.Check(t, func(t *rapid.T) {
		user := uuid.New()
		writer := oplogtest.WID(rapid.IntRange(1, 3).Draw(t, "writer"))
		n := rapid.IntRange(1, 6).Draw(t, "length")
		rows := chain(t, user, writer, 1, blob.ZeroHash, n, 1, "v")
		for i := range rows {
			rows[i].UserID, rows[i].WriterID, rows[i].Stream = user, writer, blob.StreamHot
		}
		from := rapid.IntRange(0, n-1).Draw(t, "verify from")
		head := blob.ZeroHash
		if from > 0 {
			head = [32]byte(rows[from-1].BlobHash)
		}
		if err := oplog.VerifyChain(rows[from:], int64(from), head); err != nil {
			t.Fatalf("a chain of %d verified from %d: %v", n, from, err)
		}

		bad := append([]oplog.Row(nil), rows...)
		i := rapid.IntRange(0, n-1).Draw(t, "row")
		kinds := []string{"tamper a byte", "forge prev", "claim another hash", "start elsewhere", "wrong head", "another writer's row", "another chain's row"}
		if n > 1 {
			kinds = append(kinds, "drop a row", "swap two rows", "repeat a row")
		}
		kind := rapid.SampledFrom(kinds).Draw(t, "corruption")
		start, fromHash := int64(0), blob.ZeroHash
		switch kind {
		case "tamper a byte":
			b := append([]byte(nil), bad[i].Blob...)
			b[rapid.IntRange(0, len(b)-1).Draw(t, "byte")] ^= byte(rapid.IntRange(1, 255).Draw(t, "flip"))
			bad[i].Blob = b
		case "forge prev":
			bad[i].PrevHash = bytes32(0x11)
		case "claim another hash":
			bad[i].BlobHash = bytes32(0x22)
		case "start elsewhere":
			start = int64(rapid.IntRange(1, 5).Draw(t, "start"))
		case "wrong head":
			fromHash = [32]byte(bytes32(0x33))
		case "another writer's row":
			if n == 1 {
				t.Skip("a lone row has no other row to disagree with (its seal is checked on append)")
			}
			bad[i].WriterID = oplogtest.WID(4)
		case "another chain's row":
			bad[i] = chain(t, user, writer, int64(i)+1, [32]byte(bad[i].PrevHash), 1, 1, "other")[0]
			bad[i].UserID, bad[i].WriterID, bad[i].Stream = user, writer, blob.StreamHot
			// The row itself links and hashes correctly; the next one no longer does.
			if i == n-1 {
				t.Skip("a replaced last row is a different, valid chain")
			}
		case "drop a row":
			if i == n-1 {
				t.Skip("dropping the last row leaves a valid shorter chain")
			}
			bad = append(bad[:i:i], bad[i+1:]...)
		case "swap two rows":
			j := rapid.IntRange(0, n-1).Filter(func(j int) bool { return j != i }).Draw(t, "other row")
			bad[i], bad[j] = bad[j], bad[i]
		case "repeat a row":
			bad = append(bad[:i+1:i+1], bad[i:]...)
		}
		if err := oplog.VerifyChain(bad, start, fromHash); !errors.Is(err, oplog.ErrChainBreak) {
			t.Fatalf("%s at row %d of %d: %v, want a chain break", kind, i, n, err)
		}
	})
}

func bytes32(b byte) []byte {
	out := make([]byte, 32)
	for i := range out {
		out[i] = b
	}
	return out
}
