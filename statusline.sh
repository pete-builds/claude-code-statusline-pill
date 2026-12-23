#!/usr/bin/env bash
# ~/.claude/statusline-slim.sh: one pill line for the Claude Code TUI
# A streamlined fork of pete-builds/claude-code-statusline: same data, same
# caches, no context bar, laid out edge to edge.
# Caches: location 1hr, weather 10min, git 5s. Target: <50ms on cache hit.
#
# Optional local config (untracked): set STATUSLINE_FALLBACK_CITY / _LAT / _LON
# to define a fallback location used before the first successful geolocation, or
# when the geolocation service is unavailable. No personal default is baked into
# this script. Override the path with STATUSLINE_CONFIG.
# shellcheck source=/dev/null
[[ -f "${STATUSLINE_CONFIG:-$HOME/.claude/statusline.env}" ]] && \
  source "${STATUSLINE_CONFIG:-$HOME/.claude/statusline.env}" 2>/dev/null
#
# Home location: STATUSLINE_HOME_CITY plus STATUSLINE_HOME_LAT / _LON (decimal
# degrees). When set it is used INSTEAD of any lookup: no IP geolocation, no
# location cache, nothing about where you are leaves the machine except the
# coordinates sent to open-meteo for weather. City alone is allowed (no weather).
# Coordinates that are not valid decimal degrees are ignored, not fatal.
HOME_LAT=""; HOME_LON=""
_is_coord() { # _is_coord VALUE MAX -> true if VALUE is a decimal number within +/-MAX
  [[ "$1" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] && awk -v v="$1" -v m="$2" 'BEGIN { exit !(v + 0 >= -m && v + 0 <= m) }'
}
if _is_coord "${STATUSLINE_HOME_LAT:-}" 90 && _is_coord "${STATUSLINE_HOME_LON:-}" 180; then
  HOME_LAT="$STATUSLINE_HOME_LAT"; HOME_LON="$STATUSLINE_HOME_LON"
fi
HOME_SET=false
[[ -n "$HOME_LAT" || -n "${STATUSLINE_HOME_CITY:-}" ]] && HOME_SET=true
#
# ─── Background refresh mode ──────────────────────────────────────────────────
# Invoked as `"$0" --refresh-location-weather` in a detached background process
# by the main render path below. Does the blocking network calls (ipify, ipapi,
# open-meteo) and writes the cache files for the NEXT render to pick up. Never
# runs inline during a normal render — that's the whole point of this mode.
if [[ "${1:-}" == "--refresh-location-weather" ]]; then
  CACHE_DIR="${HOME}/.cache/claude/statusline"
  mkdir -p "$CACHE_DIR" 2>/dev/null
  LOCATION_CACHE="${CACHE_DIR}/location"
  IP_CACHE="${CACHE_DIR}/location_ip"
  WEATHER_CACHE="${CACHE_DIR}/weather"
  LOCK_FILE="${CACHE_DIR}/refresh.lock"
  FAIL_CACHE="${CACHE_DIR}/location_fail"   # backoff marker: touched when geolocation fails
  GEO_FAIL_COOLDOWN=3600                     # wait this many seconds before retrying after a failure

  # Best-effort lock: skip if a refresh is already running. Stale lock (older
  # than 30s — well beyond worst-case curl timeouts below) is treated as dead
  # and reclaimed rather than blocking forever.
  if [[ -f "$LOCK_FILE" ]]; then
    LOCK_PID=$(cat "$LOCK_FILE" 2>/dev/null)
    LOCK_AGE=999
    if [[ "$(uname -s)" == "Darwin" ]]; then
      LOCK_MTIME=$(stat -f %m "$LOCK_FILE" 2>/dev/null || echo 0)
    else
      LOCK_MTIME=$(stat -c %Y "$LOCK_FILE" 2>/dev/null || echo 0)
    fi
    LOCK_AGE=$(( $(date +%s) - LOCK_MTIME ))
    if [[ -n "$LOCK_PID" ]] && kill -0 "$LOCK_PID" 2>/dev/null && (( LOCK_AGE < 30 )); then
      exit 0
    fi
  fi
  echo $$ > "$LOCK_FILE"
  trap 'rm -f "$LOCK_FILE"' EXIT

  CURRENT_IP=""
  CACHED_IP=""
  if [[ "$HOME_SET" != "true" ]]; then
    CURRENT_IP=$(curl -s "https://api.ipify.org" --max-time 2 2>/dev/null || echo "")
    [[ -f "$IP_CACHE" ]] && CACHED_IP=$(cat "$IP_CACHE" 2>/dev/null || echo "")
  fi

  NEED_LOCATION=false
  if [[ "$HOME_SET" == "true" ]]; then
    NEED_LOCATION=false                      # home location configured: never look one up
  elif [[ -n "$CURRENT_IP" ]] && [[ "$CURRENT_IP" != "$CACHED_IP" ]]; then
    NEED_LOCATION=true                       # IP changed -> always look up (and clear any backoff)
    rm -f "$FAIL_CACHE"
  elif [[ ! -f "$LOCATION_CACHE" ]]; then
    NEED_LOCATION=true
    # Same IP, no cached location: honor the failure backoff so we don't hammer a
    # rate-limited geolocation API on every refresh while it's down.
    if [[ -f "$FAIL_CACHE" ]]; then
      if [[ "$(uname -s)" == "Darwin" ]]; then
        FAIL_MTIME=$(stat -f %m "$FAIL_CACHE" 2>/dev/null || echo 0)
      else
        FAIL_MTIME=$(stat -c %Y "$FAIL_CACHE" 2>/dev/null || echo 0)
      fi
      (( $(date +%s) - FAIL_MTIME < GEO_FAIL_COOLDOWN )) && NEED_LOCATION=false
    fi
  fi

  RLAT="" RLON="" RCITY=""
  if [[ "$NEED_LOCATION" == "true" ]]; then
    # Provider 1: ipapi.co (fields: .latitude .longitude .city)
    LOC_JSON=$(curl -s "https://ipapi.co/json/" --max-time 4 2>/dev/null)
    if [[ -n "$LOC_JSON" ]] && echo "$LOC_JSON" | jq -e '.latitude' >/dev/null 2>&1; then
      RLAT=$(echo "$LOC_JSON" | jq -r '.latitude')
      RLON=$(echo "$LOC_JSON" | jq -r '.longitude')
      RCITY=$(echo "$LOC_JSON" | jq -r '.city')
    else
      # Provider 2 (fallback): ip-api.com (fields: .lat .lon .city; free tier is HTTP-only, ~45 req/min)
      LOC_JSON=$(curl -s "http://ip-api.com/json/" --max-time 4 2>/dev/null)
      if [[ -n "$LOC_JSON" ]] && [[ "$(echo "$LOC_JSON" | jq -r '.status // ""' 2>/dev/null)" == "success" ]]; then
        RLAT=$(echo "$LOC_JSON" | jq -r '.lat')
        RLON=$(echo "$LOC_JSON" | jq -r '.lon')
        RCITY=$(echo "$LOC_JSON" | jq -r '.city')
      fi
    fi

    if [[ -n "$RLAT" ]] && [[ "$RLAT" != "null" ]]; then
      echo "${RLAT}|${RLON}|${RCITY}" > "$LOCATION_CACHE"
      [[ -n "$CURRENT_IP" ]] && echo "$CURRENT_IP" > "$IP_CACHE"
      rm -f "$FAIL_CACHE"                     # success clears the backoff
    else
      touch "$FAIL_CACHE"                     # both providers failed -> start/refresh backoff
    fi
  fi
  # Use freshly-fetched coords if we got them, else fall back to whatever's cached.
  # A configured home location outranks both, and ignores the cache entirely.
  if [[ -n "$HOME_LAT" ]]; then
    RLAT="$HOME_LAT"; RLON="$HOME_LON"
  elif [[ "$HOME_SET" != "true" ]] && [[ -z "$RLAT" ]] && [[ -f "$LOCATION_CACHE" ]]; then
    IFS='|' read -r RLAT RLON _ < "$LOCATION_CACHE"
  fi
  [[ -z "$RLAT" ]] && RLAT="${STATUSLINE_FALLBACK_LAT:-}" && RLON="${STATUSLINE_FALLBACK_LON:-}"

  # Only fetch weather when we have coordinates (from geolocation, cache, or a
  # configured fallback). No coords → skip; the render shows a placeholder.
  if [[ -n "$RLAT" ]] && [[ -n "$RLON" ]]; then
    WX_JSON=$(curl -s "https://api.open-meteo.com/v1/forecast?latitude=${RLAT}&longitude=${RLON}&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m&temperature_unit=fahrenheit&wind_speed_unit=mph" --max-time 4 2>/dev/null)
    if [[ -n "$WX_JSON" ]] && echo "$WX_JSON" | jq -e '.current' >/dev/null 2>&1; then
      RTEMP=$(echo "$WX_JSON" | jq -r '.current.temperature_2m // ""' | xargs printf '%.0f' 2>/dev/null)
      RFEEL=$(echo "$WX_JSON" | jq -r '.current.apparent_temperature // ""' | xargs printf '%.0f' 2>/dev/null)
      RWIND=$(echo "$WX_JSON" | jq -r '.current.wind_speed_10m // ""' | xargs printf '%.0f' 2>/dev/null)
      RCODE=$(echo "$WX_JSON" | jq -r '.current.weather_code // 0')
      echo "${RCODE}|${RTEMP}|${RFEEL}|${RWIND}" > "$WEATHER_CACHE"
    fi
  fi

  exit 0
fi

# ─── Background refresh mode: PR + CI state ──────────────────────────────────
# `"$0" --refresh-pr <dir> <branch> <cachefile>`: one `gh pr view` for the
# branch, reduced to "number|STATE|ci" (ci is pass, fail, pend or none) and
# written atomically for the NEXT render. No PR writes an empty file, which the
# renderer shows as nothing. Never runs inline: gh can take seconds.
if [[ "${1:-}" == "--refresh-pr" ]]; then
  PR_DIR="${2:-}"; PR_BR="${3:-}"; PR_OUT="${4:-}"
  [[ -n "$PR_DIR" && -n "$PR_BR" && -n "$PR_OUT" ]] || exit 0
  cd "$PR_DIR" 2>/dev/null || exit 0
  export GH_PROMPT_DISABLED=1 GH_NO_UPDATE_NOTIFIER=1 NO_COLOR=1
  PR_JSON=$(gh pr view "$PR_BR" --json number,state,statusCheckRollup 2>/dev/null) || PR_JSON=""
  PR_LINE=""
  if [[ -n "$PR_JSON" ]]; then
    PR_LINE=$(printf '%s' "$PR_JSON" | jq -r '
      def bad: (.conclusion // "") as $c | (.state // "") as $s
        | ($c | IN("FAILURE","TIMED_OUT","CANCELLED","ACTION_REQUIRED","STARTUP_FAILURE"))
          or ($s | IN("FAILURE","ERROR"));
      def pending: if .__typename == "CheckRun" then (.status // "") != "COMPLETED"
        else ((.state // "") | IN("PENDING","EXPECTED")) end;
      (.statusCheckRollup // []) as $c
      | [ .number, .state,
          (if ($c | length) == 0 then "none"
           elif any($c[]; bad) then "fail"
           elif any($c[]; pending) then "pend"
           else "pass" end) ] | join("|")' 2>/dev/null) || PR_LINE=""
  fi
  printf '%s\n' "$PR_LINE" > "${PR_OUT}.tmp.$$" 2>/dev/null && mv -f "${PR_OUT}.tmp.$$" "$PR_OUT" 2>/dev/null
  rm -f "${PR_OUT}.tmp.$$" 2>/dev/null
  exit 0
fi

# ─── ANSI Colors ─────────────────────────────────────────────────────────────
# Real ESC bytes, printed with printf '%s': no value is ever escape-interpreted.
RESET=$'\033[0m'
DIM=$'\033[2m'
WHITE=$'\033[37m'
BGREEN=$'\033[1;32m'
YELLOW=$'\033[33m'
BYELLOW=$'\033[1;33m'
BRED=$'\033[1;31m'

# ─── Read session JSON from stdin (single jq call for performance) ───────────
INPUT=$(cat)

eval "$(echo "$INPUT" | jq -r '
  @sh "MODEL=\(.model.display_name // "Unknown")",
  @sh "USED_PCT=\(.context_window.used_percentage // 0)",
  @sh "COST=\(.cost.total_cost_usd // 0)",
  @sh "DURATION_MS=\(.cost.total_duration_ms // 0)",
  @sh "PROJ_DIR=\(.workspace.project_dir // "")",
  @sh "CWD=\(.cwd // "")",
  @sh "LINES_ADD=\(.cost.total_lines_added // 0)",
  @sh "LINES_DEL=\(.cost.total_lines_removed // 0)",
  @sh "VERSION=\(.version // "?")",
  @sh "SESSION_ID=\(.session_id // "")",
  @sh "IN_TOKENS=\(.context_window.total_input_tokens // 0)",
  @sh "OUT_TOKENS=\(.context_window.total_output_tokens // 0)",
  @sh "CUR_IN_TOKENS=\(.context_window.current_usage.input_tokens // 0)",
  @sh "CUR_CACHE_CREATE=\(.context_window.current_usage.cache_creation_input_tokens // 0)",
  @sh "CUR_CACHE_READ=\(.context_window.current_usage.cache_read_input_tokens // 0)",
  @sh "CUR_USAGE_PRESENT=\(if .context_window.current_usage == null then "false" else "true" end)",
  @sh "EXCEEDS_200K=\(.exceeds_200k_tokens // false)",
  @sh "CTX_WIN_SIZE=\(.context_window.context_window_size // 0)",
  @sh "RL_5H_PCT=\(.rate_limits.five_hour.used_percentage // "")",
  @sh "RL_5H_RESETS=\(.rate_limits.five_hour.resets_at // "")",
  @sh "RL_7D_PCT=\(.rate_limits.seven_day.used_percentage // "")",
  @sh "RL_7D_RESETS=\(.rate_limits.seven_day.resets_at // "")",
  @sh "RL_SUB_PRESENT=\(if (.rate_limits.five_hour != null) or (.rate_limits.seven_day != null) then "true" else "false" end)",
  @sh "RL_SPEND_PRESENT=\(if .rate_limits.spend_limit != null then "true" else "false" end)",
  @sh "VIM_MODE=\(.vim.mode // "")",
  @sh "AGENT_NAME=\(.agent.name // "")",
  @sh "WORKTREE_NAME=\(.worktree.name // "")",
  @sh "WORKTREE_BRANCH=\(.worktree.branch // "")"
' | tr ',' '\n')"
SESSION_SHORT="${SESSION_ID:0:7}"

# --- Force every value that reaches bash arithmetic to be an integer ------------
# `(( ))` does not compare text, it EVALUATES it, and that evaluation still
# performs command substitution inside an array subscript. A value shaped like
# `x[$(cmd)]` therefore ran cmd, silently: the arithmetic fails closed to 0 and
# takes the false branch, so nothing looked wrong.
#
# jq's `// 0` is null-coalescing, not a type guard -- a string passes straight
# through it. And @sh quoting protects the eval above, not this second evaluator.
#
# The correct coercion was already in this file at the rate-limit percentage; it
# just was not applied to its neighbours. This is that same one-liner, applied to
# every field that reaches (( )).
_int() { printf '%.0f' "${1:-0}" 2>/dev/null || echo 0; }
CTX_WIN_SIZE="$(_int "$CTX_WIN_SIZE")"
IN_TOKENS="$(_int "$IN_TOKENS")"
OUT_TOKENS="$(_int "$OUT_TOKENS")"
CUR_IN_TOKENS="$(_int "$CUR_IN_TOKENS")"
CUR_CACHE_CREATE="$(_int "$CUR_CACHE_CREATE")"
CUR_CACHE_READ="$(_int "$CUR_CACHE_READ")"
DURATION_MS="$(_int "$DURATION_MS")"
LINES_ADD="$(_int "$LINES_ADD")"
LINES_DEL="$(_int "$LINES_DEL")"
# resets_at is an epoch seconds value that reaches (( )) in fmt_reset_time.
[[ -n "$RL_5H_RESETS" ]] && RL_5H_RESETS="$(_int "$RL_5H_RESETS")"
[[ -n "$RL_7D_RESETS" ]] && RL_7D_RESETS="$(_int "$RL_7D_RESETS")"

# --- Neutralise control characters in anything we did not author ----------------
# Every rendered row is printed with `echo -e`, which interprets backslash
# escapes. Values reaching those rows are not all ours: WX_CITY comes from a
# geolocation API whose fallback provider is plain HTTP, so anyone on the network
# path can supply it; PROJ_NAME is a directory basename, and directory names may
# contain literal backslashes; MODEL and BRANCH are supplied by Claude Code and
# git.
#
# A value containing the text \033 therefore became a real ESC byte in the
# user's terminal: enough to recolour the bar, to emit an OSC 52 clipboard
# sequence in terminals that allow it, or -- via \c -- to truncate the row and
# swallow the modified-file count.
#
# Stripping backslashes is deliberate rather than escaping them: none of these
# values has any legitimate reason to contain one, and a strip cannot itself be
# escaped around.
#
# Each value is scrubbed at the point it is read, NOT in one block before the
# echoes. PROJ_NAME and BRANCH are baked into GIT_ROW and BRANCH_DISPLAY well
# before the render, so a single late block sanitised a copy nobody printed and
# left the escape in the row: coverage on paper, no-op in the terminal.
strip_ctl() { printf '%s' "${1//\\/}" | tr -d '\000-\037'; }
MODEL="$(strip_ctl "$MODEL")"



# ─── Context window detection ────────────────────────────────────────────────
# Priority cascade. Claude Code bug anthropics/claude-code#34143 (still open)
# makes context_window_size report 200000 on Max plans for 1M-capable models,
# even when the backend actually uses 1M. Prefer empirical JSON signals; fall
# back to a model+plan heuristic only when no API call has yet proven the size.
# Retire P4 when #34143 closes and the debug log shows CTX_WIN_SIZE reliably
# reporting 1000000 on Max sessions (~/.cache/claude/statusline/context_window_debug.log).
#
# P1: JSON reports 1M (trusted)
# P2: exceeds_200k_tokens true (empirical — last response crossed 200K)
# P3: current-call token sum > 200K (empirical — same idea, different source)
# P4: Max plan + 1M-capable model (heuristic — label suffixed with "*")
# Fallback: reported size
CUR_USAGE_SUM=$(( CUR_IN_TOKENS + CUR_CACHE_CREATE + CUR_CACHE_READ ))

# TODO: remove MODEL_SUPPORTS_1M and P4 branch when anthropics/claude-code#34143 is fixed.
MODEL_SUPPORTS_1M=false
case "$MODEL" in
  *[Oo]pus*4.[678]*|*[Oo]pus*4-[678]*|*[Ss]onnet*4.6*|*[Ss]onnet*4-6*|*[Ff]able*) MODEL_SUPPORTS_1M=true ;;
esac

if (( CTX_WIN_SIZE >= 1000000 )); then
  CTX_WIN_LABEL="1M";  DECISION="P1_trusted";   EFFECTIVE_WIN=1000000
elif (( CTX_WIN_SIZE > 200000 )); then
  # Only a reported 200K is in doubt (#34143); any size between is real.
  CTX_WIN_LABEL="$(( CTX_WIN_SIZE / 1000 ))K"; DECISION="P1_reported"; EFFECTIVE_WIN=$CTX_WIN_SIZE
elif [[ "$EXCEEDS_200K" == "true" ]]; then
  CTX_WIN_LABEL="1M";  DECISION="P2_exceeds";   EFFECTIVE_WIN=1000000
elif [[ "$CUR_USAGE_PRESENT" == "true" ]] && (( CUR_USAGE_SUM > 200000 )); then
  CTX_WIN_LABEL="1M";  DECISION="P3_sum";       EFFECTIVE_WIN=1000000
elif [[ "$MODEL_SUPPORTS_1M" == "true" ]] && [[ -n "$RL_5H_PCT" ]] && [[ "$RL_5H_PCT" != "null" ]]; then
  CTX_WIN_LABEL="1M*"; DECISION="P4_heuristic"; EFFECTIVE_WIN=1000000
else
  EFFECTIVE_WIN=200000; DECISION="fallback_200k"
  (( CTX_WIN_SIZE > 0 )) && { EFFECTIVE_WIN=$CTX_WIN_SIZE; DECISION="fallback_reported"; }
  CTX_WIN_LABEL="$(( EFFECTIVE_WIN / 1000 ))K"
fi

# ─── Debug log (for retiring P4 when #34143 closes) ──────────────────────────
DEBUG_LOG="${HOME}/.cache/claude/statusline/context_window_debug.log"
if [[ -d "$(dirname "$DEBUG_LOG")" ]]; then
  MODEL_SAFE="${MODEL//|/_}"
  RL_5H_PRESENT="false"
  [[ -n "$RL_5H_PCT" ]] && [[ "$RL_5H_PCT" != "null" ]] && RL_5H_PRESENT="true"
  echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ')|${SESSION_SHORT}|${MODEL_SAFE}|${CTX_WIN_SIZE}|${USED_PCT}|${IN_TOKENS}|${OUT_TOKENS}|${EXCEEDS_200K}|${CUR_USAGE_SUM}|${RL_5H_PRESENT}|${CTX_WIN_LABEL}|${DECISION}" >> "$DEBUG_LOG" 2>/dev/null
  { tail -n 200 "$DEBUG_LOG" > "${DEBUG_LOG}.tmp" 2>/dev/null && mv "${DEBUG_LOG}.tmp" "$DEBUG_LOG" 2>/dev/null; } &
fi

WORK_DIR="${PROJ_DIR:-$CWD}"
PROJ_NAME=$(basename "${WORK_DIR:-unknown}")
PROJ_NAME="$(strip_ctl "$PROJ_NAME")"

# ─── Auth detection ──────────────────────────────────────────────────────────
# Claude Code does not tell the status line how you signed in: the session JSON
# has no auth or plan field (https://code.claude.com/docs/en/statusline, "Available
# data"), and it does not reliably pass ANTHROPIC_API_KEY / ANTHROPIC_BASE_URL
# into this process (issue #4). So the decision is made from what the JSON does
# document, with the environment as a fallback:
#
#   1. ANTHROPIC_BASE_URL set            -> gateway (unchanged: GW:host)
#   2. rate_limits.spend_limit present   -> gateway (documented: only behind a
#                                           Claude apps gateway with a spend limit)
#   3. rate_limits.five_hour or .seven_day present
#                                        -> subscriber (documented: only Pro,
#                                           Max and Ultra get these windows)
#   3b. CLAUDE_CODE_USE_BEDROCK / _VERTEX / _FOUNDRY / _MANTLE / _ANTHROPIC_AWS set
#                                        -> provider label (Bedrock, Vertex, ...), never "API"
#   4. ANTHROPIC_API_KEY set             -> API key (unchanged: API:..xxxx)
#   5. nothing above, cost.total_cost_usd > 0 and no subscription seat recorded
#      in .claude.json                  -> API key, inferred (label "API")
#   6. otherwise                         -> subscriber (unchanged: OAuth)
#
# Limits, stated plainly. rate_limits appears only after the first API response,
# so a brand new session is labelled OAuth until then. Team and Enterprise seats
# get no rate_limits, which is why step 5 checks .claude.json for a seat tier
# before calling a cost-bearing session API-key. cost.total_cost_usd is a
# client-side list-price estimate that every session carries, subscribers
# included, so cost alone never decides anything.
GW_HOST=""
SEAT_TIER=""
# Claude Code keeps .claude.json inside CLAUDE_CONFIG_DIR when that is set
# (https://code.claude.com/docs/en/claude-directory), else at ~/.claude.json.
CLAUDE_JSON="$HOME/.claude.json"
[[ -n "${CLAUDE_CONFIG_DIR:-}" ]] && CLAUDE_JSON="${CLAUDE_CONFIG_DIR%/}/.claude.json"
# read_plan -> the account's plan word, or nothing. Individual Pro and Max
# subscriptions leave seatTier null; the plan is then in organizationRateLimitTier
# ("default_claude_max_5x") or organizationType ("claude_max", "claude_pro").
# One jq call reads all three, seat first. Only string values count, the
# fallbacks yield just "max" or "pro", and the result is scrubbed because it
# can reach the bar verbatim. It labels the plan only; the API-key check reads
# the seat alone (see there).
read_plan() {
  [[ -f "$CLAUDE_JSON" ]] || return 0
  local p
  p=$(jq -r '(.oauthAccount | objects) // {}
    | ((.seatTier | strings) // "") as $s
    | ((.organizationRateLimitTier | strings) // "") as $r
    | ((.organizationType | strings) // "") as $t
    | if $s != "" then $s
      elif ($r | test("(^|_)claude_(max|pro)(_|$)")) then ($r | capture("(^|_)claude_(?<p>max|pro)(_|$)").p)
      elif ($t | test("^claude_(max|pro)$")) then ($t | sub("^claude_"; ""))
      else "" end' "$CLAUDE_JSON" 2>/dev/null)
  strip_ctl "${p:0:32}"
}
# Cloud-provider sessions (documented variable names, env-vars page): Bedrock,
# Vertex, Foundry, Bedrock Mantle, Claude Platform on AWS. Not Anthropic API keys.
_truthy() { [[ -n "${1:-}" && "$1" != "0" && "$1" != "false" ]]; }
PROVIDER_TAG=""
if   _truthy "${CLAUDE_CODE_USE_BEDROCK:-}";       then PROVIDER_TAG="Bedrock"
elif _truthy "${CLAUDE_CODE_USE_VERTEX:-}";        then PROVIDER_TAG="Vertex"
elif _truthy "${CLAUDE_CODE_USE_FOUNDRY:-}";       then PROVIDER_TAG="Foundry"
elif _truthy "${CLAUDE_CODE_USE_MANTLE:-}";        then PROVIDER_TAG="Mantle"
elif _truthy "${CLAUDE_CODE_USE_ANTHROPIC_AWS:-}"; then PROVIDER_TAG="AWS"
fi
if [[ -n "${ANTHROPIC_BASE_URL:-}" ]]; then
  GW_HOST=$(echo "$ANTHROPIC_BASE_URL" | sed -E 's|https?://||; s|/.*||' | awk -F. '{print $(NF-1)}')
  AUTH_TAG="GW:${GW_HOST}"
  # Optional per-key label set by a launcher or shell alias
  # (e.g. `alias claude-work='ANTHROPIC_KEY_LABEL=work claude'`). Useful when
  # you run more than one key against the same gateway and want the bar to
  # show which one is active. Trusted verbatim; capped to 16 chars.
  if [[ -n "${ANTHROPIC_KEY_LABEL:-}" ]]; then
    AUTH_TAG+="·${ANTHROPIC_KEY_LABEL:0:16}"
  fi
elif [[ "$RL_SPEND_PRESENT" == "true" ]]; then
  AUTH_TAG="GW"
elif [[ "$RL_SUB_PRESENT" == "true" ]]; then
  AUTH_TAG="OAuth"
elif [[ -n "$PROVIDER_TAG" ]]; then
  AUTH_TAG="$PROVIDER_TAG"
elif [[ -n "${ANTHROPIC_API_KEY:-}" ]]; then
  AUTH_TAG="API:..${ANTHROPIC_API_KEY: -4}"
else
  AUTH_TAG="OAuth"
  # `awk` does the comparison: COST arrives as text and must never reach (( )).
  if awk -v c="$COST" 'BEGIN { exit !(c + 0 > 0) }'; then
    # Only an explicit seat proves a subscription here. The Max/Pro fallbacks
    # can be left over from a past personal login on a profile that now runs
    # an API key, and nothing in the session tells the two apart, so they must
    # not hide a real cost: showing a cost to a subscriber is the safer mistake.
    [[ -f "$CLAUDE_JSON" ]] && SEAT_TIER=$(jq -r '((.oauthAccount | objects) // {} | .seatTier | strings) // ""' "$CLAUDE_JSON" 2>/dev/null)
    SEAT_TIER="$(strip_ctl "${SEAT_TIER:0:32}")"
    [[ -z "$SEAT_TIER" ]] && AUTH_TAG="API"
  fi
fi

# ─── Plan/seat tier (subscription sessions) ──────────────────────────────────
# Reads oauthAccount.seatTier from ~/.claude.json so the bar shows Pro/Max/Team,
# not just "OAuth". Local file read only, no network. Unknown tiers fall through
# to the raw value with underscores spaced out.
if [[ "$AUTH_TAG" == "OAuth" ]] && [[ -f "$CLAUDE_JSON" ]]; then
  [[ -z "$SEAT_TIER" ]] && SEAT_TIER=$(read_plan)
  case "$SEAT_TIER" in
    team_standard) PLAN_TAG="Team" ;;
    team_premium)  PLAN_TAG="Team+" ;;
    max_20x|max_5x|max) PLAN_TAG="Max" ;;   # the multiplier is noise on a slim bar
    pro)           PLAN_TAG="Pro" ;;
    free)          PLAN_TAG="Free" ;;
    team)          PLAN_TAG="Team" ;;
    enterprise*)   PLAN_TAG="" ;;   # "enterprise_higher_ed" etc: too long, the profile name says which
    "")            PLAN_TAG="" ;;
    *)             PLAN_TAG="${SEAT_TIER//_/ }" ;;
  esac
  [[ -n "$PLAN_TAG" ]] && AUTH_TAG="OAuth·${PLAN_TAG}"
fi

# ─── Gateway rate table (Cornell example) ───────────────────────────────────
# Optional per-model $/1M-token rates surfaced on the CONTEXT row for gateway
# sessions. The table below is Cornell's AI Gateway (api.ai.it.cornell.edu),
# gated on GW_HOST == "cornell" so nothing here affects other gateways.
#
# To adapt this for your own gateway: replace "cornell" in the guard with your
# gateway's second-to-last hostname segment (whatever shows after "GW:" in the
# bar), then edit the case block to match your gateway's model IDs and rates.
#
# MATCHING: the session JSON gives us .model.display_name, which is a HUMAN
# label ("Opus 5 (1M context)", "Fable 5.1", "Sonnet 4.6") — NOT a model ID.
# An earlier version of this table matched only ID forms (claude-opus-4-7), so
# every pattern missed and the rate annotation silently never rendered. To make
# both forms work, MODEL is normalized to lowercase-with-dashes first, so
# "Opus 5 (1M context)", "claude-opus-5" and "anthropic.claude-5-opus" all
# reduce to something containing "opus-5". Verify any change to this block with
# the control in scripts/test-statusline-rates.sh — a table that matches
# nothing looks identical to a session with no rate data.
#
# Cornell rates verified 2026-09-02 against BOTH authoritative sources, which
# agreed on all 13 Claude models:
#   1. Confluence pricing page 541787315 v211, "Chat (Text / Image to Text)".
#   2. The gateway's own live billing config: GET /v1/model/info.
# NOTE: that page also has a "Batch Processing (50% cost)" table with exactly
# half these numbers. It is NOT interactive pricing. Do not read rates from it.
GW_RATE_IN=""; GW_RATE_OUT=""; GW_RATE_SCOPE="flat"
if [[ "$GW_HOST" == "cornell" ]]; then
  # Normalize: lowercase, then spaces and dots to dashes. Keeps one canonical
  # dash form so each rate needs one pattern instead of three.
  MODEL_KEY=$(echo "$MODEL" | tr '[:upper:]' '[:lower:]' | tr ' .' '--')
  # Order matters: 4.x variants are tested before the bare "-5" patterns.
  case "$MODEL_KEY" in
    *opus-4-1*|*4-1-opus*)       GW_RATE_IN=15; GW_RATE_OUT=75 ;;   # deprecated
    *opus-4-5*|*4-5-opus*)       GW_RATE_IN=5;  GW_RATE_OUT=25 ;;
    *opus-4-6*|*4-6-opus*)       GW_RATE_IN=5;  GW_RATE_OUT=25 ;;
    *opus-4-7*|*4-7-opus*)       GW_RATE_IN=5;  GW_RATE_OUT=25 ;;
    *opus-4-8*|*4-8-opus*)       GW_RATE_IN=5;  GW_RATE_OUT=25 ;;
    *opus-5*|*5-opus*)           GW_RATE_IN=5;  GW_RATE_OUT=25 ;;
    # Legacy sonnets bill a higher rate above 200K input tokens (6/22.50),
    # so they are labeled "≤200k" rather than "flat".
    *sonnet-4-5*|*4-5-sonnet*)   GW_RATE_IN=3;  GW_RATE_OUT=15; GW_RATE_SCOPE="≤200k" ;;
    *sonnet-4-6*|*4-6-sonnet*)   GW_RATE_IN=3;  GW_RATE_OUT=15 ;;
    *sonnet-5*|*5-sonnet*)       GW_RATE_IN=2;  GW_RATE_OUT=10 ;;
    *sonnet-4*|*4-sonnet*)       GW_RATE_IN=3;  GW_RATE_OUT=15; GW_RATE_SCOPE="≤200k" ;;  # retired
    *fable-5*|*5-fable*)         GW_RATE_IN=10; GW_RATE_OUT=50 ;;
    *haiku-4-5*|*4-5-haiku*)     GW_RATE_IN=1;  GW_RATE_OUT=5 ;;
  esac
