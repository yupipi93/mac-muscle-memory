# Tools

Everything installed to make this Mac behave like Ubuntu and Windows, what each piece does,
where its configuration lives, and how it gets onto a new machine. `bin/apply.sh` installs and
wires up all of it; the permissions macOS reserves for a human are in `manual-steps.md`.

| Tool | Role | Installed by | Config in this repo | Needs |
|------|------|--------------|---------------------|-------|
| [Hammerspoon](#hammerspoon) | runs every custom shortcut | `brew install --cask hammerspoon` | `hammerspoon/init.lua` | Accessibility, Screen Recording |
| [noswoosh](#noswoosh) | switches desktops in ~130 ms instead of ~1.2 s | `apply.sh`, pinned release, checksum verified | none | nothing extra, runs as a child of Hammerspoon |
| [spaceswitch](#spaceswitch) | fires the native desktop shortcut from code | `apply.sh`, compiled from `helper/spaceswitch.c` | `helper/spaceswitch.c` | nothing extra |
| [Karabiner-Elements](#karabiner-elements) | Ctrl+C / V / X / Z / A / B, Ctrl+Arrow and Ctrl+Backspace below the event-tap layer, so they survive secure input | `brew install --cask karabiner-elements` (needs admin) | `karabiner/karabiner.json` | admin to install, driver extension approval, Input Monitoring |
| [Ghostty](#ghostty) | terminal with Linux-style shortcuts | `brew install --cask ghostty` | `ghostty/config` | nothing |
| [MesloLGS Nerd Font](#ghostty) | terminal font with prompt glyphs | `brew install --cask font-meslo-lg-nerd-font` | referenced by `ghostty/config` | nothing |
| [GNU nano](#gnu-nano) | terminal editor with line numbers and colours | `brew install nano` | `nano/nanorc` | nothing |
| Cursor | editor; only its keybindings live here, see `settings.md` | installed by hand | `cursor/keybindings.json` | nothing |
| [cliclick](#cliclick) | manual debugging only | `brew install cliclick` | none | Accessibility when run from Hammerspoon |

## Karabiner-Elements

Added on 2026-12-11. Until then this table listed it under "not installed on purpose": every
remap was a Hammerspoon event tap. But secure input (a password field anywhere, a terminal
option, `loginwindow` after an unlock) hides the keyboard from every event tap, so Ctrl+C / V
died at random, "once yes, once no", with nothing to fix in `init.lua`. Karabiner rewrites the
key in its own virtual keyboard driver, before any tap and before secure input applies.

It owns only the plain key swaps: Ctrl+C / V / X / Z / A / B to Cmd, Ctrl+Arrow (with or
without Shift) and Ctrl+Backspace to Option. Everything that needs app awareness stays in
Hammerspoon, and the two layers stack: Karabiner turns Ctrl+C into Cmd+C, and Hammerspoon's
Cursor rule then clicks Edit > Copy for that Cmd+C as before. Ctrl+Shift+V (paste without
formatting) is left alone so Hammerspoon keeps handling it.

Print Screen (the keyboard sends Cmd+Shift+3) goes the same way since the same day: Karabiner
consumes it and runs `hs -c 'screenshotCrop()'`, so the crop, save and copy run in Hammerspoon
without its tap having to see the key.

Window placement moved too (same day, after a regression): Karabiner's Ctrl+Arrow comes out as
Option+Arrow from its virtual keyboard, and Hammerspoon's `tileTap` cannot tell that from the
real Win (Option) key, so jumping by word moved windows. Karabiner now owns Win+Arrow (place the
window) and Win+Shift+Arrow (next monitor) and calls `windowKeys.tile` / `windowKeys.screen`;
`tileTap` stands aside while `Karabiner-Core-Service` runs (checked every 15 s). Every
`shell_command` goes through `karabiner/hs-call.sh`, which kills a stuck `hs` call after 3 s. Hammerspoon's own Ctrl remaps stay
as the fallback when Karabiner is not running; with it running they never see a Ctrl+C.

`apply.sh` links the whole `karabiner/` folder to `~/.config/karabiner` (Karabiner's own advice:
link the folder, not the file, or it stops noticing edits). It reloads the file on save.
Installing needs admin rights; the first launch asks to approve its driver extension and to
grant Input Monitoring (`manual-steps.md`).

## Hammerspoon

A Lua automation engine for macOS. Everything custom on this machine is one file,
`hammerspoon/init.lua`, symlinked to `~/.hammerspoon/init.lua` by `apply.sh`, so editing the
repo file and reloading Hammerspoon is the whole workflow.

What it provides, each explained in `settings.md`:

- Scroll over the Dock to change desktop.
- Ctrl+Cmd+Shift+Arrow to take a window to the next desktop, Option+Shift+Arrow (Win+Shift) to the next monitor.
- Ctrl+C / X / V / Z / A, Ctrl+Shift+V, Ctrl+Arrow and Ctrl+Shift+Arrow in every app.
- Print Screen crops, saves and copies. Delete and Shift+Delete in Finder.
- Ctrl+Cmd+L to lock, Ctrl+Cmd+T for a new Ghostty window.

Two techniques do most of the work, and both are documented because neither is obvious:

- **Event taps that rewrite a key** by returning the replacement events from the tap itself,
  so they go wherever the original key was going (Spotlight and Save panels included).
  Changing the flags of the original event does nothing.
- **Child processes inherit Accessibility.** A binary launched by Hammerspoon can post events
  that WindowServer accepts; the same binary started from a shell silently does nothing.

Launches at login (`hs.autoLaunch(true)`, set by `apply.sh`). Reload after editing with the
menu bar icon, or `hs -c 'hs.reload()'` once the `hs` CLI is installed.

Permissions: **Accessibility** for everything, **Screen Recording** for the screenshot key.
Without Screen Recording, `screencapture` returns an empty image rather than an error.

## noswoosh

macOS 27 exposes no setting for the desktop switch animation; every `defaults` key the internet
suggests is gone from the Dock binary (see `macos-27-notes.md`). noswoosh switches desktops with
a synthetic gesture that skips the animation while keeping native Spaces, shared across all
monitors. Measured: ~1165 ms down to ~130 ms.

`apply.sh` downloads a pinned release into `~/Applications`, not `/Applications`, so no `sudo` is
needed, and refuses it if the SHA-256 does not match. Hammerspoon calls its CLI directly.

**Do not run `noswoosh setup`.** It disables the system shortcuts for switching desktops, and
moving a window between desktops depends on those. `noswoosh teardown` restores them.

## spaceswitch

A 60-line C program in `helper/spaceswitch.c` that presses the native desktop shortcut,
Ctrl+Cmd+Arrow, the way a physical keyboard would: real modifier key events plus the
accumulated flags on every event. The window move uses it mid-drag, and it is the fallback
switcher if noswoosh is missing.

`apply.sh` compiles it. On a system whose Command Line Tools cannot parse the newest SDK, it
builds against the newest older SDK it can find.

## Ghostty

The terminal. Its config, `ghostty/config`, is symlinked to `~/.config/ghostty/config`.

| Shortcut | Does | Why |
|----------|------|-----|
| Ctrl+Shift+T | new tab | as in Terminator and GNOME Terminal |
| Ctrl+Shift+W | close the current tab or split | as in Terminator |
| Ctrl+Tab / Ctrl+Shift+Tab | next / previous tab | Ghostty default, same as Terminator's Ctrl+PageDown / PageUp role |
| Ctrl+Shift+A | **split**: a second terminal inside the same tab | **ours**, not a Ghostty default (its own is Cmd+D / Cmd+Shift+D); `new_split:auto` picks the direction from the pane's shape |
| Cmd+Option+Arrow | move between splits | Ghostty default |
| Ctrl+Plus / Minus / 0 | font size up, down, reset | same as browsers and Linux terminals |
| Cmd+` | show or hide a drop-down terminal from any app | like Guake or Yakuake |
| Ctrl+Cmd+T | new Ghostty window, from anywhere | Ubuntu's Ctrl+Alt+T; bound in Hammerspoon |

Splits are the feature most worth knowing: Ctrl+Shift+A opens another terminal beside the
current one inside the same tab, and Ctrl+Shift+W closes whichever split has focus (the tab goes
when its last split does). Both bindings are in `ghostty/config`, not Ghostty defaults.

One conflict to know about: Ghostty resizes splits with Ctrl+Cmd+Arrow by default, and that
combination now switches desktops system-wide, so it no longer reaches Ghostty. Drag the divider
instead, or bind `resize_split` to something else in `ghostty/config`.

Font: MesloLGS Nerd Font Mono, 13 pt, so prompt themes that use Nerd Font glyphs render.

Selecting text copies it to the system clipboard too (`copy-on-select = clipboard`). The middle
click is Ghostty's own: it pastes Ghostty's selection. See "Mouse wheel" in `docs/settings.md`.

Ghostty on macOS also reads `~/Library/Application Support/com.mitchellh.ghostty/config`, and that
file wins over the first. `apply.sh` moves it aside so the repo file is the only source of truth.

**SSH to servers.** Ghostty identifies itself as `TERM=xterm-ghostty`, a terminal type remote
machines do not know. The symptoms are confusing: zsh repeats every character typed (`htop`
shows as `htoptophttohtop`) and full-screen programs refuse to start with
`Error opening terminal: xterm-ghostty`. `shell-integration-features = ssh-env,ssh-terminfo`
fixes it for every host: on the first connection Ghostty installs its terminfo entry on the
server with `tic` and caches that it did; where it cannot, it connects as `xterm-256color`.
It applies to shells opened after a config reload. To install the entry by hand on one host,
from a Ghostty window: `infocmp -x xterm-ghostty | ssh user@host -- tic -x -`.

Reload after editing with Cmd+Shift+, inside Ghostty. Check a config with
`ghostty +validate-config`.

Remember that the Ctrl remaps apply here too: Ctrl+C copies instead of interrupting (use
Ctrl+\), and Ctrl+Z and Ctrl+A are undo and select all. `settings.md` explains how to give a
single app back its native behaviour.

## GNU nano

`/usr/bin/nano` on macOS is not nano: it is a symlink to **pico**, an older editor with no line
numbers and no syntax colours. Homebrew's GNU nano (9.2 here) is the same editor as on Ubuntu,
and `/opt/homebrew/bin` comes first in `PATH`, so plain `nano` opens it.

`nano/nanorc`, symlinked to `~/.nanorc`:

- **Line numbers** (`set linenumbers`) and a scroll-position bar (`set indicator`).
- **Colours per file type**: it includes every syntax Homebrew ships, among them YAML, JSON,
  shell, Python, Markdown, Go, SQL, HTML, CSS and Makefile. Terraform and Dockerfile are not
  among them.
- Auto-indent, tabs shown 4 wide.
- **Keys that survive this repo's Ctrl remaps.** Hammerspoon turns Ctrl+X and Ctrl+C into cut and
  copy in every app, so nano's usual Exit (^X) and Cancel (^C) never arrive. Bound instead:
  **Ctrl+S** save and **Ctrl+Q** exit, or cancel a question nano is asking. F2 (exit) and F3
  (save) also work.

Verified in a pseudo-terminal: a YAML file opened with numbered lines and colour codes, no
nanorc errors, and Ctrl+Q, F2 and Ctrl+X each closed nano (Ctrl+X only because a raw
pseudo-terminal bypasses Hammerspoon; in Ghostty it becomes cut).

## cliclick

A command-line mouse and keyboard tool. The first versions of the window move used it; it is no
longer used at runtime because its internal waits cost about 450 ms per call. Kept installed
because it is handy for poking at the UI by hand.

## Not installed on purpose

| Idea | Why not |
|------|---------|
| yabai with its scripting addition | Needs System Integrity Protection partly disabled. |
| Per-display Spaces | Would fix several broken APIs, but every monitor must show the same desktop. Ruled out permanently. |
| Passwordless sudo | A standing security hole for a small convenience. |
