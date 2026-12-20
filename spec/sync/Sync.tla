-------------------------------- MODULE Sync --------------------------------
(*
  How Hasala phones sync through the blind server, as a model TLC checks.

  Each phone authors ops, seals them into a batch (persisted before it is sent),
  uploads the batch, and resends it until the server answers. Requests and answers
  can be lost, and a phone can give up waiting on a request that still arrives later.
  The server follows the op log's rules (server/internal/oplog, itself checked
  against a spec in spec_test.go). Each phone pulls every row in seq order and
  checks each writer's chain continues from the head it pinned.

  One blob holds one op here; a batch holds one or more blobs. An op is <<writer, n>>.
  Hashes are not modelled: two blobs are the same bytes exactly when they hold the
  same op at the same counter.

  With AllowRestore the server may also be restored from a backup once, losing the
  newest rows (docs/runbooks/restore.md).

  Code this follows: ios/HasalaCore/Sources/HasalaCore/Sync/Pusher.swift (seal, send,
  the partly-applied resend), Sync/Puller.swift and Crypto/PageReader.swift (pull,
  the own-chain and pinned-head checks), Sync/SyncEngine.swift (a halt after a
  restore is reported as serverRestored).
*)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Devices, MaxOps, MaxBatch, MaxLoss, AllowRestore,
          GenerationCheckedEverySync \* FALSE: today's code; TRUE: the proposed fix

VARIABLES
  log,       \* the server's op log: a sequence of [w, c, op, last], seq = index
  authored,  \* ops each phone has authored so far
  pending,   \* ops authored and not yet sealed
  inflight,  \* the sealed batch awaiting an answer: a sequence of [c, op]
  acked,     \* the phone's acknowledged chain head (a counter)
  cursor,    \* the last seq the phone pulled
  pinned,    \* the head the phone pinned for each writer's chain
  view,      \* ops the phone's ledger holds
  latch,     \* why sync stopped on this phone, or "none"
  req,       \* uploads on the network
  resp,      \* answers on the network
  waiting,   \* the phone is waiting on its latest upload
  sends,     \* uploads sent so far, which numbers them
  losses,    \* lost messages and timeouts so far
  restored   \* the server was restored from a backup

vars == <<log, authored, pending, inflight, acked, cursor, pinned, view, latch,
          req, resp, waiting, sends, losses, restored>>

Max(a, b) == IF a > b THEN a ELSE b
Range(s) == {s[i] : i \in DOMAIN s}

Chain(w) == SelectSeq(log, LAMBDA r : r.w = w)
ChainHead(w) == Len(Chain(w))
Top(d) == IF inflight[d] = <<>> THEN acked[d] ELSE inflight[d][Len(inflight[d])].c
Authored(d) == {<<d, n>> : n \in 1..authored[d]}
OnServer == {log[s].op : s \in 1..Len(log)}

Init ==
  /\ log = <<>>
  /\ authored = [d \in Devices |-> 0]
  /\ pending = [d \in Devices |-> <<>>]
  /\ inflight = [d \in Devices |-> <<>>]
  /\ acked = [d \in Devices |-> 0]
  /\ cursor = [d \in Devices |-> 0]
  /\ pinned = [d \in Devices |-> [w \in Devices |-> 0]]
  /\ view = [d \in Devices |-> {}]
  /\ latch = [d \in Devices |-> "none"]
  /\ req = {}
  /\ resp = {}
  /\ waiting = [d \in Devices |-> FALSE]
  /\ sends = [d \in Devices |-> 0]
  /\ losses = 0
  /\ restored = FALSE

\* The phone writes an op: the ledger holds it at once, and it waits to be sealed.
Author(d) ==
  /\ authored[d] < MaxOps
  /\ LET op == <<d, authored[d] + 1>> IN
       /\ authored' = [authored EXCEPT ![d] = @ + 1]
       /\ pending' = [pending EXCEPT ![d] = Append(@, op)]
       /\ view' = [view EXCEPT ![d] = @ \cup {op}]
  /\ UNCHANGED <<log, inflight, acked, cursor, pinned, latch, req, resp, waiting, sends, losses, restored>>

\* Pusher.buildBatch + persistBatch: the next ops get the counters above the
\* acknowledged head, and the batch is stored before anything is sent.
Seal(d) ==
  /\ latch[d] = "none" /\ inflight[d] = <<>> /\ pending[d] /= <<>> /\ ~waiting[d]
  /\ \E k \in 1..MaxBatch :
       /\ k <= Len(pending[d])
       /\ inflight' = [inflight EXCEPT ![d] = [i \in 1..k |-> [c |-> acked[d] + i, op |-> pending[d][i]]]]
       /\ pending' = [pending EXCEPT ![d] = SubSeq(@, k + 1, Len(@))]
  /\ UNCHANGED <<log, authored, acked, cursor, pinned, view, latch, req, resp, waiting, sends, losses, restored>>

