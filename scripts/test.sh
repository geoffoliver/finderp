#!/bin/sh
# Runs the tests with Xcode's toolchain. Extra arguments go to `swift test`.
# The tests already run in parallel; separate runs would wait for each other.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
log=$(mktemp)
trap 'rm -f "$log"' EXIT
status=0
swift test "$@" >"$log" 2>&1 || status=$?
grep -E '^/.*(error|warning)|✘|Test run with' "$log" | sort -u || true
# Crashes and linker errors match none of those, so show the end of the log.
if [ "$status" -ne 0 ] && ! grep -qE '^/.*error|✘' "$log"; then tail -25 "$log" | cut -c1-400; fi
# A run that stops partway can still report success.
if [ "$(grep -c 'Test run started' "$log")" -ne "$(grep -c 'Test run with' "$log")" ]; then
    echo "The tests stopped before finishing. The last lines were:"
    tail -5 "$log" | cut -c1-400
    exit 1
fi
exit $status
