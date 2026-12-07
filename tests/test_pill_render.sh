#!/usr/bin/env bash
# Expected-rate literals like '$5/$25' are intentionally single-quoted: they are
# text to match in the rendered bar, not variables to expand.
# shellcheck disable=SC2016
# Control for the Cornell gateway rate table, the pill layout, themes, the
# auth chip and the OS icon in statusline.sh. Ported from the maintainer's
# workspace suite, where this script is developed as statusline-slim.sh.
#
# Why this exists: the rate table matches against .model.display_name, which is
# a human label ("Opus 5 (1M context)"), not a model ID. A table that matches
# NOTHING renders exactly like a session with no rate data — a silent failure
# that shipped once already. This asserts each model renders its expected rate,
# and includes a negative control proving the check can actually fail.
#
# Usage: bash tests/test_pill_render.sh    (exits non-zero on any failure)
# Portable: bash 3.2, macOS + NixOS, no GNU-only tools.

set -u
SCRIPT_DIR=$(cd "$(dirname "$0")/.." && pwd)
for f in statusline.sh statusline-theme.sh; do
  [ -f "${SCRIPT_DIR}/$f" ] || { echo "missing ${SCRIPT_DIR}/$f"; exit 1; }
done
STATUSLINE=""; LINE_PAT=""

# Force the Cornell gateway branch on, and keep the run hermetic.
export ANTHROPIC_BASE_URL="https://api.ai.it.cornell.edu/"
unset ANTHROPIC_API_KEY 2>/dev/null || true
export STATUSLINE_CONFIG=/dev/null
# A city with no coordinates: no IP lookup and no weather fetch. Without this the
# first render has no weather and a later one does (the fetch lands in between),
# so any two renders compared minutes apart differ by a temperature.
export STATUSLINE_HOME_CITY="Testville"
TMPHOME=$(mktemp -d 2>/dev/null || mktemp -d -t sltest)
trap 'rm -rf "$TMPHOME"' EXIT
export HOME="$TMPHOME"

render() {
  printf '{"model":{"display_name":"%s"},"context_window":{"used_percentage":10,"total_input_tokens":1000,"total_output_tokens":500,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' "$1" \
    | bash "$STATUSLINE" 2>/dev/null | grep -a -- "$LINE_PAT" | sed 's/'"$(printf '\033')"'\[[0-9;]*m//g'
}

PASS=0; FAIL=0
expect() { # expect <display_name> <expected substring>
  local got; got=$(render "$1")
  case "$got" in
    *"$2"*) PASS=$((PASS+1)); printf '  ok    %-24s -> %s\n' "$1" "$2" ;;
    *)      FAIL=$((FAIL+1)); printf '  FAIL  %-24s expected [%s]\n        got: %s\n' "$1" "$2" "$got" ;;
  esac
}
expect_none() { # expect NO rate annotation
  local got; got=$(render "$1")
  case "$got" in
    *'/$'*) FAIL=$((FAIL+1)); printf '  FAIL  %-24s expected no rate, got: %s\n' "$1" "$got" ;;
    *)     PASS=$((PASS+1)); printf '  ok    %-24s -> no rate (as expected)\n' "$1" ;;
  esac
}

run_suite() {
echo "== display_name forms (what Claude Code actually sends) =="
expect "Opus 5 (1M context)" '$5/$25 flat'
expect "Opus 4.8"            '$5/$25 flat'
expect "Opus 4.7"            '$5/$25 flat'
expect "Opus 4.6"            '$5/$25 flat'
expect "Opus 4.5"            '$5/$25 flat'
expect "Opus 4.1"            '$15/$75 flat'
expect "Sonnet 5"            '$2/$10 flat'
expect "Sonnet 4.6"          '$3/$15 flat'
expect "Sonnet 4.5"          '$3/$15 ≤200k'
expect "Haiku 4.5"           '$1/$5 flat'
expect "Fable 5.1"           '$10/$50 flat'
expect "Fable 5"             '$10/$50 flat'

echo "== model-ID forms (still accepted) =="
expect "claude-opus-5"           '$5/$25 flat'
expect "claude-opus-4-7"         '$5/$25 flat'
expect "claude-sonnet-5"         '$2/$10 flat'
expect "anthropic.claude-4.6-opus"   '$5/$25 flat'
expect "anthropic.claude-4.6-sonnet" '$3/$15 flat'

echo "== negative controls (the check must be able to fail) =="
expect_none "Gemini 3.1 Pro"
expect_none "Unknown Model"

echo "== gateway guard: non-Cornell base URL must suppress rates =="
( export ANTHROPIC_BASE_URL="https://api.openai.example.com/"
  out=$(render "Opus 5 (1M context)")
  case "$out" in
    *'/$'*) echo "  FAIL  non-Cornell gateway leaked a rate: $out"; exit 1 ;;
    *)     echo "  ok    non-Cornell gateway shows no rate" ;;
  esac ) || FAIL=$((FAIL+1))
