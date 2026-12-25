import { View, div } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, focused, hc, keys, layout, notify, openOverlay, props, run, setShared, settings, shared, terminals, theme, window as windowState } from "herdr";

const WIDTH = 340;
const HEIGHT = 206;
const INSET = 8;
const HINT_DELAY_MS = 350;

const MOD = "brglng-prefix";

function prefixBinding() {
  return keys().find(binding => binding.section === "terminal" && binding.action === `mod.open:${MOD}`)?.keys ?? null;
}

function prefixLabel(key) {
  return key?.replace(/^(?:(?:ctrl|alt|shift|cmd|super|fn)-)+/, mods =>
    mods.split("-").filter(Boolean).map(mod => mod[0].toUpperCase() + mod.slice(1)).join("+") + "+"
  ).replace(/.$/, last => last.toUpperCase());
}

function openPrefix(terminal, prefix, nativePane) {
  const root = layout();
  const sidebar = root?.children?.find(node => node.id === "sidebar");
  const work = root?.children?.find(node => node.id === "work");
  const body = work?.children?.find(node => node.id === "work-body");
  const inset = body?.children?.find(node => node.id === "terminal-inset");
  const panel = body?.children?.find(node => node.id === "panel");
  const tabs = work?.children?.find(node => node.id === "tabs");
  const zoom = Number(settings().zoom) || 1;
  const viewport = window.viewport_size();

  // The installed API exposes the effective layout, not the rendered tab bounds.
  // For brglng the active tab fills the area left by these fixed-size siblings.
  const size = node => node && !node.hidden ? (node.size?.px ?? 0) : 0;
  const sidebarWidth = size(sidebar);
  const left = (sidebarWidth + (sidebarWidth ? (root.divider?.width ?? 0) : 0) + size(inset)) * zoom;
  const right = viewport.width - size(panel) * zoom;
  const bottom = viewport.height - (tabs === work?.children?.at(-1) ? size(tabs) * zoom : 0);
  const width = Math.max(2, Math.min(WIDTH, (right - left) / zoom - 2 * INSET));
  const height = Math.max(2, Math.min(HEIGHT, bottom / zoom - INSET));

  openOverlay({
    mod: MOD,
    kind: "popup",
    // The overlay captures keys immediately, but its frame must stay invisible until the hint is ready.
    frame: "none",
    width,
    height,
    at: {
      x: Math.max(0, (left + right - width * zoom) / 2),
      y: Math.max(0, bottom - (height + INSET) * zoom),
    },
    props: { menu: true, terminal, prefix, nativePane },
  });
}

function prefixText(prefix) {
  // Literal control bytes, including the default Ctrl+A, need no CLI or core quiet wait.
  const control = prefix.match(/^ctrl-([a-z@\[\\\]\^_])$/)?.[1];
  if (control) return String.fromCharCode(control.toUpperCase().charCodeAt(0) & 31);
  if (prefix.length === 1) return prefix;
  if (/^alt-.$/.test(prefix)) return `\u001b${prefix.slice(4)}`;
  return { escape: "\u001b", enter: "\r", tab: "\t", backspace: "\u007f" }[prefix] ?? null;
}

async function sendPrefix(terminal, prefix, nativePane, literal = true) {
  if (!terminal || !prefix) return;
  try {
    // Only double-prefix keeps the deliberate literal fast path. Passthrough
    // must encode the original chord against the target program's keyboard mode.
    const text = literal ? prefixText(prefix) : null;
    if (text !== null && nativePane) {
      // dispatch_action captures focus at call time. Only call after the popup has
      // been removed and its focus restored, never in the second keydown handler.
      const target = focused();
      if (target?.pane !== nativePane || (target?.shown ?? target?.terminal) !== terminal || !window.is_window_active()) return;
      window.dispatch_action(`send:${text}`);
      return;
    }
    // No overlay/modal snapshot is exposed. A null captured pane can be a layout
    // terminal or a native terminal dialog: closing our popup may focus its frame,
    // not its terminal. Use targeted delivery, not a guessed send: focus path.
    // This also preserves mode-aware keys; terminal.keys still has its ~3 s wait.
    // GPUI uses modifier-key; hc uses modifier+key. Convert only the leading
    // modifiers, leaving a literal "-" or "+" (and explicit Shift) intact.
    const key = prefix.replace(/^(?:(?:ctrl|alt|shift|cmd|super|fn)-)+/, mods => mods.replaceAll("-", "+"));
    const result = await hc(["keys", terminal, key]);
    if (result.code !== 0) throw new Error(result.stderr.trim() || "hc keys failed");
  } catch (error) {
    notify({ title: `Couldn't send ${prefixLabel(prefix)}`, body: String(error), level: "error" });
  }
}

