#!/usr/bin/env bash
set -euo pipefail

# Validates the context window priority cascade in statusline.sh:
# P1 trusted, P2 exceeds_200k, P3 current_usage sum, P4 heuristic, fallback.
# Feeds synthetic session JSON and asserts the rendered label.

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/statusline.sh"
[[ -x "$SCRIPT" ]] || { echo "FAIL: $SCRIPT not executable"; exit 1; }

# Strip ANSI escapes from a pipe so matches stay readable.
strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }

# Render the statusline against a JSON fixture and extract line 1 (context zone).
render_context() {
  local json="$1"
  printf '%s' "$json" | STATUSLINE_WIDTH=220 "$SCRIPT" 2>/dev/null | strip_ansi | sed -n 1p
}

# Synthetic fixture builders. Fields we don't care about are set to safe defaults.
make_json() {
  local model="$1" ctx_win="$2" used_pct="$3" exceeds="$4" cur_in="$5" cur_create="$6" cur_read="$7" cur_null="$8" has_rl="$9"
  local current_usage="null"
  if [[ "$cur_null" == "false" ]]; then
    current_usage="{\"input_tokens\":$cur_in,\"cache_creation_input_tokens\":$cur_create,\"cache_read_input_tokens\":$cur_read}"
  fi
  local rate_limits='{}'
  if [[ "$has_rl" == "true" ]]; then
    rate_limits='{"five_hour":{"used_percentage":15,"resets_at":0},"seven_day":{"used_percentage":3,"resets_at":0}}'
  fi
  cat <<EOF
{"model":{"display_name":"$model"},"context_window":{"context_window_size":$ctx_win,"used_percentage":$used_pct,"total_input_tokens":100000,"total_output_tokens":5000,"current_usage":$current_usage},"exceeds_200k_tokens":$exceeds,"session_id":"test","version":"2.1","cost":{"total_cost_usd":0,"total_duration_ms":1000,"total_lines_added":0,"total_lines_removed":0},"rate_limits":$rate_limits,"workspace":{"project_dir":"/tmp"}}
EOF
}

# P1 trusted: JSON reports 1M -> label "1M ctx"
out=$(render_context "$(make_json "Opus 4.7" 1000000 10 false 0 0 0 true true)")
[[ "$out" == *"1M "* ]] || { echo "FAIL P1: got $out"; exit 1; }
[[ "$out" != *"1M* "* ]] || { echo "FAIL P1: should not have asterisk"; exit 1; }

# P2 exceeds_200k: ctx_win says 200K but flag says we crossed -> "1M ctx"
out=$(render_context "$(make_json "Opus 4.7" 200000 99 true 50000 5000 190000 false true)")
[[ "$out" == *"1M "* ]] || { echo "FAIL P2: got $out"; exit 1; }

# P3 current_usage sum > 200K: ctx_win says 200K, no exceeds flag, sum is proof
out=$(render_context "$(make_json "Opus 4.7" 200000 99 false 30000 5000 210000 false true)")
[[ "$out" == *"1M "* ]] || { echo "FAIL P3: got $out"; exit 1; }

# P4 heuristic: Max (rate_limits present) + 1M-capable model, no empirical signal yet
out=$(render_context "$(make_json "Opus 4.7" 200000 5 false 0 0 0 true true)")
[[ "$out" == *"1M* "* ]] || { echo "FAIL P4: expected 1M* got $out"; exit 1; }

# P4 heuristic: Fable 5 and Opus 4.8 are 1M-capable
out=$(render_context "$(make_json "Fable 5" 200000 5 false 0 0 0 true true)")
[[ "$out" == *"1M* "* ]] || { echo "FAIL P4(fable): expected 1M* got $out"; exit 1; }
out=$(render_context "$(make_json "Opus 4.8" 200000 5 false 0 0 0 true true)")
[[ "$out" == *"1M* "* ]] || { echo "FAIL P4(opus48): expected 1M* got $out"; exit 1; }

# Fallback: 200K model, no rate_limits (API user)
out=$(render_context "$(make_json "Haiku 4.5" 200000 20 false 5000 0 35000 false false)")
[[ "$out" == *"200K "* ]] || { echo "FAIL fallback: got $out"; exit 1; }

# Fallback: 1M-capable model but no rate_limits (no Max signal)
out=$(render_context "$(make_json "Opus 4.7" 200000 20 false 0 0 0 true false)")
[[ "$out" == *"200K "* ]] || { echo "FAIL fallback(no-rl): got $out"; exit 1; }

# The percentage is of the window in the label. used_percentage is not: Claude
# Code measures it against the auto-compact window (77 here, compacting at 400K).
out=$(render_context "$(make_json "Opus 5.6" 1000000 77 true 2 665 306000 false true)")
[[ "$out" == *" 31% "* ]] || { echo "FAIL percent of 1M: got $out"; exit 1; }
out=$(render_context "$(make_json "Haiku 4.5" 200000 60 false 100000 0 0 false false)")
[[ "$out" == *" 50% "* ]] || { echo "FAIL percent of 200K: got $out"; exit 1; }
# No token counts in the JSON: used_percentage is all there is.
out=$(render_context "$(make_json "Opus 5.6" 1000000 7 false 0 0 0 true true)")
[[ "$out" == *" 7% "* ]] || { echo "FAIL percent without counts: got $out"; exit 1; }
# A window that is neither 200K nor 1M is used as reported.
out=$(render_context "$(make_json "Small" 128000 94 false 120000 0 0 false false)")
[[ "$out" == *" 94% 120k/128K"* ]] || { echo "FAIL 128K window: got $out"; exit 1; }
out=$(render_context "$(make_json "Mid" 500000 60 true 250000 0 0 false true)")
[[ "$out" == *" 50% 250k/500K"* ]] || { echo "FAIL 500K window: got $out"; exit 1; }
# No counts, 200K reported but 1M inferred: 60% of 200K is 12% of 1M.
out=$(render_context "$(make_json "Opus 4.8" 200000 60 false 0 0 0 true true)")
[[ "$out" == *" 12% "*"1M* "* ]] || { echo "FAIL rescaled percent: got $out"; exit 1; }

echo "PASS: context window cascade (P1, P2, P3, P4, P4-fable/opus48, fallback) and percent"