fi

# ─── Platform detection ───────────────────────────────────────────────────────
OS_TYPE="$(uname -s)"

# ─── Cache helper (cross-platform) ───────────────────────────────────────────
cache_fresh() {
  local file="$1" max_age="$2"
  [[ -f "$file" ]] || return 1
  local now; now=$(date +%s)
  local mtime
  if [[ "$OS_TYPE" == "Darwin" ]]; then
    mtime=$(stat -f %m "$file" 2>/dev/null || echo 0)
  else
    mtime=$(stat -c %Y "$file" 2>/dev/null || echo 0)
  fi
  (( now - mtime < max_age ))
}

# ─── Setup cache directory ───────────────────────────────────────────────────
CACHE_DIR="${HOME}/.cache/claude/statusline"
mkdir -p "$CACHE_DIR" 2>/dev/null

# ─── Git info (cached 5s) ────────────────────────────────────────────────────
GIT_CACHE="${CACHE_DIR}/git"
if cache_fresh "$GIT_CACHE" 5; then
  IFS='|' read -r BRANCH AHEAD BEHIND MODIFIED < "$GIT_CACHE"
else
  BRANCH=$(git -C "$WORK_DIR" --no-optional-locks rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
  if [[ -n "$BRANCH" ]]; then
    # @{upstream} is git revision syntax, quoted so the shell (and shellcheck,
    # SC1083) treats the braces as literal rather than a brace expansion.
    AHEAD=$(git -C "$WORK_DIR" --no-optional-locks rev-list '@{upstream}..HEAD' 2>/dev/null | wc -l | tr -d ' ')
    BEHIND=$(git -C "$WORK_DIR" --no-optional-locks rev-list 'HEAD..@{upstream}' 2>/dev/null | wc -l | tr -d ' ')
    MODIFIED=$(git -C "$WORK_DIR" --no-optional-locks status --porcelain 2>/dev/null | wc -l | tr -d ' ')
  else
    AHEAD=0; BEHIND=0; MODIFIED=0
  fi
  echo "${BRANCH}|${AHEAD}|${BEHIND}|${MODIFIED}" > "$GIT_CACHE"
fi
BRANCH="$(strip_ctl "$BRANCH")"

# ─── PR + CI for the branch (cached, refreshed in the background) ────────────
# Rendered from the cache only. A stale cache is touched first, which doubles as
# the lock, then refreshed by a detached `--refresh-pr`. STATUSLINE_PR=0 turns
# it off. Cache lines are validated, since a file on disk is not trusted input.
# The glyph carries the state (● pass, ✗ fail, ◐ running, ○ no checks) because
# the Cornell brand theme renders OK, WARN and BAD in one colour.
PR_TXT=""; PR_LVL=""
if [[ "${STATUSLINE_PR:-1}" != 0 && -n "$BRANCH" && "$BRANCH" != HEAD ]] && command -v gh >/dev/null 2>&1; then
  PR_KEY=$(printf '%s|%s' "$WORK_DIR" "$BRANCH" | cksum); PR_KEY="${PR_KEY%% *}"
  PR_CACHE="${CACHE_DIR}/pr_${PR_KEY}"
  PR_TTL=${STATUSLINE_PR_TTL:-90}
  [[ "$PR_TTL" =~ ^[0-9]+$ ]] || PR_TTL=90
  if ! cache_fresh "$PR_CACHE" "$PR_TTL"; then
    [[ -f "$PR_CACHE" ]] || : > "$PR_CACHE"
    touch "$PR_CACHE" 2>/dev/null
    ( "$0" --refresh-pr "$WORK_DIR" "$BRANCH" "$PR_CACHE" >/dev/null 2>&1 & disown ) 2>/dev/null
  fi
  IFS='|' read -r PR_N PR_ST PR_CI < "$PR_CACHE" 2>/dev/null || true
  if [[ "${PR_N:-}" =~ ^[0-9]+$ ]]; then
    case "${PR_ST:-}" in
      OPEN)
        case "${PR_CI:-}" in
          pass) PR_TXT="● #${PR_N}"; PR_LVL=ok ;;
          fail) PR_TXT="✗ #${PR_N}"; PR_LVL=bad ;;
          pend) PR_TXT="◐ #${PR_N}"; PR_LVL=warn ;;
          *)    PR_TXT="○ #${PR_N}"; PR_LVL=muted ;;
        esac ;;
      MERGED) PR_TXT="#${PR_N} merged"; PR_LVL=muted ;;
      CLOSED) PR_TXT="#${PR_N} closed"; PR_LVL=muted ;;
    esac
  fi