function toggleSidebar() {
  const sidebar = layout()?.children?.find(node => node.id === "sidebar");
  if (!sidebar) return;

  // Match the built-in sidebar button, including its remembered expanded width.
  const width = sidebar.size?.px ?? 0;
  const expanded = width >= 160;
  const expand = sidebar.hidden || !expanded;
  const remembered = shared("sidebar.width");
  let wide = 268;
  if (expanded) wide = width;
  else if (typeof remembered === "number" && Number.isFinite(remembered) && remembered >= 160) wide = remembered;
  const railWidth = windowState()?.platform === "macos" ? 76 : 44;
  const px = expand ? wide : railWidth;
  if (!expand && expanded) {
    setShared("sidebar.width", width);
    setShared("sidebar.float.cooldownUntil", Date.now() + 500);
  }
  const floatId = shared("sidebar.float.id");
  if (typeof floatId === "string" && floatId) closeOverlay(floatId);
  if (shared("sidebar.float.id") !== null) setShared("sidebar.float.id", null);
  if (shared("sidebar.float.parts") !== null) setShared("sidebar.float.parts", null);
  setShared("sidebar.collapsed", !expand);
  if (sidebar.hidden) run("layout.show", { id: sidebar.id });
  if (width !== px) run("layout.resize", { id: sidebar.id, px });
}

const commands = new Map([
  ["b", toggleSidebar],
  ["ctrl-b", toggleSidebar],
  ["c", ["tab.new"]],
  ["q", ["pane.close"]],
  ["s", ["pane.split", { direction: "down" }]],
  ["v", ["pane.split", { direction: "right" }]],
  ["h", ["pane.go", { direction: "left" }]],
  ["j", ["pane.go", { direction: "down" }]],
  ["k", ["pane.go", { direction: "up" }]],
  ["l", ["pane.go", { direction: "right" }]],
  ["ctrl-[", ["tab.prev"]],
  ["ctrl-]", ["tab.next"]],
  ["p", ["space.prev"]],
  ["n", ["space.next"]],
]);

const copyMotions = new Map([
  ["h", "left"], ["j", "down"], ["k", "up"], ["l", "right"],
  ["0", "line_start"], ["$", "line_end"], ["G", "end"],
  ["ctrl-u", "page_up"], ["ctrl-d", "page_down"],
  ["ctrl-b", "page_up"], ["ctrl-f", "page_down"],
]);
const copyScrollLines = new Map([["ctrl-y", -1], ["ctrl-e", 1]]);

function copyKey(event) {
  const key = event.keystroke;
  if (key.startsWith("ctrl-") && (copyMotions.has(key) || copyScrollLines.has(key))) return key;
  const { control, alt, platform, function: fn } = event.modifiers ?? {};
  if (control || alt || platform || fn || /^(?:ctrl|alt|cmd|super|fn)-/.test(key)) return null;
  // GPUI may encode a shifted letter as shift-g/shift-v, and a shifted
  // symbol as the literal $. Use typed text only for these literal bindings.
  if (event.key_char === "G" || key === "shift-g" || key === "shift-G") return "G";
  if (event.key_char === "V" || key === "shift-v" || key === "shift-V") return "V";
  if (event.key_char === "$" || key === "shift-$") return "$";
  return key;
}

function sameCell(a, b) {
  return a && b && a.row === b.row && a.col === b.col;
}

function sameSelection(a, b) {
  return sameCell(a?.start, b?.start) && sameCell(a?.end, b?.end);
}

export default class Prefix extends View {
  init(_props, cx) {
    const { menu, overlay, terminal, prefix, nativePane } = props() ?? {};
    if (!menu && !checking()) {
      if (!overlay) return;
      // Capture the active terminal before the real menu takes keyboard focus.
      const target = focused();
      const address = target?.shown ?? target?.terminal ?? null;
      const binding = prefixBinding();
      const pane = target?.pane ?? null;
      cx.spawn(() => {
        closeOverlay(overlay);
        openPrefix(address, binding, pane);
      });
      return;
    }

    this.terminal = terminal;
    this.nativePane = menu ? nativePane : null;
    this.prefix = menu ? prefix : prefixBinding();
    this.showReloadNote = false;
    this.handle = cx.focus_handle();
    this.handle.focus();
    this.showHint = checking();
    if (!this.showHint) {
      this.hintTimer = cx.timer.after(HINT_DELAY_MS, cx => {
        this.hintTimer = null;
        this.showHint = true;
        cx.notify();
      });
    }
  }

  cancelHint() {
    this.hintTimer?.cancel();
    this.hintTimer = null;
  }

