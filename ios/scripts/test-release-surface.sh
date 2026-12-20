#!/usr/bin/env bash
set -euo pipefail

if (($# < 1 || $# > 2)); then
	echo "usage: test-release-surface.sh <simulator udid> [derived data directory]" >&2
	exit 2
fi
udid="$1"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ios="$(cd "$here/.." && pwd)"
if (($# == 2)); then
	dd="$2"
else
	dd="$(mktemp -d "${TMPDIR:-/tmp}/hasala-release-surface.XXXXXX")"
	trap 'rm -rf "$dd"' EXIT
fi

# In-process: every registered screen against the release surface, and the flows a screen can't show alone.
suites=(ReleaseSurfaceAuditTests ReleaseSurfaceScreenContractTests)
# Real app: flows that need typing, menus, the tab bar or a launch argument the app reads itself.
classes=(
	ReleaseSurfaceTests ReleaseSurfaceJoinTests ReleaseSurfaceMailboxTests ReleaseSurfaceSignInTests
	ReviewOrderUITests/testTheOrderControlWorksOnTheReleaseSurface
)
only=()
for s in "${suites[@]}"; do only+=("-only-testing:HasalaTests/$s"); done
for c in "${classes[@]}"; do only+=("-only-testing:HasalaUITests/$c"); done

/usr/bin/xcodebuild test \
	-project "$ios/Hasala.xcodeproj" -scheme Hasala -configuration Release \
	-destination "id=$udid" -derivedDataPath "$dd" -jobs 4 \
	"${only[@]}" \
	CODE_SIGNING_ALLOWED=NO \
	SWIFT_ACTIVE_COMPILATION_CONDITIONS=HASALA_MOCKS \
	EXCLUDED_SOURCE_FILE_NAMES= \
	ENABLE_TESTABILITY=YES
