#!/usr/bin/env bash
# Runs the REAL statusline.sh against fixture session JSON (tests/fixtures) and
# asserts two things per case: the auth label on the ENV row, and whether a cost
# shows on the SESSION row. Covers subscriber, API key (env present and env
# absent), gateway (env and JSON-only), a session with no cost yet, and a Team
# seat. No network: curl on PATH is a stub that records any call, the location
# and weather caches are pre-seeded so no refresh fires, and the run fails if
# the stub was ever called.
#
# Override STATUSLINE_UNDER_TEST to point at a different script (used to prove
# these cases fail against the old detection logic).
# Portable: bash 3.2, no associative arrays, no mapfile.

set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${STATUSLINE_UNDER_TEST:-$HERE/../statusline.sh}"
FIX="$HERE/fixtures"
[ -f "$SCRIPT" ] || { echo "FAIL: $SCRIPT missing"; exit 1; }

WORK="$(mktemp -d 2>/dev/null || mktemp -d -t sltest)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"
cat > "$WORK/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CURL_LOG"
exit 1
STUB
chmod +x "$WORK/bin/curl"
CURL_LOG="$WORK/curl.log"; : > "$CURL_LOG"
# jq passes through to the real one and logs each call that reads an account file.
REAL_JQ="$(command -v jq)"
cat > "$WORK/bin/jq" <<STUB
#!/usr/bin/env bash
case "\$*" in *.claude.json*) echo x >> "\$JQ_LOG" ;; esac
exec "$REAL_JQ" "\$@"
STUB
chmod +x "$WORK/bin/jq"

ESC="$(printf '\033')"
fail=0; n=0

# run_case NAME FIXTURE SEAT_TIER WANT_LABEL WANT_COST [VAR=VAL ...]
#   SEAT_TIER: value for ~/.claude.json oauthAccount.seatTier, "noseat" for no file,
#              or "raw:<json>" for the whole file
#   WANT_COST: "none" or the exact cost text expected on the SESSION row
run_case() {
  local name="$1" fixture="$2" seat="$3" want_label="$4" want_cost="$5"; shift 5
  local home="$WORK/home-$name"
  mkdir -p "$home/.cache/claude/statusline"
  # Fresh caches so the background refresher never fires.
  echo "0|0|Testville" > "$home/.cache/claude/statusline/location"
  echo "1|50|48|5" > "$home/.cache/claude/statusline/weather"
  case "$seat" in
    noseat) ;;
    raw:*) printf '%s' "${seat#raw:}" > "$home/.claude.json" ;;
    cfg:*|cfgempty)
      # Seat lives in CLAUDE_CONFIG_DIR; ~/.claude.json holds a decoy "max" that
      # must be ignored when the variable is set.
      printf '{"oauthAccount":{"seatTier":"max"}}' > "$home/.claude.json"
      mkdir -p "$home/cfg"
      [ "$seat" = cfgempty ] || printf '{"oauthAccount":{"seatTier":"%s"}}' "${seat#cfg:}" > "$home/cfg/.claude.json"
      set -- "$@" "CLAUDE_CONFIG_DIR=$home/cfg" ;;
    *) printf '{"oauthAccount":{"seatTier":"%s"}}' "$seat" > "$home/.claude.json" ;;
  esac
  local out env_row session_row got_label got_cost
  JQ_LOG="$WORK/jq-$name.log"; : > "$JQ_LOG"
  out=$(env -i PATH="$WORK/bin:$PATH" HOME="$home" STATUSLINE_CONFIG=/dev/null \
          CURL_LOG="$CURL_LOG" JQ_LOG="$JQ_LOG" STATUSLINE_WIDTH=220 "$@" bash "$SCRIPT" < "$FIX/$fixture.json" 2>&1 \
        | sed "s/$ESC\[[0-9;]*m//g")
  # One line now: "Model · Auth label  chip  chip ...". The label runs from the
  # first " · " to the context glyph (the first non-ASCII character); the cost is searched across the line.
  env_row=$(printf '%s\n' "$out" | sed -n 1p)
  session_row="$env_row"
  # Line 1 starts: <model> · <label> · v2.1.0 ───
  got_label=$(printf '%s' "$env_row" | awk -F' · ' '{print $2}' | LC_ALL=C sed 's/  *[^ -~].*//')
  got_cost=$(printf '%s' "$session_row" | grep -a -o '~\{0,1\}\$[0-9][0-9.]*\( est\)\{0,1\}' | head -1)
  [ -z "$got_cost" ] && got_cost="none"
  n=$((n+1))
  if [ "$got_label" = "$want_label" ] && [ "$got_cost" = "$want_cost" ]; then
    printf '  ok    %-26s label=[%s] cost=[%s]\n' "$name" "$got_label" "$got_cost"
  else
    printf '  FAIL  %-26s want label=[%s] cost=[%s]\n        got  label=[%s] cost=[%s]\n' \
      "$name" "$want_label" "$want_cost" "$got_label" "$got_cost"
    fail=1
  fi
}

echo "== subscriber: rate_limits present, any env =="
run_case subscriber-max             subscriber noseat "OAuth Personal" none
run_case subscriber-seat-max        subscriber max "OAuth Max" none
run_case subscriber-with-key-env    subscriber noseat "OAuth Personal" none ANTHROPIC_API_KEY=sk-ant-test-abcd1234