fi
pr_color() { case "$PR_LVL" in ok) PR_CLR="$OK" ;; warn) PR_CLR="$WARN" ;; bad) PR_CLR="$BAD" ;; *) PR_CLR="$MUTED" ;; esac; }

# ─── Location + Weather: render from cache only, NEVER block on network ─────
# Prior design ran ipify+ipapi+open-meteo curls inline (worst case ~10s). Claude
# Code kills the statusline command at ~5s, before the cache file was written —
# so a slow/offline network produced a PERMANENT blank statusline (no cache ever
# landed, every render re-tried the same blocking calls and got killed again).
# Fix: render always reads whatever is on disk right now (or shows a placeholder
# if nothing's there yet) and a detached background process refreshes the cache
# for the *next* render whenever it's due. Render itself never touches the network.
LOCATION_CACHE="${CACHE_DIR}/location"
IP_CACHE="${CACHE_DIR}/location_ip"
WEATHER_CACHE="${CACHE_DIR}/weather"

# Cache format is LAT|LON|CITY. Only the city is rendered; the coordinates are
# consumed by the background refresher (see RLAT/RLON above), which reads
# STATUSLINE_FALLBACK_LAT/_LON itself. Discarding the first two fields here
# rather than binding dead names keeps this honest about what the render path
# actually uses.
if [[ "$HOME_SET" == "true" ]]; then
  WX_CITY="${STATUSLINE_HOME_CITY:-…}"        # configured home beats any cached lookup
elif [[ -f "$LOCATION_CACHE" ]]; then
  IFS='|' read -r _ _ WX_CITY < "$LOCATION_CACHE"
else
  # No cache yet. Fall back to a configured city if set, else a neutral
  # placeholder — no personal default is hardcoded here.
  WX_CITY="${STATUSLINE_FALLBACK_CITY:-…}"
fi
WX_CITY="$(strip_ctl "$WX_CITY")"

# Cache stores raw components: CODE|TEMP|FEEL|WIND (icon derived at render time
# for day/night). FEEL is discarded positionally: the refresher still caches
# apparent temperature, but the rendered LOC row shows only TEMP and WIND, so
# binding a name for it would assert a use that does not exist.
# City-only home location has no coordinates, so any cached reading belongs to
# some other place or time: show the placeholder, never a stale number.
if [[ -f "$WEATHER_CACHE" ]] && ! { [[ "$HOME_SET" == "true" ]] && [[ -z "$HOME_LAT" ]]; }; then
  IFS='|' read -r WX_CODE WX_TEMP _ WX_WIND < "$WEATHER_CACHE"
else
  WX_CODE="-1"; WX_TEMP="…"; WX_WIND="…"
