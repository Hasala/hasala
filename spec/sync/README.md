# Sync protocol model

`Sync.tla` is a TLA+ model of how phones sync through the blind server: they
author ops, seal them into batches, and upload them over a network that loses
messages. The server applies the op log's rules, and phones pull each other's
rows. TLC checks every reachable state of a small world (two phones, two ops
each, batches of up to two, up to two lost messages or timeouts).

```bash
scripts/test.sh tla
```

Or by hand, from `spec/`:

```bash
tlc -deadlock -workers auto -config sync/Sync.cfg sync/Sync.tla
```

`-deadlock` turns off TLC's deadlock check, because a finished world has
nothing left to do. A world that gets stuck early fails `Converges` instead.

## What it checks

| Property | Meaning |
| --- | --- |
| `ChainsHoldOpsInOrder` | each writer's chain on the server holds its ops in order, once each, with no gap |
| `NoOpTwice` | no op is stored twice, however often a batch is resent |
| `AcknowledgedMeansStored` | an op the phone counts as uploaded is on the server |
| `ViewIsReal` | a phone holds only ops that were really written |
| `NoFalseAlarm` | with no restore, sync never stops on an honest system |
| `NoSilentDivergence` | a running phone agrees with the server |
| `PartialOnlyAfterRestore` | the server answers "partly stored" only after it lost rows |
| `Converges` | every op written reaches the server and every phone |

The model mirrors `Sync/Pusher.swift`, `Sync/Puller.swift`,
`Crypto/PageReader.swift` and `server/internal/oplog`, which is checked
against its own spec in `server/internal/oplog/spec_test.go`. Change the model
when the protocol changes.

## Server restore (open)

`Restore.cfg` restores the server from a backup once, with today's code. TLC
finds a phone that never notices. Today the phone reads the log generation
only once sync has already stopped on a chain break (`SyncEngine.restoredOr`).
These phones keep running with a cursor past the restored log:

- a phone whose last upload was confirmed before the restore and that writes
  nothing more;
- a phone that only reads.

Rows that later reuse the lost seqs are skipped on these phones, and the ops
they hold that the server lost reach no other phone.

`RestoreFixed.cfg` checks the proposed fix: every sync compares the
generation from `GET /v1/meta` with the stored one and stops with
`serverRestored` when it moved. With that, every phone notices. The test run
checks only `Sync.cfg` until the fix lands.
