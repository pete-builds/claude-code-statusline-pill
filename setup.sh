#!/usr/bin/env bash
# setup.sh: install the slim Claude Code statusline.
#
# What it does (each step skips itself when already done):
#   1. Dependencies: jq and curl are required, gh is optional (open PR chip).
#      On macOS with Homebrew they are installed for you; elsewhere the exact
#      install command is printed and the script stops.
#   2. Nerd Font: on macOS, brew installs JetBrains Mono Nerd Font. On Linux the
#      download command is printed. The arrows and icons need it.
#   3. Copies statusline.sh to ~/.claude/statusline-slim.sh (CRLF stripped) and
#      statusline-theme.sh to ~/.claude/statusline-theme.sh. An install of the
#      original statusline at ~/.claude/statusline.sh is never touched.
#   4. Points statusLine in ~/.claude/settings.json at it. Other settings are
#      kept and a timestamped backup is written first.
#   5. Writes ~/.claude/statusline.env with every option commented out.
#   6. iTerm2 only: adds a profile "Claude (Nerd Font)" that uses the font.
#   7. Prints a glyph test and a sample render.
#
# Usage: ./setup.sh             install
#        ./setup.sh --no-brew   never run brew; print what is missing instead
#        ./setup.sh --check     only the glyph test and sample render
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_DIR="$HOME/.claude"
SL_SOURCE="$SCRIPT_DIR/statusline.sh"
SL_DEST="$CLAUDE_DIR/statusline-slim.sh"
TH_SOURCE="$SCRIPT_DIR/statusline-theme.sh"
TH_DEST="$CLAUDE_DIR/statusline-theme.sh"
SETTINGS="$CLAUDE_DIR/settings.json"
ENV_FILE="$CLAUDE_DIR/statusline.env"
ITERM_DIR="$HOME/Library/Application Support/iTerm2/DynamicProfiles"
FONT_CASK="font-jetbrains-mono-nerd-font"
FONT_GLOB_MAC="$HOME/Library/Fonts/JetBrainsMonoNerdFont"
FONT_PS="JetBrainsMonoNFM-Regular"   # PostScript name iTerm2 wants
OS="$(uname -s)"

USE_BREW=true; CHECK_ONLY=false
for arg in "$@"; do
  case "$arg" in
    --no-brew) USE_BREW=false ;;
    --check)   CHECK_ONLY=true ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

ok()   { printf '  \033[32mok\033[0m    %s\n' "$1"; }
skip() { printf '  \033[2mskip\033[0m  %s\n' "$1"; }
warn() { printf '  \033[33mwarn\033[0m  %s\n' "$1"; }
die()  { printf '  \033[31mfail\033[0m  %s\n' "$1" >&2; exit 1; }

install_hint() { # install_hint PKG...
  if command -v brew >/dev/null 2>&1; then echo "  brew install $*"
  elif command -v apt >/dev/null 2>&1; then echo "  sudo apt install -y $*"
  elif command -v dnf >/dev/null 2>&1; then echo "  sudo dnf install -y $*"
  elif command -v pacman >/dev/null 2>&1; then echo "  sudo pacman -S --noconfirm $*"
  elif command -v apk >/dev/null 2>&1; then echo "  sudo apk add $*"
  elif [[ "$OS" == Darwin ]]; then
    echo "  Install Homebrew from https://brew.sh, then: brew install $*"
  else echo "  (install $* with your package manager)"
  fi
}

font_present() {
  if [[ "$OS" == Darwin ]]; then
    compgen -G "${FONT_GLOB_MAC}*" >/dev/null 2>&1 || compgen -G "/Library/Fonts/JetBrainsMonoNerdFont*" >/dev/null 2>&1
  else
    command -v fc-list >/dev/null 2>&1 && grep -qi 'JetBrainsMono Nerd' <<< "$(fc-list 2>/dev/null)"
  fi
}

