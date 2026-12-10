# Herdr desktop (macOS)

From the repo root, `bash -ec 'source scripts/link.sh; link_herdr_app'`
links the desktop configuration and the herdr-core Nushell setting.
Then select **brglng** in the app's layout picker (or run
`herdr-app do layout.switch --name brglng`). The shipped layout and the
TUI's `herdr/config.toml` are independent and unchanged.

## macOS notifications

The `brglng` layout uses `brglng-system-toast`. From the repo root, link the
configuration as above, then build the user-local helper and explicitly request
notification permission (macOS with Xcode Command Line Tools; no `sudo`):

```sh
bash config/herdr-app/mods/brglng-system-toast/install.sh
open -g -n -a "$HOME/Applications/Herdr Notifications.app" --args --authorize
```

Allow notifications in the prompt. If it doesn't appear or you previously
denied permission, use **System Settings → Notifications → Herdr Notifications**
and turn on alerts (Banners or Alerts). The installer ad-hoc signs the helper
with the stable bundle ID `dev.brglng.herdr-notifications`. It doesn't launch
it or modify stock Herdr.app. Notification Center lists **Herdr Notifications**
as the sender. The helper ships no artwork or notification attachments; macOS
may use a generic badge or show none.

Posting doesn't activate Herdr or the helper. Clicking a system notification
activates or opens Herdr (`dev.herdr.app`), then uses its bundled CLI to navigate
in the originating Herdr app home. Agent alerts open the corresponding agent
(including subagents). The only actions replayed are `agent.focus` by terminal,
`pane.focus` by pane or terminal, and `tab.select` or `space.select` by ID. A
missing, stale or unsupported target leaves Herdr activated without a new
notification. If the helper is
missing, alerts aren't allowed, or macOS doesn't acknowledge the post, Herdr
shows an in-app fallback that retains the original click action. Toasts with
less than 3.5 seconds of lifetime stay in-app. An acknowledgement means macOS
accepted the request, not that Focus or your banner settings let it display.
There is no automatic retry: if macOS accepts a request just as the helper
loses its acknowledgement or times out, both the banner and fallback can appear.

**Display placement:** The helper is windowless. The public macOS notification
API has no display target, even when the source window's display is known.
Nothing moves or focuses the source window when posting. Notification Center
picks the banner display.

**Rollback:** Remove `"toast": "brglng-system-toast"` from the root of
`layouts/brglng.json` to restore the shipped toast. You can then remove the
mod's `main.js` and `mod.json` symlinks under `~/.config/herdr-app/mods/`
(or `$HERDR_APP_HOME/mods/`) and trash `~/Applications/Herdr Notifications.app`.

## Layout and keys

Ctrl+Alt+[ / ] moves the current tab left / right. The terminal prefix
defaults to Ctrl+A. It accepts the next shortcut immediately and only
shows the bottom-center menu if the prefix stays pending for 350 ms.
Press the same shortcut again to send it to the original terminal after
key-up. Herdr keeps the overlay invisible until release to swallow held-key
repeats. For ordinary tab panes, it then restores terminal focus before native
`send:` dispatch. Ctrl+A (and other Ctrl+letters, literal characters,
Alt+characters, Esc/Enter/Tab/Backspace) bypasses `hc keys` in those panes.
Native terminal peeks/dialogs and layout terminal blocks without a captured
pane use targeted `hc keys` instead: the installed API does not expose modal
focus, and dismissing the prefix popup can focus a dialog's frame rather than
its terminal. This fallback can wait for about three seconds of quiet;
moving delivery to key-down does not bypass that gate. The native path uses
literal bytes, suitable for conventional terminal prefixes, not mode-aware
key encoding. While the prefix is pending, any unconfigured combination is
queued using its original `keystroke` spelling, without stripping modifiers or
uppercasing text. Replay support is partial, not unchanged native input: Option
layout typing's `key_char` is not retained. The popup swallows held repeats and
exits on the first nonmodifier key-up, even if releasing Shift first changes
`!` to `1`; modifier-only releases do not send. The installed GPUI KeyEvent has
no physical key identity, so overlapping nonmodifier keys can dismiss on another
key's release. These passthrough chords use targeted, mode-aware `hc keys`
(including Ctrl/Alt/Shift combinations), not literal control-byte approximations,
and can incur the same quiet wait. Normal app shortcuts outside prefix mode
are unchanged.
The installed hc 0.1.22 accepted tested modified arrows (including Ctrl+Shift
and Alt+Shift), Shift+Tab and Shift+PageUp, but rejected tested
Ctrl+Shift+letter, Cmd/Super, Fn and Ctrl+plus/minus spellings. These grammar
rejections are evidence only for the spellings tested, not proof that every
alternative or API path is impossible. Rejected chords are not converted to
uppercase literal text or stripped of modifiers. Full arbitrary-chord replay
is not implemented here; richer app/core input support is outside these
dotfiles. OS-intercepted keys that never reach the popup are also unavailable.
Late CLI failures may outlive the 250 ms close hook, so an error toast is not
guaranteed. Press Esc to dismiss a pending prefix; `r` retains its reload-info
note rather than passing through. To change the
prefix, rename the key bound to
`"mod.open:brglng-prefix"` under `terminal` in `keys.json`. Keep one binding
and choose a single keystroke. Prefer Ctrl+A or another Ctrl+letter for low
latency; avoid `b` and `ctrl-b` if you want both sidebar shortcuts. Bindings without a
literal byte equivalent retain the mode-aware `hc keys` compatibility path
and its quiet wait. The app live-reloads config changes.

