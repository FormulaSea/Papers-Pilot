#!/usr/bin/env bash
# Asserts the iOS `-PPCryptoTest YES` output (ZK.selfTest + Offline.selfTest, see
# PaperPilot-iOS/PaperPilot/App/PaperPilotApp.swift). Exit 0 = every check reported success.
# Usage: check_ios_crypto.sh <log-file>
set -u
log="${1:-}"
if [ -z "$log" ] || [ ! -s "$log" ]; then
  echo "::error::PPCrypto: log missing or empty ($log); the self-test never ran"
  exit 1
fi
# simctl --console-pty may emit CRLF line endings; normalise before matching.
norm="$(mktemp)"
trap 'rm -f "$norm"' EXIT
tr -d '\r' < "$log" > "$norm"
log="$norm"
rc=0
fail() { echo "::error::PPCrypto check failed: $1"; rc=1; }

grep -q '^PPCrypto: done *$' "$log" || fail "no 'PPCrypto: done' line (app crashed or timed out)"
grep -qE '^PPCrypto: error' "$log" && fail "ZK.selfTest threw: $(grep -E '^PPCrypto: error' "$log" | head -1)"

# Every value the Swift side prints must be present; the Python-derived answers must be true.
for key in kek recKek edPub rk sealed sig; do
  grep -qE "^PPCrypto: $key [^ ]+" "$log" || fail "PPCrypto line '$key' missing"
done
for flag in rkRoundTrip openPython; do
  grep -qE "^PPCrypto: $flag true *$" "$log" || fail "PPCrypto: $flag is not true"
done

# Offline.selfTest: all expected lines present and none reporting false.
for pat in '^PPOffline: cache true' '^PPOffline: queue true lastPage true' '^PPOffline: persisted true' \
           '^PPOffline: usage true' '^PPOffline: pdfSha true' '^PPOffline: foldAttempt true' \
           '^PPOffline: userGuard true' '^PPOffline: removeKeepsQueue true' '^PPOffline: purged true' '^PPOffline: rules true'; do
  grep -qE "$pat *$" "$log" || fail "expected line not found: ${pat#^}"
done
if grep -E '^PPOffline:' "$log" | grep -qw false; then
  fail "PPOffline reported false: $(grep -E '^PPOffline:' "$log" | grep -w false | head -1)"
fi

[ "$rc" -eq 0 ] && echo "PPCrypto: all self-test checks passed"
exit "$rc"