fi

# Kick a background refresh if either cache is stale/missing. The refresher
# guards itself with a lock file (see --refresh-location-weather mode above),
# so it's safe to fire this on every render without piling up processes.
# With a home location only weather can go stale, and only if there are
# coordinates to fetch it for.
if [[ "$HOME_SET" == "true" ]]; then
  if [[ -n "$HOME_LAT" ]] && ! cache_fresh "$WEATHER_CACHE" 600; then
    ( "$0" --refresh-location-weather >/dev/null 2>&1 & disown ) 2>/dev/null
  fi
elif ! cache_fresh "$LOCATION_CACHE" 3600 || ! cache_fresh "$WEATHER_CACHE" 600; then
  ( "$0" --refresh-location-weather >/dev/null 2>&1 & disown ) 2>/dev/null
fi

# ─── Weather icon (day/night aware) ──────────────────────────────────────────
HOUR_NOW=$(date '+%-H')
if (( HOUR_NOW < 7 || HOUR_NOW >= 20 )); then IS_NIGHT=true; else IS_NIGHT=false; fi
# Every icon carries emoji presentation (U+FE0F) so it draws two columns wide,
# and WX_ICON_W records the columns it takes for the layout maths.
WX_ICON_W=2
case "$WX_CODE" in
  0)        $IS_NIGHT && WX_ICON="🌙"  || WX_ICON="☀️";;
  1)        $IS_NIGHT && WX_ICON="🌙"  || WX_ICON="🌤️";;
  2)        if $IS_NIGHT; then WX_ICON="☁️🌙"; WX_ICON_W=4; else WX_ICON="⛅"; fi;;
  3)        WX_ICON="☁️";;
  45|48)    WX_ICON="🌫️";;
  51|53|55) WX_ICON="🌦️";;
  56|57)    WX_ICON="🌧️❄️"; WX_ICON_W=4;;
  61|63|65) WX_ICON="🌧️";;
  66|67)    WX_ICON="🌧️❄️"; WX_ICON_W=4;;
  71|73|75) WX_ICON="❄️";;
  77)       WX_ICON="❄️";;
  80|81|82) WX_ICON="🌧️";;
  85|86)    WX_ICON="🌨️";;
  95|96|99) WX_ICON="⛈️";;
  *)        WX_ICON="🌡️";;
esac

# ─── Battery (cross-platform) ─────────────────────────────────────────────────
if [[ "$OS_TYPE" == "Darwin" ]]; then
  BATT_RAW=$(pmset -g batt 2>/dev/null | grep -o '[0-9]*%' | head -1)
  BATT_NUM="${BATT_RAW//%/}"
elif [[ -f /sys/class/power_supply/BAT0/capacity ]]; then
  BATT_NUM=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null)
else
  BATT_NUM=""
fi
BATT_NUM="$(strip_ctl "$BATT_NUM")"
[[ "$BATT_NUM" =~ ^[0-9]+$ ]] || BATT_NUM=""
if [[ -n "$BATT_NUM" ]]; then
  if (( BATT_NUM <= 20 )); then
    BATT_CLR="$BRED"; BATT_ICON="🪫"
  elif (( BATT_NUM <= 50 )); then
    BATT_CLR="$YELLOW"; BATT_ICON="🔋"
  else
    BATT_CLR="$BGREEN"; BATT_ICON="🔋"
  fi
fi

# ─── Time & Date ──────────────────────────────────────────────────────────────
TIME_RAW=$(date '+%-I:%M%p')
TIME_NOW=$(echo "${TIME_RAW%?}" | tr '[:upper:]' '[:lower:]')  # 2:45p / 10:30a
DATE_NOW=$(date '+%a %b %d')

# ─── Duration format ─────────────────────────────────────────────────────────
fmt_duration() {
  local s=$(( $1 / 1000 ))
  if (( s >= 3600 )); then
    printf '%dh%dm' $(( s / 3600 )) $(( (s % 3600) / 60 ))
  elif (( s >= 60 )); then
    printf '%dm%ds' $(( s / 60 )) $(( s % 60 ))
  else
    printf '%ds' "$s"
  fi
}
DUR_FMT=$(fmt_duration "$DURATION_MS")

# ─── Token format ─────────────────────────────────────────────────────────────
fmt_tokens() {
  local n=$1
  # Portable on both macOS bash 3.2 and NixOS: `bc` isn't guaranteed in PATH
  # on NixOS, and the escaped-string awk form (awk "BEGIN {printf \"%.1f\"...")
  # mangles under Mac bash 3.2's quoting, producing "0.0k0.0k". Passing the
  # value via -v with a single-quoted program avoids both failure modes.
  if (( n >= 1000000 )); then
    printf '%.1fM' "$(awk -v n="$n" 'BEGIN{printf "%.1f", n/1000000}')"
  elif (( n >= 1000 )); then
    printf '%.1fk' "$(awk -v n="$n" 'BEGIN{printf "%.1f", n/1000}')"
  else
    printf '%d' "$n"
  fi
}
IN_FMT=$(fmt_tokens "$IN_TOKENS")
OUT_FMT=$(fmt_tokens "$OUT_TOKENS")


# ─── Context percentage ──────────────────────────────────────────────────────
# Tokens in use against the model's whole context window, so it agrees with the
# token count and window label beside it. Not used_percentage: Claude Code
# measures that against the auto-compact window, which can be far smaller
# (307k tokens read 77% on a 1M model compacting at 400k). It is only the
# fallback for a session JSON that carries no token counts.
if [[ "$CUR_USAGE_PRESENT" == "true" ]]; then
  PCT=$(( (CUR_USAGE_SUM * 100 + EFFECTIVE_WIN / 2) / EFFECTIVE_WIN ))
else
  PCT=$(printf '%.0f' "$USED_PCT" 2>/dev/null || echo 0)
  # Measured against the reported window; rescale when a larger one was inferred.
  (( CTX_WIN_SIZE > 0 && CTX_WIN_SIZE < EFFECTIVE_WIN )) && PCT=$(( PCT * CTX_WIN_SIZE / EFFECTIVE_WIN ))
fi
(( PCT > 100 )) && PCT=100

# ─── Rate limits (Claude.ai Pro/Max only) ────────────────────────────────────
# Format a reset epoch (UTC) into a short local-time string: "1:40pm" if within
# 24h, "apr 23 7pm" otherwise. Returns empty if epoch is empty/null/0.
# Honors CLAUDE_STATUSLINE_TZ env var (e.g. "America/New_York"); otherwise
# uses the system's local timezone.
fmt_reset_time() {
  local epoch="$1"
  [[ -z "$epoch" ]] && return
  [[ "$epoch" == "null" ]] && return
  (( epoch == 0 )) && return
  local now_epoch delta fmt
  now_epoch=$(date +%s)
  delta=$(( epoch - now_epoch ))
  if (( delta < 86400 )); then
    fmt='+%-I:%M%p'
  else
    fmt='+%b %-d %-I%p'
  fi
  local tz="${CLAUDE_STATUSLINE_TZ:-}"
  if [[ "$OS_TYPE" == "Darwin" ]]; then
    if [[ -n "$tz" ]]; then
      TZ="$tz" date -r "$epoch" "$fmt" 2>/dev/null | tr '[:upper:]' '[:lower:]'
    else
      date -r "$epoch" "$fmt" 2>/dev/null | tr '[:upper:]' '[:lower:]'
    fi
  else
    if [[ -n "$tz" ]]; then
      TZ="$tz" date -d "@$epoch" "$fmt" 2>/dev/null | tr '[:upper:]' '[:lower:]'
    else
      date -d "@$epoch" "$fmt" 2>/dev/null | tr '[:upper:]' '[:lower:]'
    fi
  fi
}

# ─── Active skill marker (written by skill-marker.sh PostToolUse hook) ───────
# The Skill tool doesn't propagate into the statusline JSON payload, so we let
# a hook stamp a marker file and read it here. Fresh window is short so the
# indicator fades on its own once the skill has done its work.
SKILL_MARKER="${CACHE_DIR}/active_skill"
MARKER_TTL_SECS=60
ACTIVE_SKILL=""
if cache_fresh "$SKILL_MARKER" "$MARKER_TTL_SECS"; then
  IFS='|' read -r ACTIVE_SKILL _ < "$SKILL_MARKER" 2>/dev/null
fi

# Values from the session JSON or from files we do not write ourselves.
VERSION="$(strip_ctl "$VERSION")"
AGENT_NAME="$(strip_ctl "$AGENT_NAME")"
WORKTREE_NAME="$(strip_ctl "$WORKTREE_NAME")"
WORKTREE_BRANCH="$(strip_ctl "$WORKTREE_BRANCH")"
ACTIVE_SKILL="$(strip_ctl "$ACTIVE_SKILL")"

# ═══ Slim layout ═════════════════════════════════════════════════════════════
# Six zones, two lines, each line running the full width of the terminal as
# a grid with two shared dividers:
#
#   model · auth · version      │  12% · 1M ctx · in · out  │       5h · 7d
#   project · branch · ↑↓ · mod │  +add -del · time · cost  │ city · time · wx
#
# The left column is flush left, the right column flush right, the middle
# column centred, and the dividers sit in the same columns on both lines. When
# the terminal is too narrow for that, the six zones fall back to three lines
# of two.
#
# Each zone keeps its own visible width as it is built, so the padding can be
# computed without parsing escape codes back out of the coloured text.

# Visible width of plain text: count UTF-8 code points by dropping continuation
# bytes in the C locale. Portable to macOS bash 3.2 (no wcwidth). Glyphs drawn
# two columns wide (emoji) pass their width explicitly to put/add instead.
_vlen() { local LC_ALL=C s="$1"; s="${s//[$'\200'-$'\277']/}"; VLEN=${#s}; }

# ─── Pill style ──────────────────────────────────────────────────────────────
# Each group is drawn as a coloured chip: a dark tint of the group's own hue
# behind it, the hue itself on its label, and status colours (green, amber,
# red) on the numbers that can go wrong. Settings, all optional:
#   STATUSLINE_STYLE=pill|chips|plain
#       pill:  ONE pill, coloured segments joined by powerline arrows (default;
#              needs a Nerd Font, like the branch icon)
#       chips: separate chips spread across the line
#       plain: the old look, text colours only
#   STATUSLINE_PILL_CAPS=block|round|none
#       block: half-block ends, drawn by every font (default)
#       round: rounded ends, needs a Nerd Font
#       none:  square chips
#   STATUSLINE_TRUECOLOR=1|0       force 24-bit or 256 colours (default: COLORTERM)
STYLE=pills; POWERLINE=false
case "${STATUSLINE_STYLE:-pill}" in
  plain)        STYLE=plain ;;
  chips|pills)  ;;
  *)            POWERLINE=true ;;
esac
case "${STATUSLINE_PILL_CAPS:-block}" in
  round) CAP_L=$'\xee\x82\xb6'; CAP_R=$'\xee\x82\xb4' ;;   # U+E0B6, U+E0B4
  none)  CAP_L="";              CAP_R="" ;;
  *)     CAP_L="▐";             CAP_R="▌" ;;
esac
# One pill: the chips carry no ends of their own; the join draws them.
PL_L=$'\xee\x82\xb6'; PL_SEP=$'\xee\x82\xb0'; PL_R=$'\xee\x82\xb4'   # U+E0B6, U+E0B0, U+E0B4
$POWERLINE && { CAP_L=""; CAP_R=""; }
TRUECOLOR=false
[[ "${COLORTERM:-}" == truecolor || "${COLORTERM:-}" == 24bit ]] && TRUECOLOR=true
[[ "${STATUSLINE_TRUECOLOR:-}" == 1 ]] && TRUECOLOR=true
[[ "${STATUSLINE_TRUECOLOR:-}" == 0 ]] && TRUECOLOR=false

_esc() { # _esc 38|48 "R G B" N256 -> ESCV holds the fg (38) or bg (48) code
  local r g b
  if $TRUECOLOR; then read -r r g b <<< "$2"; ESCV=$'\033['"$1;2;$r;$g;${b}m"
  else ESCV=$'\033['"$1;5;${3}m"; fi
}
# hue NAME FG_RGB FG_256 TINT_RGB TINT_256 -> FG_NAME, BG_NAME, CAP_NAME
hue() {
  if [[ "$STYLE" == plain ]]; then
    printf -v "FG_$1" '%s' $'\033['"${6}m"; printf -v "BG_$1" '%s' ""; printf -v "CAP_$1" '%s' ""
    return
  fi
  _esc 38 "$2" "$3"; printf -v "FG_$1" '%s' "$ESCV"
  _esc 48 "$4" "$5"; printf -v "BG_$1" '%s' "$ESCV"
  _esc 38 "$4" "$5"; printf -v "CAP_$1" '%s' "$ESCV"
}
#     name    label colour     256  chip tint      256  plain ANSI
hue slate  "228 233 255" 189 "72 80 115"   60  37
hue blue   "178 208 255" 153 "38 68 140"   25  36
hue green  "196 238 196" 151 "34 100 56"   28  32
hue purple "218 195 255" 183 "88 62 150"   97  35
hue teal   "155 228 242" 117 "20 100 115"  30  36
hue gold   "255 223 145" 222 "120 90 20"   94  33
hue pink   "255 185 208" 218 "140 52 85"   89  35
hue red    "255 205 205" 224 "150 36 40"   88  31
if [[ "$STYLE" == plain ]]; then
  OK="$BGREEN"; WARN="$BYELLOW"; BAD="$BRED"; MUTED="$DIM"; TEXT="$WHITE"
