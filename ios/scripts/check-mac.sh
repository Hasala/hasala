#!/usr/bin/env bash
set -uo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
	echo "check-mac: runs only on macOS" >&2
	exit 2
fi

root="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
cd "$root" || exit 2

for tool in swift xcodebuild xcodegen shellcheck jq; do
	if ! command -v "$tool" >/dev/null 2>&1; then
		echo "check-mac: $tool is not on PATH; run it in the devShell: direnv exec . ios/scripts/check-mac.sh" >&2
		exit 2
	fi
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

failed=()
passed=0
started=$SECONDS

step() {
	local name="$1"
	shift
	local t=$SECONDS
	echo "==> $name"
	if "$@" >"$tmp/log" 2>&1; then
		echo "PASS  $name ($((SECONDS - t))s)"
		passed=$((passed + 1))
	else
		tail -n 60 "$tmp/log"
		echo "FAIL  $name ($((SECONDS - t))s)"
		failed+=("$name")
	fi
}

no_swift_file_refs() {
	if grep -q 'lastKnownFileType = sourcecode.swift' ios/Hasala.xcodeproj/project.pbxproj; then
		echo "ios/Hasala.xcodeproj lists Swift files; every target root must be a synchronized folder"
		return 1
	fi
}

swift_flags=(--disable-automatic-resolution --explicit-target-dependency-import-check error)

step "HasalaCore swift test" swift test --package-path ios/HasalaCore "${swift_flags[@]}"
step "outlook-trust-check swift test" swift test --package-path ios/HasalaCore/Tools/OutlookTrustCheck "${swift_flags[@]}"
step "HasalaCore builds for iOS (simulator and device)" \
	bash -c 'cd ios/HasalaCore && xcodebuild -scheme HasalaCore-Package \
		-destination "generic/platform=iOS Simulator" -destination "generic/platform=iOS" \
		-derivedDataPath "$1" -disableAutomaticPackageResolution -quiet build' _ "$tmp/dd"
step "HasalaKit swift test" swift test --package-path ios/HasalaKit
step "design tokens are generated" swift ios/tools/tokens/generate.swift --check
step "HasalaCore tool pins" ios/scripts/check-tool-pins.sh
step "no Swift file references in the project" no_swift_file_refs
step "Xcode project matches project.yml" ios/scripts/generate-project.sh --check
step "release script tests" ios/scripts/tests/run.sh
step "release script tests in the devShell" ios/scripts/tests/devshell_test.sh
step "shellcheck the iOS scripts" bash -c 'shellcheck -S warning ios/scripts/*.sh ios/scripts/tests/*.sh'

echo
if ((${#failed[@]})); then
	echo "check-mac: ${#failed[@]} failed, $passed passed ($((SECONDS - started))s)"
	printf '  FAIL %s\n' "${failed[@]}"
	exit 1
fi
echo "check-mac: all $passed passed ($((SECONDS - started))s)"
