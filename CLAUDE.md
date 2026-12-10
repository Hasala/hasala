# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

`AGENTS.md` is a symlink to this file. Edit `CLAUDE.md`, and keep the symlink.

# Hasala

Hasala (حصّالة) is a private budget app for iPhone users in the UAE. It is a
native iOS app. It replaces ledgerd (ledger 2.0) and it is public.

At this time, Hasala goes to a small TestFlight beta. All deployments are
**QA**. This stays true until there is a production VPS.

## Layout

| Path | Contents |
| --- | --- |
| `server/` | The Go server `hasalad` (module `github.com/salehtl/hasala/server`; the path keeps the name of the first owner, and the move to the organization did not change it). It uses Postgres. It is a fork of ledgerd at commit `4b01e36`. |
| `server/oracle/` | A different Go module. It contains the frozen ledgerd v1 reference packages (`v1ref`), the corpus reader and the corpus gates. Use it only as a test oracle. The server build graph cannot get access to it. |
| `ios/` | The native SwiftUI app and its Swift packages. `HasalaCore` is the client core (the port from TypeScript). `HasalaKit` is the design system, the read models, the widget data and the Maya mock. `Hasala/` is the app (`App/`, `Features/`, and `Live/`, which connects the screens to the core). `HasalaWidgets/` is the widget extension, with its own `PrivacyInfo.xcprivacy`. Refer to "How the code fits together" below. |
| `conformance/` | Shared fixtures. Go and Swift must give output that is the same, byte for byte. Nine sets are golden files that the Swift tests own (`conformance/README.md`). The ledgerd TypeScript client core and PWA that wrote some of them were removed after commit `9b4aae2`. |
| `web/` | The hasala.app website: Astro and Bun, static output. Refer to "Website" below. |
| `design/` | The logo and exported assets. They are not in this tree yet. The UI source of truth is a private Paper design file. |
| `infra/qa/` | The QA deployment as code. `nix/module.nix` is `nixosModules.hasala` (`services.hasala`). It contains: a PostgreSQL 17 for Hasala only, on a unix socket; the migrations; `hasalad serve` and `hasalad console` on loopback; the tunnel; and encrypted backups. `cloudflared/` contains the ingress golden file, the lint and the fixtures. `nix/tests/` contains the eval check and the VM check. `HOST-PR.md` is the change on the host side (placeholders only). Do not put host names, addresses, accounts or credentials here. |
| `infra/assist/` | The `hasala-assist` Cloudflare Worker (TypeScript, Bun). The app sends it one merchant name and gets a Clef category suggestion (opt-in cloud suggestions). It stores nothing and logs nothing. Its fence test fails on a storage binding, a `console.` call or AI Gateway. `scripts/check.sh` runs its typecheck and tests. Refer to `infra/assist/README.md`. |
| `docs/` | `docs/legal/` contains the privacy policy, the terms, the security page and the support page. The website shows them (`status: "final"`). If a page has an `[[OWNER: ...]]` note, set it to `status: "draft"` again. `docs/decisions/` contains the decisions of record (refer to "Decisions" below). Read the decision of an area before you change it. `docs/decisions/code/` contains the decisions that were code comments; search it for a file name or a symbol before you change that code. `docs/runbooks/` contains the restore and the beta review runbooks. `docs/ci.md` contains the CI concurrency and cache details. The ledgerd design history (plans, specs, task reports, reviews) is in a private archive. It is not part of this repository. Documents that refer to it say "ledgerd design archive". |

## How the code fits together

The phone does all reading and all writing of money data. The server keeps
an encrypted op log for each account and relays wakes.

On the phone (`ios/HasalaCore/Sources/HasalaCore/`):

1. `Mailbox/` runs the mail lanes (`MailboxEngine`, `GmailProvider`,
   `Outlook/OutlookProvider`). `Mailbox/Texts/` reads bank texts. `Mail/`
   decides if a message comes from the bank (`GmailTrustProbe`,
   `OutlookTrustProbe`).
2. `Norm/` normalizes the raw MIME. `Template/` (the bundled templates) and
   `Extract/` (the general and learned readers) read the fields.
3. `Categorize/` and `Cloud/` give the category (the sequence is in
   "Decisions").
4. `Domain/Author/` writes the ops. They wait in `Store/` (`LedgerStore`) and
   `Outbox/`.
5. `Sync/Pusher` seals the ops into frames (`Wire/`, `Crypto/`) and uploads
   them. `Sync/Puller` downloads and opens frames. `Replay/` folds the ops,
   and `Projection/` makes the read model that the screens use (through
   `HasalaKit/Sources/HasalaModels`).

A mailbox disconnect that also removes that mailbox's transactions ends
unlinked, even when the removal fails. A failed removal is kept in the ledger
store, with its row count (`mailbox_retire_held`, an additive migration), and
Bank alerts offers it as **Remove them** on the email page and on the bank
texts page. It is hidden and not written while the server says another iPhone
holds a link on that provider. It ends with nothing written when its mailbox is
linked again on this iPhone, or when that mailbox has brought in more rows
since it was kept.

On the server (`server/internal/`): `api` has the routes. `oplog` stores the
sealed frames and examines only the framing, the position and the hash chain.
`gmailpush` and `outlookpush` turn provider notices into content-free APNs
wakes (`pushv2`). `auth`, `authkeys`, `keyproto` and `accounts` are the
accounts, passkeys and keys. `mail` and `mailq` send outbound mail.
`cmd/hasalad/fence_test.go` makes sure that the server cannot reach Gmail,
Graph or the provider token endpoints.

## Build and test

All tools come from `flake.nix` (nixpkgs `nixos-26.05`, locked by
`flake.lock`). The QA host (x86_64-linux) and the Mac (aarch64-darwin) use the
same devShell.

1. Run `direnv allow` one time.
2. In a non-interactive shell, put `direnv exec .` before each command.

Go is 26.05's `go_1_27` (1.27.4), not its default Go, which is the 1.26
line. The `toolchain` line in `server/go.mod` is the security floor. The flake
builds gopls and govulncheck again with this Go, because 26.05 builds them
with Go 1.26. In `server/`, `govulncheck ./...` must show nothing that is
reachable.

### The gate

`scripts/check.sh` is the gate. It does these steps:

- The real-mail fence.
- The comment lint (`scripts/check-comments.sh`, refer to "Comments" below).
- The HasalaCore lints, and a check that the bundled templates
  (`ios/HasalaCore/Sources/HasalaCore/Resources/templates`) are the same as
  `server/internal/tmpl/seed`. `scripts/check-templates-manifest.sh` also
  compares the SHA-256 of each seed with `TemplatesManifest.swift`. After you
  change a seed template, run `swift ios/tools/templates/sync.swift`.
- `oxlint` and `oxfmt --check` on `infra/assist`, `scripts` and `ios/scripts`
  (refer to "Lint and format" below).
- The golden fixtures check. The sets `authres`, `categorize`, `extract`, `fx`,
  `merchant-group`, `norm-dates`, `outlook-sender`, `replay` and `sms-extract` are golden files: the Swift tests own their
  expected output, and `HASALA_UPDATE_GOLDEN=1` rewrites it
  (`conformance/README.md`). The gate fails when a branch changes one of these
  sets and changes nothing under `ios/HasalaCore/Tests`. In CI the gate also
  fails when `HEAD^1` does not exist, because this check needs it.
- The toolchain floor.
- The hasalad fences (`server/cmd/hasalad/fence_test.go`).
- `go vet` and `go test` in `server/`, then in `server/oracle/`. Both use one
  temporary Postgres (unix socket only). The tests run in random order (refer
  to "Go test order and cleanup").
- The typecheck and `bun test --randomize` of the assist worker (`infra/assist`), then the
  typecheck of `scripts/*.ts` and `ios/scripts` (refer to "Typecheck" below).
  The worker's dependencies are always installed from the lockfile.
- The conformance suites. The `CONFORMANCE` table in `scripts/check.sh` names
  the Go packages of each fixture set. Each directory
  in `conformance/` must have an entry. When you add a fixture set, add its
  entry. A skipped test counts only when it is a real-corpus test or a
  `TestWrite*` writer switched off through `HASALA_WRITE_CONFORMANCE`.
- The known failures (`KNOWN_FAILING` in `scripts/check.sh`). Each entry has a
  fourth field, the failure text. The gate skips each one by name, then runs it
  alone, and it must still fail with that text.