else
  _esc 38 "186 240 130" 156; OK=$'\033[1m'"$ESCV"
  _esc 38 "255 200 110" 215; WARN=$'\033[1m'"$ESCV"
  _esc 38 "255 130 150" 211; BAD=$'\033[1m'"$ESCV"
  _esc 38 "186 192 215" 250; MUTED="$ESCV"
  _esc 38 "230 232 239" 255; TEXT="$ESCV"
fi
level() { # level PCT WARN_AT BAD_AT -> LVL holds OK, WARN or BAD's colour
  if (( $1 >= $3 )); then LVL="$BAD"; elif (( $1 >= $2 )); then LVL="$WARN"; else LVL="$OK"; fi
}

# ─── Themes ──────────────────────────────────────────────────────────────────
# STATUSLINE_THEME=NAME (set it in ~/.claude/statusline.env). Pill and chips
# styles only. A theme is a palette handed out by position, one colour per
# segment, cycling; `default` keeps each group's own hue. Text on every segment
# is picked for contrast (dark on light fills, light on dark ones), and the
# green/amber/red status colours switch with it.
#   GTA VI     gta-vi (sunset gradient, deep violet to warm yellow, spread over
#              however many segments show), gta-vi-classic (five flat colours),
#              gta-vi-pastel (the same five, softened)
#   Matrix     matrix (dark greens, green text), matrix-minimal (black
#              fills, green text)
#   Greyscale  greyscale-minimal (dark greys), greyscale-light (light greys)
#   Broncos    broncos-classic (team orange and navy, alternating)
#   Colour     cornell (reds, pinks, whites, greys, faded), evergreen (red, green,
#              white, grey, faded)
#   Popular    catppuccin, gruvbox-rainbow, tokyo-night, pastel-powerline,
#              nord, dracula, solarized, rose-pine, monokai, one-dark
#   STATUSLINE_THEME_FADE=N (0..80) lightens any of them toward white on top of
#   its own fade, for the washed-out look. statusline-theme.sh lists,
#   cycles and sets them.
THEME="${STATUSLINE_THEME:-default}"
# statusline-theme.sh writes the theme it picked here; it wins over the
# env var until `statusline-theme.sh reset`, so themes can change mid-session.
THEME_OVERRIDE_FILE="${STATUSLINE_THEME_FILE:-${CACHE_DIR}/theme}"
if [[ -f "$THEME_OVERRIDE_FILE" ]]; then
  _ov=$(head -n 1 "$THEME_OVERRIDE_FILE" 2>/dev/null | tr -dc 'a-z0-9-')
  [[ -n "$_ov" ]] && THEME="$_ov"
fi
THEME_BG=(); THEME_DARK=(); T_SOLID=false; T_BRAND=false; T_FADE=0; THEME_GRAD=false; THEME_N=0; T_LEAD=""; T_LEAD_W=0; T_LEAD_FG="163 174 210"; T_FGL="230 232 239"
case "$THEME" in
  # An entry may end in :L or :D to force light or dark text (default: by brightness).
  gta-vi)           THEME_BG=(3B146B 7B208F C9349B:L F36A78 F87572 FF9B55 FFB458); THEME_GRAD=true ;;
  gta-vi-classic)   THEME_BG=(6A1B9A FF2E8A FF7A2F FFC23C 1FC8C0) ;;
  gta-vi-pastel)    THEME_BG=(B79CED FF9EC7 FFB88C FFE29A 8FE3D6); T_SOLID=true ;;   # the first guessed palette: purple, hot pink, orange, gold, sea
  pastel-powerline) THEME_BG=(DA627D FCA17D 86BBD8 06969A 33658A); PL_R="$PL_SEP" ;;
  catppuccin)       THEME_BG=(FAB387 F9E2AF A6E3A1 74C7EC B4BEFE) ;;
  gruvbox-rainbow)  THEME_BG=(D79921 689D6A 458588 665C54 3C3836); T_FGL="251 241 199" ;;
  tokyo-night)      THEME_BG=(769FF0 394260 212736 1D2230 1A1B26); T_FGL="227 229 229"
                    PL_SEP="$PL_R" ;;
  # Faded: a real palette lightened toward white by T_FADE percent (the soft,
  # washed look), and fixed, so STATUSLINE_THEME_ALPHA does not apply.
  # Cornell brand rules (brand.cornell.edu/design-center/colors), WCAG AA text pairings:
  #   Carnelian B31B1B takes white or light gray text. (Secondary red EF4035 is graphic-only; its text shade DF1E12 also would.)
  #   Dark warm gray A2998B and sea gray 9FAD9F list pure black text; we use the brand dark gray 222222, the lightest brand colour that still clears 4.5:1 on both (5.7 and 6.8), revert to "0 0 0" for the literal pairing. (Light gray F7F7F7 takes Carnelian or 222222 text, an entry ending :G, unused here since it glares.)
  # T_BRAND keeps every character in a chip to that one approved text colour (no green,
  # amber or pink status text), draws the fills exactly (no see-through alpha, no fade),
  # and leaves the signalling to the context circle and the bold weight.
  cornell)          THEME_BG=(B31B1B A2998B 9FAD9F A2998B 9FAD9F A2998B); THEME_GRAD=true; T_SOLID=true; T_BRAND=true; T_FGL="247 247 247" ;;
  evergreen)        THEME_BG=(C23B4B 2E7D5B F5F5F5 8D949B 1F5C42); T_FADE=35 ;;
  # Denver Broncos: the real orange FB4F14 and navy 002244, alternating.
  # Status green, amber and red only reach 3.2-3.6:1 on orange, so like cornell
  # it keeps one text colour per fill (T_BRAND): 222222 on orange (4.7:1),
  # white on navy (16:1).
  broncos-classic)  THEME_BG=(FB4F14 002244 FB4F14 002244 FB4F14 002244); T_SOLID=true; T_BRAND=true; T_FGL="255 255 255" ;;
  # Popular editor palettes, as published.
  nord)             THEME_BG=(5E81AC 88C0D0 A3BE8C EBCB8B B48EAD) ;;
  dracula)          THEME_BG=(BD93F9 FF79C6 8BE9FD 50FA7B FFB86C) ;;
  solarized)        THEME_BG=(268BD2 2AA198 859900 B58900 CB4B16) ;;
  rose-pine)        THEME_BG=(C4A7E7 EB6F92 F6C177 EBBCBA 9CCFD8) ;;
  monokai)          THEME_BG=(F92672 FD971F E6DB74 A6E22E 66D9EF) ;;
  one-dark)         THEME_BG=(61AFEF C678DD 98C379 E5C07B E06C75) ;;
  # Solid, no fade.
  greyscale-minimal) THEME_BG=(2E2E2E 3A3A3A 464646 525252 5E5E5E); T_FGL="222 222 222"; T_SOLID=true ;;
  greyscale-light)  THEME_BG=(F2F2F2 E3E3E3 D4D4D4 C5C5C5 B6B6B6); T_SOLID=true ;;
  matrix)           THEME_BG=(031A0A 052B10 073D17 0A4F1E 0D6126); T_FGL="90 255 130"; T_SOLID=true ;;
  matrix-minimal)   THEME_BG=(0A0A0A 131313 0C150C 1A1A1A 0E110E); T_FGL="70 255 110"; T_SOLID=true ;;
esac
if ! $T_BRAND && [[ "${STATUSLINE_THEME_FADE:-}" =~ ^[0-9]+$ ]]; then   # extra wash, on top of the theme's own
  (( STATUSLINE_THEME_FADE > 80 )) && STATUSLINE_THEME_FADE=80
  T_FADE=$(( T_FADE + STATUSLINE_THEME_FADE )); (( T_FADE > 90 )) && T_FADE=90
fi
(( T_FADE > 0 )) && T_SOLID=true
THEME_ACTIVE=false
# Fake transparency: ANSI colours have no alpha, so each theme fill is blended
# with the terminal's own background. STATUSLINE_THEME_ALPHA=20..100 is how much
# of the theme colour shows (100 = solid, the default); STATUSLINE_TERM_BG="R G B"
# is that background (default is a dark slate; set it to match your terminal).
THEME_ALPHA=100
[[ "${STATUSLINE_THEME_ALPHA:-}" =~ ^[0-9]+$ ]] && THEME_ALPHA="$STATUSLINE_THEME_ALPHA"
(( THEME_ALPHA > 100 )) && THEME_ALPHA=100; (( THEME_ALPHA < 20 )) && THEME_ALPHA=20
TBR=42; TBG=46; TBB=54
if [[ "${STATUSLINE_TERM_BG:-}" =~ ^([0-9]{1,3})\ ([0-9]{1,3})\ ([0-9]{1,3})$ ]]; then
  TBR="${BASH_REMATCH[1]}"; TBG="${BASH_REMATCH[2]}"; TBB="${BASH_REMATCH[3]}"
  (( TBR > 255 || TBG > 255 || TBB > 255 )) && { TBR=42; TBG=46; TBB=54; }