Press the prefix, then literal `[` (no Ctrl), to enter copy mode at the
terminal cursor. The highlighted cell is the copy cursor. `h`/`j`/`k`/`l`
move left/down/up/right and can be held. `0`/`$` go to the native row edges
(not the first/last nonblank character); `gg`/`G` go to the start/end of the
terminal's available screen and history. Ctrl+B/Ctrl+F and Ctrl+U/Ctrl+D
move the cursor or character selection endpoint up/down by a full terminal
page (Ctrl+U/Ctrl+D are not half-page motions here). Herdr scrolls as needed
to keep the endpoint visible. Ctrl+Y/Ctrl+E scroll the viewport up/down one
line without moving the cursor or changing the selection.

Press `v` to anchor a character selection, then use the same motions to
extend or shrink it. Press `V` to select the whole line at the moving end,
using Herdr's native triple-click semantics (including its wrap and prompt
boundaries). `V` is limited to the current line: motions do not extend it.
`y` copies either selection and exits. With no selection anchored, tap `y`
twice (`yy`) to copy the current line and exit; the first tap alone does
not copy. `Esc`, `q`, or dismissing the popup clears the highlight without
copying. If Herdr cannot confirm that focus returned to the original terminal,
it exits without copying.

Unbound keys are not sent to the terminal, and macOS and Herdr shortcuts
handled before the popup can still take precedence. Text-aware `b`/`B`/`w`/`f`
motions are not supported. These bindings do not change Herdr 0.1.18's native
scrollback limits of 10,000 lines and 10,000,000 bytes. Prefix then Ctrl+`[` /
Ctrl+`]` still changes tabs. If you rebind the prefix to `[` itself,
double-prefix passthrough takes precedence.

The `brglng` sidebar uses `brglng-spaces` and `brglng-agents`, based on
Herdr's shipped mods and installed by `scripts/link.sh`. Other layouts keep
their own mods. The sidebar defaults to 268 px expanded, without replacing a
saved resize or collapse. Prefix then B and Prefix then Ctrl+B both toggle
between the rail (76 px on macOS, 44 px elsewhere) and the previous expanded
width. You can also drag the sidebar edge to resize it.

In the rail, Spaces and Agents show the row number and program icon (or a
generic terminal glyph). Hover over a row to see its expanded details. Spaces
centers the pair in each button without dots; Agents shows the status indicator
to the right of the icon. Rail buttons (fold, New space, machines, Settings)
keep full-width hover backdrops. Spaces follows the selected pane of each space's active tab; for split tabs it reads this
window's saved pane selection about twice a second. Expanded Spaces rows show
the Git branch (including `main` and `master`) from the shipped mod's checkout
lookup. As the sidebar narrows, the branch loses its leading text first, then
disappears before the space name is shortened. Agents keeps the shipped sort
options and keyboard navigation order.

The expanded sidebar follows Herdr 0.1.21's shipped layout: no brand icon,
a top row with the sidebar fold button (and, where the traffic lights leave
no room, a "Search or run" field under them that opens the command palette),
11.5 px "Spaces" and "Agents 12" headings, rounded 7 px row and button
backdrops, the shipped spacing and colors, and an accent-on-hover divider
between the lists. The 32 px footer holds the machine dropdown (switch to
or add a machine) and a Settings icon with the update dot.

The 32 px tab bar, level with the footer, sits at the bottom, with a subtle left border in the terminal
background color separating it from the sidebar. Tabs use the shipped sheet-tabs look
and coloring upside down: inactive tabs are plain and muted, and the active
tab hangs 28 px from the terminal sheet in the terminal background color with
rounded bottom corners and concave feet. When a full-screen program paints its
own background, the active tab and feet take that color with matching ink. Titles are manual names or live terminal titles up to 600 px
wide. Tab program icons are 14 px,
matching the shipped tab bar. Expanded Spaces and Agents program icons are
15 px; rail program icons are 14 px. Tintable Spaces and tab glyphs are
white on dark themes and black on light themes, except Pi, which uses the
theme foreground. Full-color images keep their original colors. A "+" button
(New tab menu) follows the last tab, as in the shipped tab bar. Right-aligned
after it come the computer, branch, and agent counts (no palette shortcut hint).
Dividers still separate
the CPU/memory/uptime readings and the Files/Changes buttons. Hover an
icon for its label. The linker deploys the tab mod's metric and tab-foot SVGs
with the tab mod. Status values can truncate in narrow windows.