\* Pusher.send: upload what is still in flight (on every reconcile and retry).
Send(d) ==
  /\ latch[d] = "none" /\ inflight[d] /= <<>> /\ ~waiting[d]
  /\ req' = req \cup {[from |-> d, no |-> sends[d] + 1, blobs |-> inflight[d]]}
  /\ sends' = [sends EXCEPT ![d] = @ + 1]
  /\ waiting' = [waiting EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<log, authored, pending, inflight, acked, cursor, pinned, view, latch, resp, losses, restored>>

\* The server's append (oplog.AppendClientOutcome): a batch above the head is
\* stored whole; one already stored is answered again and adds nothing; one
\* partly stored is refused as such; anything else is a chain break.
Answer(m, kind) == resp' = resp \cup {[to |-> m.from, no |-> m.no, kind |-> kind]}

ServerAppend(m) ==
  /\ req' = req \ {m}
  /\ LET w == m.from
         b == m.blobs
         h == ChainHead(w)
         stored(i) == b[i].c <= h
         same(i) == Chain(w)[b[i].c].op = b[i].op
     IN
       IF b[1].c <= h THEN
         /\ UNCHANGED log
         /\ IF \E i \in DOMAIN b : stored(i) /\ ~same(i) THEN Answer(m, "chainBreak")
            ELSE IF \A i \in DOMAIN b : stored(i) THEN Answer(m, "ok")
            ELSE Answer(m, "partial")
       ELSE IF b[1].c = h + 1 THEN
         /\ log' = log \o [i \in DOMAIN b |-> [w |-> w, c |-> b[i].c, op |-> b[i].op, last |-> i = Len(b)]]
         /\ Answer(m, "ok")
       ELSE
         /\ UNCHANGED log
         /\ Answer(m, "chainBreak")
  /\ UNCHANGED <<authored, pending, inflight, acked, cursor, pinned, view, latch, waiting, sends, losses, restored>>

\* The phone reads an answer. Only the answer to its latest upload counts; an
\* answer to an upload it gave up on is never read (that HTTP call is over).
Receive(m) ==
  /\ resp' = resp \ {m}
  /\ LET d == m.to IN
     IF ~waiting[d] \/ m.no /= sends[d] \/ latch[d] /= "none" THEN
       UNCHANGED <<inflight, acked, latch, waiting>>
     ELSE
       /\ waiting' = [waiting EXCEPT ![d] = FALSE]
       /\ CASE m.kind = "ok" ->
                 /\ acked' = [acked EXCEPT ![d] = Top(d)]
                 /\ inflight' = [inflight EXCEPT ![d] = <<>>]
                 /\ UNCHANGED latch
            [] m.kind = "partial" ->
                 \* Pusher.readOwnHead: acknowledge what the server holds, if it is
                 \* these bytes, and resend the rest.
                 LET h == ChainHead(d)
                     b == inflight[d]
                     storedIdx == {i \in DOMAIN b : b[i].c <= h}
                 IN IF \E i \in storedIdx : Chain(d)[b[i].c].op /= b[i].op THEN
                      /\ latch' = [latch EXCEPT ![d] = "tamperedResend"]
                      /\ UNCHANGED <<inflight, acked>>
                    ELSE
                      /\ acked' = [acked EXCEPT ![d] = IF storedIdx = {} THEN @ ELSE h]
                      /\ inflight' = [inflight EXCEPT ![d] = SelectSeq(b, LAMBDA x : x.c > h)]
                      /\ UNCHANGED latch
            [] m.kind = "chainBreak" ->
                 /\ latch' = [latch EXCEPT ![d] = "chainBreak"]
                 /\ UNCHANGED <<inflight, acked>>
  /\ UNCHANGED <<log, authored, pending, cursor, pinned, view, req, sends, losses, restored>>

\* The phone stops waiting. Free when nothing can answer any more; otherwise it
\* is a timeout while the upload may still land, and counts as a loss.
Live(d) == (\E m \in req : m.from = d /\ m.no = sends[d]) \/ (\E m \in resp : m.to = d /\ m.no = sends[d])
GiveUp(d) ==
  /\ waiting[d]
  /\ \/ ~Live(d) /\ UNCHANGED losses
     \/ Live(d) /\ losses < MaxLoss /\ losses' = losses + 1
  /\ waiting' = [waiting EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<log, authored, pending, inflight, acked, cursor, pinned, view, latch, req, resp, sends, restored>>

LoseReq(m) ==
  /\ losses < MaxLoss /\ req' = req \ {m} /\ losses' = losses + 1
  /\ UNCHANGED <<log, authored, pending, inflight, acked, cursor, pinned, view, latch, resp, waiting, sends, restored>>
LoseResp(m) ==
  /\ losses < MaxLoss /\ resp' = resp \ {m} /\ losses' = losses + 1
  /\ UNCHANGED <<log, authored, pending, inflight, acked, cursor, pinned, view, latch, req, waiting, sends, restored>>