fi
_to256() { echo $(( 16 + 36 * ((${1} * 5 + 127) / 255) + 6 * ((${2} * 5 + 127) / 255) + (${3} * 5 + 127) / 255 )); }
if [[ "$STYLE" == pills ]] && (( ${#THEME_BG[@]} > 0 )); then
  THEME_ACTIVE=true
  for ti in "${!THEME_BG[@]}"; do
    hx="${THEME_BG[ti]}"; force=""
    if [[ "$hx" == *:* ]]; then force="${hx#*:}"; hx="${hx%%:*}"; fi
    tr=$((16#${hx:0:2})); tg=$((16#${hx:2:2})); tb=$((16#${hx:4:2}))
    if (( T_FADE > 0 )); then          # lighten toward white (the pastel look)
      tr=$(( tr + (255 - tr) * T_FADE / 100 )); tg=$(( tg + (255 - tg) * T_FADE / 100 )); tb=$(( tb + (255 - tb) * T_FADE / 100 ))
    fi
    if (( THEME_ALPHA < 100 )) && ! $T_SOLID; then   # blend over the terminal background
      tr=$(( (tr * THEME_ALPHA + TBR * (100 - THEME_ALPHA)) / 100 ))
      tg=$(( (tg * THEME_ALPHA + TBG * (100 - THEME_ALPHA)) / 100 ))
      tb=$(( (tb * THEME_ALPHA + TBB * (100 - THEME_ALPHA)) / 100 ))
    fi
    if [[ "$force" == G ]]; then
      THEME_DARK[ti]=2; fgc="34 34 34"
    elif [[ "$force" == D ]] || { [[ "$force" != L ]] && (( (299 * tr + 587 * tg + 114 * tb) / 1000 > 100 )); }; then
      THEME_DARK[ti]=1; fgc="17 17 27"; $T_BRAND && fgc="34 34 34"
    else THEME_DARK[ti]=0; fgc="$T_FGL"; fi
    read -r fr fg2 fb <<< "$fgc"
    hue "t$ti" "$fgc" "$(_to256 "$fr" "$fg2" "$fb")" "$tr $tg $tb" "$(_to256 "$tr" "$tg" "$tb")" 37
  done
  _esc 38 "190 245 140" 156; OK_L=$'\033[1m'"$ESCV"
  _esc 38 "255 215 120" 222;  WARN_L=$'\033[1m'"$ESCV"
  _esc 38 "255 160 178" 217;  BAD_L=$'\033[1m'"$ESCV"
  _esc 38 "196 202 225" 252;  MUTED_L="$ESCV"
  _esc 38 "$T_FGL" 255;       TEXT_L="$ESCV"
  _esc 38 "6 62 26" 22;    OK_D=$'\033[1m'"$ESCV"
  _esc 38 "92 40 0" 94;    WARN_D=$'\033[1m'"$ESCV"
  _esc 38 "128 0 24" 88;    BAD_D=$'\033[1m'"$ESCV"
  _esc 38 "40 40 60" 59;   MUTED_D="$ESCV"
  _esc 38 "17 17 27" 16;   TEXT_D="$ESCV"
  if $T_BRAND; then   # one approved text colour per fill: light gray on red, pure black on warm gray
    _esc 38 "$T_FGL" 255; TEXT_L="$ESCV"; MUTED_L="$TEXT_L"; OK_L=$'\033[1m'"$TEXT_L"; WARN_L="$OK_L"; BAD_L="$OK_L"
    _esc 38 "34 34 34" 235; TEXT_D="$ESCV"; MUTED_D="$TEXT_D"; OK_D=$'\033[1m'"$TEXT_D"; WARN_D="$OK_D"; BAD_D="$OK_D"
    _esc 38 "34 34 34" 235; TEXT_G="$ESCV"; MUTED_G="$TEXT_G"; OK_G=$'\033[1m'"$TEXT_G"; WARN_G="$OK_G"; BAD_G="$OK_G"
  fi
fi
set_class() { # set_class 1|0: status colours for a dark-text (light fill) or light-text segment
  if [[ "$1" == 2 ]]; then OK="$OK_G"; WARN="$WARN_G"; BAD="$BAD_G"; MUTED="$MUTED_G"; TEXT="$TEXT_G"
  elif [[ "$1" == 1 ]]; then OK="$OK_D"; WARN="$WARN_D"; BAD="$BAD_D"; MUTED="$MUTED_D"; TEXT="$TEXT_D"
  else OK="$OK_L"; WARN="$WARN_L"; BAD="$BAD_L"; MUTED="$MUTED_L"; TEXT="$TEXT_L"; fi
}

SEP=" · "
for _z in A B C D E F; do printf -v "Z_$_z" '%s' ""; printf -v "W_$_z" '%s' 0; done
PILL_ON=false; PILL_BG=""; PILL_ITEMS=0; P_REAL=0; PZ=""; ACC=""

# add ZONE COLOUR TEXT [WIDTH]: append to the zone's current item, no separator.
# Inside a chip every segment re-applies the chip's background, since each one
# ends in a full reset.
add() {
  local z="$1" c="$2" t="$3" w="${4:-}"
  [[ -z "$t" ]] && return
  local zn="Z_$z" wn="W_$z"
  if [[ -z "$w" ]]; then _vlen "$t"; w=$VLEN; fi
  printf -v "$zn" '%s%s%s%s%s' "${!zn}" "$PILL_BG" "$c" "$t" "$RESET"
  printf -v "$wn" '%s' "$(( ${!wn} + w ))"
}
# put ZONE COLOUR TEXT [WIDTH]: start a new item, separated by a muted dot.
put() {
  [[ -z "$3" ]] && return
  local zn="Z_$1"
  if $PILL_ON; then
    (( PILL_ITEMS > 0 )) && add "$1" "$MUTED" "$SEP" 3
    PILL_ITEMS=$(( PILL_ITEMS + 1 )); P_REAL=$(( P_REAL + 1 ))
  else
    [[ -n "${!zn}" ]] && add "$1" "$MUTED" "$SEP" 3
  fi
  add "$@"
}
# pill ZONE HUE ... pill_end: group the items put in between into one chip.
# Pill style builds each chip on its own and appends it to PILL_S (text),
# PILL_W (width) and PILL_Z (zone) for the justified layout below; a chip that
# ends up with no items is dropped. Plain style keeps adding to the zone grid.
PILL_S=(); PILL_W=(); PILL_Z=(); PILL_CAP=(); PILL_BGC=()
SKIP_ZONES=""   # zones left out because the line is too narrow
PILL_PAD=1   # a space inside each end; the output drops it if the line is too long
pill() {
  local hn="$2" ti
  if $THEME_ACTIVE; then
    local cnt=${#PILL_S[@]} ns=${#THEME_BG[@]}
    if $THEME_GRAD && (( THEME_N > 1 )); then
      # evenly along the gradient: chip 0 is the first stop, the last chip the last
      ti=$(( (2 * cnt * (ns - 1) + THEME_N - 1) / (2 * (THEME_N - 1)) )); (( ti > ns - 1 )) && ti=$(( ns - 1 ))
    else ti=$(( cnt % ns )); fi
    hn="t$ti"; set_class "${THEME_DARK[ti]}"
  fi
  PZ="$1"; local zn="Z_$1" wn="W_$1" fg="FG_$hn" bg="BG_$hn" cap="CAP_$hn"
  P_REAL=0; PILL_ITEMS=0
  ACC=$'\033[1m'"${!fg}"; P_CAPC="${!cap}"
  if [[ "$STYLE" == pills ]]; then
    printf -v "$zn" '%s' ""; printf -v "$wn" '%s' 0
    add "$1" "$P_CAPC" "$CAP_L" 1
    PILL_BG="${!bg}"
    (( PILL_PAD )) && add "$1" "" " " 1
  else
    [[ -n "${!zn}" ]] && PILL_ITEMS=1             # plain: chips join with a dot
  fi
  PILL_ON=true
}
pill_end() {
  local zn="Z_$PZ" wn="W_$PZ" n
  if [[ "$STYLE" == pills ]]; then
    if (( P_REAL > 0 )) && [[ " $SKIP_ZONES " != *" $PZ "* ]]; then
      (( PILL_PAD )) && add "$PZ" "" " " 1
      n=${#PILL_S[@]}
      PILL_CAP[n]="$P_CAPC"; PILL_BGC[n]="$PILL_BG"
      PILL_BG=""; add "$PZ" "$P_CAPC" "$CAP_R" 1
      PILL_S[n]="${!zn}"; PILL_W[n]="${!wn}"; PILL_Z[n]="$PZ"
    fi
    printf -v "$zn" '%s' ""; printf -v "$wn" '%s' 0
  fi
  PILL_ON=false; PILL_BG=""; ACC=""
}

# Plain style keeps the original six zones; pill style draws chips.
if [[ "$STYLE" == plain ]]; then
# ─── A: who and what ─────────────────────────────────────────────────────────
pill A slate
MODEL_SHOW="$MODEL"
[[ "$STYLE" == pills ]] && MODEL_SHOW="${MODEL% (*context)}"
put A "$ACC"   "$MODEL_SHOW"
put A "$OK"    "$AUTH_TAG"
put A "$MUTED" "v${VERSION}"
if [[ -n "$VIM_MODE" ]] && [[ "$VIM_MODE" != "null" ]]; then
  if [[ "$VIM_MODE" == "INSERT" ]]; then put A "$OK" "INS"; else put A "$ACC" "NOR"; fi
fi
pill_end
pill A pink
if [[ -n "$AGENT_NAME" ]] && [[ "$AGENT_NAME" != "null" ]]; then
  put A "$ACC" "⚙️" 2; add A "$ACC" " ${AGENT_NAME}"
fi
if [[ -n "$ACTIVE_SKILL" ]]; then
  put A "$ACC" "🔌" 2; add A "$ACC" " ${ACTIVE_SKILL}"
fi
pill_end

# ─── B: context window ───────────────────────────────────────────────────────
pill B blue
level "$PCT" 70 90
put B "$LVL"   "${PCT}%"
put B "$ACC"   "${CTX_WIN_LABEL} ctx"
put B "$TEXT"  "in ${IN_FMT}"
put B "$TEXT"  "out ${OUT_FMT}"
# Cornell gateway rate: flat $/1M-token input/output, display only.
if [[ "$AUTH_TAG" == GW:* ]] && [[ -n "$GW_RATE_IN" ]]; then
  put B "$MUTED" "\$${GW_RATE_IN}/\$${GW_RATE_OUT} ${GW_RATE_SCOPE}"
fi
pill_end

# ─── C: plan limits ──────────────────────────────────────────────────────────
if [[ -n "$RL_5H_PCT" ]] && [[ "$RL_5H_PCT" != "null" ]]; then
  RL_5H_NUM=$(_int "$RL_5H_PCT")
  level "$RL_5H_NUM" 50 80
  pill C green
  put C "$ACC" "5h"; add C "$LVL" " ${RL_5H_NUM}%"
  add C "$MUTED" "$(t=$(fmt_reset_time "$RL_5H_RESETS"); [[ -n "$t" ]] && printf ' → %s' "$t")"
  pill_end
fi
if [[ -n "$RL_7D_PCT" ]] && [[ "$RL_7D_PCT" != "null" ]]; then
  RL_7D_NUM=$(_int "$RL_7D_PCT")
  level "$RL_7D_NUM" 50 80
  pill C purple
  put C "$ACC" "7d"; add C "$LVL" " ${RL_7D_NUM}%"
  add C "$MUTED" "$(t=$(fmt_reset_time "$RL_7D_RESETS"); [[ -n "$t" ]] && printf ' → %s' "$t")"
  pill_end
fi

# ─── D: repository ───────────────────────────────────────────────────────────
pill D slate
put D "$ACC" "$PROJ_NAME"
if [[ -n "$BRANCH" ]]; then
  if (( AHEAD > 0 || BEHIND > 0 )); then
    put D "$WARN" "$BRANCH"; put D "$WARN" "↑${AHEAD} ↓${BEHIND}"
  else
    put D "$OK" "$BRANCH";   put D "$MUTED" "↑${AHEAD} ↓${BEHIND}"
  fi
  if [[ -n "$PR_TXT" ]]; then pr_color; put D "$PR_CLR" "$PR_TXT"; fi
  if (( MODIFIED > 0 )); then put D "$BAD" "~${MODIFIED} mod"; else put D "$MUTED" "clean"; fi
else
  put D "$MUTED" "no git"
fi
if [[ -n "$WORKTREE_NAME" ]] && [[ "$WORKTREE_NAME" != "null" ]]; then
  put D "$WARN" "wt ${WORKTREE_NAME}"
  [[ -n "$WORKTREE_BRANCH" ]] && add D "$MUTED" "(${WORKTREE_BRANCH})"
fi
pill_end

# ─── E: this session ─────────────────────────────────────────────────────────
pill E teal
put E "$OK" "+${LINES_ADD}"; add E "$BAD" " -${LINES_DEL}"
put E "$ACC" "$DUR_FMT"
if [[ -n "$BATT_NUM" ]]; then
  case "$BATT_CLR" in
    "$BRED") BLVL="$BAD" ;; "$YELLOW") BLVL="$WARN" ;; *) BLVL="$OK" ;;
  esac
  _vlen "${BATT_NUM}%"
  put E "$BLVL" "${BATT_ICON} ${BATT_NUM}%" $(( 3 + VLEN ))
fi
pill_end
# Cost: gateway and cloud providers show an estimate (Claude Code prices it at
# Anthropic list rates, the real charge differs); a direct API key shows the
# exact figure; subscribers show nothing, since the plan already covers it.
pill E gold
if [[ "$AUTH_TAG" == GW:* ]] || [[ "$AUTH_TAG" == "GW" ]] || [[ -n "$PROVIDER_TAG" && "$AUTH_TAG" == "$PROVIDER_TAG" ]]; then
  put E "$ACC" "~$(printf '$%.4f' "$COST") est"
elif [[ "$AUTH_TAG" == API:* ]] || [[ "$AUTH_TAG" == "API" ]]; then
  put E "$ACC" "$(printf '$%.4f' "$COST")"
fi
pill_end

# ─── F: place and time ───────────────────────────────────────────────────────
pill F slate
put F "$ACC"  "$WX_CITY"
put F "$TEXT" "$TIME_NOW"
put F "$MUTED" "$DATE_NOW"
put F "$TEXT" "$WX_ICON" "$WX_ICON_W"; add F "$TEXT" " ${WX_TEMP}°F ${WX_WIND}mph"
pill_end

else
# ═══ Chips: one quantity each ═══════════════════════════════════════════════
# Each chip holds one thing: a bold value, a short muted detail, and a mini
# gauge where there is a limit. Zero values (ahead/behind, modified files) and
# repeats (version, auth, date, "1M ctx") are left out.

# bar PCT CELLS COLOUR: a mini gauge in the open chip, filled cells in COLOUR.
bar() {
  local f i s="" e=""
  f=$(( ($1 * $2 + 50) / 100 )); (( f > $2 )) && f=$2; (( f < 0 )) && f=0
  for (( i = 0; i < f; i++ )); do s+="▰"; done
  for (( i = f; i < $2; i++ )); do e+="▱"; done
  add "$PZ" "$3" " $s" $(( f + 1 )); add "$PZ" "$MUTED" "$e" $(( $2 - f ))
}
# fmt_reset_short EPOCH -> "1:52a" within a day, "Wed 10a" beyond
fmt_reset_short() {
  local epoch="$1" fmt tz="${CLAUDE_STATUSLINE_TZ:-}" out
  [[ "$epoch" =~ ^[0-9]+$ ]] || return
  (( epoch == 0 )) && return
  if (( epoch - $(date +%s) < 86400 )); then fmt='+%-I:%M%p'; else fmt='+%a %-I%p'; fi
  if [[ "$OS_TYPE" == "Darwin" ]]; then
    if [[ -n "$tz" ]]; then out=$(TZ="$tz" date -r "$epoch" "$fmt" 2>/dev/null); else out=$(date -r "$epoch" "$fmt" 2>/dev/null); fi
  else
    if [[ -n "$tz" ]]; then out=$(TZ="$tz" date -d "@$epoch" "$fmt" 2>/dev/null); else out=$(date -d "@$epoch" "$fmt" 2>/dev/null); fi
  fi
  out="${out/AM/a}"; out="${out/PM/p}"; out="${out/am/a}"; out="${out/pm/p}"
  printf '%s' "$out"
}
# tok_short N -> "517k", "64.6k", "1.2M"
tok_short() {
  if (( $1 >= 100000 && $1 < 1000000 )); then printf '%dk' $(( ($1 + 500) / 1000 ))
  else fmt_tokens "$1"; fi
}

# ─── Chip set ────────────────────────────────────────────────────────────────
# One line: model, context (used of window), the two limits with their reset
# times, repo, place. Gauges are off by default to keep it to one line;
# STATUSLINE_BAR_CELLS=N (1 to 10) brings them back. If the terminal is still
# too narrow, the output section falls back to two lines.
BAR_CELLS=0
[[ "${STATUSLINE_BAR_CELLS:-}" =~ ^([1-9]|10)$ ]] && BAR_CELLS="$STATUSLINE_BAR_CELLS"
RESET_5H=""; RESET_7D=""; RL_5H_NUM=""; RL_7D_NUM=""
if [[ -n "$RL_5H_PCT" ]] && [[ "$RL_5H_PCT" != "null" ]]; then
  RL_5H_NUM=$(_int "$RL_5H_PCT"); RESET_5H=$(fmt_reset_short "$RL_5H_RESETS")
fi
if [[ -n "$RL_7D_PCT" ]] && [[ "$RL_7D_PCT" != "null" ]]; then
  RL_7D_NUM=$(_int "$RL_7D_PCT"); RESET_7D=$(fmt_reset_short "$RL_7D_RESETS")
fi
CTX_TOK=""
if [[ "$CUR_USAGE_PRESENT" == "true" ]] && (( CUR_USAGE_SUM > 0 )); then
  CTX_TOK=$(tok_short "$CUR_USAGE_SUM")
fi
COST_TXT=""
if [[ "$AUTH_TAG" == GW:* ]] || [[ "$AUTH_TAG" == "GW" ]] || [[ -n "$PROVIDER_TAG" && "$AUTH_TAG" == "$PROVIDER_TAG" ]]; then
  COST_TXT="~$(printf '$%.2f' "$COST")"
elif [[ "$AUTH_TAG" == API:* ]] || [[ "$AUTH_TAG" == "API" ]]; then
  COST_TXT="$(printf '$%.2f' "$COST")"
fi
# Who is signed in: "OAuth Max", "Gateway cornell", "API ..1a2b", "Bedrock".
# Subscription sign-ins read green; anything billed per token reads gold. A
# Claude profile other than the default (CLAUDE_CONFIG_DIR=~/.claude-work)
# adds its name to an OAuth sign-in only, where two accounts would otherwise
# look alike; a gateway or key already says which account it is.
cap_first() { # cap_first WORD -> CAPV holds it with a capital first letter (pure bash 3.2, no fork)
  local w="$1" c="${1:0:1}" lo=abcdefghijklmnopqrstuvwxyz up=ABCDEFGHIJKLMNOPQRSTUVWXYZ pre
  CAPV="$w"
  [[ -n "$c" ]] || return 0
  pre="${lo%%"$c"*}"
  [[ "$pre" != "$lo" ]] && CAPV="${up:${#pre}:1}${w:1}"
  return 0
}
case "$AUTH_TAG" in
  OAuth·*) AUTH_SHOW="OAuth ${AUTH_TAG#OAuth·}"; AUTH_CLR=OK ;;
  OAuth)   AUTH_SHOW="OAuth";                    AUTH_CLR=OK ;;
  GW:*)    cap_first "${AUTH_TAG#GW:}"; AUTH_SHOW="Gateway ${CAPV}";  AUTH_SHOW="${AUTH_SHOW//·/ }"; AUTH_CLR=WARN ;;
  GW)      AUTH_SHOW="Gateway";                  AUTH_CLR=WARN ;;
  API:*)   AUTH_SHOW="API ${AUTH_TAG#API:}";     AUTH_CLR=WARN ;;
  *)       AUTH_SHOW="$AUTH_TAG";                AUTH_CLR=WARN ;;