PASS=$((PASS+1))

}

STATUSLINE="${SCRIPT_DIR}/statusline.sh"; LINE_PAT=""; echo "#### statusline.sh"; run_suite

# ─── Pill layout (slim bar only) ─────────────────────────────────────────────
# Claude Code trims leading spaces AND non-breaking spaces from a statusline
# (seen on screen 2026-12-05), so a centred pill padded with either sits flush
# left while looking centred in every text test. The pad must be U+2800.
echo "#### statusline-slim.sh pill centring"
pill_head() { # pill_head [ENV=VAL ...]: first 3 bytes of the first line, ANSI stripped, as hex
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env STATUSLINE_WIDTH=200 "$@" bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | sed 's/'"$(printf '\033')"'\[[0-9;]*m//g' | head -n 1 | head -c 3 | od -An -tx1 | tr -d ' \n'
}
check() { # check LABEL GOT WANT
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf '  ok    %-34s -> %s\n' "$1" "$2"
  else FAIL=$((FAIL+1)); printf '  FAIL  %-34s expected [%s] got [%s]\n' "$1" "$3" "$2"; fi
}
check "pill pad is U+2800 (untrimmable)"  "$(pill_head)" "e2a080"
check "STATUSLINE_CENTER=0 starts at cap"  "$(pill_head STATUSLINE_CENTER=0)" "ee82b6"
# Negative controls: the check must tell a trimmable pad from a safe one.
check "control: plain space is trimmable"  "$(printf ' x' | od -An -tx1 | tr -d ' \n' | head -c 2)" "20"
check "control: NBSP is trimmable"         "$(printf '\302\240x' | od -An -tx1 | tr -d ' \n' | head -c 4)" "c2a0"

echo "#### statusline-slim.sh themes"
theme_render() { # theme_render NAME
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 COLORTERM=truecolor STATUSLINE_THEME="$1" bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | sed -e 's/[0-9][0-9]*:[0-9][0-9][ap]*//g' -e 's/[0-9][0-9]*%//g'   # the pill shows a clock and a battery level; renders compared minutes apart must not differ by them
}
bg_count() { LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | sort -u | wc -l | tr -d ' '; }
DEFAULT_OUT=$(theme_render default)
THEME_CLI="bash ${SCRIPT_DIR}/statusline-theme.sh"
export STATUSLINE_SCRIPT="${SCRIPT_DIR}/statusline.sh"
ALL_THEMES=$($THEME_CLI names)
# Every theme the script defines is tested: a new one is covered with no edit here.
check "theme list is not silently empty"  "$([ "$(printf '%s\n' "$ALL_THEMES" | wc -l | tr -d ' ')" -ge 15 ] && echo yes || echo no)" "yes"
for th in $ALL_THEMES; do
  out=$(theme_render "$th")
  # Nothing may sit left of the pill: the first visible character is its own left cap
  # (a shade lead-in on tokyo-night and matrix read as a stray artifact).
  check "theme $th: starts at the pill cap" "$(printf '%s' "$out" | head -n 1 | sed 's/\x1b\[[0-9;]*m//g' | head -c 3 | od -An -tx1 | tr -d ' \n')" "ee82b6"
  check "theme $th: one line"            "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "1"
  min_fills=4; [ "$th" = cornell ] && min_fills=3   # cornell is the brand palette: Carnelian plus two grays
  [ "$th" = broncos-classic ] && min_fills=2        # the team's two colours, alternating
  check "theme $th: $min_fills+ fill colours"  "$([ "$(printf '%s' "$out" | bg_count)" -ge "$min_fills" ] && echo yes || echo no)" "yes"
  check "theme $th: differs from default" "$([ "$out" != "$DEFAULT_OUT" ] && echo yes || echo no)" "yes"