sample() {
  [[ -f "$SL_DEST" ]] || die "not installed yet: run ./setup.sh first"
  echo
  echo "Glyph test. Each bracket should hold one clean symbol, not a box or '?':"
  printf '  [\xee\x82\xa0] branch   [\xee\x82\xb0] arrow   [\xee\x82\xb6\xee\x82\xb4] round ends\n'
  echo
  echo "Sample statusline (fake session data):"
  printf '{"model":{"display_name":"Opus 5.5"},"workspace":{"current_dir":"%s"},"cwd":"%s","context_window":{"context_window_size":200000,"current_usage":{"input_tokens":42000}},"cost":{"total_cost_usd":0.42}}' \
    "$PWD" "$PWD" | bash "$SL_DEST" || warn "the sample render exited non-zero"
  echo
}

if $CHECK_ONLY; then sample; exit 0; fi

echo "=== Claude Code statusline (slim) setup ==="
[[ -f "$SL_SOURCE" ]] || die "statusline.sh not found at $SL_SOURCE"

# ─── 1. Dependencies ───────────────────────────────────────────────────────
MISSING=()
for cmd in jq curl; do command -v "$cmd" >/dev/null 2>&1 || MISSING+=("$cmd"); done
if (( ${#MISSING[@]} > 0 )) && $USE_BREW && command -v brew >/dev/null 2>&1; then
  brew install "${MISSING[@]}"; MISSING=()
fi
if (( ${#MISSING[@]} > 0 )); then
  echo
  echo "Missing required commands: ${MISSING[*]}. Install with:"
  install_hint "${MISSING[@]}"
  echo
  echo "Then rerun ./setup.sh"
  exit 1
fi
ok "jq and curl found"
if command -v gh >/dev/null 2>&1; then skip "gh already installed"
elif $USE_BREW && command -v brew >/dev/null 2>&1 && brew install gh; then ok "gh installed"
else warn "gh not installed (optional: shows the open PR for a branch)"; fi

# ─── 2. Nerd Font ──────────────────────────────────────────────────────────
NEED_FONT_STEP=false
if font_present; then skip "Nerd Font already installed"
elif [[ "$OS" == Darwin ]] && $USE_BREW && command -v brew >/dev/null 2>&1; then
  if brew install --cask "$FONT_CASK"; then ok "JetBrains Mono Nerd Font installed"
  else NEED_FONT_STEP=true; warn "font install failed; see the font step printed at the end"; fi
else
  NEED_FONT_STEP=true
  warn "no Nerd Font found; see the font step printed at the end"
fi

# ─── 3. Copy the scripts ───────────────────────────────────────────────────
mkdir -p "$CLAUDE_DIR"
# Strip CRLF defensively in case the file came through a Windows path that
# injected them (zip download, git without .gitattributes, etc.)
tr -d '\r' < "$SL_SOURCE" > "$SL_DEST"; chmod +x "$SL_DEST"
ok "statusline installed: $SL_DEST"
if [[ -f "$TH_SOURCE" ]]; then
  tr -d '\r' < "$TH_SOURCE" > "$TH_DEST"; chmod +x "$TH_DEST"
  ok "theme switcher installed: $TH_DEST"
fi

# ─── 4. settings.json ──────────────────────────────────────────────────────
SL_CONFIG='{"type":"command","command":"~/.claude/statusline-slim.sh","padding":0}'
if [[ -s "$SETTINGS" ]]; then
  jq empty "$SETTINGS" 2>/dev/null || die "$SETTINGS is not valid JSON; fix it and rerun"
  BACKUP="$SETTINGS.bak.$(date +%Y%m%d-%H%M%S)"
  cp "$SETTINGS" "$BACKUP"
  TMP="${SETTINGS}.tmp.$$"
  if ! jq --argjson sl "$SL_CONFIG" '.statusLine = $sl' "$SETTINGS" > "$TMP" 2>/dev/null || ! jq -e '.statusLine' "$TMP" >/dev/null 2>&1; then
    rm -f "$TMP"; die "could not add statusLine to $SETTINGS (it must be a JSON object); nothing changed"
  fi
  # cat > keeps a symlinked settings.json (dotfiles setups) pointing where it did
  cat "$TMP" > "$SETTINGS"; rm -f "$TMP"
  ok "settings.json updated (backup: $BACKUP)"
else
  jq -n --argjson sl "$SL_CONFIG" '{statusLine: $sl}' > "$SETTINGS"
  ok "settings.json created"
fi

# ─── 5. Options file ───────────────────────────────────────────────────────
if [[ -f "$ENV_FILE" ]]; then skip "$ENV_FILE exists, left as is"
else
  cat > "$ENV_FILE" <<'EOF'
# Options for the Claude Code slim statusline. Uncomment a line to change it.
# Changes show on the next statusline refresh, no restart needed.

# Style: pill (default), chips, or plain (plain needs no Nerd Font)
# STATUSLINE_STYLE=pill

# Pill ends: block (default), round, or none
# STATUSLINE_PILL_CAPS=round

# Theme. List them all with: ~/.claude/statusline-theme.sh list
# STATUSLINE_THEME=tokyo-night

# Location for the weather chip. Unset, the city is guessed from your IP
# address (api.ipify.org, then ipapi.co, falling back to ip-api.com over plain
# HTTP). Setting these skips that lookup entirely.
# STATUSLINE_HOME_CITY="Boston"
# STATUSLINE_HOME_LAT=42.36
# STATUSLINE_HOME_LON=-71.06

# Clock time zone (default: the system's)
# CLAUDE_STATUSLINE_TZ="America/New_York"

# Turn off the GitHub PR chip
# STATUSLINE_PR=0
EOF
  ok "options file written: $ENV_FILE"
fi

# ─── 6. iTerm2 profile ─────────────────────────────────────────────────────
ITERM=false
if [[ "$OS" == Darwin ]] && [[ -d /Applications/iTerm.app || -d "$HOME/Library/Application Support/iTerm2" ]]; then
  ITERM=true
  mkdir -p "$ITERM_DIR"
  cat > "$ITERM_DIR/claude-nerd-font.json" <<EOF
{
  "Profiles": [
    {
      "Name": "Claude (Nerd Font)",
      "Guid": "6f1c2b9e-claude-statusline-nerd-font",
      "Normal Font": "$FONT_PS 13",
      "Non Ascii Font": "$FONT_PS 13",
      "Columns": 140,
      "Rows": 40
    }
  ]
}
EOF
  ok "iTerm2 profile added: Claude (Nerd Font)"
fi

# ─── Clear stale caches ────────────────────────────────────────────────────
# Cleared on (re)install so an update doesn't show stale data until the TTLs
# expire. The rotating context_window_debug.log is left in place.
SL_CACHE_DIR="$HOME/.cache/claude/statusline"
rm -f "$SL_CACHE_DIR/git" "$SL_CACHE_DIR/location" \
      "$SL_CACHE_DIR/location_ip" "$SL_CACHE_DIR/weather"

sample

echo "=== Last step ==="
if $NEED_FONT_STEP; then
  if [[ "$OS" == Darwin ]]; then
    echo "  Install the Nerd Font:  brew install --cask $FONT_CASK"
  else
  echo "  Install a Nerd Font, for example:"
  echo "    mkdir -p ~/.local/share/fonts && cd ~/.local/share/fonts \\"
  echo "      && curl -fLO https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz \\"
  echo "      && tar -xf JetBrainsMono.tar.xz && fc-cache -f"
  fi
  echo "  Or skip fonts entirely: put STATUSLINE_STYLE=plain in $ENV_FILE"
fi
if $ITERM; then
  echo "  iTerm2 > Settings > Profiles > select \"Claude (Nerd Font)\" > Other Actions... > Set as Default"
  echo "  (or keep your profile: Profiles > Text > Font > JetBrainsMono Nerd Font Mono)"
else
  echo "  Set your terminal's font to JetBrainsMono Nerd Font Mono."
fi
echo "  Then open a new window and start claude. Rerun ./setup.sh --check there"
echo "  if the glyph test above showed boxes."
echo
echo "Switch back to the original statusline: set statusLine.command to ~/.claude/statusline.sh"
