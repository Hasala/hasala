#!/usr/bin/env bash
set -euo pipefail

# Simple local test runner for Hasala.
# Usage: scripts/test.sh [all | leaks | go | ios | app | assist | web | tla]...
# Default target is "all" (leaks, go, ios, assist, web, tla).

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
	sed -n '4,6p' "$0" | sed 's/^# \{0,1\}//'
	echo "Targets:"
	echo "  all     leaks, go, ios, assist, web, tla (default)"
	echo "  leaks   Real-mail/private-fixture fence + gitleaks"
	echo "  go      Go server tests (includes server privacy TestFence)"
	echo "  ios     Swift tests for HasalaCore & HasalaKit (+ template sync check)"
	echo "  app     Full Xcode simulator tests (HasalaTests & HasalaUITests)"
	echo "  assist  Cloudflare assist worker tests (includes zero-log/storage fence)"
	echo "  web     Astro website unit tests + build (CSP & JS-budget checks)"
	echo "  tla     TLC model check of the sync protocol (spec/sync)"
	exit 0
fi

TARGETS=("$@")
if ((${#TARGETS[@]} == 0)); then
	TARGETS=(all)
fi

# Re-exec inside direnv if we are missing devShell tools and haven't entered yet.
if [[ -z "${HASALA_TEST_IN_DEVSHELL:-}" ]] && command -v direnv >/dev/null 2>&1; then
	need_devshell=0
	for tool in go bun gitleaks initdb tlc; do
		if ! command -v "$tool" >/dev/null 2>&1; then
			need_devshell=1
			break
		fi
	done
	if ((need_devshell)); then
		export HASALA_TEST_IN_DEVSHELL=1
		exec env DIRENV_LOG_FORMAT="" direnv exec "$ROOT" "$0" "${TARGETS[@]}"
	fi
fi

step() { printf '\n==> %s\n' "$*"; }

run_leaks() {
	step "leaks (real-mail fence + gitleaks)"
	"$ROOT/scripts/check-leaks.sh"
}

run_go() {
	step "go (server tests + privacy fences)"
	(
		pg_stop=""
		pg_log="$(mktemp "${TMPDIR:-/tmp}/hasala-pg.XXXXXX")"
		cleanup_pg() {
			local rc=$?
			if [[ -n "$pg_stop" && -x "$pg_stop" ]]; then
				"$pg_stop" || true
			fi
			if ((rc != 0)) && [[ -s "$pg_log" ]]; then
				echo "postgres log:" >&2
				cat "$pg_log" >&2
			fi
			rm -f "$pg_log"
		}
		trap cleanup_pg EXIT INT TERM

		cd "$ROOT/server"
		if [[ -z "${HASALA_TEST_POSTGRES_URL:-}" ]]; then
			boot_out="$(go run ./internal/pgtest/cmd/boot -owner "$$" 2>"$pg_log")" || {
				cat "$pg_log" >&2
				exit 1
			}
			eval "$boot_out"
			pg_stop="${PG_STOP:-}"
			export HASALA_TEST_POSTGRES_URL
		fi
		go test ./...
	)
}

run_ios() {
	if [[ "$(uname -s)" != Darwin ]]; then
		step "ios (skipped: macOS only)"
		return 0
	fi
	step "ios (template sync + HasalaCore + HasalaKit)"
	local bundled="$ROOT/ios/HasalaCore/Sources/HasalaCore/Resources/templates"
	local seed="$ROOT/server/internal/tmpl/seed"
	if [[ "$(cd "$bundled" && ls -1 ./*.json)" != "$(cd "$seed" && ls -1 ./*.json)" ]]; then
		echo "Bundled templates differ from server/internal/tmpl/seed; run: swift ios/tools/templates/sync.swift" >&2
		exit 1
	fi
	for f in "$seed"/*.json; do
		if ! cmp -s "$f" "$bundled/${f##*/}"; then
			echo "${f##*/} differs from server/internal/tmpl/seed; run: swift ios/tools/templates/sync.swift" >&2
			exit 1
		fi
	done
	"$ROOT/scripts/check-templates-manifest.sh"
	swift test --package-path "$ROOT/ios/HasalaCore"
	swift test --package-path "$ROOT/ios/HasalaKit"
}

run_app() {
	if [[ "$(uname -s)" != Darwin ]]; then
		step "app (skipped: macOS only)"
		return 0
	fi
	local sim="${SIMULATOR:-iPhone 17}"
	step "app (xcodebuild test on $sim)"
	xcodebuild test \
		-project "$ROOT/ios/Hasala.xcodeproj" \
		-scheme Hasala \
		-destination "platform=iOS Simulator,name=$sim"
}

run_assist() {
	step "assist (Cloudflare worker tests + privacy fence)"
	(
		cd "$ROOT/infra/assist"
		[[ -d node_modules ]] || bun install --frozen-lockfile
		bun test
	)
}

run_web() {
	step "web (Astro tests + build)"
	(
		cd "$ROOT/web"
		[[ -d node_modules ]] || bun install --frozen-lockfile
		bun run test
		bun run build
	)
}

run_tla() {
	step "tla (sync protocol model, spec/sync)"
	(
		cd "$ROOT/spec"
		meta="$(mktemp -d "${TMPDIR:-/tmp}/hasala-tlc.XXXXXX")"
		trap 'rm -rf "$meta"' EXIT
		for cfg in Sync Restore; do
			out="$(tlc -deadlock -workers auto -config "sync/$cfg.cfg" -metadir "$meta/$cfg" sync/Sync.tla 2>&1)" || true
			if ! grep -q "Model checking completed. No error has been found." <<<"$out"; then
				echo "$out" | tail -60
				exit 1
			fi
			echo "$cfg: $(grep -E "distinct states found, 0 states left" <<<"$out" | tail -1)"
		done
	)
}

for target in "${TARGETS[@]}"; do
	case "$target" in
	all)
		run_leaks
		run_go
		run_ios
		run_assist
		run_web
		run_tla
		;;
	leaks) run_leaks ;;
	go) run_go ;;
	ios) run_ios ;;
	app) run_app ;;
	assist) run_assist ;;
	web) run_web ;;
	tla) run_tla ;;
	*)
		echo "test.sh: unknown target '$target' (try: all, leaks, go, ios, app, assist, web, tla)" >&2
		exit 2
		;;
	esac
done

printf '\nAll requested checks passed.\n'
