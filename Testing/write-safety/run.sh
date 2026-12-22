#!/bin/sh
# Write-safety drill, against the REAL ES Archive MCP binary (an unsigned Debug
# build — not sandboxed, never opens the live archive's store; the script aborts
# if the host's store is anywhere under ~/Library/Containers). Covers the --tools
# limit, summaries in the revision history, and that every write still saves.
#
#   xcodebuild -workspace ES-Archive.xcworkspace -scheme "ES Archive MCP" \
#       -configuration Debug build CODE_SIGNING_ALLOWED=NO
#   Testing/write-safety/run.sh [path/to/ES Archive MCP.app]
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="${1:-$(ls -dt "$HOME"/Library/Developer/Xcode/DerivedData/ES-Archive-*/Build/Products/Debug/"ES Archive MCP.app" | head -1)}"
BIN="$APP/Contents/MacOS/ES Archive MCP"
[ -x "$BIN" ] || { echo "no built app at: $BIN" >&2; exit 2; }
FAKE_HOME="${TMPDIR:-/tmp}/es-write-safety-drill.$$"
python3 "$HERE/e2e_write_safety.py" "$BIN" "$FAKE_HOME"
status=$?
rm -rf "$FAKE_HOME"
exit $status