esac
PROFILE_SHOW=""
if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
  PROFILE_SHOW=$(basename "${CLAUDE_CONFIG_DIR%/}"); PROFILE_SHOW="${PROFILE_SHOW#.}"
  PROFILE_SHOW="${PROFILE_SHOW#claude-}"; PROFILE_SHOW="$(strip_ctl "${PROFILE_SHOW:0:16}")"
  [[ "$PROFILE_SHOW" == "claude" ]] && PROFILE_SHOW=""
fi

BR_ICON=""
{ [[ "${STATUSLINE_PILL_CAPS:-block}" == "round" ]] || $POWERLINE; } && BR_ICON=$'\xee\x82\xa0 '   # U+E0A0, Nerd Font

# ─── OS icon ─────────────────────────────────────────────────────────────────
# A Nerd Font logo for the machine Claude Code is running on, as its own segment left of the model,
# found on every render (it follows you over ssh). Windows, macOS, FreeBSD, and
# Linux by the ID in /etc/os-release (ID_LIKE as the fallback, then a plain Tux).
# Under WSL it shows Windows, the machine you are sitting at; STATUSLINE_WSL=distro
# shows the Linux distro instead. STATUSLINE_OS_ICON=0 turns it off, any other
# value replaces the glyph. Shown only when a Nerd Font is assumed (the pill, or
# round caps). STATUSLINE_OS_TYPE / STATUSLINE_OS_RELEASE exist for the tests.
# Codepoints are from the official Nerd Fonts glyphnames.json (v3.5.1).
NERD=false; [[ -n "$BR_ICON" ]] && NERD=true
OS_ICON=""
_cp_glyph() { # _cp_glyph 0xF313 -> OS_ICON holds its UTF-8 (3 bytes; no forks, bash 3.2 safe)
  local c=$(( $1 )) fmt
  printf -v fmt '\\x%02x\\x%02x\\x%02x' $(( 0xE0 | (c >> 12) )) $(( 0x80 | ((c >> 6) & 0x3F) )) $(( 0x80 | (c & 0x3F) ))
  # shellcheck disable=SC2059  # $fmt is the \xHH escapes built just above
  printf -v OS_ICON "$fmt"
}
os_detect() {
  local ost="${STATUSLINE_OS_TYPE:-$OS_TYPE}" cp="" id="" like="" line f kr wsl=false
  case "$ost" in
    Darwin)                 cp=0xF179 ;;                   # nf-fa-apple
    MINGW*|MSYS*|CYGWIN*)   cp=0xF17A ;;                   # nf-fa-windows
    FreeBSD)                cp=0xF30C ;;                   # nf-linux-freebsd
    Linux)
      if [[ -z "${STATUSLINE_OS_TYPE:-}" ]] && read -r kr < /proc/sys/kernel/osrelease 2>/dev/null \
         && [[ "$kr" == *[Mm]icrosoft* || "$kr" == *WSL* ]]; then wsl=true; fi
      if $wsl && [[ "${STATUSLINE_WSL:-windows}" != distro ]]; then cp=0xF17A; else
        # An override replaces BOTH defaults, so a test pointing it at a missing
        # file really sees no os-release, even on a host that has one.
        osr_files=(/etc/os-release /usr/lib/os-release)
        [[ -n "${STATUSLINE_OS_RELEASE:-}" ]] && osr_files=("$STATUSLINE_OS_RELEASE")
        for f in "${osr_files[@]}"; do
          [[ -r "$f" ]] || continue
          while IFS= read -r line; do
            case "$line" in ID=*) id="${line#ID=}" ;; ID_LIKE=*) like="${line#ID_LIKE=}" ;; esac
          done < "$f"
          break
        done
        id="${id//\"/}"; id="${id//\'/}"; like="${like//\"/}"; like="${like//\'/}"
        case "$id" in
          nixos)                  cp=0xF313 ;;
          ubuntu)                 cp=0xF31B ;;
          debian)                 cp=0xF306 ;;
          fedora)                 cp=0xF30A ;;
          arch|archarm)           cp=0xF303 ;;
          manjaro*)               cp=0xF312 ;;
          endeavouros)            cp=0xF322 ;;
          centos)                 cp=0xF304 ;;
          rhel|redhat)            cp=0xF316 ;;
          rocky)                  cp=0xF32B ;;
          almalinux)              cp=0xF31D ;;
          opensuse*|sles|suse)    cp=0xF314 ;;
          alpine)                 cp=0xF300 ;;
          linuxmint|mint)         cp=0xF30E ;;
          pop)                    cp=0xF32A ;;
          kali)                   cp=0xF327 ;;
          raspbian)               cp=0xF315 ;;
          elementary)             cp=0xF309 ;;
          gentoo)                 cp=0xF30D ;;
          void)                   cp=0xF32E ;;
          slackware)              cp=0xF318 ;;
          *)
            case " $like " in
              *" debian "*|*" ubuntu "*)  cp=0xF306 ;;
              *" fedora "*)               cp=0xF30A ;;
              *" rhel "*|*" centos "*)    cp=0xF316 ;;
              *" arch "*)                 cp=0xF303 ;;
              *" suse "*)                 cp=0xF314 ;;
              *)                          cp=0xF17C ;;   # nf-fa-linux, plain Tux
            esac ;;
        esac
      fi ;;
  esac
  [[ -n "$cp" ]] && _cp_glyph "$cp"
}
case "${STATUSLINE_OS_ICON:-}" in
  0)  ;;
  ""|1) $NERD && os_detect ;;
  *)  OS_ICON="${STATUSLINE_OS_ICON:0:2}" ;;
esac

# limit_item LABEL NUM RESET: one plan window inside the open limits chip
limit_item() {
  level "$2" 50 80
  put C "$ACC" "$1"; add C "$LVL" " ${2}%"
  (( BAR_CELLS > 0 )) && bar "$2" "$BAR_CELLS" "$LVL"
  [[ -n "$3" ]] && add C "$MUTED" " $3"
}

build_chips() {
  PILL_S=(); PILL_W=(); PILL_Z=(); PILL_CAP=(); PILL_BGC=()

  # The OS logo is a segment of its own, first in the pill, in its own colour.
  if [[ -n "$OS_ICON" ]]; then
    pill A purple
    put A "$ACC" "$OS_ICON" 1
    pill_end
  fi
  pill A slate
  put A "$ACC" "${MODEL% (*context)}"
  # One tight label that always answers both questions: how you are signed in
  # (OAuth or Gateway) and which account (Cornell, or Personal for the default
  # profile): "OAuth Cornell", "OAuth Max", "Gateway Cornell". On the default
  # profile a known plan already says which account, so "Personal" is dropped.
  # STATUSLINE_AUTH_SHORT=0 keeps the old three-part form.
  if [[ "${STATUSLINE_AUTH_SHORT:-1}" != 0 ]]; then
    AUTH_ACCT=""   # a gateway or key already names its account; only OAuth needs the profile
    if [[ "$AUTH_SHOW" == OAuth* ]] && { [[ -n "$PROFILE_SHOW" ]] || [[ -z "${PLAN_TAG:-}" ]]; }; then
      cap_first "${PROFILE_SHOW:-personal}"; AUTH_ACCT="$CAPV"
    fi
    put A "${!AUTH_CLR}" "${AUTH_SHOW}${AUTH_ACCT:+ $AUTH_ACCT}"
  else
    put A "${!AUTH_CLR}" "$AUTH_SHOW"
    [[ -n "$PROFILE_SHOW" ]] && [[ "$AUTH_SHOW" == OAuth* ]] && put A "$MUTED" "$PROFILE_SHOW"
  fi
  if [[ -n "$VIM_MODE" ]] && [[ "$VIM_MODE" != "null" ]]; then
    if [[ "$VIM_MODE" == "INSERT" ]]; then add A "$OK" " INS"; else add A "$MUTED" " NOR"; fi
  fi
  pill_end
  pill A pink
  if [[ -n "$AGENT_NAME" ]] && [[ "$AGENT_NAME" != "null" ]]; then
    put A "$ACC" "⚙️" 2; add A "$ACC" " ${AGENT_NAME}"
  fi
  if [[ -n "$ACTIVE_SKILL" ]]; then
    put A "$ACC" "🔌" 2; add A "$ACC" " ${ACTIVE_SKILL}"
  fi
  pill_end

  # The chip itself shifts blue -> gold at 65 -> red at 85 as the window fills.
  CTX_HUE=blue
  if (( PCT >= 85 )); then CTX_HUE=red; elif (( PCT >= 65 )); then CTX_HUE=gold; fi
  pill B "$CTX_HUE"
  level "$PCT" 65 85
  # One circle that fills as the window does (STATUSLINE_CTX_CIRCLE=0 drops it).
  CTX_DOT=""
  if [[ "${STATUSLINE_CTX_CIRCLE:-1}" != 0 ]]; then
    if (( PCT >= 85 )); then CTX_DOT="●"; elif (( PCT >= 65 )); then CTX_DOT="◕"
    elif (( PCT >= 50 )); then CTX_DOT="◑"; elif (( PCT >= 13 )); then CTX_DOT="◔"; else CTX_DOT="○"; fi
    CTX_DOT="$CTX_DOT "
  fi
  put B "$LVL" "${CTX_DOT}${PCT}%"
  (( BAR_CELLS > 0 )) && bar "$PCT" "$BAR_CELLS" "$LVL"
  add B "$MUTED" " ${CTX_TOK:+${CTX_TOK}/}${CTX_WIN_LABEL}"
  pill_end

  pill C green
  [[ -n "$RL_5H_NUM" ]] && limit_item "5h" "$RL_5H_NUM" "$RESET_5H"
  [[ -n "$RL_7D_NUM" ]] && limit_item "7d" "$RL_7D_NUM" "$RESET_7D"
  pill_end

  pill D slate
  put D "$ACC" "$PROJ_NAME"
  if [[ -n "$BRANCH" ]]; then
    if (( AHEAD > 0 || BEHIND > 0 )); then BR_CLR="$WARN"; else BR_CLR="$OK"; fi
    add D "$MUTED" " ${BR_ICON}"; add D "$BR_CLR" "$BRANCH"
    if [[ -n "$PR_TXT" ]]; then pr_color; add D "$PR_CLR" " ${PR_TXT}"; fi
    (( AHEAD > 0 ))    && add D "$WARN" " ↑${AHEAD}"
    (( BEHIND > 0 ))   && add D "$WARN" " ↓${BEHIND}"
    (( MODIFIED > 0 )) && add D "$BAD"  " ~${MODIFIED}"
  else
    add D "$MUTED" " no git"
  fi
  if [[ -n "$WORKTREE_NAME" ]] && [[ "$WORKTREE_NAME" != "null" ]]; then
    add D "$WARN" " wt ${WORKTREE_NAME}"
  fi
  pill_end

  # Cost (gateway or API key only).
  if [[ -n "$COST_TXT" ]]; then
    pill E gold
    put E "$ACC" "$COST_TXT"          # a leading ~ marks an estimate
    # Cornell gateway rate: flat $/1M-token input/output, display only.
    if [[ "$AUTH_TAG" == GW:* ]] && [[ -n "$GW_RATE_IN" ]]; then
      add E "$MUTED" " \$${GW_RATE_IN}/\$${GW_RATE_OUT} ${GW_RATE_SCOPE}"
    fi
    pill_end
  fi

  pill F slate
  if [[ -n "$WX_CITY" ]]; then put F "$ACC" "$WX_CITY"; add F "$TEXT" " $TIME_NOW"
  else put F "$TEXT" "$TIME_NOW"; fi
  if [[ -n "$WX_ICON" ]]; then add F "$TEXT" " "; add F "$TEXT" "$WX_ICON" "$WX_ICON_W"; fi
  [[ -n "$WX_TEMP" ]] && [[ "$WX_TEMP" != "…" ]] && add F "$TEXT" " ${WX_TEMP}°"
  # Battery of the machine running Claude Code (laptops only; none on a Mac mini).
  if [[ -n "$BATT_NUM" ]]; then
    case "$BATT_CLR" in
      "$BRED") BLVL="$BAD" ;; "$YELLOW") BLVL="$WARN" ;; *) BLVL="$OK" ;;
    esac
    _vlen "${BATT_NUM}%"
    add F "$BLVL" " ${BATT_ICON} ${BATT_NUM}%" $(( 4 + VLEN ))
  fi
  pill_end
}

