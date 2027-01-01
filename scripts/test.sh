#!/bin/sh
# Runs the tests with Xcode's toolchain. Extra arguments go to `swift test`.
# With none, it builds once, then runs separate parts at the same time. Windows
# take turns within a part, and parts are separate processes.
set -eu
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT

# Says how a run went, and fails if it failed or stopped early.
report() {
    log=$1 status=$2
    grep -E '^/.*(error|warning)|✘|Test run with [1-9]' "$log" | sort -u || true
    # Crashes and linker errors match none of those, so show the end of the log.
    if [ "$status" -ne 0 ] && ! grep -qE '^/.*error|✘' "$log"; then tail -25 "$log" | cut -c1-400; fi
    # A run that stops partway can still report success.
    if [ "$(grep -c 'Test run started' "$log")" -ne "$(grep -c 'Test run with' "$log")" ]; then
        echo "The tests stopped before finishing. The last lines were:"
        tail -5 "$log" | cut -c1-400
        return 1
    fi
    return "$status"
}

if [ $# -gt 0 ]; then
    status=0
    swift test "$@" >"$logs/run" 2>&1 || status=$?
    report "$logs/run" "$status"
    exit
fi

status=0
swift build --build-tests >"$logs/build" 2>&1 || status=$?
grep -E '^/.*(error|warning)' "$logs/build" | sort -u || true
if [ "$status" -ne 0 ]; then
    grep -qE '^/.*error' "$logs/build" || tail -25 "$logs/build" | cut -c1-400
    exit "$status"
fi

# How many parts run at once. Fewer suit a Mac with few cores.
jobs=${FINDERP_TEST_JOBS:-99} started=0
part() {
    name=$1; shift
    while [ $((started - $(find "$logs" -name '*.status' | wc -l))) -ge "$jobs" ]; do sleep 0.2; done
    started=$((started + 1))
    (
        code=0
        swift test --skip-build --ignore-lock "$@" >"$logs/$name" 2>&1 || code=$?
        echo "$code" >"$logs/$name.status"
    ) &
}
# Source files with many window tests. Every file not named here runs in
# "rest", so a new one cannot be missed.
windows="FileCommandTests FolderWindowTests TransferTests FileJobTests LookingTests TrashWindowTests EjectTests ServerWindowTests LostServerTests SettingsTests OneWindowTests IconArrangementTests FindTests PopUpWindowTests PopUpFileTests DiskAccessTests DragThreadTests TerminalCommandTests"
# Making disk images holds up other tests in the same process.
disks="FileOperationDiskTests DiskEjectorTests"
skips="--skip FinderpCoreTests" core=""
for file in $disks; do
    part "$file" --filter "/$file.swift:"
    core="$core --skip /$file.swift:"
done
# shellcheck disable=SC2086
part core --filter FinderpCoreTests $core
for file in $windows; do
    part "$file" --filter "/$file.swift:"
    skips="$skips --skip /$file.swift:"
done
# shellcheck disable=SC2086
part rest $skips
wait

failed=0 total=0
for name in core $disks $windows rest; do
    code=$(cat "$logs/$name.status" 2>/dev/null || echo 1)
    report "$logs/$name" "$code" || failed=1
    count=$(grep -oE 'Test run with [0-9]+' "$logs/$name" | awk '{ n += $4 } END { print n + 0 }')
    if [ "$count" -eq 0 ]; then echo "No tests ran in $name."; failed=1; fi
    total=$((total + count))
done
echo "$total tests in all."
exit "$failed"
