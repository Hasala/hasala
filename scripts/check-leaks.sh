#!/usr/bin/env bash
set -euo pipefail

# Checks that no real bank mail, private fixtures, broker tokens or secrets are in the public repo.
# Usage:
#   scripts/check-leaks.sh                  Run real-mail and broker fences + gitleaks on HEAD
#   scripts/check-leaks.sh --fence-only     Run only the real-mail / private-fixture / broker fences
#   scripts/check-leaks.sh --log-opts OPTS  Run fence + gitleaks with custom git log opts

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FENCE_ONLY=0
LOG_OPTS="HEAD"
SKIP_GITLEAKS=0

while (($# > 0)); do
	case "$1" in
	--fence-only)
		FENCE_ONLY=1
		shift
		;;
	--log-opts)
		LOG_OPTS="${2:-}"
		if [[ -z "$LOG_OPTS" ]]; then
			echo "check-leaks: --log-opts requires a value" >&2
			exit 2
		fi
		shift 2
		;;
	--skip-gitleaks)
		SKIP_GITLEAKS=1
		shift
		;;
	-h | --help)
		sed -n '4,8p' "$0" | sed 's/^# \{0,1\}//'
		exit 0
		;;
	*)
		echo "check-leaks: unknown argument: $1" >&2
		exit 2
		;;
	esac
done

fence_scan() {
	local path
	while IFS= read -r -d '' path; do
		if [[ -e "$path" || -L "$path" ]]; then
			printf '%s\0' "$path"
		fi
	done | xargs -0 grep -lE -e "$1" -- /dev/null 2>&1 || true
}

leaked="$(
	cd "$ROOT"
	{
		find conformance/normalizer -type f ! -name edge-cases.json ! -name charset-tables.ts ! -name '.*' || true
		find conformance/templates -type f -name 'corpus-*' || true
		find conformance/templates/eml -type f || true
		find conformance/templates/sms -type f ! -name 'synthetic-*' ! -name '.*' || true
		find conformance -type f \( -ipath 'conformance/*sms*/*' -o -ipath 'conformance/*text*/*' \) \
			! -name 'synthetic-*' ! -name README.md ! -name '.*' || true
		find conformance/templates -path conformance/templates/sms -prune -o -type f ! -name '.*' -print0 |
			fence_scan '\\?"channel\\?"[[:space:]]*:[[:space:]]*\\?"sms\\?"' || true
		{
			find conformance -type f ! -name '.*' -print0 || true
			git ls-files -z -co --exclude-standard -- '*.json' '*.jsonl' '*.csv' '*.txt' || true
		} | fence_scan '\\?"note\\?"[[:space:]]*:[[:space:]]*\\?"PRIVATE:'
		{
			find conformance -type f ! -name 'synthetic-*' ! -name '.*' -print0 || true
			git ls-files -z -co --exclude-standard -- '*.json' '*.jsonl' '*.csv' '*.txt' || true
		} | { grep -azv '/synthetic-[^/]*$' || true; } |
			fence_scan '\\?"read_by\\?"[[:space:]]*:|\\?"sender\\?"[[:space:]]*:[[:space:]]*\\?"DIB-SMS\\?"|^DIB-SMS,|,DIB-SMS(,|$)'
		find server/internal/origin/testdata -type f ! -name dns.json ! -name '.*' || true
		find server/internal/tmpl/seed/testdata -type f ! -name '.*' || true
		git ls-files -co --exclude-standard -- ':(icase)*.eml' || true
	} 2>/dev/null | sort -u
)"

if [[ -n "$leaked" ]]; then
	echo "check-leaks: real bank mail or private fixtures found in public tree (keep in salehtl/hasala-fixtures):" >&2
	echo "$leaked" >&2
	exit 1
fi

unread="$(cd "$ROOT" && find conformance/templates/sms -mindepth 2 -type f ! -name '.*' 2>/dev/null | sort)"
if [[ -n "$unread" ]]; then
	echo "check-leaks: move SMS cases out of subdirectories into conformance/templates/sms:" >&2
	echo "$unread" >&2
	exit 1
fi

echo "check-leaks: real-mail fence ok"

# Interactive Brokers. A pasted Flex report names the account (accountId="U..."), and a Flex
# token is a run of digits that gitleaks lets through. Synthetic values only: an account ID of
# one or two letters and zeros (U0000000), a token of one repeated digit. Checks tracked and
# untracked files. Prints file names only, never what matched: this repo's CI logs are public.
broker_fence() {
	local path found
	while IFS= read -r path; do
		[[ -n "$path" ]] || continue
		found="$(grep -aohE -e "$1" -- "$path" 2>/dev/null | grep -vE -e "$2" || true)"
		# A line that is not a file is a grep error: report it rather than pass.
		if [[ -n "$found" || ! -f "$path" ]]; then
			printf '%s\n' "$path"
		fi
	done < <(git ls-files -z -co --exclude-standard 2>/dev/null | fence_scan "$1")
}

broker="$(
	cd "$ROOT"
	export LC_ALL=C
	{
		broker_fence 'accountId[^A-Za-z0-9]{1,6}[A-Za-z]{1,2}[0-9]{5,}' '[^A-Za-z0-9][A-Za-z]{1,2}0+$'
		broker_fence "Flex(WebService|StatementService)[^[:space:]\"'<>]*[?&;]t=[0-9]{12,}" \
			't=(0+|1+|2+|3+|4+|5+|6+|7+|8+|9+)$'
	} | sort -u
)"

if [[ -n "$broker" ]]; then
	echo "check-leaks: Interactive Brokers account ID or Flex token found in public tree (use U0000000 and one repeated digit):" >&2
	echo "$broker" >&2
	exit 1
fi

echo "check-leaks: broker fence ok"

if ((FENCE_ONLY || SKIP_GITLEAKS)); then
	exit 0
fi

run_gitleaks() {
	if command -v gitleaks >/dev/null 2>&1; then
		gitleaks "$@"
	elif command -v direnv >/dev/null 2>&1; then
		DIRENV_LOG_FORMAT="" direnv exec "$ROOT" gitleaks "$@"
	else
		echo "check-leaks: gitleaks not found on PATH (install gitleaks or run 'direnv allow .')" >&2
		return 1
	fi
}

(
	cd "$ROOT"
	run_gitleaks git --config .gitleaks.toml --log-opts="$LOG_OPTS" --redact --no-banner .
)
echo "check-leaks: gitleaks ok"