done
# Fake transparency: 6A1B9A at 50% over the default background (42 46 54) is 74;36;104.
alpha_fill() { # alpha_fill ALPHA -> the first fill colour, as R;G;B
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 COLORTERM=truecolor STATUSLINE_THEME=gta-vi-classic STATUSLINE_THEME_ALPHA="$1" bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | head -n 1 | sed 's/.*48;2;//; s/m$//'
}
check "alpha 100 leaves the fill solid"   "$(alpha_fill 100)" "106;27;154"
check "alpha 50 blends with the terminal"  "$(alpha_fill 50)" "74;36;104"
check "pastel theme ignores alpha"         "$(STATUSLINE_THEME_ALPHA=40 theme_render gta-vi-pastel | cksum)" "$(theme_render gta-vi-pastel | cksum)"
check "alpha below 20 clamps to 20"        "$(alpha_fill 5)" "$(alpha_fill 20)"
# Negative control: an unknown name must fall back to the default, not break or half-apply.
# Cornell fills are the brand.cornell.edu palette's reds and neutrals, exactly (no alpha blend, no fade).
# Official: Carnelian B31B1B, secondary red EF4035 / DF1E12, dark gray 222222, light gray F7F7F7,
# warm gray A2998B, sea gray 9FAD9F, white.
cornell_off_palette() { # cornell_off_palette THEME -> how many fills are not an official Cornell colour
  theme_render "$1" | LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | sed 's/.*48;2;//; s/m$//' | sort -u \
    | awk -F';' 'BEGIN { split("179;27;27 239;64;53 223;30;18 34;34;34 247;247;247 162;153;139 159;173;159 255;255;255", o, " "); for (i in o) ok[o[i]] = 1 }
                 !($0 in ok) { n++ } END { print n + 0 }'
}
check "cornell: every fill is an official Cornell colour" "$(cornell_off_palette cornell)" "0"
# broncos-classic: exactly the team orange and navy, alternating, one text colour per fill.
off_palette() { # off_palette THEME "R;G;B ..." -> how many fills are not in that list
  theme_render "$1" | LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | sed 's/.*48;2;//; s/m$//' | sort -u \
    | awk -F';' -v list="$2" 'BEGIN { split(list, o, " "); for (i in o) ok[o[i]] = 1 } !($0 in ok) { n++ } END { print n + 0 }'
}
check "broncos-classic: only orange and navy" "$(off_palette broncos-classic "251;79;20 0;34;68")" "0"
check "control: dracula is not orange and navy" "$([ "$(off_palette dracula "251;79;20 0;34;68")" -gt 0 ] && echo yes || echo no)" "yes"
fills_in_order() { theme_render "$1" | LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | sed 's/.*48;2;//; s/m$//' | uniq | head -n 4 | tr '\n' ' '; }
check "broncos-classic: orange, navy, orange, navy" "$(fills_in_order broncos-classic)" "251;79;20 0;34;68 251;79;20 0;34;68 "
# Foreground colours other than the fills themselves (the arrow joins are drawn in fill colours).
text_colours() { theme_render "$1" | LC_ALL=C grep -a -o "$(printf '\033')\[[0-9;]*38;2;[0-9;]*m" | sed 's/.*38;2;//; s/m$//' | sort -u | grep -v -x -e '251;79;20' -e '0;34;68' | tr '\n' ' '; }
check "broncos-classic: text is 222222 or white" "$(text_colours broncos-classic)" "255;255;255 34;34;34 "
check "control: dracula has more text colours" "$([ "$(text_colours dracula | wc -w | tr -d ' ')" -gt 2 ] && echo yes || echo no)" "yes"
check "control: gta-vi-pastel is not that palette" "$([ "$(cornell_off_palette gta-vi-pastel)" -gt 0 ] && echo yes || echo no)" "yes"
# The model chip must always say how you are signed in AND which account.
auth_label() { # auth_label [VAR=value ...] -> the model chip's text, escapes stripped
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env -u CLAUDE_CONFIG_DIR -u ANTHROPIC_BASE_URL -u ANTHROPIC_AUTH_TOKEN -u ANTHROPIC_API_KEY "$@" STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 COLORTERM=truecolor STATUSLINE_THEME=cornell bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | sed 's/\x1b\[[0-9;]*m//g' | grep -a -o 'Sonnet 5.5[^0-9◔○◑◕●]*' | head -n 1
}
check "auth label: cornell profile says OAuth Cornell" "$(auth_label CLAUDE_CONFIG_DIR=/tmp/.claude-cornell | grep -c 'OAuth Cornell')" "1"
# A known plan on the default profile names the account itself: "OAuth Max", no
# multiplier, no "Personal". Without a plan the profile name is the only answer.
mkdir -p "$TMPHOME/auth-max" "$TMPHOME/auth-none"
printf '{"oauthAccount":{"seatTier":null,"organizationRateLimitTier":"default_claude_max_5x"}}' > "$TMPHOME/auth-max/.claude.json"
printf '{"oauthAccount":{}}' > "$TMPHOME/auth-none/.claude.json"
# auth_label stops at the first digit, which would read "Max5x" as "Max": keep digits here.
oauth_chip() { # oauth_chip HOME -> "OAuth ..." as rendered, letters, digits and spaces only
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env -u CLAUDE_CONFIG_DIR -u ANTHROPIC_BASE_URL -u ANTHROPIC_AUTH_TOKEN -u ANTHROPIC_API_KEY HOME="$1" STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 COLORTERM=truecolor STATUSLINE_THEME=cornell bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | sed 's/\x1b\[[0-9;]*m//g' | LC_ALL=C grep -a -o 'OAuth[ A-Za-z0-9]*' | head -n 1 | sed 's/ *$//'
}
check "auth label: default Max5x profile says OAuth Max"  "$(oauth_chip "$TMPHOME/auth-max")" "OAuth Max"
check "control: default profile, no plan, says Personal"  "$(oauth_chip "$TMPHOME/auth-none")" "OAuth Personal"
check "auth label: gateway says Gateway Cornell"       "$(auth_label CLAUDE_CONFIG_DIR=/tmp/.claude-work ANTHROPIC_BASE_URL=https://api.ai.it.cornell.edu/ ANTHROPIC_AUTH_TOKEN=x | grep -c 'Gateway Cornell')" "1"
check "control: gateway label does not say OAuth"      "$(auth_label CLAUDE_CONFIG_DIR=/tmp/.claude-work ANTHROPIC_BASE_URL=https://api.ai.it.cornell.edu/ ANTHROPIC_AUTH_TOKEN=x | grep -c 'OAuth')" "0"
# Rendered back to back: renders minutes apart can differ by things that move (clock, battery).
check "control: unknown theme == default" "$([ "$(theme_render no-such-theme)" = "$(theme_render default)" ] && echo yes || echo no)" "yes"

