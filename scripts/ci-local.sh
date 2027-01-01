#!/usr/bin/env bash
set -u
cd "$(dirname "$0")/.." || exit 1
if ! command -v jq >/dev/null; then
    echo "Install jq before running local checks. See CONTRIBUTING.md." >&2
    exit 1
fi
failed=()
step() {
    local name=$1; shift
    if "$@" > /tmp/ozen-ci-local.$$ 2>&1; then
        echo "ok    $name"
    else
        echo "FAIL  $name"
        grep -E 'recorded an issue|^(FAIL|ERROR): ' /tmp/ozen-ci-local.$$ | head -20 | cut -c1-400
        tail -15 /tmp/ozen-ci-local.$$
        failed+=("$name")
    fi
}
step no-conflict-markers bash -c 'git grep -nE "^(<<<<<<<|>>>>>>>)( |$)|^=======$" -- .; [ $? -eq 1 ]'
step translations python3 scripts/check-translations.py
step app-shortcuts python3 scripts/check-app-shortcuts.py
step doc-quotes python3 scripts/check-doc-quotes.py
step no-real-values python3 scripts/check-no-real-values.py
step release-zip bash scripts/test-release-zip.sh
step pinned-libraries python3 scripts/check-pinned-libraries.py
step android-regex python3 scripts/check-android-regex.py
step android-regex-test python3 scripts/test_check_android_regex.py
step unfinished-tests bash scripts/test-unfinished-tests.sh
step run-tests-with-watchdog bash scripts/test-run-tests-with-watchdog.sh
step verify-tests-ran bash scripts/test-verify-tests-ran.sh
step iphone-job-plan bash scripts/test-iphone-job-plan.sh
step report-nightly bash scripts/test-report-nightly.sh
step retry-missing-macs python3 scripts/test_retry_missing_macs.py
step run-on-emulator bash scripts/test-run-on-emulator.sh
step release-scripts python3 -m unittest discover -s scripts/model-release -p "test_*.py"
step cloud-trial python3 -m unittest discover -s scripts/cloud-trial -p "test_*.py"
step sound-alerts python3 -m unittest discover -s scripts/sound-alerts -p "test_*.py"
long_tests=$(sed -n "s/^ *LONG_TESTS: '\(.*\)'$/\1/p" .github/workflows/ci.yml)
step swift-test-long swift test --filter "$long_tests"
step swift-test swift test --skip "$long_tests"
step server-tests bash -c "cd server && python3 -m unittest -q test_ozen_server test_protocol_shared_cases test_pairing test_try_server test_lan_tls && python3 -m unittest -q test_wait_ready"
step android bash -c "python3 scripts/third-party-notices.py && cd android && ./gradlew -q :core:test :app:testDebugUnitTest :app:assembleDebug && bash check-apk.sh"
rm -f /tmp/ozen-ci-local.$$
if [ ${#failed[@]} -gt 0 ]; then
    echo "${#failed[@]} failed: ${failed[*]}"
    exit 1
fi
echo "Local checks passed. The Android debug APK was built and checked."
echo "Android lint, release APK checks, device tests, setup tests and the iOS build run separately."