While `brglng-tabs` is loaded, it saves stable live titles as native tab names
across all spaces on machines whose layouts are ready. It uses the same pane
as the tab label: prefer an agent pane, otherwise the first pane, falling back
to the first terminal if that pane is not a terminal. Blank titles, terminal
addresses used as placeholders, and nonterminal labels are never saved. Cmd+P
still opens Herdr's unchanged built-in picker, which can read the saved names.

Explicit names (including names given at tab creation) win and appear in the
tab bar. Clear a name using Herdr's rename prompt to opt back into syncing.
The mod remembers its last confirmed write per tab in its own local storage,
not shared across app installs. It only updates an unnamed tab or one whose
saved name matches that record; assigning exactly that same name manually is
indistinguishable from leaving it managed. A title must survive two half-second
samples, and at most four renames are queued per sample. An unconfirmed rename
isn't retried against the same saved name while the tab stays available. If a
reload or disconnect loses an unconfirmed write, its resulting name can be
treated as manual; clearing it resumes syncing. Herdr's rename command has no
compare-and-set argument, so a rename racing the queued write (for example,
from another client) is not atomic with the mod's snapshot check.

Metrics refresh every 10 seconds and always describe the Mac running
Herdr, even in a remote workspace. Sampling is deferred until the app
can report its platform; `exec` runs the macOS tools locally. CPU is whole-system busy time over a
one-second sample. MEM uses macOS `vm_stat` to count anonymous, wired, and
compressed memory, excluding file-backed cache and purgeable pages, as a
percentage of installed RAM. Uptime is time since the Mac booted, not since
Herdr started. Unavailable readings show `—`.

To check the changes without restarting, run the installed executable
(`/Applications/Herdr.app/Contents/MacOS/Herdr`) with
`check ~/.config/herdr-app/mods/brglng-prefix`, then repeat for
`brglng-tabs`, `brglng-spaces`, and `brglng-agents`. If an edit through a dotfiles
symlink does not hot-reload, use `touch -h` on that mod's installed
`main.js` link to notify the watcher. On the brglng layout, confirm all
three readings appear and refresh. In a scratch terminal, confirm a quick
double prefix sends one literal keystroke, that holding the second press
does not repeat it, and that a single press shows the hint after 350 ms.
Also check prefix then an unconfigured Ctrl chord or Alt+Shift+arrow: it should
reach that same terminal once for accepted spellings and dismiss the prefix.
Also release Shift before the key in Shift+1: releasing `1` must dismiss the
popup, while releasing Shift alone must not send.
App shortcuts should still work normally when no prefix is pending. To check
copy mode in a scratch split with known text, hold a movement key before `v`
and confirm the highlight remains one cell. Press `v`, move across a few cells,
and press `y` to check that only that text was copied. Try `0`/`$`, `gg`/`G`,
Ctrl+B/Ctrl+F, and Ctrl+U/Ctrl+D in a pane with scrollback. Check that
Ctrl+Y/Ctrl+E scroll one line without changing the selection. Try `V` then
`y` and, separately, `yy` from the copy cursor to check native whole-line copying. Repeat with
`Esc`, `q`, and an outside click to check that the highlight clears and the
clipboard stays unchanged.

The terminal area has a 3 px left inset and extends to the top edge
without an OS title bar. Native macOS traffic lights sit at
`[12, 16]` in the upper-left sidebar top row. The `brglng-spaces` top row
leaves that space empty on macOS, so nothing overlaps them.
Drag the top of the sidebar to move the window. Rosé Pine/Dawn follow system
appearance; Kitty graphics are built in.

Split tabs use the shipped pane headers and a square 1 px accent border
around the focused pane, using the shipped `accent` color. Inactive panes
reserve the same 1 px with a background-colored border so focus changes do
not resize terminal content. A fixed 1 px divider uses the shipped `border`
color regardless of focus. The tab has no outer padding; terminal content
has 3 px of horizontal padding and no vertical padding in both split and
single-pane tabs. Split panes use a 0.001 px radius to stay visually square while disabling Herdr’s
alternate-screen edge color extension. The padding uses the terminal
background. Single-pane tabs have no pane header or outline. Inactive panes
do not fade.
The OS window title follows the TUI format `hostname · workspace · terminal_title`.
It uses the Mac's hostname, the active space, and the focused terminal's live
title. Missing parts are omitted. The title bar stays hidden and tab names
are unaffected by window-title updates.

The installed version has no direct equivalents for the TUI sidebar row
templates or prefix IME switch.

To roll back, switch to **main**, remove only the links created by
`link_herdr_app`, and restore each prior file from its `.orig` backup
where present. Leave the app's saved state and the TUI link alone.