# No holiday-labelled themes: theme names stay inclusive and neutral.
holiday_themes() { printf '%s\n' "$ALL_THEMES" | grep -c -x -E 'new-years|valentines|st-patricks|easter|independence-day|juneteenth|halloween|thanksgiving|christmas|hanukkah|rosh-hashanah|yom-kippur|passover|purim|sukkot|diwali|lunar-new-year|eid|kwanzaa|minimal-grey'; }
check "no holiday themes"                  "$(holiday_themes || true)" "0"
check "control: guard sees a holiday name" "$(ALL_THEMES=$(printf 'nord\nhanukkah\n') holiday_themes)" "1"
# Fade knob: nord's first fill is 94;129;172; a 50 wash lightens it toward white.
fade_fill() { # fade_fill N -> first fill colour as R;G;B
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 COLORTERM=truecolor STATUSLINE_THEME=nord STATUSLINE_THEME_FADE="$1" bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | LC_ALL=C grep -a -o "$(printf '\033')\[48;2;[0-9;]*m" | head -n 1 | sed 's/.*48;2;//; s/m$//'
}
check "fade 0 leaves nord as published"    "$(fade_fill 0)" "94;129;172"
check "fade 50 washes nord toward white"   "$(fade_fill 50)" "174;192;213"
for th in matrix-minimal greyscale-light; do
  check "theme $th exists and renders one line" "$(theme_render $th | wc -l | tr -d ' ')" "1"
done
check "control: a missing theme is not listed" "$(printf '%s\n' "$ALL_THEMES" | grep -c -x no-such-theme || true)" "0"

# Cycling. HOME is a throwaway, so the real session pick is never touched.
LAST_THEME=$(printf '%s\n' "$ALL_THEMES" | tail -n 1); FIRST_THEME=$(printf '%s\n' "$ALL_THEMES" | head -n 1)
$THEME_CLI reset >/dev/null
check "cycle: starts on default"            "$($THEME_CLI current | cut -d' ' -f2)" "default"
check "cycle: next leaves default"          "$($THEME_CLI next | cut -d' ' -f2)" "$FIRST_THEME"
check "cycle: prev wraps back to default"   "$($THEME_CLI prev | cut -d' ' -f2)" "default"
check "cycle: prev from default is last"    "$($THEME_CLI prev | cut -d' ' -f2)" "$LAST_THEME"
check "cycle: next from last wraps"         "$($THEME_CLI next | cut -d' ' -f2)" "default"
check "set: unknown name is refused"        "$($THEME_CLI set no-such-theme >/dev/null 2>&1; echo $?)" "1"
check "set: a real name sticks"             "$($THEME_CLI set matrix >/dev/null; $THEME_CLI current | cut -d' ' -f2)" "matrix"
# A save that cannot be written (here: its folder is really a file) must fail loudly
# and leave the pick alone, not print "shows after your next message".
: > "$HOME/not-a-dir"
check "set: unwritable save exits non-zero"  "$(STATUSLINE_THEME_FILE="$HOME/not-a-dir/theme" $THEME_CLI set dracula >/dev/null 2>&1; echo $?)" "1"
check "set: unwritable save claims nothing"  "$(STATUSLINE_THEME_FILE="$HOME/not-a-dir/theme" $THEME_CLI set dracula 2>/dev/null | grep -c 'shows after' || true)" "0"
check "set: failed save keeps the old pick"  "$($THEME_CLI current | cut -d' ' -f2)" "matrix"
# The statusline obeys the pick over STATUSLINE_THEME, and drops it on reset.
check "pick beats the env var"              "$(theme_render cornell | cksum)" "$(theme_render matrix | cksum)"
$THEME_CLI reset >/dev/null
check "reset hands control back to env"     "$([ "$(theme_render cornell | cksum)" != "$(theme_render matrix | cksum)" ] && echo yes || echo no)" "yes"

