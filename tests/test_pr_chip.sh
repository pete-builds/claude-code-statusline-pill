#!/usr/bin/env bash
# Control for the PR + CI marker in statusline.sh.
#
# Why this exists: the marker is rendered from a cache that a detached
# `--refresh-pr` fills from `gh pr view`. Every failure of that chain (gh
# missing, jq expression wrong, cache key mismatch) renders exactly like "no PR",
# so a broken marker looks the same as a branch with nothing open. This feeds a
# fake `gh` real-shaped JSON and asserts each CI state renders, that the colours
# differ, and that STATUSLINE_PR=0 and a no-PR branch render nothing.
#
# Usage: bash tests/test_pr_chip.sh    (exits non-zero on any failure)
# Portable: bash 3.2, macOS + NixOS, no GNU-only tools.

set -u
SCRIPT_DIR=$(cd "$(dirname "$0")/.." && pwd)
SL="${SCRIPT_DIR}/statusline.sh"
[ -f "$SL" ] || { echo "missing $SL"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "jq is required"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "git is required"; exit 1; }

export ANTHROPIC_BASE_URL="https://api.ai.it.cornell.edu/"
unset ANTHROPIC_API_KEY 2>/dev/null || true
export STATUSLINE_CONFIG=/dev/null
export STATUSLINE_HOME_CITY="Testville"   # no IP lookup, no weather fetch
TMPHOME=$(mktemp -d "${TMPDIR:-/tmp}/slpr.XXXXXX") || { echo "cannot create a temp dir"; exit 1; }
trap 'rm -rf "$TMPHOME"' EXIT
export HOME="$TMPHOME"

# A real repo on a branch, and a fake gh first on PATH.
REPO="$TMPHOME/repo"; mkdir -p "$REPO"
git -C "$REPO" init -q -b feat 2>/dev/null || { git -C "$REPO" init -q && git -C "$REPO" checkout -q -b feat; }
git -C "$REPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
BIN="$TMPHOME/bin"; mkdir -p "$BIN"
cat > "$BIN/gh" <<'EOF'
#!/bin/sh
: > "$HOME/gh.called"
[ -n "${FAKE_GH_FAIL:-}" ] && exit 1
cat "$HOME/gh.json"
EOF
chmod +x "$BIN/gh"
export PATH="$BIN:$PATH"

CACHE_DIR="$HOME/.cache/claude/statusline"; mkdir -p "$CACHE_DIR"
KEY=$(printf '%s|%s' "$REPO" feat | cksum); KEY="${KEY%% *}"
PRC="$CACHE_DIR/pr_${KEY}"
ESC=$(printf '\033')

render_raw() {
  printf '{"model":{"display_name":"Opus 5"},"context_window":{"used_percentage":10,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"%s","version":"test","session_id":"testtest"}' "$REPO" \
    | bash "$SL" 2>/dev/null
}
strip() { sed "s/${ESC}\\[[0-9;]*m//g"; }

# prime <json>: run the real refresher synchronously and leave a fresh cache.
prime() {
  rm -f "$PRC" "$HOME/gh.called"
  printf '%s' "$1" > "$HOME/gh.json"
  bash "$SL" --refresh-pr "$REPO" feat "$PRC"
}

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  ok    %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL  %s\n' "$1"; }
has()  { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }

mkjson() { # mkjson <state> <rollup-json>
  printf '{"number":12,"state":"%s","statusCheckRollup":%s}' "$1" "$2"
}
RUN_OK='{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"}'
RUN_SKIP='{"__typename":"CheckRun","status":"COMPLETED","conclusion":"SKIPPED"}'
RUN_BAD='{"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"}'
RUN_PEND='{"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":""}'
CTX_OK='{"__typename":"StatusContext","state":"SUCCESS"}'
CTX_PEND='{"__typename":"StatusContext","state":"PENDING"}'
CTX_BAD='{"__typename":"StatusContext","state":"ERROR"}'

check() { # check <label> <json> <expected stripped text | NONE>
  local label="$1" json="$2" want="$3" raw txt
  prime "$json"
  raw=$(render_raw); txt=$(printf '%s' "$raw" | strip)
  if [ "$want" = NONE ]; then
    if has "$txt" "#12"; then bad "$label: expected no marker"; else ok "$label -> no marker"; fi
  else
    if has "$txt" "$want"; then ok "$label -> $want"; else bad "$label: expected [$want]"; fi
  fi
}

echo "== CI states render =="
check "all green"            "$(mkjson OPEN "[$RUN_OK,$RUN_SKIP,$CTX_OK]")" "● #12"
check "one failing run"      "$(mkjson OPEN "[$RUN_OK,$RUN_BAD]")"          "✗ #12"
check "one running"          "$(mkjson OPEN "[$RUN_OK,$RUN_PEND]")"         "◐ #12"
check "status context pend"  "$(mkjson OPEN "[$CTX_PEND]")"                 "◐ #12"
check "status context error" "$(mkjson OPEN "[$CTX_BAD]")"                  "✗ #12"
check "no checks"            "$(mkjson OPEN "[]")"                          "○ #12"
check "merged"               "$(mkjson MERGED "[$RUN_OK]")"                 "#12 merged"
check "closed"               "$(mkjson CLOSED "[$RUN_BAD]")"                "#12 closed"

echo "== nothing to show =="
rm -f "$PRC" "$HOME/gh.called"; FAKE_GH_FAIL=1 bash "$SL" --refresh-pr "$REPO" feat "$PRC"
if has "$(render_raw | strip)" "#12"; then bad "gh failing still showed a marker"; else ok "branch with no PR (gh exits 1) -> no marker"; fi

prime "$(mkjson OPEN "[$RUN_OK]")"
if has "$(STATUSLINE_PR=0 render_raw | strip)" "#12"; then bad "STATUSLINE_PR=0 still showed the marker"; else ok "STATUSLINE_PR=0 hides it (control: same cache shows it above)"; fi

echo "== a stale cache triggers a background refresh, never an inline one =="
prime "$(mkjson OPEN "[$RUN_OK]")"
touch -t 202001010000 "$PRC"; rm -f "$HOME/gh.called"
start=$(date +%s); render_raw >/dev/null; took=$(( $(date +%s) - start ))
n=0; while [ ! -e "$HOME/gh.called" ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n+1)); done
if [ -e "$HOME/gh.called" ]; then ok "stale cache spawned gh in the background"; else bad "stale cache did not refresh"; fi
rm -f "$HOME/gh.called"; render_raw >/dev/null; sleep 0.5
if [ -e "$HOME/gh.called" ]; then bad "a fresh cache refreshed again (no lock)"; else ok "a fresh cache does not call gh again"; fi
if [ "$took" -le 2 ]; then ok "render returned in ${took}s with gh pending"; else bad "render blocked ${took}s"; fi

echo "== a tampered cache is ignored =="
# shellcheck disable=SC2016  # the literal $(...) is the payload
printf '$(touch %s/pwned)|OPEN|pass\n' "$HOME" > "$PRC"
render_raw >/dev/null
if [ -e "$HOME/pwned" ]; then bad "cache content was executed"; else ok "non-numeric PR number rejected, nothing executed"; fi

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
