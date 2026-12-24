# CLAUDE.md

Guidance for AI assistants working in this repository.
`AGENTS.md` is a symlink to this file — edit `CLAUDE.md` and keep the symlink.

## What Hasala Is

Hasala (حصّالة) is a small-scale, private iOS budget app for friends and family
in the UAE. It is **not** a production enterprise product — keep changes simple,
pragmatic, and low-friction. Avoid adding heavy process, meta-tests, or complex
CI machinery.

This GitHub repository is **public**, so preventing leaks of secrets or real
bank messages is the one strict guard we keep everywhere.

## Layout

| Path | Contents |
| --- | --- |
| `ios/` | Native SwiftUI app (`Hasala/`), widgets (`HasalaWidgets/`), client core package (`HasalaCore/`), and design system / read models / Maya mock (`HasalaKit/`). |
| `server/` | Go server `hasalad` (`github.com/salehtl/hasala/server`) backed by PostgreSQL. Stores encrypted op logs and relays content-free push wakes. |
| `server/oracle/` | Frozen `ledgerd` v1 Go reference module (not imported by `server/`, kept only for historical reference). |
| `spec/` | TLA+ models checked by TLC. `spec/sync/` models phones syncing through the server (`scripts/test.sh tla`; see its README). |
| `conformance/` | Shared Go/Swift test fixtures. Nine golden sets are owned by Swift tests (`HASALA_UPDATE_GOLDEN=1`; see `conformance/README.md`). |
| `infra/qa/` | NixOS deployment module (`nixosModules.hasala`) for the host running `hasalad`, Postgres 17, Cloudflare Tunnel, and encrypted backups. Do not put real hostnames, addresses, or credentials here. |
| `infra/assist/` | Stateless Cloudflare Worker (TypeScript/Bun) for opt-in Clef merchant category suggestions. Stores and logs nothing. |
| `web/` | Static Astro + Bun website (`hasala.app`), including `/privacy`, `/terms`, `/security`, `/support` from `docs/legal/`. |
| `docs/` | Architecture decisions (`docs/decisions/`), legal pages (`docs/legal/`), and ops runbooks (`docs/runbooks/`). Check `docs/decisions/` before changing a feature area. |

## How the Code Fits Together

The phone does all reading, parsing, categorization, and writing of money data.
The server is blind: it stores sealed op frames and relays content-free wakes.

- **Phone (`ios/HasalaCore/Sources/HasalaCore/`):**
  1. `Mailbox/` reads Gmail (`GmailProvider`), Outlook (`OutlookProvider`), and bank texts (`Mailbox/Texts/`). `Mail/` verifies bank origin.
  2. `Brokers/` fetches and parses the Interactive Brokers Flex report (`FlexClient`, `FlexStatementParser`); the app's `Live/Brokers/` maps it to a `broker_statement` op. Manual holdings are `holding_set` and `holding_event` ops (`docs/decisions/investments.md`).
  3. `Norm/`, `Template/`, and `Extract/` normalize MIME and extract transaction fields.
  4. `Categorize/` and `Cloud/` pick a category.
  5. `Domain/Author/` writes ops into `Store/` (`LedgerStore`) and `Outbox/`.
  6. `Sync/` seals/uploads frames (`Wire/`, `Crypto/`) and pulls remote frames; `Replay/` and `Projection/` build read models for `HasalaKit/Sources/HasalaModels`.
  7. In the owner's account only, the app's `Live/Dashboard/` sends the sorted transactions (`DashboardExport` in `HasalaModels`) to the owner's own dashboard.
- **Server (`server/internal/`):** `api` (HTTP routes), `oplog` (sealed frames & hash chains), `gmailpush`/`outlookpush`/`pushv2` (content-free APNs wakes), `auth`/`authkeys`/`keyproto`/`accounts` (passkeys, recovery, accounts), `mail`/`mailq` (outbound mail), and `purgeledger` (restore ledger).

## Privacy & Leak Prevention (Non-Negotiable)

Because this repo is public:

- **Never commit secrets or real bank data:** No real bank emails (`.eml`), SMS alerts, broker reports, account/card numbers (even masked), real names, amounts, dates, tokens or credentials. Always use synthetic fixtures. Real bank fixtures live in the private repo `salehtl/hasala-fixtures` (opt-in via `HASALA_PRIVATE_FIXTURES` + `private-fixtures.lock`).
- **Do not widen `.gitleaks.toml`** to let real secrets through.
- **Leak guard runs on every push:** `.githooks/pre-push` runs `scripts/check-leaks.sh` (real-mail/private-fixture fence, a broker fence for Interactive Brokers account IDs and Flex tokens, and `gitleaks`, ~1s). `.github/workflows/secrets.yml` runs the same check on GitHub as a passive backup. Do not bypass the hook with `git push --no-verify`.
- **Keep privacy fences passing:**
  - `server/cmd/hasalad/fence_test.go` verifies `hasalad` cannot contact Gmail, Graph, mail OAuth endpoints, or Interactive Brokers (`interactivebrokers.com`).
  - `infra/assist` fence test verifies the worker has no storage bindings, no `console.` logging, and no AI Gateway.
  - On `web/`, never allow Cloudflare Web Analytics on token/code pages (`/i`, `/i/*`, `/freeze`, `/waitlist/*`).

## Development Workflow & Testing

Development is **local-first**. Direct pushes to `main` are allowed (no merge queue, no slow cloud CI). Normal code comments are welcome wherever they clarify intent.

All local tools (Go, Postgres 17, Bun, gitleaks, xcodegen, etc.) come from `flake.nix`. Run `direnv allow` once; `scripts/test.sh` will automatically enter `direnv` if tools aren't on `PATH`.