\* Puller + PageReader: read the next row. A row of the phone's own writer above
\* everything it sealed stops sync (R1); every row must continue its writer's chain
\* from the pinned head (R2).
Pull(d) ==
  /\ latch[d] = "none" /\ cursor[d] < Len(log)
  /\ LET r == log[cursor[d] + 1] IN
       IF r.w = d /\ r.c > Top(d) THEN
         /\ latch' = [latch EXCEPT ![d] = "ownConflict"]
         /\ UNCHANGED <<cursor, pinned, view>>
       ELSE IF r.c /= pinned[d][r.w] + 1 THEN
         /\ latch' = [latch EXCEPT ![d] = "tampered"]
         /\ UNCHANGED <<cursor, pinned, view>>
       ELSE
         /\ cursor' = [cursor EXCEPT ![d] = @ + 1]
         /\ pinned' = [pinned EXCEPT ![d][r.w] = r.c]
         /\ view' = [view EXCEPT ![d] = @ \cup {r.op}]
         /\ UNCHANGED latch
  /\ UNCHANGED <<log, authored, pending, inflight, acked, req, resp, waiting, sends, losses, restored>>

\* The server comes back from a backup that lacks its newest rows; seqs above the
\* backup are handed out again.
Restore ==
  /\ AllowRestore /\ ~restored /\ log /= <<>>
  /\ \E n \in 0..(Len(log) - 1) : log' = SubSeq(log, 1, n)
  /\ restored' = TRUE
  /\ UNCHANGED <<authored, pending, inflight, acked, cursor, pinned, view, latch, req, resp, waiting, sends, losses>>

\* The proposed fix: each sync reads the server's log generation (GET /v1/meta) and
\* stops with serverRestored when it moved. Today the phone reads it only after sync
\* already stopped on a chain break (SyncEngine.restoredOr).
CheckGeneration(d) ==
  /\ GenerationCheckedEverySync /\ restored /\ latch[d] = "none"
  /\ latch' = [latch EXCEPT ![d] = "serverRestored"]
  /\ UNCHANGED <<log, authored, pending, inflight, acked, cursor, pinned, view, req, resp, waiting, sends, losses, restored>>

Next ==
  \/ \E d \in Devices : Author(d) \/ Seal(d) \/ Send(d) \/ GiveUp(d) \/ Pull(d) \/ CheckGeneration(d)
  \/ \E m \in req : ServerAppend(m) \/ LoseReq(m)
  \/ \E m \in resp : Receive(m) \/ LoseResp(m)
  \/ Restore

\* Progress is fair; losing messages and restoring are not.
Fairness ==
  /\ \A d \in Devices : WF_vars(Seal(d)) /\ WF_vars(Send(d)) /\ WF_vars(Pull(d)) /\ WF_vars(CheckGeneration(d))
                       /\ WF_vars(waiting[d] /\ ~Live(d) /\ GiveUp(d))
  /\ WF_vars(\E m \in req : ServerAppend(m))
  /\ WF_vars(\E m \in resp : Receive(m))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
\* What must always hold.

\* Each writer's chain on the server holds its ops in the order they were written,
\* each once, with no gap.
ChainsHoldOpsInOrder ==
  \A w \in Devices : \A i \in 1..ChainHead(w) : Chain(w)[i].c = i /\ Chain(w)[i].op = <<w, i>>

\* No op is stored twice.
NoOpTwice == \A i, j \in 1..Len(log) : i /= j => log[i].op /= log[j].op

\* An op the phone counts as uploaded is on the server.
AcknowledgedMeansStored == ~restored => \A d \in Devices : acked[d] <= ChainHead(d)

\* A phone's ledger holds only ops that were really written.
ViewIsReal == \A d \in Devices : \A op \in view[d] : op[2] <= authored[op[1]]

\* Without a restore, an honest system never trips an alarm.
NoFalseAlarm == ~restored => \A d \in Devices : latch[d] = "none"

\* The server stores a batch whole, so "partly stored" is never answered unless
\* the server lost rows. Pusher's partial-resend path is for a restore only.
PartialOnlyAfterRestore == ~restored => \A m \in resp : m.kind /= "partial"

\* A phone agrees with the server: it holds every row below its cursor, and
\* nothing the server lost (ops another phone uploaded that are no longer there).
Agrees(d) ==
  /\ cursor[d] <= Len(log)
  /\ \A s \in 1..cursor[d] : log[s].op \in view[d]
  /\ \A op \in view[d] : op[1] = d \/ op \in OnServer

\* Without a restore, a phone that is running always agrees with the server.
NoSilentDivergence == ~restored => \A d \in Devices : latch[d] = "none" => Agrees(d)

-----------------------------------------------------------------------------
\* What must eventually hold: every op written reaches the server and every phone.

AllSynced ==
  \A d \in Devices :
    /\ pending[d] = <<>> /\ inflight[d] = <<>>
    /\ \A e \in Devices : Authored(d) \subseteq view[e]

Converges == <>[]AllSynced

\* After a restore, every phone ends up either stopped (it reports serverRestored and
\* is recovered by hand, per the runbook) or agreeing with the server again.
RestoreIsNoticed == <>[](\A d \in Devices : latch[d] /= "none" \/ Agrees(d))
=============================================================================
