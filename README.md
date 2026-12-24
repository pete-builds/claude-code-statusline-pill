# Claude Code Statusline: Pill

A one-line status bar for the [Claude Code](https://claude.ai/download) TUI:
model, account, context used, folder and git branch, open PR and its CI, session
cost, plan limits, city, time and weather, drawn as one coloured pill. A
streamlined fork of
[claude-code-statusline](https://github.com/pete-builds/claude-code-statusline)
with the same data, caches and privacy rules. Works on macOS and Linux.

![The default theme](docs/themes/default.png)

Each group is its own colour segment, joined by powerline arrows. There are 20+
themes (Tokyo Night, Catppuccin, Nord, Dracula, Gruvbox and more), and a
`plain` style for terminals without a Nerd Font.

## Themes gallery

Every theme, rendered with JetBrains Mono Nerd Font. Pick one with
`~/.claude/statusline-theme.sh set NAME`.

![default](docs/themes/default.png)

![gta-vi](docs/themes/gta-vi.png)

![gta-vi-classic](docs/themes/gta-vi-classic.png)

![gta-vi-pastel](docs/themes/gta-vi-pastel.png)

![pastel-powerline](docs/themes/pastel-powerline.png)

![catppuccin](docs/themes/catppuccin.png)

![gruvbox-rainbow](docs/themes/gruvbox-rainbow.png)

![tokyo-night](docs/themes/tokyo-night.png)

![cornell](docs/themes/cornell.png)

![evergreen](docs/themes/evergreen.png)

![broncos-classic](docs/themes/broncos-classic.png)

![nord](docs/themes/nord.png)

![dracula](docs/themes/dracula.png)

![solarized](docs/themes/solarized.png)

![rose-pine](docs/themes/rose-pine.png)

![monokai](docs/themes/monokai.png)

![one-dark](docs/themes/one-dark.png)

![greyscale-minimal](docs/themes/greyscale-minimal.png)

![greyscale-light](docs/themes/greyscale-light.png)

![matrix](docs/themes/matrix.png)

![matrix-minimal](docs/themes/matrix-minimal.png)

### More examples

The default theme in other situations and styles.

A busy session: context and the 5-hour limit near full turn amber and red.

![busy](docs/examples/busy.png)

A gateway session (`ANTHROPIC_BASE_URL` set): the gateway is named and an estimated cost appears.

![gateway](docs/examples/gateway.png)

An API key session: the key's last four characters and the real session cost.

![api-key](docs/examples/api-key.png)

`STATUSLINE_STYLE=chips`: separate chips spread across the line.

![style-chips](docs/examples/style-chips.png)

`STATUSLINE_STYLE=chips` with `STATUSLINE_PILL_CAPS=round`: rounded chips (needs a Nerd Font).

![style-round](docs/examples/style-round.png)

`STATUSLINE_STYLE=plain`: coloured text only, for terminals without a Nerd Font.

![style-plain](docs/examples/style-plain.png)

`STATUSLINE_THEME_FADE=40` on `nord`: any theme washed toward white.

![fade](docs/examples/fade.png)

## Install

### Option 1: point Claude Code at this repo (recommended)

Paste this into a Claude Code session:

> Install the statusline from https://github.com/pete-builds/claude-code-statusline-pill. Follow the "Instructions for Claude Code" section of its README.

Claude clones the repo, runs `setup.sh`, and walks you through the one step it
cannot do for you (choosing the font in your terminal).

### Option 2: run the setup script yourself

```bash
git clone https://github.com/pete-builds/claude-code-statusline-pill.git
cd claude-code-statusline-pill
./setup.sh
```

`setup.sh` does all of this, skipping anything already done:

1. Installs `jq` and `curl` (required) and `gh` (optional, for the PR chip).
   On macOS it uses Homebrew. Elsewhere it prints the exact command and stops.
2. Installs JetBrains Mono Nerd Font (Homebrew on macOS; prints the download
   command on Linux).
3. Copies `statusline.sh` to `~/.claude/statusline-slim.sh` and
   `statusline-theme.sh` to `~/.claude/statusline-theme.sh`. An install of the
   original statusline at `~/.claude/statusline.sh` is left alone.
4. Points `statusLine` in `~/.claude/settings.json` at it. Other settings are
   kept, and a timestamped backup is written first.
5. Writes `~/.claude/statusline.env` with every option commented out.
6. On iTerm2, adds a profile called **Claude (Nerd Font)** that uses the font.
7. Prints a glyph test and a sample render.

Flags: `--check` reruns only the glyph test and sample. `--no-brew` never runs
Homebrew and prints what is missing instead.

### Last step: the font

The arrows, rounded ends and branch icon are Nerd Font glyphs. Without one they
show as boxes or question marks.

- **iTerm2:** Settings > Profiles > select **Claude (Nerd Font)** > Other
  Actions... > **Set as Default**. Or keep your own profile and set Profiles >
  Text > Font to **JetBrainsMono Nerd Font Mono**.
- **Terminal.app:** Settings > Profiles > Text > Font > Change, pick
  **JetBrainsMono Nerd Font Mono**.
- **Ghostty, WezTerm, Kitty, Alacritty:** set the font family to
  `JetBrainsMono Nerd Font Mono` in the config file.
- **VS Code terminal:** set `terminal.integrated.fontFamily` to
  `'JetBrainsMono Nerd Font Mono'`.
- **Konsole:** Settings > Edit Current Profile > Appearance > Font > Choose,
  pick **JetBrainsMono Nerd Font Mono**.
- **GNOME Terminal:** Preferences > your profile > Text > Custom font, pick
  **JetBrainsMono Nerd Font Mono**.

Open a new window, run `./setup.sh --check`, and each bracket in the glyph test
should hold one clean symbol. Then start `claude`.

**Dots or boxes to the left of the pill** mean the terminal font has no blank
braille cell (U+2800). The script pads with that character to centre the pill,
because Claude Code strips leading spaces. A font without it falls back to one
that may draw it as faint dots. Switch to the Nerd Font, or set
`STATUSLINE_CENTER=0` to keep the pill flush left with no padding.

No Nerd Font wanted? Put `STATUSLINE_STYLE=plain` in `~/.claude/statusline.env`.

**Windows/WSL note:** clone from inside WSL (not from Windows Git or git-bash) so
the shell scripts get LF line endings. Install the Nerd Font on the Windows side
and select it in Windows Terminal. If you see `bad interpreter: /bin/bash^M`,
run `dos2unix statusline.sh setup.sh`.

### Manual install

```bash
cp statusline.sh ~/.claude/statusline-slim.sh && chmod +x ~/.claude/statusline-slim.sh
cp statusline-theme.sh ~/.claude/statusline-theme.sh && chmod +x ~/.claude/statusline-theme.sh
```

Then merge this into `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "type": "command",
    "command": "~/.claude/statusline-slim.sh",
    "padding": 0
  }
}
```

## Instructions for Claude Code

If a user asked you to install this statusline, do this in order:

1. Clone the repo to a temporary or source directory, for example
   `git clone https://github.com/pete-builds/claude-code-statusline-pill.git ~/src/claude-code-statusline-pill`.
2. Run `./setup.sh` from inside it. It is idempotent and safe to rerun.
   - If it stops on missing commands, it prints the install command. On macOS
     without Homebrew, give the user the Homebrew install line from
     https://brew.sh to run themselves (it needs their password), then rerun.
   - If it stops because `~/.claude/settings.json` is not valid JSON, show the
     user the parse error and fix the file with their approval. Do not
     overwrite it.
3. Read the "Last step" lines it prints and tell the user exactly which menu to
   open in their terminal to select **JetBrainsMono Nerd Font Mono** (see "Last
   step: the font" above; check `$TERM_PROGRAM` to know which terminal).
   You cannot change the terminal font for them.
4. Ask whether they want the weather city set by hand instead of guessed from
   their IP. If yes, uncomment and fill `STATUSLINE_HOME_CITY`, `_LAT` and
   `_LON` in `~/.claude/statusline.env`.
5. Offer a theme: `~/.claude/statusline-theme.sh list` shows them, `set NAME`
   previews one live, `save` keeps it.
6. Tell them to open a new terminal window, run `./setup.sh --check` there to
   confirm the glyphs, and start a new `claude` session.

Do not edit `statusline.sh` itself to change the look; every option lives in
`~/.claude/statusline.env`.

## Options

All optional, set in `~/.claude/statusline.env` (a plain shell file read on
every render, so changes show on the next refresh with no restart):

| Setting | Values | Default |
|---|---|---|
| `STATUSLINE_STYLE` | `pill` (one joined pill), `chips` (separate chips), `plain` (text colours only, no Nerd Font) | `pill` |
| `STATUSLINE_PILL_CAPS` | `block`, `round` (Nerd Font), `none` | `block` |
| `STATUSLINE_THEME` | see `~/.claude/statusline-theme.sh list` | `default` |
| `STATUSLINE_THEME_FADE` | `0` to `80`, washes a theme toward white | `0` |
| `STATUSLINE_CENTER` | `1` centres the pill, `0` keeps it flush left | `1` |
| `STATUSLINE_HOME_CITY`, `_LAT`, `_LON` | fixed weather location, no IP lookup | unset |
| `CLAUDE_STATUSLINE_TZ` | clock time zone, for example `America/New_York` | system |
| `STATUSLINE_PR` | `0` hides the PR and CI chip | `1` |
| `STATUSLINE_TRUECOLOR` | `1` or `0`, force 24-bit or 256 colours | from `COLORTERM` |
| `STATUSLINE_WIDTH` | pin the width in columns | detected |

### Themes

```bash
~/.claude/statusline-theme.sh list         # every theme, the current one starred
~/.claude/statusline-theme.sh set nord     # shows on the next refresh
~/.claude/statusline-theme.sh next         # or prev, random
~/.claude/statusline-theme.sh save         # make the current pick permanent
~/.claude/statusline-theme.sh reset        # back to statusline.env
```

A pick applies to every Claude Code window on the machine until `reset`.

Every theme is shown in the [gallery](#themes-gallery) at the top.

### PR and CI chip

With `gh` installed and signed in (`gh auth login`), a branch with an open pull
request shows its number and CI state: passing, failing or pending, each in its
own colour. It refreshes in the background, never blocking a render. Without
`gh`, or with `STATUSLINE_PR=0`, the chip is simply absent.

### Width

Claude Code pipes the statusline's output, so the script reads the terminal
width from `/dev/tty`, then `$COLUMNS`, then assumes 120. `STATUSLINE_MARGIN`
(default `4`) leaves columns free on the right for Claude Code's own padding;
`STATUSLINE_WIDTH` pins an exact width. The width last used is written to
`~/.cache/claude/statusline/slim_width` as `source|columns|width`.

### Auth display

Claude Code does not tell the status line how you signed in, and it does not
reliably hand over your environment variables. So the label is decided from the
session data Claude Code does send (the `rate_limits` and `cost` fields), and
environment variables are only a fallback. First match wins:

| Label | Cost shown | How it is detected |
|---|---|---|
| `Gateway Hostname` | `~$x.xx` | `ANTHROPIC_BASE_URL` is set (a gateway, such as a university one) |
| `Gateway` | `~$x.xx` | The session reports a gateway `rate_limits.spend_limit` |
| `OAuth Max`, `OAuth Pro`, `OAuth Team` | none (your plan covers it) | The session reports `rate_limits.five_hour` or `seven_day`, which only Pro, Max and Ultra subscribers get. The plan name comes from `.claude.json` when present |
| `Bedrock`, `Vertex`, `Foundry`, `Mantle`, `AWS` | `~$x.xx` | `CLAUDE_CODE_USE_BEDROCK`, `_VERTEX`, `_FOUNDRY`, `_MANTLE` or `_ANTHROPIC_AWS` is set (and no subscriber or gateway signal). These are cloud-provider sessions, never labelled `API` |
| `API ..xxxx` | `$x.xx` | `ANTHROPIC_API_KEY` is set (last 4 characters shown) |
| `API` | `$x.xx` | None of the above, the session has a nonzero cost, and `.claude.json` records no subscription seat |
| `OAuth Personal` | none | Signed in with no known plan, or a session with no cost yet |

When `CLAUDE_CONFIG_DIR` points at a second profile (say `~/.claude-work`), an
OAuth label gets the profile name added (`OAuth Team Work`) so two signed-in
profiles are told apart.

`.claude.json` is read from `$CLAUDE_CONFIG_DIR/.claude.json` when `CLAUDE_CONFIG_DIR`
is set (as Claude Code does), otherwise from `~/.claude.json`.

Known limits: `rate_limits` only appears after the first reply in a session, so
an API-key session shows `OAuth Personal` until it has spent something. Team and
Enterprise seats get no `rate_limits`, so they are recognised by the seat in
`~/.claude.json` instead. The cost Claude Code reports is a list-price estimate
and every session carries one, so cost alone never decides the label.

### Labeling gateway keys

If you run more than one key against the same gateway (e.g. a personal key and
a work key that both go through `litellm.example.com`), set
`ANTHROPIC_KEY_LABEL` before launching Claude Code and the label appears after
the gateway host on the auth chip: `Gateway Example work`. Capped at 16 characters.

The usual pattern is a shell alias or wrapper that exports the label alongside
the base URL and key it belongs to.

**Bash / zsh (Linux, macOS, WSL, Git Bash):**

```bash
alias claude-work='ANTHROPIC_BASE_URL=https://litellm.example.com \
                   ANTHROPIC_AUTH_TOKEN=sk-... \
                   ANTHROPIC_KEY_LABEL=work claude'
alias claude-personal='ANTHROPIC_BASE_URL=https://litellm.example.com \
                       ANTHROPIC_AUTH_TOKEN=sk-... \
                       ANTHROPIC_KEY_LABEL=personal claude'
```

**PowerShell (Windows):** aliases can't set env vars inline, so use a function:

```powershell
function claude-work {
  $env:ANTHROPIC_BASE_URL   = "https://litellm.example.com"
  $env:ANTHROPIC_AUTH_TOKEN = "sk-..."
  $env:ANTHROPIC_KEY_LABEL  = "work"
  claude @args
}
```

**Windows cmd:** use a `.bat` wrapper that `set`s the three variables and then
calls `claude %*`.

Nothing is validated server-side; the label is a local display hint. If
`ANTHROPIC_KEY_LABEL` is unset, the auth chip shows `Gateway Host` on its own as
before.

### Notes for Cornell AI Gateway users

If your `ANTHROPIC_BASE_URL` points at `https://api.ai.it.cornell.edu/`, the
auth chip shows `Gateway Cornell` (the parser takes the second-to-last dotted
segment of the host).

The gateway rate table in `statusline.sh` is preloaded with Cornell's flat
$/1M-token pricing and only fires when `GW_HOST == "cornell"`, so no other
gateway is affected. When rates change, edit the `case "$MODEL"` block:
values were last verified against the Confluence pricing page (541787315,
v187) on 2026-07-20.

`ANTHROPIC_KEY_LABEL` is handy alongside the bridge-keychain flow when you
run more than one Cornell key (e.g. personal vs a shared project key)
against the same base URL. Set it in whichever alias exports the key and
the bar shows `Gateway Cornell <label>`.

### Adapting the rate table for your own gateway

Non-Cornell users can copy the pattern. Replace `"cornell"` in the guard
with the second-to-last hostname segment of your gateway (whatever appears
after `Gateway` in the bar, lowercased), then edit the `case "$MODEL"` block to match your
gateway's model IDs and rates.

### Active skill marker

The model chip can show which Skill (plugin skill or slash command) was most
recently invoked as `🔌 <name>` for a short window after it runs. Useful when
you want the bar to reflect that a plugin like `codex:rescue` or `code-review`
is what's driving the current turn.

The Skill tool doesn't propagate into the statusline JSON payload, so a
PostToolUse hook stamps a marker file that the statusline reads on the next
render. The marker is treated as fresh for 60 seconds; tune `MARKER_TTL_SECS`
in `statusline.sh` if you want it shorter or longer.

**Enable it:**

1. Copy the hook script:

```bash
mkdir -p ~/.claude/hooks
cp hooks/skill-marker.sh ~/.claude/hooks/skill-marker.sh
chmod +x ~/.claude/hooks/skill-marker.sh
```

2. Add a PostToolUse hook for the Skill tool to `~/.claude/settings.json`.
   If your `hooks` block already exists, merge this entry into it:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Skill",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$HOME/.claude/hooks/skill-marker.sh\""
          }
        ]
      }
    ]
  }
}
```

The hook is opt-in: the statusline silently no-ops when the marker file is
absent or stale, so leaving it unwired costs nothing.

### Context percentage colors

The percentage is tokens in use against the model's whole context window, the same
two numbers shown beside it. Claude Code may compact the conversation earlier than
100%, depending on your `autoCompactWindow` setting.

- Green: normal
- Yellow (70%+): approaching the limit, start wrapping up the current task
- Red (90%+): near the limit, time to manage context

**Context management options:**

- `/compact`: summarizes conversation history in place. Convenient but can lose context or misrepresent what was discussed. Use with caution on complex tasks.
- Safer pattern: ask Claude to write a summary of the current state to a markdown file, then run `/clear`, and open the new session by reading that file. You get a clean context with reliable continuity.

## Home location

The weather chip finds your city by IP address, which is sometimes wrong at city
level. To skip that entirely, set a home location in `~/.claude/statusline.env`
(a plain shell file the script reads on every run; override the path with
`STATUSLINE_CONFIG`):

```bash
STATUSLINE_HOME_CITY=Denver
STATUSLINE_HOME_LAT=39.74
STATUSLINE_HOME_LON=-104.99
```

With a home location set, the statusline uses it instead of any lookup. It never
contacts ipify or ipapi.co, never reads or writes the cached city, and the only
network call left is the weather request to Open-Meteo for those coordinates.
Latitude and longitude are decimal degrees; anything that is not a plain number
in range is ignored. `STATUSLINE_HOME_CITY` on its own shows the city and
placeholders in place of weather (any cached reading is ignored), with no lookups at all. No location tool is needed: the optional
macOS `CoreLocationCLI` is not used by this script, so there is no Gatekeeper
prompt to clear.

`STATUSLINE_FALLBACK_CITY`, `_LAT` and `_LON` still mean something different:
they are only used until the first IP lookup succeeds, and the lookup wins after.

## Data sources

- **Location:** [ipapi.co](https://ipapi.co): free, HTTPS, no API key, cached 1 hour
- **Weather:** [Open-Meteo](https://open-meteo.com): free, no API key, cached 10 minutes
- Fallback location: [ip-api.com](https://ip-api.com), over plain HTTP, only when
  ipapi.co fails
- These must be reachable. If blocked by a Pi-hole or firewall, allow
  `api.ipify.org`, `ipapi.co`, `ip-api.com` and `api.open-meteo.com`

## Privacy & trust

Worth knowing before you install.

**Third-party network calls.** Every status refresh sends cached requests (not every keystroke) to these providers:

- `api.ipify.org` returns your public IP
- `ipapi.co` geolocates your IP to city and lat/lon
- `ip-api.com` is the fallback geolocator when ipapi.co fails, over plain HTTP, so your network can see that lookup
- `api.open-meteo.com` returns current weather for those coordinates

With `gh` installed, the PR chip also runs `gh pr view` for the current branch,
which calls the GitHub API as your signed-in `gh` user. Set `STATUSLINE_PR=0` to
turn that off.

The location and weather calls are not authenticated. Nothing is sent to me or to any server I control. But those providers can log your IP and approximate location. If that's not acceptable for your setup (corporate VPN, privacy-conscious workflow, etc.), either edit the script to remove the location and weather blocks or run it behind a filtering proxy.

**Supply chain.** The script runs with your shell's privileges every time Claude Code refreshes the statusline. If this repository or my GitHub account is compromised, anyone who pulls updates or re-runs `setup.sh` gets the attacker's code executed automatically. The repo has no commit signing enforcement. To freeze what you're running, pin to a specific commit SHA:

```bash
git checkout <commit-sha>
./setup.sh
```

**Local writes.** Setup installs `~/.claude/statusline-slim.sh` and `~/.claude/statusline-theme.sh`, writes `~/.claude/statusline.env` if absent, adds an iTerm2 dynamic profile when iTerm2 is present, and merges a `statusLine` key into `~/.claude/settings.json`, preserving other keys. Runtime writes go to `~/.cache/claude/statusline/`: location, weather, and git caches, plus `slim_width` (the width last rendered at) and `context_window_debug.log`, a rotating log capped at 200 lines containing short session IDs, token counts, and model names. Nothing leaves your machine through this log.

**Non-risks.** Session JSON from Claude Code is shell-quoted via `jq @sh` before it is `eval`'d, and every numeric field is coerced to an integer before it reaches bash arithmetic. Both steps are needed: `@sh` protects the assignment, but `(( ))` is a second evaluator that would otherwise re-parse a safely-stored value as code. Values that arrive from outside Claude Code (the geolocation city, the project directory name, the git branch) additionally have control characters stripped before rendering, so they cannot emit terminal escape sequences. API keys, when present, are only rendered as their last 4 characters. The script doesn't call any network endpoint beyond the ones listed above and, when `gh` is installed, GitHub.