### Quick test commands

```bash
# Run the full local suite (leaks, Go server, iOS packages, assist worker, web)
scripts/test.sh

# Or run just what you're working on:
scripts/test.sh leaks      # real-mail fence + gitleaks
scripts/test.sh go         # Go server tests (starts temp Postgres, includes TestFence)
scripts/test.sh ios        # template sync check + HasalaCore & HasalaKit swift tests
scripts/test.sh app        # full Xcode simulator HasalaTests & HasalaUITests
scripts/test.sh assist     # Cloudflare assist worker tests + privacy fence
scripts/test.sh web        # Astro unit tests + production build (CSP & JS-budget checks)
scripts/test.sh tla        # TLC model check of the sync protocol (spec/sync)
```

Or run tools directly while iterating:
- **Go:** `cd server && go test ./internal/oplog` (starts a temporary local Postgres automatically via `internal/pgtest`).
- **Swift packages:** `swift test --package-path ios/HasalaCore` or `swift test --package-path ios/HasalaKit`.
- **Xcode app:** Open `ios/Hasala.xcodeproj` and hit `Cmd+U`, or run `scripts/test.sh app`.
- **Assist / Web:** `cd infra/assist && bun test` or `cd web && bun run dev` / `bun run test` / `bun run build`.
- **Formatting (optional):** `nix fmt` formats Go, Nix, and TS/JS.

### Useful project commands

- **Xcode project:** Do not hand-edit `Hasala.xcodeproj`; edit `ios/project.yml` and run `ios/scripts/generate-project.sh` (uses XcodeGen 2.46.0 from the flake).
- **Seed templates:** After editing `server/internal/tmpl/seed/*.json`, run `swift ios/tools/templates/sync.swift` to sync iOS resources and `TemplatesManifest.swift`.
- **Design tokens:** After updating `design/tokens/paper-tokens.json`, run `swift ios/tools/tokens/generate.swift`.
- **TestFlight archive & upload:** `ios/scripts/archive.sh` (validates privacy manifest, bundle contents, and API version ceiling) and `ios/scripts/upload.sh` (reads App Store Connect credentials from `ASC_*` env vars).
- **Website deploy:** Pushing to `main` triggers Cloudflare Workers Builds on `web/` (`bun install --frozen-lockfile && bun run build`). `web/scripts/verify-live.sh` checks live headers/CSP.
- **NixOS server build:** `nix build .#hasalad` (module is `nixosModules.hasala` in `infra/qa/nix/module.nix`).

## Core Invariants (Do Not Break)

- **Server is blind:** The phone encrypts ops before upload; `hasalad` never reads plaintext transactions, amounts, merchants, holdings, or emails, and never contacts Interactive Brokers.
- **Append-only op log:** `hasalad` validates only framing, position, and hash chain. Op-authoring code carries the highest risk — keep backwards compatibility with existing ops and `HASALA_MIN_IOS_BUILD` / `OpVersionCeiling` (`docs/decisions/op-version-ceiling.md`).
- **Money is integer minor units (fils):** Never use floats for money. Investment units and prices are integer millionths (`*_micro`, products in `Int128`), never floats either.
- **Push notifications are content-free:** APNs wakes carry no transaction or message data.
- **Never drop data silently:** Bank mail or SMS that cannot be confidently parsed/verified goes to the Review queue.
- **Device-only mail & SMS:** Gmail, Outlook (personal Microsoft Graph), and Shortcuts bank texts stay on the phone. Raw emails/texts never go into the op log.
- **Device-only broker reports:** The phone fetches the Interactive Brokers Flex report itself (`Brokers/`: one fixed host, no redirects). The Flex token and query ID live only in this iPhone's Keychain, never sync, and go only to Interactive Brokers. The report, the account ID and the holder's name never go into the op log, a log line or a fixture.
- **Dashboard link for the owner's account only:** Every build carries the address of the owner's own dashboard, sealed for their account (`HASALA_DASHBOARD_SEAL`; `DashboardSeal` opens it with the signed-in account's id). There, and once turned on in Profile, the phone sends its sorted transactions, not sealed, straight to that dashboard, never through `hasalad`. No other account has the row. Never commit the address in the clear or the owner's account id. Beta App Review is told about it (`docs/decisions/dashboard-export.md`).
- **Categorization order:** User rules → UAE merchant dictionary → user's last pick → opt-in Clef via `infra/assist` (sends only one merchant string + built-in category names, nothing else) → Apple Foundation Models (Latin script) → Review queue.
- **Two Postgres roles:** `hasala_migrate` owns schema migrations; `hasala_runtime` runs the server.
- **Restore ledger:** Account deletions, freezes, suspensions, and key/auth changes that a backup restore must not undo are appended to `purgeledger` (`docs/runbooks/restore.md`).
- **Debug vs Release iOS surface:** Debug builds support the Maya mock (`-HasalaScenario maya`); Release builds strip `HasalaMocks` and gate unfinished UI behind `BuildSurface`.
- **Sign-up mode:** `HASALA_SIGNUP` is `invite` (default) or `open` (capped by `HASALA_SIGNUP_MAX_ACCOUNTS`; see `docs/decisions/signup-mode.md`).
- **Secrets:** Always from environment variables or iOS Keychain — never committed or bundled.

## Mac Agent Tips

- Avoid searching the entire home directory (searching `~/Music` or iCloud triggers macOS permission prompts).
- If running iOS Simulator tests via `xcodebuild`, pass `-jobs 4` and shut down simulators when finished to keep Mac memory healthy.