The gate also runs its own self-tests: `scripts/tests/gate_run_test.sh`,
`gotest_ran_test.sh`, `git_env_test.sh`, `ci_mac_devshell_test.sh`,
`ci_changes_test.sh`, `ci_budget_test.sh`, `comment_lint_test.sh` and
`pre_push_hook_test.sh` (the pre-push hook, refer to "Before a push"). `git_env_test.sh` proves that the
self-tests leave the surrounding repository alone when git's variables are
exported. `ci_changes_test.sh` tests the path rules of CI (refer to "Path rules
in CI"). `scripts/check.sh --self-tests` runs the real-mail fence and the
self-tests alone. The closing lines name only the steps that ran, and a step
that did not run adds `check: NOT RUN: ...`.

### Go test order and cleanup

The gate runs the Go tests of the two modules in random order
(`-shuffle=on`). A package that fails shows its seed:
`FAIL <package> (<time>s) -shuffle=<seed>`. The gate then prints the command
that runs this package again in the same order.
`CHECK_SHUFFLE=<seed> scripts/check.sh` gives that order to the full gate. Do
not set the order to make a test pass.

In the gate, all packages use one Postgres cluster at the same time. Thus a
test must pass alone, in each order and while the tests of other packages
run. A test that fails only in some orders, or only on a busy machine, has a
bug. Find the cause. Do not add a retry and do not make a timeout longer.

- Do not keep state that changes in a package-level variable. Put it in the
  fixture of the test.
- Set an environment variable only with `t.Setenv`. Change the directory only
  with `t.Chdir`. Write files only below `t.TempDir()`.
- Use `t.Cleanup` to put back each thing that the test changes, at the line
  that changes it: a server, a goroutine, a process, a held transaction.
- The standard logger is process state. `slog.SetDefault` also changes the
  writer and the flags of the `log` package, and `slog.SetDefault(previous)`
  does not put them back. Put back `log.Writer()`, `log.Flags()` and
  `slog.Default()` (refer to `captureLog` in `server/cmd/hasalad/main_test.go`).
- Use a database of your own. `pgtest.New(t)` gives each test a new migrated
  database and drops it. Do not rely on a row or a sequence value of another
  test.
- Each test sees the sessions and the locks of all databases in the cluster.
  Limit a query on `pg_stat_activity` with `datname = current_database()`, and
  a query on `pg_locks` with the `database` of the test.
- To wait for a lock, wait until `pg_stat_activity` shows the session in a
  lock wait. Do not sleep.
- A row lock does not keep its queue. When the holder ends, a new session can
  get the row before a session that waited. If a test needs one sequence, use
  `LOCK TABLE`, which keeps its queue.
- Do not move a test clock while a goroutine of the code under test still
  handles an event. Wait for a sign that it finished (a counter, a row, a
  channel). A callback that the code calls in the middle of its work is not
  that sign.
- Other gate runs can use the same host at the same time. Do not rely on the
  process table or on a fixed path outside `t.TempDir()`.

### Fast Go tests

The Go tests of `server/` must stay below 60 seconds on 4 cores. Most of the
time is Postgres work for each test database, and password hashing.

- The tests of `internal/auth` and `internal/api` run in parallel. Start a new
  test there with `t.Parallel()`. A test that changes process state (the
  logger, the environment) does not call it. Such a test then runs alone,
  before the parallel tests.
- A parallel test uses only its own database, its own fixture and its own
  clock.
- Each test database is a file copy of one migrated template
  (`internal/pgtest`). Its pools open a connection only at the first query. Do
  not migrate a database in a test, unless the migration is the subject.
- For the password stretch of the client (600,000 rounds), use
  `authtest.Stretch`. It keeps each result. In `internal/auth`, get addresses
  from `f.newAddr()`, so that the same inputs occur again.
- Do not make the password hash of the server cheaper in a test.
- To test a lock timeout or a statement timeout, set it on a pool of the test
  (`RuntimeParams`). Do not wait for the 5 seconds of the runtime role.
- Do not build a binary more than one time in a package.

### One test

- Go (in `server/` or `server/oracle/`):
  `go test -count=1 -run '^TestName$' ./internal/oplog`. Tests that use
  Postgres start their own temporary cluster. Add `-shuffle=<seed>` to get the
  order of a failed gate run.
- HasalaCore: `swift test --package-path ios/HasalaCore --filter <Target>.<Class>/<test>`.
  CI (job `swift`) runs `swift test --disable-automatic-resolution --explicit-target-dependency-import-check error`
  in `ios/HasalaCore`.
- The app: add `-only-testing:HasalaTests/<Class>/<test>` (or
  `HasalaUITests/...`) to the `xcodebuild test` command in "The iOS app".

### Comments

Code comments are not permitted. `scripts/comment-lint.ts` reads the Go,
Swift, TypeScript, JavaScript, Astro, CSS, shell, Nix, YAML, TOML, Python, SQL,
xcconfig and JSONC files that git tracks.

- `scripts/comment-baseline.txt` lists the comments that stay for now (a path
  and a hash for each). A comment that is not in the list fails the lint. A
  changed comment is a new comment.
- The baseline only gets smaller. An entry whose comment is gone fails the
  lint, and `bun scripts/comment-lint.ts ratchet` removes it.
  `scripts/check-comments.sh` also fails when the baseline has an entry that the
  base commit does not have.
- The lint permits the lines that a tool reads: `//go:` directives, the
  `// Code generated ... DO NOT EDIT.` line, `// swift-tools-version:`,
  `// swiftlint:`, `// lint-allow: <name> <reason>`, `// @ts-check`, JSDoc types
  in `.js` and `.mjs` files, `# shellcheck`, the `#!` line, `-- +goose` lines
  and the version after a pinned action.
- The lint does not read `server/oracle/v1ref/`, `conformance/`, `testdata/`,
  `LICENSES/`, the Xcode project and the generated files in `EXCLUDED` of
  `scripts/comment-lint.ts`.
- Put a reason that the code cannot show in `docs/decisions/` or
  `docs/decisions/code/`. Put a shortcut that must be fixed in an issue with the
  label `comment-debt`. Do not put them in a comment.
- The skill `/delete-comment` (`.claude/skills/delete-comment/`) classifies and
  deletes the comments that are left.

### Before a push

Git runs `.githooks/pre-push` before each push. The hook calls
`scripts/pre-push.sh --hook`. It runs format, lint and typecheck on the files
that the push adds: the commits that the remote branch does not have. For a
new branch, these are the commits after the merge base with `origin/main`. A
branch deletion and a tag push run no checks.

The hook runs these checks:

- The real-mail fence, the comment lint, and gitleaks on the new commits.
- gofmt on the changed Go files, and `go vet` on each Go module that has a
  change. `go vet` is also the Go typecheck.
- `nixfmt --check` on the changed Nix files.
- shellcheck on the changed scripts and hooks.
- A typecheck of each TypeScript project that has a change, and of its
  `tsconfig.test.json` (`tsgo` when it is on PATH, else the `tsc` of the
  project).
- oxfmt and oxlint on the changed TypeScript, JavaScript and Astro files, when
  the tree has their configuration (`.oxfmtrc.json`, `.oxlintrc.json`).
- The HasalaCore lints, the tool pins, the templates, the CI path rules and
  the fast self-tests, when their paths changed. On a Mac, also the design
  tokens and the Xcode project.

Each check shows one state:

| State | Meaning |
| --- | --- |
| `PASS`, `FAIL` | The check ran. A `FAIL` refuses the push. |
| `MISSING` | The check could not run (a tool or `node_modules` is missing). This is not a pass: the push is refused. |
| `NOT RUN` | The hook leaves the check to CI and names the job. The check is too slow for the hook, or it runs only on a Mac. |
| `SKIP` | No changed path needs the check. |

The rules of the hook:

- The budget is 9 seconds (`BUDGET_SECONDS` in `.githooks/pre-push`). The
  hook prints its elapsed time. It refuses a push that took longer, also when
  each check passed. Push again: the caches are warm then. If the hook is slow
  on a quiet machine, make the slowest check faster or move it to CI. Do not
  raise the budget.
- The checks read the working tree. The hook refuses a push when a file that
  the push changes is different in the working tree. Commit or restore the
  file, or push from a checkout of that commit.
- The tools come from the devShell. When a tool is not on PATH, the hook
  starts the devShell itself: first `direnv exec`, then `nix develop`.
  `nix develop` evaluates the flake again for each new commit, which takes
  seconds. Thus run `direnv allow .` one time in each worktree.
- At most 8 jobs run at the same time, and the checks that run together need
  at most 1280 MiB by their measured peaks (`JOBS` and `MEM_CAP_MB` in
  `scripts/pre-push.sh`). When the memory group of the process has less than
  2048 MiB left, the checks run one at a time.

The devShell installs the hook. There is no manual step. The `shellHook` in
`flake.nix` runs `scripts/install-hooks.sh`. This script sets
`core.hooksPath` to `.githooks` when the clone has no `core.hooksPath`. The
path is relative, thus each worktree runs the hook of its own checkout. In a
worktree whose branch has no `.githooks/`, git runs no hook and the push
continues. The script does nothing in CI and outside a checkout. If
`core.hooksPath` has a different value, the script does not change it and
prints one line.

`scripts/pre-push.sh` with no option runs the same checks on the working tree,
against the merge base of `HEAD` and `origin/main`. It also runs the checks
that the hook leaves to CI: `astro check`, the gate self-tests and the hook
self-test (`scripts/tests/pre_push_hook_test.sh`). `--all` runs the checks on
all files.

### Lint and format

`oxlint` (from the flake) lints all TypeScript, JavaScript and Astro files. The
configuration is `.oxlintrc.json` in the repository root. Run `oxlint` in the
repository root. It takes less than one second.

- All rule categories are on. To switch a rule off, change `.oxlintrc.json`
  and give the reason in the pull request. Do not write a disable comment.
- Do not use `oxlint --fix` without a typecheck and a test run after it. Some
  of its fixes change behaviour.
- In an `.astro` file, `oxlint` reads the frontmatter and each `<script>`
  element. It does not read the expressions in the markup (`{...}`), and it
  does not report an unused import or variable in the frontmatter.
- Three jobs run it: `web` lints `web/`, `gate` (through `scripts/check.sh`)
  lints `infra/assist`, `scripts` and `ios/scripts`, and `secrets` lints
  `ios/scripts`, because `gate` does not start for a change only in `ios/`.
  The same three jobs run `oxfmt --check` on the same paths.
- The home page has a JavaScript budget of 15 KB (gzip) and little free space.
  For this reason, some rules are off for `web/src/scripts/`. Run
  `bun run build` in `web/` after each change to a page script.

`oxfmt` (from the flake) formats the TypeScript and JavaScript files (`.ts`,
`.mjs`). The configuration is `.oxfmtrc.json` in the repository root. Run
`oxfmt` to format and `oxfmt --check` to examine. `nix fmt` also runs it.

- `oxfmt` does not format `.astro` files, and no check examines their format.
  Write the frontmatter and the `<script>` elements in the same style.
- `.oxfmtrc.json` keeps `oxfmt` away from JSON, CSS, Markdown, YAML, HTML and
  TOML files. The JSON fixtures and templates must stay the same byte for
  byte.

### Typecheck

`tsgo` (TypeScript 7, the package `typescript-go` from the flake) does the
typechecks. Each one takes less than one second.

| Project | Command | Files |
| --- | --- | --- |
| `infra/assist/tsconfig.json` | `tsgo --noEmit` | The worker, with the Workers types. |
| `infra/assist/tsconfig.test.json` | `tsgo --noEmit -p tsconfig.test.json` | The worker and its tests, with the Bun types. |
| `scripts/tsconfig.json` | `tsgo --noEmit -p scripts` | `scripts/*.ts` and `ios/scripts/**/*.ts`. The Bun types come from `infra/assist/node_modules`, thus install them there first. |
| `web/tsconfig.json` | `tsgo --noEmit` | The `.ts` and `.mjs` files of the site. |
| `web/tsconfig.test.json` | `tsgo --noEmit -p tsconfig.test.json` | The tests of the site, with the Bun types. |

- In `infra/assist` and in `web/`, `bun run typecheck` runs the two projects.
  In `web/` it first runs `astro sync`, which writes `web/.astro/types.d.ts`
  (the types of `astro:content` and `import.meta.env`). That file is not in the
  repository, and `tsgo` alone fails in a new checkout.
- `tsgo` does not read `.astro` files. `bun run check` (`astro check`, with
  TypeScript 6 from `web/node_modules`) is the only typecheck of the
  frontmatter, the markup and the `<script>` elements. Do not remove it. It
  also fails on a hint, thus an unused import in a frontmatter stops it.
- `gate` runs the worker and the scripts projects, `web` runs the two web
  projects and `astro check`, and `secrets` runs the scripts project.

### Timers and tests (TypeScript)

Do not use `setTimeout`, `setInterval`, `setImmediate` or `Bun.sleep`, in
production code or in a test. `oxlint` stops them (`no-restricted-globals`,
`no-restricted-properties`, `no-restricted-imports`). `oxlint` does not read
the markup of an `.astro` file, thus `web/src/lib/no-timers.test.ts` searches
the text of each `.astro` file.

In production code, wait on the event:

- A deadline for a request: `AbortSignal.timeout(ms)`.
- A time on the screen (a note that goes away, a pause between two motions):
  `pageTimer(signal)` or `pause(ms)` in `web/src/scripts/page.ts`. They start
  an empty Web Animation and wait for its `finish` event. A page swap cancels
  a `pageTimer`.
- The end of a motion: the `finished` promise of its animation.

In a test:

- For `pageTimer` and `pause`, put `fakeRoot()` (`web/src/scripts/test-fakes.ts`)
  in `document.documentElement`. `root.waiting()` gives the waits that are
  not complete, and `root.finish(ms)` completes them.
- For `AbortSignal.timeout`, use the fake timers of Bun (`jest.useFakeTimers()`
  and `jest.advanceTimersByTime(ms)` from `bun:test`). Bun 1.3.13 has no async
  variant.
- To let promises complete, `await settled()` from `test-fakes.ts`.
- With fake timers on, a test has no timeout. If a promise must complete after
  a time step, examine it with `Promise.race([promise, stillPending()])`. Do
  not `await` it alone, because a failure then stops the run and does not end.

The tests run in random order (`bun test --randomize`), the files and the tests
in each file. Bun runs all files in one process. Bun prints the seed in the
first lines (` --seed=<n>`). To do a failed run again, run
`bun test --randomize --seed=<n>`. Do not run a failed test again to make it
pass. Find the test that left the state.

A test file must leave no state:

- **Globals.** Use `afterEach(keepGlobals([...names]))` from `test-fakes.ts` for
  each global that the file sets (`document`, `window`, `fetch`, `location`).
  It deletes a global that did not exist. Do not restore one with
  `globalThis.x = undefined`, because `'x' in globalThis` stays true.
- **Timers.** A file that calls `jest.useFakeTimers()` calls
  `jest.useRealTimers()` in `afterEach`.
- **Patched functions.** Put back each function that the file replaces
  (`AbortSignal.timeout`, a `mock`) in `afterEach`.
- **Fake DOM.** Make a new fake document and a new `fakeRoot()` for each test.
  Do not keep elements or listeners in a variable of the module.
- **Module state.** A module with state (`api.ts` keeps the Turnstile loader)
  is loaded new for each test (`import('./api.ts?turnstile=<n>')`), or the
  test does not use that state.
- Do not make one test use the result of another test.

### CI

CI is `.github/workflows/ci.yml`. It runs on each pull request, on each
merge group of the merge queue and on each push to `main`. You can also start
it manually (`workflow_dispatch`). CI does not have the private fixtures.
A pull request merges only through the merge queue. On a merge group, the Mac
jobs skip, and the queue merges when `ci-ok` passes (`docs/ci.md`).

The last job, `ci-ok`, needs the fast jobs (`changes`, `gate`, `selftest`,
`nix-eval`, `nix-build`, `vuln` and `secrets`) and the two Mac jobs (`swift`
and `ios-tools`). It always runs. It fails if one of these jobs failed or was
cancelled. It passes when each one succeeded or was skipped. `ci-ok` is the
one required check that the ruleset names. Thus a pull request whose Mac job
fails cannot go into the merge queue (2026-11-26, `docs/ci.md`). The fast
jobs run at the same time:

- `gate`: `scripts/check.sh` in the devShell. In CI, `scripts/check.sh`
  skips its `govulncheck ./cmd/hasalad/...` step, because `vuln` scans all
  packages, and its self-tests, because `selftest` runs them.
- `selftest`: `scripts/check.sh --self-tests` in the devShell.
- `nix-eval`: `nix flake check --no-build`, then
  `scripts/ci-mac-devshell-cached.sh`. This script plans the Mac devShell and
  builds nothing. It fails when the public cache has no Mac build of a
  nixpkgs package in the devShell, because a Mac then builds that package
  from source and `ios-tools` cannot end in its time limit. Move the nixpkgs
  pin when it fails.
- `nix-build`: a build of each check except `qa-vm`.
- `vuln`: `govulncheck ./...` in `server/` and in `server/oracle/`. The job
  fails if it finds a reachable advisory.
- `secrets`: the real-mail fence, the HasalaCore lints
  (`ios/scripts/check-imports.sh --no-manifest` and `check-forbidden.sh`),
  then gitleaks on the full history, then `oxlint`, `oxfmt --check` and the
  typecheck on `ios/scripts`, then the comment lint
  (`scripts/check-comments.sh`, with the Bun of the flake).

Do not change these job names or the name `ci-ok`. The required status
checks find the jobs by their names. Add a new job to the `needs` of `ci-ok`
only when it must stop a merge. Do not add `web` and `nixos-vm`.

The Mac jobs are slow, and `ci-ok` waits for them on a pull request: `swift`
(HasalaCore on a Mac) and `ios-tools` (the iOS checks on a Mac, refer to "The
iOS app" below). A Mac job that the path rules skip counts as a pass. The time
budget of `ci-ok` does not measure them.

These jobs are slow and not required. `ci-ok` does not need them, thus they do
not stop a merge: `web` (the website, refer to "Website") and `nixos-vm` (it
builds `checks.x86_64-linux.qa-vm` with KVM).

### Time budgets

Each job has a time budget, in seconds, in `scripts/ci-budget.sh`.

- `ci-ok` fails when a fast job that it needs ran longer than its budget. It
  also fails when the time from the start of the run to the end of these jobs
  is longer than the path budget in that script. It does not measure the Mac
  jobs; `budget` does.
- The last job, `budget`, does the same check for all jobs when they are
  complete. It is not required.
- A new job must get a budget in that script. Without one, `budget` fails.
- The `timeout-minutes` of a job is a hard stop at about two times its
  budget.
- A wait for a runner above 10 s gives a warning and not a failure, because
  no change in this repository can make it shorter.
- Make a budget smaller when a change makes its job faster. Make a budget
  larger only with the times of real runs in the pull request. Do not start a
  job again to get below a budget: a second attempt keeps the time of each
  job that it does not run again.

### Path rules in CI

On a pull request and on a push to `main`, CI examines the changed paths. If
it is not sure, it runs the job.

- The first job, `changes`, makes a list of the changed paths
  (`git diff -z --no-renames --name-only`). With `-z`, each file name agrees
  exactly as it is written. With `--no-renames`, a file that moved is on the
  list two times, with its old path and its new path.
- On a pull request, the checkout is the merge commit, and the list is the
  change from `HEAD^1` to `HEAD`. This is the change that the merge makes on
  the base branch.
- `scripts/ci-changes.sh` contains the rules. It reads the list and prints
  `true` or `false` for each output: `gate` (the jobs `gate`, `nix-eval`,
  `nix-build` and `vuln`),
  `swift`, `ios` (the job `ios-tools`), `ios_scripts` (the devShell step of
  `ios-tools`), `web` and `nixos_vm`. `scripts/tests/ci_changes_test.sh` tests
  the rules, and the gate runs it.
- Each output has a list of paths that its job does not read. An output is
  `false`, and CI skips the job, only when all changed paths are on that list.
  All other paths start the job. This includes paths that nobody expected
  (for example a new top-level directory, `go.work`, `.gitattributes`).
- No job reads `LICENSES/`, root `*.md` or `NOTICE`. Only `ios-tools` reads
  `design/`. Only `swift` reads `private-fixtures.lock`.
- `gate` and `vuln` also do not read `docs/`, `web/` and `ios/`. But they read
  all `*.go`, `*.nix`, `go.mod`, `go.sum`, `go.work` and `go.work.sum` files
  in those directories, the bundled templates
  (`ios/HasalaCore/Sources/HasalaCore/Resources/templates/`) and
  `ios/HasalaCore/Sources/HasalaCore/Resources/TemplatesManifest.swift`. `gate`
  also reads `docs/runbooks/restore.md` (`module-eval` pins it), and `vuln`
  shares the output of `gate`, so it also runs when that file changes. A change
  in `infra/` starts them.
- `scripts/check.sh` also runs the real-mail fence and the HasalaCore lints on
  `docs/`, `web/` and `ios/`. These directories do not start `gate`, because
  `secrets` runs the same two checks on each push and pull request.
- `swift` reads only `ios/` and `conformance/`, plus
  `server/internal/tmpl/seed/` and `private-fixtures.lock`. A test of
  `outlook-trust-check` finds the repository through that file. `swift` does
  not use the flake.
- `ios-tools` reads only `ios/`, `design/` and the flake. The devShell step of
  `ios-tools` reads only `ios/` and the flake (output `ios_scripts`). The
  release-script tests run `archive.sh` on the checkout, and its gate examines
  the sources in `ios/`. Thus a change in `ios/` starts this step, not only a
  change in `ios/scripts/`.
- `web` and `web-lighthouse` read only `web/`, `docs/legal/` and the flake.
  `web` does the typecheck, the tests and the build. `web-lighthouse` builds
  the site again and runs Lighthouse, mobile and desktop in two jobs.
- `nixos-vm` reads only `infra/` (except `infra/assist/`), `server/` and the
  flake.
- A change in `.github/` or in `scripts/ci-changes.sh` starts all jobs.
  `secrets` always runs.
- If `changes` does not succeed, all jobs run. An empty list, a list that the
  script cannot read and an incorrect pattern also start all jobs.
- A manual run starts all jobs.
- A push to `main` uses the same path rules for all jobs, against the commit
  that `main` was at before the push. The pull request already ran them on
  the same code, because a branch must be up to date before it merges. If CI
  cannot get that commit (a new branch, a force push), all jobs run.
- The rules see only the path of a symbolic link, not its target. Do not add
  a symbolic link from a path that a job reads to a path that the job does
  not read. The self-test fails when the tree gets a new symbolic link or a
  submodule.
- `changes` prints the changed paths between `::stop-commands::` and a random
  token. Thus a file name cannot give a command to the runner.

### Concurrency and caches

A new push to a pull request cancels its older run. A newer push to `main`
cancels the Mac jobs of an older push. The seed jobs (`nix-cache`, `nix-cache-mac`) save the Nix cache entries when
`flake.nix` or `flake.lock` changes; the test jobs only restore them. Do not use
`magic-nix-cache-action`. `vuln-weekly.yml` and `ci-weekly.yml` run on a
schedule and are not required. The details are in `docs/ci.md`.

Rules for a change to the CI:

1. Use a job-level `if:` to skip a job. A required check that CI skips counts
   as a pass.
2. Do not use a workflow-level `paths:` filter. It keeps the required checks
   in the pending state permanently.
3. If a job starts to read a path on its list of paths that it does not read,
   remove that path from the list in `scripts/ci-changes.sh`. Add a case for
   the path to `scripts/tests/ci_changes_test.sh`.

### Secrets and real mail

`.gitleaks.toml` lets through only known public test vectors. Each entry
applies only to its rule, its files and its exact value.

> **WARNING:** Do not make the `.gitleaks.toml` allowlist larger to let a
> real secret through.

Real bank mail is **not** in this repository. The real-mail conformance cases
and the signed `.eml` fixtures are in the private repository
`salehtl/hasala-fixtures`, at the same paths.

1. To run the tests that read them, set `HASALA_PRIVATE_FIXTURES` to the
   absolute path of a checkout of the private repository. Without it, these
   tests skip by name. `scripts/check.sh` shows how many ran and how many
   skipped.
2. Make sure that the checkout agrees with `private-fixtures.lock`.
3. After you change the private repository, run
   `scripts/private-fixtures-lock.sh write`. Commit the two changes.

> **WARNING:** Do not commit a real message, account number, card number
> (masked or not masked), name, amount, date or reference in this
> repository. Use synthetic data. No real transaction amount or date is in
> this tree. This is also true for `server/oracle/v1ref`.

The first step of `scripts/check.sh` is the real-mail fence. It stops the
private paths. CI runs this step alone (`scripts/check.sh --fence-only`, with
no fixtures and no toolchain) in `secrets` on each push and pull request.
`gate` runs it again as the first step of `scripts/check.sh`.

### The iOS app

The iOS app (`ios/`) builds only on macOS, with the Xcode 27 of the system.

Project file:

1. Do not edit `Hasala.xcodeproj` manually. XcodeGen **2.46.0** makes it from
   `ios/project.yml`. The project is in the repository.
2. To make the project again, run `ios/scripts/generate-project.sh`. To
   examine the committed project, add `--check`.
3. Use only the XcodeGen from the flake (`nix build .#xcodegen`; it is on
   PATH in the darwin devShell). The nixpkgs XcodeGen 2.44.1 makes a project
   without resources.

Tests:

- `swift test --package-path ios/HasalaCore` tests the client core: the unit
  tests and the conformance suite (it reads `conformance/` in place).
- `swift test --package-path ios/HasalaKit` tests the design tokens, the money
  format, the Maya mock and the text contrast.
- `xcodebuild test -project ios/Hasala.xcodeproj -scheme Hasala -destination 'platform=iOS Simulator,name=iPhone 17'`
  runs the unit tests and the UI tests. The UI tests do the accessibility
  audit at the default text size and at the `.accessibility3` text size.

Design tokens: `swift ios/tools/tokens/generate.swift` makes them from
`design/tokens/paper-tokens.json`. CI runs it with `--check`.

Debug and Release:

- Debug builds run the synthetic Maya scenario
  (`-HasalaScenario maya|mayaHidden|mayaSample`).
- Release builds do not link HasalaMocks. `ios/Config/Shared.xcconfig`
  removes it from all configurations except Debug.
- Release shows only the parts that operate (`BuildSurface`): no placeholder
  screens, and no controls that do not have a screen. It shows only the
  account actions in `AccountSession.capabilities`.
- `-HasalaReleaseSurface` gives a Debug run the same surface as Release.
- `ios/scripts/test-release-surface.sh <simulator udid>` runs
  `ReleaseSurfaceTests` on a simulator build with the Release configuration
  that links the mock.

Release scripts:

- `ios/scripts/archive.sh` runs a gate before it builds (exit 13). First, no
  `IntegrationStub` must be in `ios/`. Then it runs
  `ios/scripts/privacy-lint.sh`. This lint compares the use of
  required-reason APIs with the privacy manifest. Then the committed sample
  seed must agree with `ios/scripts/golden/maya-v1.sha256` and
  `SampleManifest.sha256`. Last, on a build that is not a TRIAL build, the
  `op_version_ceiling` of the release API must be at or above
  `SchemaVersion.author`, so this step needs network access to `/api/v1/meta`.
- `ios/scripts/check-bundle.sh <.app|.xcarchive|.ipa>` examines the contents
  of a build:
  - No test data.
  - No resource larger than 5 MB, except fonts and the merchant dictionary.
  - The sample seed must agree with `ios/scripts/golden/maya-v1.sha256`. That
    value must agree with `SampleManifest.sha256`. When you make the seed
    again, update the two values.
- `inspect-ipa.sh` runs `check-bundle.sh` as check I6b. Its check I9 stops
  third-party crypto symbols (the export-compliance guard,
  `docs/decisions/export-compliance.md`).
- `ios/scripts/archive.sh` makes an archive and exports a signed .ipa on the
  Mac of the owner. `ios/scripts/upload.sh` uploads it. The two scripts read
  the App Store Connect key only from `ASC_KEY_ID`, `ASC_ISSUER_ID` and
  `ASC_KEY_PATH`.
- `archive.sh` examines the export with `ios/scripts/inspect-ipa.sh`. Its
  `summary.txt` ends with `PASS <n>/<n> sha256=<the .ipa's>` only when all
  checks pass. `upload.sh` uploads only that .ipa.
- The content checks of `inspect-ipa.sh` (secrets, dev hosts, mock data)
  search the bytes of each file and each plist as XML. The dev-host search
  does not use case. These checks do not search UTF-16 text in a resource
  that is not a plist. They also do not search compressed resources (zip,
  gzip, LZFSE, compressed data in `Assets.car`). Thus the endpoint guard is
  the exact `HasalaAPIBaseURL` check, not the dev-host search.
- `archive.sh` makes a release only from a local branch with the name
  `main` (exit 11 on other branches). `--allow-branch` makes a TRIAL build,
  and `upload.sh` does not upload a TRIAL build. If another worktree uses
  `main`, make a release worktree on the branch `main`, then
  `git merge --ff-only origin/main` in it.
- `archive.sh` exits 10 on a dirty tree. On a build that is not a TRIAL build,
  it also exits 10 if the checkout, HEAD or branch changed during
  `xcodebuild archive`.
- `upload.sh` writes `ios/build/<BUILD>/upload-state` (`uploading`, `uploaded`
  or `failed <code>`). It exits 2 when `HASALA_BUILD_DIR` is set with a real
  `xcrun` first on PATH.
- An update of Xcode stops all simulator work. The `simctl` wrapper runs
  `xcodebuild -runFirstLaunch`, and this command waits for the admin
  password of the owner. Until the owner gives it, `simctl` and the UI
  tests stop with no error.
- `ios/scripts/tests/run.sh` runs the release-script tests offline (stub
  xcodebuild and altool, fake keys, synthetic .ipa files). It starts all test
  files at the same time and prints their output in the sequence of their
  names. `RELEASE_TEST_JOBS=1` runs them one at a time. Each test file must
  use only its own temporary directory.
  `ios/scripts/tests/devshell_test.sh` runs them again in the devShell, where
  GNU coreutils are first on PATH.

CI for iOS:

- CI does not build the app and does not run `HasalaTests` or
  `HasalaUITests`. Run them with the `xcodebuild test` command in "Tests"
  above.
- Job `ios-tools` does the checks that do not use the app build or a simulator: the
  HasalaKit tests, the design tokens, the project against `ios/project.yml`,
  `ios/scripts/tests/run.sh` and shellcheck on `ios/scripts`. It runs
  `ios/scripts/tests/devshell_test.sh` only when `ios/` or the flake changed.
- `ci-ok` needs `ios-tools` and `swift`, thus a failure in one of them stops
  a merge. They skip on a merge group.

### Nix

- `nix build .#hasalad` builds `cmd/hasalad`.
- `nix flake check` builds it and examines the format.
- `nix fmt` formats Nix, Go, TypeScript and JavaScript. It does not format
  `server/oracle/v1ref`.
  Do not change the bytes of `server/oracle/v1ref`.
- The infra checks:
  - `ingress-lint` (on the two systems). It compares the tunnel configuration
    from the module with `infra/qa/cloudflared/config.golden.yml`, and runs
    `lint.sh`.
  - `module-eval` (on x86_64-linux). Each module assertion must fail when you
    use the module incorrectly.
  - `ca-distrust` (on the two systems). It builds the CA bundle with the
    module's `hardening.distrustedCARoots` and examines that those roots are
    not trusted for servers, and that the roots of the hosts the QA host calls
    are.
  - `ops-scripts` (on the two systems). It runs the rendered backup, retry,
    `hasala-admin` and other operations scripts against stubs.
  - `qa-vm` (on x86_64-linux). It must have KVM.
- On a Mac, `nix flake check --no-build --all-systems` evaluates the Linux
  checks.

### hasalad

`hasalad <mode>` has these modes: `serve`, `migrate`, `verify`,
`purge-user`, `invite` (`mint [--review | --email]`, `list`, `revoke`),
`account` (`review`, `unfreeze`, `suspend`, `unsuspend`), `mailbox`
(`rekey --drop-links --keep-key-id <id>`), `waitlist`, `email test`, `console`
and `version`. `account unfreeze <uuid> --confirm <uuid>` lifts any freeze. It is
the out-of-band path for a holder who cannot lift their own freeze (for
example a freeze dated to a phrase recovery). Refer to
`docs/runbooks/restore.md`. `account suspend <uuid> --confirm <uuid>` and
`account unsuspend <uuid> --confirm <uuid>` set `users.status` and
`suspended_at` together, write an `admin_audit` row (`cli.account_suspend` or
`cli.account_unsuspend`) and record a `suspend` or `unsuspend` line in the
restore ledger. Refer to "Suspend an account, or lift a suspension" in
`docs/runbooks/restore.md`. `console` is the operator
console of spec 07. It is minimal: waitlist approval, invites, the email
log and the banks. That is the accepted scope for the beta
(`docs/decisions/console-scope.md`).

`HASALA_SIGNUP` (Nix: `services.hasala.signup`) is `invite` or `open`, and
`HASALA_SIGNUP_MAX_ACCOUNTS` (Nix: `services.hasala.signupMaxAccounts`) is the
account limit of `open` mode. Refer to "Sign-up mode" in "Decisions".

`HASALA_MIN_IOS_BUILD` (Nix: `services.hasala.minIosBuild`) is the oldest iOS
build that hasalad serves: the `CFBundleVersion` with the dot removed
(`261029.11530` is `26102911530`). `0` serves every build. `/meta` reports it,
and the app shows the "Update Hasala" wall at launch. Every other route answers
`426 upgrade_required` to an older `Hasala-Client` build, so an open app and
sign-in stop too. Raise it when a server change breaks older builds. Local builds
have build `1`, so a raised minimum also stops them against QA.

The configuration is in `HASALA_*` environment variables. These have
priority over an optional TOML file (`server/config.example.toml`).

There are two Postgres roles:

- `hasala_migrate` owns the schema. `hasalad migrate` runs only as this role.
- `hasala_runtime` operates the server. All other modes do not start as the
  owner, as a superuser, or when the database is behind the embedded
  migrations.

Tests start their own temporary cluster (`internal/pgtest`). To use one
cluster again, set `HASALA_TEST_POSTGRES_URL`.

### The restore ledger

The restore ledger (`server/internal/purgeledger`, the file
`/var/lib/hasala-ledger/purged` on the QA host) records changes that a backup
restore must not undo. `hasala-purge-replay` applies them again before
`hasalad` starts. Refer to `docs/runbooks/restore.md`.

- The ledger records account deletions, freezes and unfreezes, device
  removals, password changes, passkey removals, key wrap deletions (`wrap`),
  waitlist leaves, waitlist entries deleted after a bounced invite, the first
  view of the 12 words after a signup that skipped them, sign-outs of all
  sessions (`sessions`), email changes (`email`), the operator's invite
  revocations (`invite-revoked`) and the operator's suspensions of an account
  and their lifts (`suspend`, `unsuspend`). It records only internal IDs and
  times. Do not add an email address or a name.
- A deletion's line is written before its commit. When the commit fails and
  the account is still there, `purge-cancelled` cancels that line, and the
  replay purges the account only if a later deletion line names it. Known
  limit: a process stop between the append and the commit leaves the line, and
  the next replay purges that account although the database was not restored. A
  failed commit whose read-back cannot reach the database behaves the same way.
- A deletion holds its account (a per-account session advisory lock) from
  before its line until its commit is settled. A replay leaves a held account
  to the next replay and prints how many it left. A replay also reads the
  ledger again once it holds the row locks, so a `purge-cancelled` line already
  written keeps the account.
- Every other kind that goes through the server is held in
  `restore_ledger_held`, in the transaction of its change, and flushed to the
  file after the commit. A new kind must use the same path.
- An append and the replay cut an incomplete last line, with a log line. A last
  line with no newline that reads as a whole entry is refused and needs the
  operator (`docs/runbooks/restore.md`). A write that fails part way is cut
  back and reports nothing written.
- `hasalad account unfreeze` records its unfreeze in the ledger, with the
  same kind as the holder's. No command freezes an account as the operator
  yet. When you add one, record the freeze in the ledger.
- A line with only two fields is an account deletion. Each other event has a
  third field (its kind). Do not change the format of an existing kind. Old
  lines must stay readable.
- The replay applies an unfreeze too. A replay never leaves a holder-frozen
  account with no passkey and no password: it lifts that freeze and records
  an `account_unfrozen` event.
- The replay applies each account's latest `suspend` or `unsuspend` line
  only when the database has no `cli.account_suspend` or
  `cli.account_unsuspend` audit row for that account from that second or
  later.
- The ledger has times in whole seconds. The replay compares a database time
  with a ledger time at second precision.
- When you add a change that a restore must not undo, record it in the ledger
  and add its replay. The replay must be safe to run two times, and a replay
  on a database that was not restored must apply nothing.

- The reader skips a line of a kind it does not know, with a log line, and
  keeps it in the file. Parsing of each known kind stays strict: a malformed
  line fails the whole ledger.

> **WARNING:** Older `hasalad` builds fail on a kind they do not know. Then
> `hasala-purge-replay` fails and `hasalad` does not start. A build from before
> the event kinds (before branch `legal/accuracy-fixes`) fails on each line
> with a third field. A build from before `onboarding/w5-review-fixes` fails on
> each kind newer than itself (for example `phrase-seen`, `sessions`, `email`,
> `invite-revoked`, `wrap`, `suspend` and `unsuspend`). A build from before
> `hardening/ledger-and-limits` skips `sessions`, `email` and `invite-revoked`,
> so its replay does not apply them again. A build from before
> `security/server-lifecycle` skips `purge-cancelled`, so its replay purges an
> account whose deletion was cancelled. A build from before
> `hasalad account suspend` skips `suspend` and `unsuspend`, so its replay does
> not apply them again. Before you deploy one of these, copy the ledger file. Then,
> in this order: list the accounts whose latest deletion or `purge-cancelled`
> line is `purge-cancelled`; remove every deletion line of those accounts; remove
> all `purge-cancelled` lines; remove each other line the build cannot read.

### Rules for agents on this Mac

- Do not write code comments. (The owner set this rule to save tokens.) The
  comment lint enforces it. Refer to "Comments" above.
- Do not change the branch of the main checkout. Other agents use it. Do
  your work in your own worktree in `.claude/worktrees/`. Do not use
  `git stash`, because all worktrees share it.
- Do not use `git push --no-verify`. The pre-push hook must run on each push
  (refer to "Before a push"). If the hook refuses a push, correct the cause.
  Do not change or unset `core.hooksPath`, and do not install other hooks.
  The devShell installs the hook.
- Search only in specific paths. Do not search all of the home folder. A
  search in `~/Music` or the iCloud folder causes a macOS permission prompt.
- Start at most four agents that use a simulator at the same time. Each
  agent uses its own simulator and its own `-derivedDataPath`, and gives
  `-jobs 4` to `xcodebuild`. Shut down the simulator when you stop, and
  delete it when the work is complete. With more simulators, the Mac uses
  all of its memory and the UI tests fail on timeouts.
- The repository merges pull requests only with squash.

## Website

`web/` is the hasala.app marketing site and its public pages. The pages
`/privacy`, `/terms`, `/security` and `/support` come from
`docs/legal/*.md`. The site uses Astro with static output. The package
manager is Bun, from the same devShell.

From `web/`:

1. Run `bun install --frozen-lockfile` one time.
2. When you edit, run `bun run dev`.
3. Run `bun run typecheck` (TypeScript 7), `bun run check` (this is
   `astro check`) and `bun run test` (random order; refer to "Timers and
   tests").
4. Run `bun run build`. It writes `dist/` and then runs
   `scripts/check-dist.ts`. The build fails if one of these conditions
   occurs:
   - The CSP that all pages share does not include an inline script or
     style.
   - An element has a `style=""` attribute.
   - `/` loads more than 15 KB of JavaScript (gzip).
   - Web Analytics can run on a page with a code or a token in its address
     (refer to below).
   - A site built with a Turnstile site key starts `/joined` on its success
     card.
   - A legal page has a status that is not `draft` or `final`, or a `final`
     page has an `[[OWNER:` note anywhere except `draftNote`, front matter
     included. This check runs when the Astro config loads, so `bun run check`
     and `bun run dev` stop too.

### Third-party scripts

The CSP (`astro.config.mjs`) also lets Cloudflare Web Analytics run.
Cloudflare adds its beacon at the edge (it is not in `dist/`). The privacy
policy tells about it. No other third-party code is on the site, except
Turnstile in "api" mode.

Web Analytics records paths.

> **WARNING:** Do not let Web Analytics run on `/i`, `/i/*`, `/freeze` or
> `/waitlist/*`.

These controls keep Web Analytics off these pages:

- `public/_headers` gives them a CSP header. Its script-src and connect-src
  are the values of the page without Web Analytics. The build adds these
  values (`src/lib/csp-union.mjs`).
- `src/scripts/router.ts` always loads these pages fully.
- The pages remove their code or token from the address bar.

If you add a page with a code or a token in its address, do these steps:

1. Set `referrer="no-referrer"` on `Base`.
2. Add the page to `_headers`.
3. Add the page to the router.
4. For a page with a token, use `arriveAtLink` and `markLinkDone` in
   `web/src/lib/link-page.ts`, so a finished action stays finished after a
   reload.

### Local servers and Lighthouse

- To serve the build, use `bun run preview` (the Astro preview server) or
  `bun scripts/serve-dist.ts`. `serve-dist.ts` serves `dist/` on
  127.0.0.1:4321. It uses the `_headers`, the `_redirects`, the
  trailing-slash rules of production and gzip.
- `web/lighthouse/run.sh` runs Lighthouse CI on `/` (mobile and desktop) on
  that server. It must have Node and Chrome, thus it runs in CI (job
  `web-lighthouse`, one job for each preset).
  CI keeps the reports as a workflow artifact. The minimum scores are 0.9
  for performance, and 0.95 for accessibility, best practices and SEO.

### Settings

The PUBLIC_* settings (waitlist mode, API base, Turnstile site key) are in
`web/.env.example`. They are public. The build puts them in the output.

`PUBLIC_WAITLIST_MODE` has two values:

- `api` (the default). The invite form sends to the API. People also use
  this form to tell us about a bank that we do not read yet. The page shows
  "Check your email", with the step to confirm the address within 7 days.
  The request shows on the waitlist in `hasalad console`. Without script, in a
  build with a site key, `/joined` shows the error card, because such a post
  has no token and is refused. With script, in that build, `/joined` with no
  `?error` goes to `/#invite` (`location.replace`, `web/src/scripts/joined.ts`).
- `email` (use this only when the API does not operate). The form opens a
  prepared email to support@hasala.app. It sends nothing and does not load
  Turnstile. Without JavaScript, the form goes to `/joined`, which tells
  people to send us an email.

If you change to `email`, also add sentences to `docs/legal/privacy.md`
("Asking for an invite") and `docs/legal/support.md` (how to ask for and
leave the waitlist). These sentences must say that we do sign-ups by email.

### Legal pages and licences

When the front matter of a legal page says `status: "draft"`, the page is
`noindex` and it is not in the sitemap. Before you change this status,
resolve all `[[OWNER: ...]]` notes.

`/licenses` shows the third-party code and fonts that the built site
contains (`web/src/data/licenses.ts`). When a new dependency goes into
`dist/`, update this file and `NOTICE`.

### Deployment

The site is Workers Static Assets on the `hasala-aasa` Worker, on the zone
route `hasala.app/*` (`web/wrangler.jsonc`). Cloudflare deploys it from
GitHub with Workers Builds (the Git integration of the Worker). The owner set
it up in the Cloudflare dashboard. There is no token in GitHub. The root
directory is `web`. The build command is
`bun install --frozen-lockfile && bun run build`. Thus the dist checks are a
gate for each deployment.

- Each branch except `main` gets a preview URL (on `workers.dev`, behind
  Cloudflare Access). Cloudflare puts the URL on the pull request. Examine
  the change there.
- A push to `main` deploys hasala.app. Usually, this push is the merge of a
  pull request. Thus a merge is a deployment to production. Only the owner
  can decide to merge. Cloudflare builds on the push. It does not wait for
  GitHub CI.
- After a production deployment, run `web/scripts/verify-live.sh`. It
  examines the live site (refer to the list below).

### Manual deployment

You can do a manual deployment from any machine. An agent can do it only with
the approval of the owner for that deployment.

1. In a clean checkout, check out the commit that you will ship (usually
   `main`). Go into the devShell.
2. In `web/`, run `bun install --frozen-lockfile`. Then run `bun run deploy`.
   This runs `bun run build` first (thus the CSP and JS-budget checks are a
   gate). Then it runs the wrangler version in `package.json`, with the Node
   of the devShell. `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` must
   come from the environment. Do not put them in a file in this repository.
3. Examine the live site. `web/scripts/verify-live.sh` does all the checks
   that follow:
   - `curl -sI https://hasala.app/`: 200, with `strict-transport-security`,
     `permissions-policy` and one `content-security-policy` header
     (`frame-ancestors 'none'`).
   - `curl -s https://hasala.app/ | grep -c 'http-equiv="content-security-policy"'`: 1.
   - `curl -sI https://hasala.app/privacy`: 200. `/privacy/` must redirect to
     `/privacy`.
   - `curl -sI https://hasala.app/i/test`: 200, `cache-control: no-store` and
     one `referrer-policy: no-referrer`.
   - `curl -s -D- -o /dev/null https://hasala.app/i/test | grep -i '^content-security-policy'`:
     one line, with `script-src`, `connect-src` and `frame-ancestors 'none'`,
     and without `cloudflareinsights`. (The `<meta>` of the page has
     `cloudflareinsights`, but the browser applies the two policies, thus Web
     Analytics cannot run.) Do the same check for `/freeze` and
     `/waitlist/confirm`.
   - `curl -sI https://hasala.app/.well-known/apple-app-site-association`: 200
     (no redirect), `content-type: application/json`.
   - `curl -sI https://hasala.app/testflight`: 302 to
     `https://apps.apple.com/app/testflight/id899247664` (the TestFlight
     link in our emails).
   - `curl -sI https://hasala.app/no-such-page`: 404.

## Decisions (2026-10-11)

- **Native Swift client.** It must agree fully with the Paper design. The
  ledgerd TypeScript client core was **ported** to Swift (no JavaScriptCore).
  The conformance fixtures prove that the port is correct.
- **The server is blind.** The phone encrypts each op before it uploads it.
  The server examines only the framing, the position and the hash chain. It
  **does not accept plaintext**. Do not add a feature that makes the server
  read a transaction, an amount, a merchant or an email.
- **Transactions come from Gmail. The phone reads Gmail.** The OAuth tokens
  are in the Keychain of the device. The server only relays Gmail Pub/Sub
  change notices (`emailAddress` and `historyId`) as APNs wakes that contain
  no data. Do not put raw bank email in the op log. Keep only the Gmail
  message id and the parsed fields. Email forwarding and SMTP ingest are not
  used in this version.
- **Transactions also come from Outlook (2026-10-20). The phone reads it.**
  Only personal Microsoft accounts (`consumers`), Microsoft Graph v1.0, no
  MSAL. The phone lists the Inbox with a `$filter` on the known bank sender
  addresses (`OutlookSenders.known`), with immutable ids. A message is the
  bank's only when its `From` is a known sender, it is in the Inbox and its
  domain publishes DMARC `p=reject`; else it goes to Review. Junk waits for
  review, and Deleted Items is left out. The server holds no Microsoft token
  and does not call Graph. It relays Graph notices as content-free wakes and
  keeps only the SHA-256 of each link's `clientState`. Refer to
  `docs/decisions/outlook-mailbox.md` and
  `docs/decisions/outlook-trust-runbook.md`.
- **Transactions also come from bank texts (2026-10-26). The phone reads
  them.** The person makes one Shortcuts automation (Message Contains ".", no
  sender, Run Immediately, Hasala › Add bank text); Shortcuts needs a sender or
  a phrase, and every DIB payment text has a full stop in its amount. It hands
  each such incoming text to the app on the phone. An account uses bank email or bank texts, not both: texts work
  only while the account has no mailbox link, on every device. If an iPhone has
  seen the automation run, a mailbox disconnect on it says so. A mailbox connect
  on an iPhone clears its automation last-run time, so only a run since then
  counts, including runs before the first unlock that came after the connect. The phone keeps
  only payment texts and drops all other texts at once, with no storage; when
  it is not sure, a text with a payment shape goes to Review. Nothing sends a
  text off the phone, and hasalad never sees one. Do not put a raw text in the
  op log. The text key is an HMAC under a secret that stays on the device, and
  a key never drops a text (a repeat is a held probable copy). An iPhone authors
  at most 200 automation texts a day; over that a text fails with a message and
  needs a paste. A text from the
  automation files with no review when the account has no mailbox link, its
  fields were read, and an SMS template read it or the two readers agree on
  amount, currency and direction (each at 0.8 or more, as for mail). There is
  no sender check and no card check (2026-10-29). Held hits, transfer partners,
  marked texts, a repeat of a text in the same minute, a text with a mail twin,
  a text of the same payment as a nearby text row that has no bank or was read
  another way, a reader debit beside a transfer text, a reading whose only
  direction word is ambiguous ("transfer", "sent") or that moves money between
  two of the person's own accounts, and a text that names a standing
  instruction, a clearing or an investment account wait in Review, and a paste
  always does. Apple's on-device
  model does not read texts. Learned text layouts (from bank senders and from
  texts with no sender) stay in memory only. A text row uses `entry_method: mailbox` with no `gates.ar`,
  `provenance` or `dedupe`. A mail that may repeat a text row's payment waits
  in Review and never files itself (D10). On iOS 27 the app offers the automation
  ready-made through an iCloud link (`BankTexts.automationLink`), and the person turns it
  on. Refer to `docs/decisions/bank-texts.md`.
- **No card or account linking (2026-10-29).** No code path writes
  `card_linked` or makes an account from a card (texts, Gmail, Outlook). Mail
  files with a confirmed or unconfirmed recipient (a mismatch never files) and
  has no card gate. The fold still reads the `card_linked` and `account_set`
  ops of older builds. Refer to `docs/decisions/filing-without-cards.md`.
- **Past email on connect (2026-10-31; proposed, the owner confirms in review).** A
  connect asks: import past email (the default, the existing scan: 90 days, 365 after a long
  gap) or only new email. Only new email keeps `read_from_ms` on the device, as the floor of
  the listing, and Bank alerts offers the import later. A reconnect is not asked. A takeover
  by a second iPhone is not asked: it reads only new email and catches up from the newest mail row. Refer
  to `docs/decisions/past-mail-choice.md`.
- **Categorization occurs on the device**, in this sequence: user rules, then
  the UAE merchant dictionary in the app, then the person's last pick for
  that merchant group and direction (`LastPick`: the newest filed row they
  sorted themselves into one category, source `user`, not split; a
  suggestion only, it never files a row, and a debit pick keeps the models
  from being asked about that group), then Apple Foundation Models (only
  for merchants in Latin script; it cannot read Arabic), then the review
  queue.
- **Merchant suggestions (2026-10-20) are the one exception.** They are opt-in
  and off by default, and each device has its own switch. With the switch on,
  when rules and the dictionary give no category and the person has no
  last pick for that merchant group's debits (a pick on a credit, or a split
  row, does not count), the phone sends one merchant string and the built-in category names
  to Clef (Workers AI) first. Apple's model is the fallback. The phone calls the
  `infra/assist/` Worker directly. That Worker has no account identity and
  stores and logs nothing. hasalad never sees these requests. A suggestion
  does not file a row (`needs_review` stays true). There is one exception:
  "Sort automatically", a second opt-in. With it, a Clef answer at or above
  the auto-file threshold (0.7, margin 0.4; 2026-10-29) files the row with
  `needs_review: false`. Apple's model never files a row
  (`ModelTier.autoConfirm = false`). With the switch on, Hasala works
  through what waits in Review by itself while the app is open
  (2026-10-23, `BacklogSorter.ensure()`), still one name per request,
  within the per-device day cap. Do not send other data
  through this path: no amount, date, card, bank, custom category name or
  email. Refer to `docs/decisions/cloud-suggestions.md`.
- **Sorting rework and rebuild (2026-10-23)**: Review shows one card per payment. The merchant group
  (`MerchantGroup.key`, from the raw merchant and the dictionary only) stays behind the
  scenes. A rule comes only
  from "Always use it" (off by default). It also files every payment of that merchant
  group and direction whose spelling the rule holds (at most 8 exact patterns), in every
  month, except the ones the person sorted (`RuleReach.ruled`); no rule is made after
  repeated filings. The pick sheet always starts from a bucket, and its New category row
  adds a category and sorts the card in one atomic edit (`.addCategoryAndSort`). The app
  has no **Not this** and writes no new rejections. The op
  `merchant_category_rejected` (from #182) stays readable and travels alone in its wire
  blob; rejections already in the log apply after the model's answer, so the Cloudflare
  request does not change. Trust on a phone may only raise the auto-file bar. Refer to
  `docs/decisions/sorting-rework.md`. The crowd merchant list is a proposal only
  (`docs/decisions/crowd-merchant-list.md`).
- **Template-free reading (2026-10-23; decided, app work pending)**: templates will read
  first. When no template reads a mail, general rules and the sender's layouts learned
  on the phone will read it, with promo lines removed. Every mail of a sender, template
  hits included, trains its layouts, and they persist on the phone. A row will file with
  no review only with today's trust gates and a template hit or the two readers'
  agreement on amount, currency and direction (each reader's confidence 0.8 or more,
  and no direction that rests only on transfer or sent words); otherwise
  Review is prefilled. Pending transfer notices are to be disregarded. When a mail shows
  AED and a foreign amount, the AED amount is to count. The app is to merge DIB's
  transfer notice and debit alert for one movement without the person; today it still
  flags the pair in Review. Learned layouts stay on the phone. `ios/tools/extract-bench`
  measures the readers. Refer to `docs/decisions/template-free-reading.md`.
- **Auth**: passkeys (RP ID `hasala.app`) and a 12-word recovery phrase;
  invite codes; a WebAuthn step-up for each operation that changes auth,
  keys or mailboxes.
- **Sign-up mode (2026-12-10; proposed, the owner confirms in review)**:
  `HASALA_SIGNUP` (Nix `services.hasala.signup`) is `invite` (the default,
  each account needs an invite code) or `open` (no code is needed; a code that
  is sent is still checked and redeemed, so review invites still work).
  `open` stops a sign-up with no code at `HASALA_SIGNUP_MAX_ACCOUNTS`
  accounts (default 100), with HTTP 403 `signup_full`; the count and the
  insert hold a transaction lock. `/api/v1/meta` reports `"signup"`. The app
  skips the code step in `open` mode, offers **I have an invite code**, and
  shows the invite flow when it cannot read the mode. Refer to
  `docs/decisions/signup-mode.md`.
- **Recovery phrase (2026-10-15, amended 2026-10-22)**: no word check. The
  invariant is "nothing is published before the words were shown to the
  person". A passkey signup with PRF and a synced passkey may publish first
  and show the 12 words later; their first view goes in the restore ledger
  (`phrase-seen`). Refer to `docs/decisions/recovery-phrase-no-quiz.md`.
- **Recurring items (2026-10-21)**: a recurring item is a `bill` in the code.
  There is no new op type: `bill_set` gains optional keys that older builds
  ignore. Matching and detection are computed from the log on each device and
  are not written as ops. Salary's "Last work day" payday (2026-11-25) is an optional
  key of `income_source_set`, `payday_last_working_day`. Refer to
  `docs/decisions/recurring-items.md`.
- **Op version ceiling (2026-10-31)**: a next-version row stops sync only when
  `/meta` reports that a shipped build writes that version. Raise
  `OpVersionCeiling` and deploy `hasalad` before a build that writes a new
  schema. Refer to `docs/decisions/op-version-ceiling.md`.
- **Writer checkpoints (2026-11-11)**: the beta writes no `writer_checkpoint`
  ops, and I11 is not checked. Each device pins its own chain and every writer
  chain it reads. Checkpoints come later, with a written rule for the cadence
  and for what a mismatch does. Refer to
  `docs/decisions/sync-writer-checkpoints.md`.
- **Operator console (2026-11-25)**: the minimal console is the scope for the
  beta. Account actions, the audit log and a mail retry go through the
  `hasalad` command line, not a console screen. Refer to
  `docs/decisions/console-scope.md`.
- **HasalaKit layout (2026-11-25)**: `LedgerEdit`, `LedgerStore` and the other
  contract types stay in `HasalaModels`. There is no `HasalaContracts` module.
  Refer to `docs/decisions/code/ios-hasalakit-to-tests.md`.
- **TestFlight invitations (2026-11-25)**: the operator adds each invited
  tester to the TestFlight beta by hand. The server has no App Store Connect
  automation, no `HASALA_TESTFLIGHT_MODE` and no `services.hasala.asc`
  options. Refer to `docs/decisions/testflight-manual.md`.
- **Transaction currency (2026-11-27; proposed, the owner confirms in review)**: the
  transaction sheet can change a row's currency, because many bank texts have no currency
  mark. The choices are AED and the currencies with a set rate. The amount is not changed
  (every currency is stored in hundredths); only the home amount is computed again. The
  two rows of a held copy and of an open same-purchase question, rows counted once, rows
  with a stated home amount and rows with no currency (unparsed) are not offered. There is no memory for a merchant and no new op type: the edit is
  `txn_edited` with only `currency`, which older builds already fold. Refer to
  `docs/decisions/transaction-currency.md`.
- **Outbound mail**: Cloudflare Email Service.
- **Hosting (QA)**: the QA host, behind Cloudflare Tunnel. hasalad listens
  only on loopback. It has no TLS code.
- The bundle ID is `app.hasala.ios`. The Google OAuth consent is production
  and not verified (100 users or fewer).

## Core principles (from ledgerd; do not break them)

- The op log is append-only. The server does not validate its payload. The
  code that writes ops has the highest risk in the repository.
- Money is integer minor units (fils). Do not use a float for money.
- Push payloads contain no data.
- Do not drop data silently. Mail that the app cannot parse or verify goes to
  review.
- Secrets come from the environment or the Keychain. Do not put secrets in
  configuration files or in the bundle.
- There are two Postgres roles: `*_migrate` owns the schema, `*_runtime`
  operates the server.

## Design source of truth

The UI source of truth is a private Paper design file. This repository does
not have a link to it.

## Security

Keep security reviews private until all their findings are closed. Close all
findings before a tester who is not a developer installs a build. Send
vulnerability reports to security@hasala.app. Do not open a public issue.

## Licence

The source is available under the Functional Source License, Version 1.1,
ALv2 Future License (`LICENSE.md`). Each version becomes Apache-2.0 two years
after its release. The license does not include the name and the marks
(`TRADEMARKS.md`). During the beta, the project does not accept contributions
from other persons (`CONTRIBUTING.md`). The third-party notices are in
`NOTICE` and `LICENSES/`.