fi

# ─── Width ───────────────────────────────────────────────────────────────────
# Claude Code pipes stdout, so the terminal is read through /dev/tty.
# STATUSLINE_WIDTH pins it; STATUSLINE_MARGIN (default 4) is left free on the
# right for Claude Code's own padding.
WIDTH_SRC=""
if [[ "${STATUSLINE_WIDTH:-}" =~ ^[0-9]+$ ]]; then
  COLS="$STATUSLINE_WIDTH"; WIDTH_SRC="STATUSLINE_WIDTH"
else
  COLS=$( { stty size </dev/tty; } 2>/dev/null ); COLS="${COLS##* }"
  if [[ "$COLS" =~ ^[0-9]+$ ]] && (( COLS > 0 )); then
    WIDTH_SRC="tty"
  elif [[ "${COLUMNS:-}" =~ ^[0-9]+$ ]]; then
    COLS="$COLUMNS"; WIDTH_SRC="COLUMNS"
  else
    COLS=120; WIDTH_SRC="default"
  fi
fi
MARGIN=4
[[ "${STATUSLINE_MARGIN:-}" =~ ^[0-9]+$ ]] && MARGIN="$STATUSLINE_MARGIN"
[[ "$WIDTH_SRC" == "STATUSLINE_WIDTH" ]] && MARGIN=0
WIDTH=$(( COLS - MARGIN ))
(( WIDTH < 40 )) && WIDTH=40
echo "${WIDTH_SRC}|${COLS}|${WIDTH}" > "${CACHE_DIR}/slim_width" 2>/dev/null

# ─── Grid ────────────────────────────────────────────────────────────────────
# Both lines share the same column dividers, so the zones line up as a table:
#
#   left zone (flush left)  │      middle zone (centred)      │  right zone (flush right)
#
# The middle column is centred on the line, which puts the two dividers at
# mirror-image positions. If the left or right zone is too wide for that, the
# dividers shift to make room; if even that does not fit, three lines of two.
# Chips already mark the groups, so pill style drops the drawn divider.
if [[ "$STYLE" == pills ]]; then DIVIDER=" "; else DIVIDER="${DIM}│${RESET}"; fi
spaces() { # spaces N -> SP holds N spaces
  local n="$1" s=""
  while (( n-- > 0 )); do s+=" "; done
  SP="$s"
}
wof() { local w="W_$1"; WOF="${!w}"; }   # width of a zone

# cell ZONE WIDTH ALIGN -> CELL holds the zone padded to WIDTH (l, c or r)
cell() {
  local zn="Z_$1" wn="W_$1" w="$2" align="$3" pad left right
  pad=$(( w - ${!wn} )); (( pad < 0 )) && pad=0
  case "$align" in
    l) left=0; right=$pad ;;
    r) left=$pad; right=0 ;;
    *) left=$(( pad / 2 )); right=$(( pad - left )) ;;
  esac
  spaces "$left"; CELL="$SP${!zn}"
  spaces "$right"; CELL+="$SP"
}

# grid3 L1 M1 R1 L2 M2 R2: two lines of three aligned columns. Returns 1 when
# the widest zone in each column cannot fit, so the caller can fall back.
grid3() {
  local lw mw rw x
  wof "$1"; lw=$WOF; wof "$4"; (( WOF > lw )) && lw=$WOF
  wof "$2"; mw=$WOF; wof "$5"; (( WOF > mw )) && mw=$WOF
  wof "$3"; rw=$WOF; wof "$6"; (( WOF > rw )) && rw=$WOF
  # Each divider takes " │ " (3 columns). Centre the middle column first.
  local midw=$(( mw + 4 ))                       # breathing room either side
  local side=$(( (WIDTH - midw - 6) / 2 ))       # room for each outer column
  local lcol rcol
  if (( lw <= side && rw <= side )); then
    lcol=$side; rcol=$(( WIDTH - 6 - midw - side ))
  else
    lcol=$lw; rcol=$rw; midw=$(( WIDTH - 6 - lw - rw ))
    (( midw < mw )) && return 1
  fi
  local i
  for i in 0 1; do
    local a b c
    if (( i == 0 )); then a=$1; b=$2; c=$3; else a=$4; b=$5; c=$6; fi
    cell "$a" "$lcol" l; x="$CELL ${DIVIDER} "
    cell "$b" "$midw" c; x+="$CELL ${DIVIDER} "
    cell "$c" "$rcol" r; x+="$CELL"
    if (( i == 0 )); then LINE1="$x"; else LINE2="$x"; fi
  done
}

# grid2 L R: one line of two columns, the divider at column DIV.
grid2() {
  cell "$1" "$DIV" l; LINE="$CELL ${DIVIDER} "
  cell "$2" $(( WIDTH - DIV - 3 )) r; LINE+="$CELL"
}

# ─── Output ───────────────────────────────────────────────────────────────────
# printf '%s', not echo -e: nothing in a value is ever interpreted as an escape.
#
# Pill style: the chips run edge to edge on each line, the first flush left, the
# last flush right, the spare columns shared out evenly between them. Line one
# holds who-and-what, context and limits (zones A to C), line two the repo,
# session and place (D to F). If either line is too long for that, the chips
# are split wherever the two lines come out closest in length, then three
# lines as a last resort.

# rowsum FROM TO -> RS: chips FROM..TO-1 with one-column gaps
rowsum() {
  local i s=0
  for (( i = $1; i < $2; i++ )); do s=$(( s + PILL_W[i] )); done
  (( $2 > $1 )) && s=$(( s + $2 - $1 - 1 ))
  RS=$s
}
# justify FROM TO -> LINE: chips FROM..TO-1 spread across WIDTH
justify() {
  local from=$1 to=$2 i sum=0 g
  for (( i = from; i < to; i++ )); do sum=$(( sum + PILL_W[i] )); done
  local gaps=$(( to - from - 1 )) extra=$(( WIDTH - sum )) each=0 rem=0
  (( extra < gaps )) && extra=$gaps
  if (( gaps > 0 )); then each=$(( extra / gaps )); rem=$(( extra % gaps )); fi
  LINE=""
  for (( i = from; i < to; i++ )); do
    LINE+="${PILL_S[i]}"
    if (( i < to - 1 )); then
      g=$each; (( i - from < rem )) && g=$(( g + 1 ))
      spaces "$g"; LINE+="$SP"
    fi
  done
}
pills_out() {
  local n=${#PILL_W[@]} k pref=-1 best=1 bestw=999999 a b m i j
  if (( n <= 1 )); then justify 0 "$n"; printf '%s\n' "$LINE"; return; fi
  for (( k = 0; k < n; k++ )); do
    case "${PILL_Z[k]}" in D|E|F) pref=$k; break ;; esac
  done
  if (( pref > 0 )); then
    rowsum 0 "$pref"; a=$RS; rowsum "$pref" "$n"; b=$RS
    (( a <= WIDTH && b <= WIDTH )) && best=$pref && bestw=0
  fi
  if (( bestw != 0 )); then
    for (( k = 1; k < n; k++ )); do
      rowsum 0 "$k"; a=$RS; rowsum "$k" "$n"; b=$RS
      m=$a; (( b > m )) && m=$b
      (( m < bestw )) && bestw=$m && best=$k
    done
  fi
  if (( bestw <= WIDTH )) || (( n < 3 )); then
    justify 0 "$best"; L1="$LINE"; justify "$best" "$n"
    printf '%s\n' "$L1" "$LINE"; return
  fi
  local bi=1 bj=2 c
  bestw=999999
  for (( i = 1; i < n - 1; i++ )); do
    for (( j = i + 1; j < n; j++ )); do
      rowsum 0 "$i"; a=$RS; rowsum "$i" "$j"; b=$RS; rowsum "$j" "$n"; c=$RS
      m=$a; (( b > m )) && m=$b; (( c > m )) && m=$c
      (( m < bestw )) && bestw=$m && bi=$i && bj=$j
    done
  done
  justify 0 "$bi"; L1="$LINE"; justify "$bi" "$bj"; L2="$LINE"; justify "$bj" "$n"
  printf '%s\n' "$L1" "$L2" "$LINE"
}

# drop_zone Z: remove every chip of zone Z from the built row
drop_zone() {
  local i ns=() nw=() nz=() nc=() nb=()
  for i in "${!PILL_Z[@]}"; do
    [[ "${PILL_Z[i]}" == "$1" ]] && continue
    ns+=("${PILL_S[i]}"); nw+=("${PILL_W[i]}"); nz+=("${PILL_Z[i]}")
    nc+=("${PILL_CAP[i]}"); nb+=("${PILL_BGC[i]}")
  done
  PILL_S=("${ns[@]}"); PILL_W=("${nw[@]}"); PILL_Z=("${nz[@]}")
  PILL_CAP=("${nc[@]}"); PILL_BGC=("${nb[@]}")
}

# fit_width -> RS: the whole row's width. In the one-pill style that is every
# segment, one arrow between each pair, and a rounded cap at each end.
fit_width() {
  rowsum 0 "${#PILL_W[@]}"
  $POWERLINE && RS=$(( RS + 2 + T_LEAD_W ))
  return 0
}
# pill_out -> prints the single pill. Each arrow is drawn in the colour of the
# segment before it, on the background of the segment after it.
pill_out() {
  local n=${#PILL_S[@]} i out pad lead="" nbsp=$'\xe2\xa0\x80'
  (( n == 0 )) && return
  # Centre on the whole terminal row (COLS, not WIDTH, so the right-hand margin
  # does not pull it left). The pad is U+2800 (a blank braille cell), not a space:
  # Claude Code trims leading spaces AND non-breaking spaces (seen on screen
  # 2026-12-05), but not a non-whitespace character. STATUSLINE_CENTER=0 keeps it flush left.
  if [[ "${STATUSLINE_CENTER:-1}" != 0 ]]; then
    # Claude Code already indents the line by about 2 columns, so that comes off
    # the left pad (STATUSLINE_LEFT_PAD overrides it) to leave equal gaps.
    local cc=2; [[ "${STATUSLINE_LEFT_PAD:-}" =~ ^[0-9]+$ ]] && cc="$STATUSLINE_LEFT_PAD"
    pad=$(( (COLS - RS) / 2 - cc )); (( pad < 0 )) && pad=0
    for (( i = 0; i < pad; i++ )); do lead+="$nbsp"; done
  fi
  out="$lead"
  if [[ -n "$T_LEAD" ]]; then _esc 38 "$T_LEAD_FG" 146; out+="${ESCV}${T_LEAD}${RESET}"; fi
  out+="${PILL_CAP[0]}${PL_L}${RESET}"
  for (( i = 0; i < n; i++ )); do
    out+="${PILL_S[i]}"
    if (( i < n - 1 )); then out+="${PILL_CAP[i]}${PILL_BGC[i+1]}${PL_SEP}${RESET}"; fi
  done
  out+="${PILL_CAP[n-1]}${PL_R}${RESET}"
  printf '%s\n' "$out"
}

if [[ "$STYLE" == pills ]]; then
  # A gradient needs the segment count first: one throwaway pass to count them.
  if $THEME_ACTIVE && $THEME_GRAD; then THEME_N=0; build_chips; THEME_N=${#PILL_S[@]}; fi
  build_chips
  fit_width
  if (( RS > WIDTH )); then PILL_PAD=0; build_chips; fit_width; fi
  # Still too wide: drop whole chips, least important first (place and time,
  # then cost, then the repo, then the limits), rather than wrap to a second
  # line. Model, auth and context always stay.
  for DROP in F E D C; do
    (( RS <= WIDTH )) && break
    drop_zone "$DROP"; fit_width; SKIP_ZONES+=" $DROP"
  done
  # A gradient is re-spread over the segments that are left, so it still runs
  # from the first stop to the last on a narrow terminal.
  if $THEME_ACTIVE && $THEME_GRAD && [[ -n "$SKIP_ZONES" ]]; then
    THEME_N=${#PILL_S[@]}; build_chips; fit_width
  fi
  if $POWERLINE; then
    pill_out
  elif (( RS <= WIDTH )); then
    justify 0 "${#PILL_W[@]}"; printf '%s\n' "$LINE"
  else
    pills_out
  fi
elif grid3 A B C D E F; then
  printf '%s\n' "$LINE1" "$LINE2"
else
  # Three lines of two: left zones in one column, right zones flush right.
  DIV=0
  for z in A D F; do wof "$z"; (( WOF > DIV )) && DIV=$WOF; done
  grid2 A B; L1="$LINE"
  grid2 D E; L2="$LINE"
  grid2 F C; L3="$LINE"
  printf '%s\n' "$L1" "$L2" "$L3"
fi