  startCopyMode(cx) {
    this.cancelHint();
    if (!this.terminal) {
      this.finishCopyMode();
      return;
    }
    this.copyKeys = [];
    this.showHint = true;
    // A one-cell native selection is the copy cursor until v anchors it.
    run("terminal.select", { terminal: this.terminal, at: "cursor" });
    cx.notify();
  }

  queueCopyKey(key, cx) {
    this.copyKeys.push(key);
    if (this.copyBusy) return;
    this.copyBusy = true;
    cx.spawn(async cx => {
      try {
        while (!this.closing && this.copyKeys.length) {
          const key = this.copyKeys.shift();
          const pending = this.copyPending;
          this.copyPending = null;
          if (copyScrollLines.has(key)) {
            run("terminal.scroll", { terminal: this.terminal, lines: copyScrollLines.get(key) });
          } else if (key === "v" && !this.copySelecting) {
            this.copySelecting = "cell";
            cx.notify();
          } else if (key === "y" && this.copySelecting) {
            this.finishCopyMode(true);
          } else if ((key === "V" && this.copySelecting !== "line") || (key === "y" && pending === "y")) {
            // Read the moving end after earlier native motions have landed.
            const end = await this.copyEnd(cx);
            if (!end) return;
            // If the coordinates became invalid, don't leave the old cell or
            // character selection in place for the deferred yank to copy.
            run("terminal.clear_selection", { terminal: this.terminal });
            run("terminal.select", { terminal: this.terminal, at: end, mode: "line" });
            if (key === "y") this.finishCopyMode(true);
            else {
              this.copySelecting = "line";
              cx.notify();
            }
          } else if (this.copySelecting !== "line") {
            if ((key === "g" || key === "y") && key !== pending) {
              this.copyPending = key;
              continue;
            }
            const direction = key === "g" ? "home" : copyMotions.get(key);
            if (!direction) continue;
            run("terminal.adjust_selection", { terminal: this.terminal, direction });
            if (this.copySelecting) continue;
            // Serialize cursor moves (including held keys) so the next move
            // or selection cannot overtake this re-anchor.
            const end = await this.copyEnd(cx);
            if (!end) return;
            run("terminal.select", { terminal: this.terminal, at: end });
          }
        }
      } finally {
        this.copyBusy = false;
      }
    });
  }

  async copyEnd(cx) {
    // run queues the mutation rather than updating the snapshot inline.
    await cx.sleep(0);
    if (this.closing) return null;
    const end = terminals().find(t => t.address === this.terminal)?.selection?.end;
    if (!end) this.finishCopyMode();
    return end;
  }

  finishCopyMode(copy = false) {
    this.closing = true;
    this.copyOnClose = copy;
    closeOverlay(props().overlay);
  }

  onCopyKeyDown(event, cx) {
    const key = copyKey(event);
    if (key === "escape") this.finishCopyMode();
    else if (this.copyReleaseKey) return;
    else if (copyMotions.has(key) || copyScrollLines.has(key)) this.queueCopyKey(key, cx);
    else if (!event.is_held) {
      // Keep the popup up until release so held y/q cannot type in the pane
      // or count as a second tap. Other fresh keys break a pending gg/yy.
      if (key === "y" || key === "q") this.copyReleaseKey = key;
      else this.queueCopyKey(key, cx);
    }
  }

  onKeyDown(event, cx) {
    const key = event.keystroke;
    // This handler exists only in the popup, not the normal app keymap.
    cx.stop_propagation();
    if (this.closing || this.passthrough) return;
    if (this.copyKeys) return this.onCopyKeyDown(event, cx);
    if (event.is_held) return;

    const command = commands.get(key);
    const isPrefix = key === this.prefix;
    if (key === "[" && !isPrefix) {
      this.startCopyMode(cx);
    } else if (isPrefix || (!command && key !== "r" && key !== "escape")) {
      // Queue the original chord, not key_char or an uppercased literal. Keep
      // focus and swallow repeats until a nonmodifier key is released.
      this.passthrough = { keystroke: key, literal: isPrefix };
      this.cancelHint();
      if (this.showHint) {
        this.showHint = false;
        cx.notify();
      }
    } else if (key === "escape" || command) {
      this.closing = true;
      this.cancelHint();
      // Dismiss first so commands act on the underlying window.
      closeOverlay(props().overlay);
      if (typeof command === "function") command();
      else if (command) run(...command);
    } else {
      this.showReloadNote = true;
      cx.notify();
    }
  }