echo "== plan label: one word per plan, read from wherever the account file keeps it =="
# Individual Pro and Max accounts leave seatTier null and carry the plan elsewhere.
run_case max-5x-in-ratelimit-tier   subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"default_claude_max_5x"}}' "OAuth Max" none
run_case max-20x-in-ratelimit-tier  subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"default_claude_max_20x"}}' "OAuth Max" none
run_case max-20x-seat               subscriber max_20x       "OAuth Max"   none
run_case pro-in-org-type            subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationType":"claude_pro"}}' "OAuth Pro" none
run_case pro-realistic-shape        subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"default_claude_ai","organizationType":"claude_pro"}}' "OAuth Pro" none
run_case seat-wins-over-fallback    subscriber 'raw:{"oauthAccount":{"seatTier":"team_standard","organizationType":"claude_max"}}' "OAuth Team" none
# The fallbacks yield only Max or Pro: no lowercase "team", no near-miss names,
# no longer suffix, and nothing from a non-string field.
run_case team-org-type-not-guessed  subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationType":"claude_team"}}' "OAuth Personal" none
run_case promo-is-not-pro           subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"claude_promo_tier"}}' "OAuth Personal" none
run_case rate-tier-needs-token-start subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"notclaude_max_5x","organizationType":"claude_pro"}}' "OAuth Pro" none
run_case rate-tier-suffix-dropped   subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"default_claude_pro_individual","organizationType":"claude_pro"}}' "OAuth Pro" none
run_case object-rate-tier-ignored   subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":{"tier":"claude_max_5x"},"organizationType":"claude_pro"}}' "OAuth Pro" none
run_case non-string-field-ignored   subscriber 'raw:{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":5,"organizationType":"claude_pro"}}' "OAuth Pro" none
run_case string-oauth-account       subscriber 'raw:{"oauthAccount":"claude_max"}' "OAuth Personal" none
# A plan value with a newline in it must not split the line (it is read verbatim).
run_case newline-in-seat-tier       subscriber 'raw:{"oauthAccount":{"seatTier":"odd\ntier"}}' "OAuth oddtier" none
n=$((n+1))
jq_reads=$(wc -l < "$WORK/jq-max-5x-in-ratelimit-tier.log" | tr -d ' ')
if [ "$jq_reads" = 1 ]; then printf '  ok    %-26s account file read %s time\n' "one-jq-read-personal-max" "$jq_reads"
else printf '  FAIL  %-26s account file read %s times, want 1\n' "one-jq-read-personal-max" "$jq_reads"; fail=1; fi

echo "== cost but no rate_limits: only an explicit seat hides the cost =="
# The Max/Pro fallbacks may be left from a past login on a profile now running
# an API key; nothing distinguishes the two, so the cost stays visible.
run_case personal-plan-keeps-cost   api_key 'raw:{"oauthAccount":{"seatTier":null,"organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_20x"}}' "API" '$0.43'
run_case explicit-seat-hides-cost   api_key 'raw:{"oauthAccount":{"seatTier":"max"}}' "OAuth Max" none
run_case non-string-seat-with-cost  api_key 'raw:{"oauthAccount":{"seatTier":5}}' "API" '$0.43'
run_case no-plan-with-cost          api_key 'raw:{"oauthAccount":{"seatTier":null,"organizationType":"claude_team"}}' "API" '$0.43'

echo "== API key =="
run_case apikey-env-not-passed      api_key    noseat "API"            '$0.43'
run_case apikey-env-passed          api_key    noseat "API ..1234"     '$0.43' ANTHROPIC_API_KEY=sk-ant-test-abcd1234

echo "== gateway =="
run_case gateway-env                api_key    noseat "Gateway Example"     '~$0.43' ANTHROPIC_BASE_URL=https://llm.example.com/v1
run_case gateway-env-with-label     api_key    noseat "Gateway Example work" '~$0.43' ANTHROPIC_BASE_URL=https://llm.example.com/v1 ANTHROPIC_KEY_LABEL=work
run_case gateway-spend-limit-json   gateway_spend_limit noseat "Gateway"    '~$0.43'

echo "== no cost yet / team seat =="
run_case no-cost-yet                no_cost    noseat "OAuth Personal" none
run_case no-cost-with-key-env       no_cost    noseat "API ..1234"     '$0.00' ANTHROPIC_API_KEY=sk-ant-test-abcd1234
run_case team-seat-no-rate-limits   api_key    team_standard "OAuth Team" none

echo "== Bedrock, Vertex, Foundry: never labelled API =="
run_case bedrock                    api_key noseat "Bedrock" '~$0.43' CLAUDE_CODE_USE_BEDROCK=1
run_case vertex                     api_key noseat "Vertex"  '~$0.43' CLAUDE_CODE_USE_VERTEX=1
run_case foundry                    api_key noseat "Foundry" '~$0.43' CLAUDE_CODE_USE_FOUNDRY=1
run_case bedrock-with-key-env       api_key noseat "Bedrock" '~$0.43' CLAUDE_CODE_USE_BEDROCK=1 ANTHROPIC_API_KEY=sk-ant-test-abcd1234
run_case bedrock-flag-off           api_key noseat "API"     '$0.43' CLAUDE_CODE_USE_BEDROCK=0

echo "== CLAUDE_CONFIG_DIR decides where the seat is read =="
run_case configdir-team-seat        api_key cfg:team_standard "OAuth Team Cfg" none
run_case configdir-no-seat          api_key cfgempty "API" '$0.43'

if [ -s "$CURL_LOG" ]; then
  echo "FAIL: network was called:"; sed 's/^/    /' "$CURL_LOG"; fail=1
fi

if [ "$fail" = "0" ]; then echo "PASS: auth label and cost visibility ($n cases, no network)"; fi
exit "$fail"
