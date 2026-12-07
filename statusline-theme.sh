#!/usr/bin/env bash
# Change the statusline theme while a session is running.
#
#   statusline-theme.sh next | prev | random   cycle (wraps around)
#   statusline-theme.sh set NAME               pick one
#   statusline-theme.sh current                what is showing, and where it came from
#   statusline-theme.sh list                   every theme, the current one starred
#   statusline-theme.sh names                  bare names, one per line (for scripts)
#   statusline-theme.sh save                   make the current pick permanent
#   statusline-theme.sh reset                  drop the pick, go back to statusline.env
#
# A pick is a one-line override file the statusline reads on every render, so it
# shows after the next message with no restart. It applies to every Claude Code
# window on this machine until `reset`. `save` writes it into ~/.claude/
# statusline.env as STATUSLINE_THEME, which is what a new session starts from.
# Portable: bash 3.2, macOS + NixOS, no GNU-only tools.
set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CACHE="${HOME}/.cache/claude/statusline"
OVERRIDE="${STATUSLINE_THEME_FILE:-${CACHE}/theme}"
ENVFILE="${STATUSLINE_CONFIG:-${HOME}/.claude/statusline.env}"

# The theme names come from the statusline script's own `case` block, so a theme
# added there shows up here with nothing else to edit. Prefer the installed copy
# (what is actually rendering), fall back to the repo's.
SRC="${STATUSLINE_SCRIPT:-${HOME}/.claude/statusline-slim.sh}"
[ -f "$SRC" ] || SRC="${SCRIPT_DIR}/statusline-slim.sh"
[ -f "$SRC" ] || SRC="${SCRIPT_DIR}/statusline.sh"   # this repo's name for it
[ -f "$SRC" ] || { echo "no statusline script found" >&2; exit 2; }

NAMES=()
# shellcheck disable=SC2016  # the sed pattern matches the literal text $THEME
while IFS= read -r n; do NAMES+=("$n"); done < <(
  sed -n '/^case "\$THEME" in/,/^esac/p' "$SRC" | grep -o '^  [a-z0-9-]*)' | tr -d ' )'
)
if [ "${#NAMES[@]}" -eq 0 ]; then echo "found no themes in $SRC" >&2; exit 2; fi
ALL=(default "${NAMES[@]}")
N=${#ALL[@]}

env_theme() { # the theme a fresh session starts from
  local v=""
  [ -f "$ENVFILE" ] && v=$(grep -a '^STATUSLINE_THEME=' "$ENVFILE" | tail -n 1 | cut -d= -f2 | sed 's/[[:space:]]*#.*//' | tr -dc 'a-z0-9-')
  printf '%s' "${v:-${STATUSLINE_THEME:-default}}"
}
pick_theme() { # the session pick, if any (empty when there is none)
  local v=""
  [ -f "$OVERRIDE" ] && v=$(head -n 1 "$OVERRIDE" | tr -dc 'a-z0-9-')
  printf '%s' "$v"
}
PICK=$(pick_theme)
if [ -n "$PICK" ]; then CUR="$PICK"; CUR_SRC="session pick"; else CUR=$(env_theme); CUR_SRC="statusline.env"; fi
index_of() { # index_of NAME -> prints its position, or -1
  local i=0 x
  for x in "${ALL[@]}"; do
    if [ "$x" = "$1" ]; then printf '%s' "$i"; return; fi
    i=$((i + 1))
  done
  printf '%s' "-1"
}
write_pick() { # atomic, so a render never reads half a name
  # A failed save must say so: reporting success here is how a sandboxed or
  # read-only cache dir went unnoticed while every pick silently did nothing.
  if ! { mkdir -p "$(dirname "$OVERRIDE")" && printf '%s\n' "$1" > "${OVERRIDE}.tmp.$$" \
         && mv "${OVERRIDE}.tmp.$$" "$OVERRIDE"; } 2>/dev/null; then
    rm -f "${OVERRIDE}.tmp.$$" 2>/dev/null
    echo "theme: could not save '$1' to $OVERRIDE, nothing changed" >&2
    exit 1
  fi
  CUR="$1"; echo "theme: $1 ($(( $(index_of "$1") + 1 ))/$N)  shows after your next message"
}

CMD="${1:-current}"
IDX=$(index_of "$CUR")
[ "$IDX" -lt 0 ] && IDX=0   # an unknown name renders as default, so cycle from there

case "$CMD" in
  names) printf '%s\n' "${NAMES[@]}" ;;
  list)
    for x in "${ALL[@]}"; do
      if [ "$x" = "$CUR" ]; then printf '* %s\n' "$x"; else printf '  %s\n' "$x"; fi
    done ;;
  current) echo "theme: ${CUR} ($((IDX + 1))/$N, from ${CUR_SRC})" ;;
  next)    write_pick "${ALL[$(( (IDX + 1) % N ))]}" ;;
  prev)    write_pick "${ALL[$(( (IDX + N - 1) % N ))]}" ;;
  random)
    r=$(( RANDOM % N ))
    [ "$r" -eq "$IDX" ] && r=$(( (r + 1) % N ))
    write_pick "${ALL[$r]}" ;;
  set)
    want="${2:-}"
    if [ "$(index_of "$want")" -lt 0 ]; then
      echo "unknown theme '${want}'. Try: $(printf '%s ' "${ALL[@]}")" >&2; exit 1
    fi
    write_pick "$want" ;;
  save)
    [ -f "$OVERRIDE" ] || { echo "nothing to save: no session pick (theme is ${CUR}, from ${CUR_SRC})"; exit 0; }
    mkdir -p "$(dirname "$ENVFILE")"; touch "$ENVFILE"
    if grep -a -q '^STATUSLINE_THEME=' "$ENVFILE"; then
      sed -i.bak "s/^STATUSLINE_THEME=.*/STATUSLINE_THEME=${CUR}/" "$ENVFILE" && rm -f "${ENVFILE}.bak"
    else
      printf 'STATUSLINE_THEME=%s\n' "$CUR" >> "$ENVFILE"
    fi
    rm -f "$OVERRIDE"; echo "saved: new sessions start on ${CUR}" ;;
  reset)
    rm -f "$OVERRIDE"; echo "theme: $(env_theme) (back to statusline.env)" ;;
  *) echo "usage: statusline-theme.sh next|prev|random|set NAME|current|list|names|save|reset" >&2; exit 1 ;;
esac