  onKeyUp(event, cx) {
    if (this.copyKeys) {
      cx.stop_propagation();
      if (!this.closing && this.copyReleaseKey && event.key === this.copyReleaseKey) {
        this.copyReleaseKey = null;
        if (event.key === "y") this.queueCopyKey("y", cx);
        else this.finishCopyMode();
      }
      return;
    }
    if (!this.passthrough || this.closing) return;
    cx.stop_propagation();
    // KeyEvent has no physical key identity: Shift+1 can go down as "!" and
    // up as "1" after Shift is released. Bound capture to the first nonmodifier
    // keyup rather than waiting forever for an exact logical-key match. With
    // overlapping keys this may be another key's release; modifiers alone must
    // never send early. Normal modifier changes use on_modifiers_changed.
    if (!event.key || /^(?:shift|ctrl|control|alt|option|cmd|command|super|meta|platform|fn|function|capslock|caps-lock)$/i.test(event.key)) return;
    this.closing = true;
    this.sendOnClose = true;
    closeOverlay(props().overlay);
  }

  async close(cx) {
    this.cancelHint();
    this.closing = true;
    if (checking()) return;
    if (this.copyKeys) {
      try {
        if (this.copyOnClose) {
          // The close request follows all motion requests in the native queue.
          // The hook starts before focus restoration, so yield before checking
          // who will receive copy. The pane alone can describe a pane under a
          // peek; also require an unambiguous match to native focused selection.
          const expected = terminals().find(t => t.address === this.terminal)?.selection;
          await cx.sleep(0);
          const target = focused();
          const snapshot = terminals();
          const selection = snapshot.find(t => t.address === this.terminal)?.selection;
          if (window.is_window_active() && target?.pane === this.nativePane &&
              (target?.shown ?? target?.terminal) === this.terminal &&
              sameSelection(expected, selection) && sameSelection(target.selection, selection) &&
              !snapshot.some(t => t.address !== this.terminal && sameSelection(t.selection, selection))) {
            // Native copy takes no target and leaves the selection in place.
            run("terminal.copy");
          }
        }
      } finally {
        // Preserve the history selection until any copy has run, then return to the live screen.
        run("terminal.clear_selection", { terminal: this.terminal });
        run("terminal.scroll", { terminal: this.terminal, to: "bottom" });
      }
      return;
    }
    if (!this.sendOnClose) return;
    this.sendOnClose = false;
    // Herdr invokes close before restore_focus. Yield out of that removal call;
    // the bounded close hook retains this view while native focus is restored.
    await cx.sleep(0);
    const { keystroke, literal } = this.passthrough;
    await sendPrefix(this.terminal, keystroke, this.nativePane, literal);
  }

  render() {
    if (!this.handle) return div();
    const root = v_flex()
      .id("brglng-prefix")
      .track_focus(this.handle)
      .on_key_down((event, cx) => this.onKeyDown(event, cx))
      .on_key_up((event, cx) => this.onKeyUp(event, cx))
      .size_full();
    if (!this.showHint) return root;

    const t = theme();
    if (this.copyKeys) {
      const title = { line: "Current line", cell: "Selecting" }[this.copySelecting] ?? "Move cursor";
      const selectHint = this.copySelecting ? "V  Select current line    y  Copy" : "v/V  Select chars/line    yy  Copy line";
      const scrollHint = "Ctrl+Y/E  Scroll up/down a line";
      const lines = this.copySelecting === "line" ? [scrollHint, "y  Copy line    Esc/q  Cancel"] : [
        "h/j/k/l  Move    0/$  Line edges    gg/G  History edges",
        "Ctrl+B/F or Ctrl+U/D  Page up/down",
        scrollHint,
        `${selectHint}    Esc/q  Cancel`,
      ];
      return root.justify_end().child(v_flex()
        .rounded(8).border(1).border_color(t.border).shadow_md()
        .p(10).gap(4).bg(t.popover).text_size(12).text_color(t.muted)
        .child(div().font_semibold().text_color(t.foreground).child(`Copy mode · ${title}`))
        .children(lines.map(line => div().child(line))));
    }

    const label = prefixLabel(this.prefix);
    const lines = [
      "c  New tab     q  Close pane",
      "s / v  Split down / right",
      "h / j / k / l  Focus left / down / up / right",
      "Ctrl+[ / Ctrl+]  Tabs     p / n  Spaces",
      "b / Ctrl+B  Toggle sidebar     [  Copy mode",
      label ? `${label}  Send ${label}     r  Reload info` : "r  Reload info",
      ...(this.showReloadNote ? ["Supported desktop config files reload on save."] : []),
    ];

    return root
      .rounded(8)
      .border(1)
      .border_color(t.border)
      .shadow_md()
      .p(14)
      .gap(6)
      .bg(t.popover)
      .text_size(12)
      .text_color(t.muted)
      .child(h_flex().justify_between().items_center()
        .child(div().text_size(15).font_semibold().text_color(t.foreground)
          .child(label ? `${label} prefix` : "Prefix"))
        .child(div().text_color(t.dim).child("Esc to exit")))
      .children(lines.map((line) => div().child(line)));
  }
}