# ─── OS icon ─────────────────────────────────────────────────────────────────
# The model chip starts: cap(3 bytes) space icon(3 bytes). os_icon_hex prints the icon's bytes.
echo "#### statusline-slim.sh OS icon"
os_icon_hex() { # os_icon_hex [ENV=VAL ...]
  printf '{"model":{"display_name":"Sonnet 5.5"},"context_window":{"used_percentage":7,"context_window_size":1000000},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000},"cwd":"/tmp","version":"test","session_id":"testtest"}' \
    | env STATUSLINE_WIDTH=200 STATUSLINE_CENTER=0 "$@" bash "${SCRIPT_DIR}/statusline.sh" 2>/dev/null \
    | sed 's/'"$(printf '\033')"'\[[0-9;]*m//g' | head -n 1 | head -c 7 | od -An -tx1 | tr -d ' \n' | cut -c9-14
}
osr() { printf '%s\n' "$1" > "${TMPHOME}/os-release"; echo "${TMPHOME}/os-release"; }
LX="STATUSLINE_OS_TYPE=Linux"
check "os icon: macOS = apple (f179)"      "$(os_icon_hex STATUSLINE_OS_TYPE=Darwin)" "ef85b9"
check "os icon: Windows (f17a)"            "$(os_icon_hex STATUSLINE_OS_TYPE=MINGW64_NT-10.0)" "ef85ba"
check "os icon: FreeBSD (f30c)"            "$(os_icon_hex STATUSLINE_OS_TYPE=FreeBSD)" "ef8c8c"
check "os icon: NixOS (f313)"              "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=nixos')")" "ef8c93"
check "os icon: Ubuntu, quoted ID (f31b)"  "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID="ubuntu"')")" "ef8c9b"
check "os icon: Debian (f306)"             "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=debian')")" "ef8c86"
check "os icon: Fedora (f30a)"             "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=fedora')")" "ef8c8a"
check "os icon: Arch (f303)"               "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=arch')")" "ef8c83"
check "os icon: Raspberry Pi OS (f315)"    "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=raspbian')")" "ef8c95"
check "os icon: unknown derivative via ID_LIKE=debian" "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=somespin
ID_LIKE="debian ubuntu"')")" "ef8c86"
check "os icon: unknown distro -> Tux (f17c)" "$(os_icon_hex $LX STATUSLINE_OS_RELEASE="$(osr 'ID=somethingnew')")" "ef85bc"
check "os icon: no os-release -> Tux"      "$(os_icon_hex $LX STATUSLINE_OS_RELEASE=/nonexistent/os-release)" "ef85bc"
check "os icon: STATUSLINE_OS_ICON=0 hides it" "$(os_icon_hex STATUSLINE_OS_TYPE=Darwin STATUSLINE_OS_ICON=0)" "536f6e"
check "os icon: chips style (no Nerd Font) hides it" "$(os_icon_hex STATUSLINE_OS_TYPE=Darwin STATUSLINE_STYLE=chips)" "$(os_icon_hex STATUSLINE_OS_TYPE=Darwin STATUSLINE_OS_ICON=0 STATUSLINE_STYLE=chips)"
# Control: the icons are not all the same glyph, so a check that always passed would show here.
check "control: Darwin and Windows differ" "$([ "$(os_icon_hex STATUSLINE_OS_TYPE=Darwin)" != "$(os_icon_hex STATUSLINE_OS_TYPE=MINGW64_NT)" ] && echo yes || echo no)" "yes"

echo
echo "passed: $PASS   failed: $FAIL"
[ "$FAIL" -eq 0 ] || exit 1
