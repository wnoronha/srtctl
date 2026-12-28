#!/bin/bash
# Smoke tests for srtctl (runs without root, network, or nested sandbox-exec).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

T="$(mktemp -d /tmp/srtctl-test.XXXXXX)"
cleanup() { rm -rf "$T"; }
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
trap 'echo "FAIL at line $LINENO (exit $?)" >&2' ERR

# 1. Bash syntax
bash -n setup.sh bin/srt-run bin/srt-net bin/srt-ask \
  examples/agy-safe examples/grok-safe examples/opencode-safe examples/pi-safe

# 2. JSON validity + base.json required fields
for f in profiles/*.json examples/mcp.json; do
  jq . "$f" >/dev/null || fail "invalid JSON: $f"
done
jq -e '.network.deniedDomains and .filesystem.denyRead and .filesystem.denyWrite' \
  profiles/base.json >/dev/null || fail "base.json missing required keys"

# 3. setup.sh install / status / uninstall
export SRT_CONFIG="$T/cfg"
export SRT_STATE="$T/state"
./setup.sh install --prefix "$T/bin" --completion none >/dev/null
status_out="$(./setup.sh status --prefix "$T/bin")"
for tool in srt-net srt-run srt-ask; do
  printf '%s\n' "$status_out" | grep -q "$tool: .*in sync" || fail "$tool not in sync"
done
./setup.sh uninstall --prefix "$T/bin" >/dev/null
[ ! -e "$T/bin/srt-run" ] || fail "uninstall left srt-run behind"

# Re-install for CLI tests
./setup.sh install --prefix "$T/bin" --completion none >/dev/null

# 4. Mock srt for srt-run merge & SRT_DEBUG tests
mkdir -p "$T/mock"
cat > "$T/mock/srt" <<'EOF'
#!/bin/bash
set -euo pipefail
printf '%s\n' "$@" > "${MOCK_OUT:?}/args"
prev=""
for a in "$@"; do
  if [ "$prev" = "-s" ]; then cp "$a" "${MOCK_OUT}/merged.json"; break; fi
  prev="$a"
done
EOF
chmod +x "$T/mock/srt"
export MOCK_OUT="$T"
export PATH="$T/bin:$T/mock:$PATH"

srt-run agy,node -- echo hello >/dev/null || fail "srt-run agy,node failed"
grep -qx -- '-d' "$T/args" || fail "expected -d by default"
jq -e '
  .allowAppleEvents == true
  and .enableWeakerNetworkIsolation == true
  and (.filesystem.denyRead | index("~") != null)
  and (.network.allowedDomains | index("*.googleapis.com") != null)
  and (.network.allowedDomains | index("npmjs.org") != null)
' "$T/merged.json" >/dev/null || fail "deep_merge output mismatch"

SRT_DEBUG=0 srt-run grok -- echo hi >/dev/null || fail "srt-run grok with SRT_DEBUG=0 failed"
if grep -qx -- '-d' "$T/args"; then fail "SRT_DEBUG=0 should omit -d"; fi

# 5. srt-ask + srt-net request lifecycle
SID="srt-test-$$"
SDIR="$SRT_STATE/sessions/$SID"
REQDIR="$T/req"
mkdir -p "$SDIR/requests" "$REQDIR/pending" "$REQDIR/decided"
cp profiles/base.json "$SDIR/current.json"
: > "$SDIR/requests/audit.log"
mkfifo "$SDIR/ctl.fifo"
# Keep FIFO open so push_update writes without blocking
exec 4<> "$SDIR/ctl.fifo"
jq -n --arg pid "$$" --arg req "$REQDIR" \
  '{profiles:"base",command:["true"],pid:($pid|tonumber),started:"2026-01-01T00:00:00Z",tmpdir:"/tmp",requestDir:$req}' \
  > "$SDIR/meta.json"

export SRT_REQUEST_DIR="$REQDIR"
req_out="$(srt-ask allow example.org --reason "test allow")"
id1="$(printf '%s\n' "$req_out" | awk '/^requested:/ {print $2}')"
[ -n "$id1" ] || fail "srt-ask did not return request id"

set +e
srt-ask status "$id1" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" -eq 2 ] || fail "expected pending exit 2, got $rc"

req_list="$(srt-net --session "$SID" requests 2>&1)"
printf '%s\n' "$req_list" | grep -q "$id1" || fail "request $id1 missing from srt-net requests: $req_list"
srt-net --session "$SID" approve "$id1" --reason "ok" >/dev/null
srt-ask status "$id1" >/dev/null || fail "expected approved exit 0"
status_s="$(srt-net --session "$SID" status 2>&1)"
printf '%s\n' "$status_s" | grep -q 'example\.org' || fail "approved domain missing from status: $status_s"
jq -e '.network.allowedDomains | index("example.org") != null' "$SDIR/current.json" >/dev/null || fail "approved domain missing from current.json"

req_out2="$(srt-ask allow bad.org --reason "test reject")"
id2="$(printf '%s\n' "$req_out2" | awk '/^requested:/ {print $2}')"
srt-net --session "$SID" reject "$id2" --reason "nope" >/dev/null
set +e
srt-ask status "$id2" >/dev/null 2>&1; rc=$?
set -e
[ "$rc" -eq 1 ] || fail "expected rejected exit 1, got $rc"

echo "PASS: all srtctl checks passed"
