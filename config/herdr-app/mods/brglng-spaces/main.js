// Adapted from Herdr App 0.1.18's shipped Spaces mod (Apache-2.0), restyled
// after 0.1.21's sheet-side mod (sidebar top row, search field, headings).
// Worktrees under their checkout, grouped
// by machine. Show the selected pane's program and give the space name first
// claim on the text width. Click to switch, right-click for its menu, drag to reorder.

import { View, div, svg, image } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle } from "gpui-base";
import { spaces, machines, panes, terminals, keys, props, run, openOverlay, closeOverlay, exec, hc, theme, watchFolder, window, layout, settings, appHome, readTextFile, checking, shared, setShared } from "herdr";

function find(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = find(child, id);
    if (found) return found;
  }
  return null;
}

// The sidebar's rail goes by its width, not a flag: dragging its edge narrows it too.
const sidebarWidth = () => find(layout(), "sidebar")?.size?.px ?? Infinity;
const narrow = () => sidebarWidth() < 160;
const expandedWidth = () => {
  const saved = shared("sidebar.width");
  return Number.isFinite(saved) && saved >= 160 ? saved : 268;
};

const FLOAT_KEY = "brglng-sidebar-float";
const FLOAT_OPEN_DELAY_MS = 100;
const FLOAT_CLOSE_DELAY_MS = 200;
const FLOAT_COOLDOWN_MS = 500;

function closeFloatingSidebar(id = shared("sidebar.float.id")) {
  if (typeof id === "string" && id) closeOverlay(id);
  if (shared("sidebar.float.id") !== null) setShared("sidebar.float.id", null);
  if (shared("sidebar.float.parts") !== null) setShared("sidebar.float.parts", null);
}

function setFloatPartHover(part, hovered) {
  const prev = shared("sidebar.float.parts");
  const parts = prev && typeof prev === "object" ? { ...prev } : {};
  if (Boolean(parts[part]) === hovered) return;
  parts[part] = hovered;
  setShared("sidebar.float.parts", parts);
}

function sidebarListSizes() {
  const root = layout();
  const spacesSize = find(root, "spaces")?.size;
  const agentsSize = find(root, "agents")?.size;
  return {
    spaces: spacesSize ? { ...spacesSize } : { weight: 1 },
    agents: agentsSize ? { ...agentsSize } : { weight: 1 },
  };
}

function openFloatingSidebar() {
  const s = find(layout(), "sidebar");
  if (!s || s.hidden || !narrow()) return;
  if (Date.now() < (Number(shared("sidebar.float.cooldownUntil")) || 0)) return;
  if (shared("sidebar.float.id")) return;
  const sizes = sidebarListSizes();
  setShared("sidebar.float.parts", {});
  const id = openOverlay({
    kind: "window",
    frame: "none",
    key: FLOAT_KEY,
    at: { x: 0, y: 0 },
    width: expandedWidth(),
    height: 1,
    layout: {
      id: "floating-sidebar",
      type: "column",
      background: "chrome",
      children: [
        {
          id: "floating-brand",
          type: "block",
          content: { mod: "brglng-spaces", props: { part: "top", floating: true } },
          size: { px: 46 },
          window_drag: true,
        },
        {
          id: "floating-sidebar-lists",
          type: "column",
          divider: { width: 1, color: "border", hover: "accent", active: "accent" },
          children: [
            {
              id: "floating-spaces",
              type: "block",
              content: { mod: "brglng-spaces", props: { floating: true } },
              size: sizes.spaces,
              min: 90,
            },
            {
              id: "floating-agents",
              type: "block",
              content: { mod: "brglng-agents", props: { floating: true } },
              size: sizes.agents,
              min: 90,
            },
          ],
        },
        {
          id: "floating-sidebar-footer",
          type: "block",
          content: { mod: "brglng-agents", props: { footer: true, floating: true } },
          size: { px: 32 },
        },
      ],
    },
  });
  setShared("sidebar.float.id", id);
}

// Same as brglng-agents: to the rail (on macOS wide enough for the traffic
// lights), or back to the width it had.
function toggleSidebar() {
  const width = sidebarWidth();
  const collapsing = !narrow();
  if (collapsing) {
    setShared("sidebar.width", width);
    setShared("sidebar.float.cooldownUntil", Date.now() + FLOAT_COOLDOWN_MS);
  }
  closeFloatingSidebar();
  // Mods edited before the rail went by width still read the flag.
  setShared("sidebar.collapsed", collapsing);
  const railWidth = window()?.platform === "macos" ? 76 : 44;
  run("layout.resize", { id: "sidebar", px: narrow() ? expandedWidth() : railWidth });
}

const icon = (name, size) => svg(`mods/workspace-chrome/${name}.svg`).size(size).flex_none();

// From the shipped sheet-side mod: a key binding as the app's menus show it.
function formatShortcut(keys, mac) {
  const labels = mac
    ? { control: "⌃", alt: "⌥", shift: "⇧", platform: "⌘", function: "Fn" }
    : { control: "Ctrl", alt: "Alt", shift: "⇧", platform: "Super", function: "Fn" };
  const modifier = new Map([
    ["ctrl", "control"], ["alt", "alt"], ["shift", "shift"], ["fn", "function"],
    ["cmd", "platform"], ["super", "platform"], ["win", "platform"],
    ["secondary", mac ? "platform" : "control"],
  ]);
  const keyLabels = new Map([...Object.entries(labels), ["escape", "Esc"], ["pageup", "Page Up"], ["pagedown", "Page Down"]]);
  const lowerAscii = text => text.replace(/[A-Z]/g, letter => letter.toLowerCase());

  return (keys ?? "").split(/\p{White_Space}+/u).filter(Boolean).map(stroke => {
    const parts = stroke.split("-");
    const held = new Set();
    let key;
    for (let i = 0; i < parts.length; i++) {
      const part = parts[i];
      const lower = lowerAscii(part);
      const mod = modifier.get(lower);
      if (mod) {
        held.add(mod);
      } else if (i === parts.length - 1) {
        if (/^[A-Z]$/.test(part)) held.add("shift");
        key = lower;
      } else if (parts[i + 1] === "" && stroke.endsWith("-")) {
        key = "-";
        break;
      } else if (parts[i + 1].length > 1 && parts[i + 1].startsWith(">")) {
        key = part;
        i++;
      } else {
        return stroke;
      }
    }
    // A modifier-only stroke presses the first held key in GPUI's priority order.
    if (key === undefined) {
      key = ["shift", "control", "alt", "platform", "function"].find(mod => held.has(mod));
      if (key === undefined) return stroke;
      held.delete(key);
    }
    const first = [...key][0] ?? "";
    const label = keyLabels.get(key) ?? first.toUpperCase() + key.slice(first.length);
    return [...Object.keys(labels).filter(mod => held.has(mod)).map(mod => labels[mod]), label].join(mac ? "" : " ");
  }).join(", ");
}

// Where a space is now: its first terminal's live folder, else where it was made.
// `ps`: panes(), read once by the caller (each read copies every pane).
function place(s, ps) {
  const tabs = new Set((s.tabs ?? []).map((c) => c.id));
  return ps.find((p) => tabs.has(p.tab) && p.cwd)?.cwd || s.folder;
}
const rowHeight = ({ tree }) => (tree ? 28 : 30);
const RAIL_CELL = 32;
const BRANCH_GAP = 5;
const railCell = (el) => h_flex().w_full().flex_none().justify_center().child(el);
const where = (s, ps) => JSON.stringify([s.machine ?? null, place(s, ps)]);
const base = (path) => path.replace(/\/+$/, "").split("/").pop();
// A repo's name from its git folder: the folder holding .git, a bare repo's own
// name, or the folder holding a hidden bare repo (<project>/.bare).
const repoName = (common) => {
  if (common.endsWith("/.git")) return base(common.slice(0, -5));
  const own = base(common);
  return own === ".bare" ? base(common.slice(0, -own.length - 1)) : own.replace(/\.git$/, "");
};
// Changes made outside Herdr (an editor's save, a commit in another app): looked
// for this often, in repos the list shows, while the window is in front.
const FALLBACK = 60000;
// Places looked at together (two git runs each). All at once, a few hundred spaces
// run out of the app's open files (256 when started from the Dock on macOS) or
// past a machine core's 16 running execs, and those spaces wait for FALLBACK.
const AT_ONCE = 6;

// Both runs, finished: a place isn't done while one of its runs still holds a slot.
async function both(a, b) {
  const done = await Promise.allSettled([a, b]);
  const failed = done.find((d) => d.status === "rejected");
  if (failed) throw failed.reason;
  return done.map((d) => d.value);
}

// Keep the whole leading emoji in the avatar (same rule in spaces and picker).
// Newer pictographs such as 🖥 may be drawn as emoji without VS16. A trailing
// selector, modifier or joiner can signal that we matched only part of a glyph.
const EMOJI = /^(?:[#*0-9]\uFE0F?\u20E3|\p{Regional_Indicator}{2}|(?:\p{Emoji_Presentation}|(?=[\u{1F000}-\u{1FFFF}])\p{Extended_Pictographic}|\p{Extended_Pictographic}(?=\uFE0F)|\p{Emoji_Modifier_Base}(?=\p{Emoji_Modifier}))\uFE0F?[\p{Emoji_Modifier}\u{E0020}-\u{E007F}]*(?:\u200D\p{Extended_Pictographic}\uFE0F?\p{Emoji_Modifier}?)*)(?![\p{Grapheme_Extend}\p{Emoji_Modifier}\u200D])/u;
function spaceAvatar(name) {
  return EMOJI.exec(name)?.[0] ?? ([...name][0]?.toUpperCase() ?? "?");
}

// TabInfo.active is per space; PaneInfo.focused is global. This screen's
// view.json remembers selections for split tabs, keyed by the same qualified IDs.
// An agent running inside an editor's terminal (e.g. Pi in Neovim) reports
// itself, so its program is the agent; the space shows the editor instead.
const EDITORS = {
  nvim: { key: "nvim", name: "Neovim", icon: "icons/nvim.svg" },
  vim: { key: "vim", name: "Vim", icon: "icons/vim.svg" },
};
function selectedProgram(space, panesByTab, selections, foregrounds) {
  const tab = space.tabs?.find(tab => tab.active);
  if (!tab) return null;
  const members = panesByTab.get(tab.id) ?? [];
  const pane = tab.panes === 1 && members.length === 1
    ? members[0]
    : members.find(p => p.pane === selections[tab.id]?.focused);
  if (!pane?.terminal) return null;
  const editor = pane.program?.agent ? EDITORS[foregrounds.get(pane.terminal)] : null;
  return editor
    ? { tint: true, tile: null, color: null, shell: false, agent: false, ...editor }
    : pane.program;
}

// Follow the shipped tab bar's tintable-vs-image split, but use neutral ink.
function iconInk(chrome) {
  const r = parseInt(chrome.slice(1, 3), 16);
  const g = parseInt(chrome.slice(3, 5), 16);
  const b = parseInt(chrome.slice(5, 7), 16);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b < 128 ? "#ffffff" : "#000000";
}

const PROGRAM_ICON_SIZE = 15;

function programIcon(program, t, size = PROGRAM_ICON_SIZE) {
  const path = program?.icon ?? "mods/workspace-chrome/terminal.svg";
  if (program?.icon && !program.tint) return image(path).size(size).flex_none();
  const color = program?.key === "pi" ? t.foreground : iconInk(t.chrome);
  return svg(path).size(size).flex_none().text_color(color);
}

// Save enough room for some suffix, not a bare ellipsis. Spread works on
// Unicode code points (including astral ones), rather than UTF-16 code units.
function branchSuffix(branch) {
  return `…${[...branch].pop() ?? ""}`;
}

function showBranch(widths, name, branch) {
  if (!branch || widths.name?.text !== name || widths.branch?.text !== branch || widths.suffix?.text !== branch) return false;
  const room = widths.available - widths.name.width - BRANCH_GAP;
  // GPUI's truncator requires strictly more than the affix + suffix width.
  return room >= widths.branch.width || room > widths.suffix.width;
}

// A space speaks up only when something in it needs you.
export function glyph(status) {
  return status === "blocked" || status === "done" ? "●" : "·";
}

export function tone(t, status) {
  return t[status] ?? t.unknown;
}

export default class Spaces extends View {
  init(_props, cx) {
    this.git = {}; // where() -> { name, branch, ahead, behind, repo, linked }, null: not a repo
    this.checked = {}; // where() -> when it was last looked at
    this.unsure = new Set(); // where()s git couldn't answer for (a machine away)
    this.pending = new Set(); // where()s to look at next
    this.busy = {}; // pane -> an agent working or a program in front of its shell
    this.ready = {}; // machine -> its layout was readable at the last look
    this.at = {}; // space -> its where() at the last look
    this.watching = new Map(); // local repos' pending folder watches
    this.selections = {};
    this.widths = new Map(); // space -> measured text widths and available width
    // Spaces made while this runs wait (at most a moment) for their git, so a
    // worktree appears under its repo instead of jumping there.
    this.shown = new Set(spaces().map((s) => s.id));
    this.born = {};
    this.pressed = null;
    this.over = null;
    this.scroll = ScrollHandle.new(); // the list's position: the active space is brought into view through it
    this.activeAt = -1; // the active space's place among the list's children (headers and rows), -1 when not drawn
    this.machines = [];
    try {
      this.reconnecting = JSON.parse(localStorage.getItem("machines.reconnecting") ?? "{}");
      if (!this.reconnecting || typeof this.reconnecting !== "object" || Array.isArray(this.reconnecting)) this.reconnecting = {};
      for (const state of Object.values(this.reconnecting)) state.busy = false;
    } catch { this.reconnecting = {}; }
    try { this.folded = new Set(JSON.parse(localStorage.getItem("machines.folded") ?? "[]")); } catch { this.folded = new Set(); }
    if (!checking() && !Array.isArray(shared("spaces.machines.folded"))) {
      setShared("spaces.machines.folded", [...this.folded]);
    }
    this.cx = cx;
    this.railHoverTimer = null;
    this.floatCloseTimer = null;
    this.scrollSaveTimer = null;
    this.scrollRestoreTimer = null;
    this.floatEverHovered = false;
    this.floatOutside = false;
    this.lastFloatSpacesHeight = null;
    this.pendingScrollRestore = null;
    this.scrollRestoreTriggered = false;
    this.lastAppliedScrollAt = 0;
    if (checking()) return;
    if (!props()?.part && !props()?.floating) {
      if (shared("sidebar.float.id") !== null) setShared("sidebar.float.id", null);
      if (shared("sidebar.float.parts") !== null) setShared("sidebar.float.parts", null);
      setShared("sidebar.scroll.spaces", null);
    } else if (!props()?.part && props()?.floating) {
      const saved = shared("sidebar.scroll.spaces");
      if (saved && typeof saved === "object" && Number.isFinite(saved.y) && saved.y > 0 && Number.isFinite(saved.viewport) && saved.viewport > 0) {
        this.pendingScrollRestore = { y: saved.y, viewport: saved.viewport, direction: "down" };
      }
    }
    this.refreshMachines(cx);
    cx.timer.every(15000, cx => this.refreshMachines(cx));
    this.refreshSelections(cx);
    cx.timer.every(500, cx => this.refreshSelections(cx));
    // Refresh only when the refs could have changed (see `due`).
    cx.timer.every(250, (cx) => this.checkNew(cx));
  }

  refreshSelections(cx) {
    if (this.readingSelections || !spaces().some(s => s.tabs?.some(tab => tab.active && tab.panes > 1))) return;
    this.readingSelections = true;
    cx.spawn(async (cx) => {
      try {
        const text = await readTextFile(`${appHome()}/view.json`);
        if (text === this.selectionText) return;
        this.selections = text ? JSON.parse(text)?.tabs ?? {} : {};
        this.selectionText = text;
        cx.notify();
      } catch {
        // A missing/unreadable snapshot is not a reason to choose another pane.
        if (this.selectionText != null) {
          this.selections = {};
          this.selectionText = null;
          cx.notify();
        }
      } finally {
        this.readingSelections = false;
      }
    });
  }

  checkNew(cx) {
    const now = Date.now();
    const sp = spaces();
    for (const s of sp) if (!this.shown.has(s.id)) this.born[s.id] ??= now;
    const due = this.due(now, sp, panes());
    if (due.size) this.refreshGit(due, cx);
    if (sp.some((s) => !this.shown.has(s.id)) || this.orderingDue(now)) cx.notify();
  }

  // Places whose git could have changed: new ones (a new space, a cd), where a
  // command or an agent's turn just ended (a checkout, a commit, edits), those on
  // a machine that is back, and repos in view whose fallback is due.
  foldedMachines() {
    const saved = shared("spaces.machines.folded");
    if (Array.isArray(saved)) return new Set(saved);
    return new Set(this.folded);
  }

  setFoldedMachines(next) {
    this.folded = new Set(next);
    const list = [...this.folded];
    localStorage.setItem("machines.folded", JSON.stringify(list));
    setShared("spaces.machines.folded", list);
  }

  due(now, sp, ps) {
    // Moved there: what it knew of that place may be old.
    const at = {};
    for (const s of sp) at[s.id] = where(s, ps);
    const keys = new Set(Object.values(at).filter((k) => JSON.parse(k)[1]));
    for (const k of Object.keys(this.git)) if (!keys.has(k)) {
      delete this.git[k];
      delete this.checked[k];
      this.unsure.delete(k);
    }
    const repos = new Set(Object.values(this.git).filter(Boolean).map((g) => g.repo));
    for (const [repo, pending] of this.watching) if (!repos.has(JSON.stringify([null, repo]))) {
      this.watching.delete(repo);
      pending.cancel();
    }
    const due = new Set([...keys].filter((k) => !(k in this.git)));
    for (const [id, k] of Object.entries(at)) if (this.at[id] && this.at[id] !== k && keys.has(k)) due.add(k);
    this.at = at;
    const spaceOf = {};
    for (const s of sp) for (const t of s.tabs ?? []) spaceOf[t.id] = s;
    const busy = {};
    for (const p of ps) {
      if (!p.terminal || !spaceOf[p.tab]) continue;
      busy[p.pane] = p.status === "working" || !(p.program?.shell || p.program?.agent);
      if (this.busy[p.pane] && !busy[p.pane]) {
        for (const k of this.sameRepo(at[spaceOf[p.tab].id], keys)) due.add(k);
      }
    }
    this.busy = busy;
    for (const m of machines()) {
      const ready = m.layout === "ready";
      if (ready && this.ready[m.name] === false) for (const k of keys) if (JSON.parse(k)[0] === m.name) due.add(k);
      this.ready[m.name] = ready;
    }
    if (window().active) {
      const folded = this.foldedMachines();
      for (const k of keys) {
        const asks = this.git[k] || this.unsure.has(k);
        if (asks && !folded.has(JSON.parse(k)[0]) && now - (this.checked[k] ?? 0) > FALLBACK) due.add(k);
      }
    }
    return due;
  }

  // `key` and the other places in its repo (a commit there moves their ahead/behind).
  sameRepo(key, keys) {
    const repo = this.git[key]?.repo;
    return [key, ...(repo ? [...keys].filter((k) => this.git[k]?.repo === repo) : [])];
  }

  refreshMachines(cx) {
    cx.spawn(async cx => {
      try { const r = await hc(["machine", "ls", "--json"]); if (r.code === 0) this.machines = (JSON.parse(r.stdout).machines ?? []).filter((m) => !m.temporary); } catch {}
      cx.notify();
    });
  }

  rebuilt(machine) {
    return machine?.state === "unreachable" && /^a different core answers there \("[^"]+"\)$/.test(machine.why ?? "");
  }

  reconnect(machine, cx) {
    const name = machine.name;
    if (this.reconnecting[name]?.busy) return;
    this.reconnecting[name] ??= { machine, removed: false };
    const state = this.reconnecting[name];
    state.busy = true;
    state.error = null;
    localStorage.setItem("machines.reconnecting", JSON.stringify(this.reconnecting));
    cx.notify();
    cx.spawn(async cx => {
      try {
        const ask = async args => {
          const r = await hc([...args, "--json"]);
          if (r.code !== 0) {
            let error;
            try { error = JSON.parse(r.stdout || r.stderr).error?.message; } catch {}
            throw new Error(error || r.stderr || r.stdout || "Couldn't connect.");
          }
        };
        if (!state.removed) {
          await ask(["machine", "rm", name]);
          state.removed = true;
          localStorage.setItem("machines.reconnecting", JSON.stringify(this.reconnecting));
        }
        const args = ["machine", "add"];
        if (machine.via) args.push("--via", machine.target);
        else args.push(machine.target);
        args.push("--name", name);
        if (machine.session) args.push("--session", machine.session);
        if (machine.temporary) args.push("--temp");
        await ask(args);
        const next = this.foldedMachines();
        next.delete(name);
        this.setFoldedMachines(next);
        delete this.reconnecting[name];
      } catch (e) {
        state.error = String(e.message ?? e);
        state.busy = false;
      }
      localStorage.setItem("machines.reconnecting", JSON.stringify(this.reconnecting));
      this.refreshMachines(cx);
      cx.notify();
    });
  }

  // One look at a time, each place once however often it was asked for meanwhile.
  refreshGit(keys, cx) {
    for (const k of keys) this.pending.add(k);
    if (this.refreshing) return;
    this.refreshing = true;
    cx.spawn(async (cx) => {
      while (this.pending.size) {
        const keys = [...this.pending];
        this.pending.clear();
        let next = 0;
        await Promise.all(Array.from({ length: Math.min(AT_ONCE, keys.length) }, async () => {
          while (next < keys.length) await this.check(keys[next++], cx);
        }));
      }
      this.refreshing = false;
      cx.notify();
    });
  }

  // One place's git: branch, ahead/behind, its repo.
  async check(key, cx) {
    const [on, cwd] = JSON.parse(key);
    this.checked[key] = Date.now();
    this.unsure.delete(key);
    try {
      // Ref-only reads avoid scanning the worktree or waking its index watch.
      // Two reads: a folder name may itself contain a newline.
      const [r, common] = await both(
        exec("git", ["rev-parse", "--path-format=absolute", "--show-toplevel"], { cwd, on }),
        exec("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], { cwd, on }),
      );
      if (r.code !== 0 || common.code !== 0) {
        // Only git's own "no" is remembered as no repo; anything else is asked again.
        if (/not a git repository/i.test(r.code !== 0 ? r.stderr : common.stderr)) {
          this.git[key] = null;
        } else {
          this.unsure.add(key);
          this.git[key] ??= null;
        }
        return;
      }
      // The repo's own .git folder names it; a worktree's top differs from it.
      const top = r.stdout.replace(/\n$/, ""), repo = common.stdout.replace(/\n$/, "");
      const [branch, counts] = await both(
        exec("git", ["symbolic-ref", "-q", "HEAD"], { cwd, on }),
        exec("git", ["rev-list", "--left-right", "--count", "HEAD...@{upstream}"], { cwd, on }),
      );
      const name = repoName(repo);
      const [ahead, behind] = counts.code === 0 ? counts.stdout.trim().split(/\s+/).map(Number) : [0, 0];
      const info = { name, branch: branch.code === 0 ? branch.stdout.trim().replace(/^refs\/heads\//, "") : "(detached)", ahead, behind, repo: JSON.stringify([on, repo]), linked: repo !== `${top}/.git` };
      this.git[key] = info;
      if (!on) this.watch(repo, cx);
    } catch {
      // Couldn't ask (the machine is away): keep what it showed, look again later.
      this.git[key] ??= null;
      this.unsure.add(key);
    }
  }

  watch(repo, cx) {
    if (this.watching.has(repo)) return;
    const pending = watchFolder(repo);
    this.watching.set(repo, pending);
    cx.spawn(async (cx) => {
      let current = pending;
      try {
        for (;;) {
          await current;
          if (this.watching.get(repo) !== current) return;
          const mine = JSON.stringify([null, repo]);
          const keys = Object.keys(this.git).filter((k) => this.git[k]?.repo === mine);
          if (!keys.length) break;
          this.refreshGit(keys, cx);
          current = watchFolder(repo);
          this.watching.set(repo, current);
        }
      } catch {}
      if (this.watching.get(repo) === current) this.watching.delete(repo);
    });
  }

  menu(w) {
    // A popup is as tall as its items; height is only the most.
    openOverlay({ mod: "menu", kind: "popup", width: 200, height: 260, props: { tab: "space", target: { id: w.id } } });
  }

  orderingDue(now) {
    return this.ordering && now - this.ordering.at >= 1000
      && this.ordering.machines.every(name => machines().some(m => m.name === name && m.layout === "ready"));
  }

  // Spaces in order, each worktree space moved under its main checkout's.
  ordered() {
    const sp = spaces(), ps = panes();
    const ready = (w) => {
      if (where(w, ps) in this.git) return true;
      this.born[w.id] ??= Date.now();
      return Date.now() - this.born[w.id] > 1500;
    };
    for (const w of sp) if (!this.shown.has(w.id) && ready(w)) this.shown.add(w.id);
    const panesByTab = new Map();
    for (const p of ps) {
      if (!panesByTab.has(p.tab)) panesByTab.set(p.tab, []);
      panesByTab.get(p.tab).push(p);
    }
    const foregrounds = new Map(terminals().map(k => [k.address, k.foreground?.name]));
    const list = sp.map((w, i) => ({
      w, i, g: this.git[where(w, ps)] ?? null,
      program: selectedProgram(w, panesByTab, this.selections, foregrounds),
    }));
    const mains = new Set(list.filter((r) => r.g && !r.g.linked).map((r) => r.g.repo));
    const nested = (r) => r.g?.linked && mains.has(r.g.repo);
    const out = [];
    const placed = new Set(); // repos whose worktrees are listed (under the first of its spaces)
    for (const r of list) {
      if (nested(r)) continue;
      out.push({ ...r, tree: null });
      if (!r.g || r.g.linked || placed.has(r.g.repo)) continue;
      placed.add(r.g.repo);
      const kids = list.filter((k) => nested(k) && k.g.repo === r.g.repo);
      for (const [n, k] of kids.entries()) out.push({ ...k, tree: n === kids.length - 1 ? "└─" : "├─" });
    }
    // Simulate the batch so later indexes include earlier moves. An attempted
    // write can lose a sync conflict: allow the echo to settle before retrying.
    const order = sp.map(w => w.id);
    const target = out.map(r => r.w.id);
    const key = JSON.stringify([order, target, machines()]);
    if (order.every((id, i) => id === target[i])) {
      this.ordering = null;
    } else if (this.ordering?.key !== key || this.orderingDue(Date.now())) {
      const moved = new Set();
      this.ordering = { key, at: Date.now(), machines: [] };
      for (let i = 0; i < out.length; i++) {
        const from = order.indexOf(out[i].w.id);
        if (from === i) continue;
        run("space.move", { id: out[i].w.id, index: i + 1 });
        moved.add(out[i].w.machine ?? null);
        order.splice(i, 0, order.splice(from, 1)[0]);
      }
      this.ordering.machines = [...moved];
    }
    return out.filter(r => this.shown.has(r.w.id));
  }

  // The rows, under a header per machine once one isn't this computer.
  grouped(t, collapsed) {
    const rows = this.ordered();
    const draw = (r) => (collapsed ? this.compact(r, t) : this.row(r, t));
    // Where the active space's row lands among the children this returns: the list scrolls by its direct
    // children, and machine headers, login notes and loading rows count too.
    this.activeAt = -1;
    let before = 0;
    const remote = [...new Set([...rows.map(r => r.w.machine).filter(Boolean), ...this.machines.map(m => m.name), ...Object.keys(this.reconnecting)])].sort();
    const loading = m => {
      const layout = machines().find(k => k.name === m)?.layout;
      return layout === "loading" || (!layout && this.machines.some(k => k.name === m && k.state === "connected"))
        || spaces().some(s => (s.machine ?? null) === m && !this.shown.has(s.id));
    };
    const loadingRow = m => h_flex().id(`machine-loading-${m ?? "local"}`).h(28).flex_none().px(collapsed ? 0 : 8).items_center().when(collapsed, el => el.justify_center()).text_size(12).text_color(t.dim).child(collapsed ? "…" : "Loading…");
    if (!remote.length) {
      if (loading(null) && !rows.length) return [loadingRow(null)];
      this.activeAt = rows.findIndex(r => r.w.active);
      return rows.map(draw);
    }
    const machineNames = [null, ...remote];
    return machineNames.flatMap((m) => {
      const mine = rows.filter((r) => (r.w.machine ?? null) === m);
      const repair = this.reconnecting[m];
      const machine = this.machines.find(k => k.name === m) ?? repair?.machine;
      const connected = !m || machine?.state === "connected";
      const rebuilt = this.rebuilt(machine) || !!repair;
      const login = machine?.state === "needs_login" ? `hc machine login ${m}` : null;
      const folded = this.foldedMachines().has(m);
      const icon = svg(`mods/workspace-chrome/${m ? "server" : "monitor"}.svg`).size(13).flex_none();
      const badge = div().absolute().right(-3).bottom(-2).size(6).rounded(3).border_1().border_color(t.chrome).bg(connected ? t.ansi2 : t.dim);
      const machineStatus = connected ? "connected" : (machine?.state ?? "asleep").replace(/_/g, " ");
      let tooltip = m ? `${m} · ${machineStatus}` : "This computer";
      if (login) tooltip = `${m} needs a login: run ${login}. Click for Copy.`;
      const head = h_flex().id(`machine-${m ?? "local"}`).h(26).flex_none().px(collapsed ? 0 : 8).gap(7).items_center().text_size(11).text_color(t.dim)
        .when(!collapsed, el => el.rounded(7))
        .when(collapsed, el => el.w_full().justify_center().tooltip(tooltip))
        .cursor_pointer().hover(s => s.bg(t.hover))
        .on_click((_e, cx) => {
          if (collapsed && login) { run("app.settings", { section: "machines" }); return; }
          const next = this.foldedMachines();
          if (next.has(m)) next.delete(m);
          else next.add(m);
          this.setFoldedMachines(next);
          cx.notify();
        })
        .when(machine?.keeps_running_after_logout === false, el => el.child(div().id(`machine-logout-${m}`)
          .flex_none().text_color(t.blocked).tooltip("Agents stop when you disconnect. Click for the fix.")
          .on_click((_e, cx) => { cx.stop_propagation(); openOverlay({ mod: "machine-add", kind: "dialog", width: 560 }); }).child("⚠")))
        .when(!collapsed, el => el.child(icon))
        .when(collapsed, el => el.child(div().relative().flex_none().child(icon).when(Boolean(m), el => el.child(badge))))
        .when(!collapsed, el => el.child(div().flex_1().truncate().child(m ?? "This computer"))
          .when(!connected && !rebuilt && !login, el => el.child(div().flex_none().child((machine?.state ?? "asleep").replace(/_/g, " "))))
          .when(rebuilt, el => el.child(h_flex().flex_none().gap(3).items_center()
            .child(div().max_w(140).truncate().child(repair?.error || "rebuilt ·"))
            .child(div().id(`machine-connect-${m}`).text_color(repair?.error ? t.blocked : t.muted)
              .hover(s => s.text_color(t.foreground))
              .tooltip(repair?.error || "This machine was rebuilt or replaced. Click to connect to the new one.")
              .on_click((_e, cx) => { cx.stop_propagation(); this.reconnect(machine, cx); })
              .child(repair?.busy ? "Connecting…" : "Connect"))))
          .when(connected, el => el.child(div().id(`machine-add-${m ?? "local"}`).flex_none().px(4).rounded(4).hover(s => s.bg(t.hover).text_color(t.foreground))
            .on_click((_e, cx) => { cx.stop_propagation(); run("space.new", { machine: m ?? "" }); }).child("+")))
          .child(div().size(6).rounded(3).flex_none().bg(connected ? t.ansi2 : t.dim))
          .child(svg(`mods/workspace-chrome/chevron-${folded ? "right" : "down"}.svg`).size(11).flex_none()));
      const empty = h_flex().id(`machine-new-${m ?? "local"}`).h(28).flex_none().px(collapsed ? 0 : 8).gap(7).items_center()
        .text_size(12).text_color(t.dim).hover(s => s.bg(t.hover).text_color(t.foreground))
        .on_click(() => run("space.new", { machine: m ?? "" }))
        .when(collapsed, el => el.w(RAIL_CELL).justify_center().tooltip(`New space on ${m ?? "this computer"}`)
          .child(h_flex().size(18).rounded(5).border_1().border_color(t.dim).items_center().justify_center()
            .child(svg("mods/workspace-chrome/plus.svg").size(10))))
        .when(!collapsed, el => el.rounded(7).child(svg("mods/workspace-chrome/plus.svg").size(12)).child("New space there"));
      const floating = Boolean(props()?.floating);
      if (!collapsed && !floating && rebuilt) { before += 1; return [head]; }
      const cell = collapsed ? railCell : (el) => el;
      const guidance = !collapsed && !floating && login ? [v_flex().px(8).pb(6).gap(3).flex_none()
        .child(div().text_size(11).text_color(t.blocked).child("needs a login: run"))
        .child(h_flex().gap(5).items_center()
          .child(div().flex_1().min_w(0).truncate().tooltip(login).text_size(11).text_color(t.muted).child(login))
          .child(div().id(`machine-login-copy-${m}`).flex_none().px(5).py(2).rounded(4)
            .text_size(11).text_color(t.foreground).bg(t.raised).cursor_pointer().hover(s => s.bg(t.hover))
            .on_click((_e, cx) => { cx.stop_propagation(); cx.write_to_clipboard(login); this.copiedLogin = login; cx.notify(); })
            .child(this.copiedLogin === login ? "Copied" : "Copy")))] : [];
      const items = [head, ...guidance];
      if (!folded) {
        if (mine.length) items.push(...mine.map(draw));
        else items.push(loading(m) ? loadingRow(m) : cell(empty));
      }
      const first = folded ? -1 : mine.findIndex(r => r.w.active);
      if (first >= 0) this.activeAt = before + 1 + guidance.length + first;
      before += items.length;
      return items;
    });
  }

  labels(w, branch, t, on) {
    if (!this.widths.has(w.id)) this.widths.set(w.id, {});
    const widths = this.widths.get(w.id);
    const visible = showBranch(widths, w.name, branch);
    const measure = (key, text, label, size) => div().id(`${w.id}-${key}-${text}`)
      .flex_none().whitespace_nowrap().text_size(size).child(label)
      .on_size_change(({ width }, cx) => {
        if (widths[key]?.text === text && widths[key].width === width) return;
        widths[key] = { text, width };
        cx.notify();
      });
    return h_flex().id(`labels-${w.id}`).relative().flex_1().min_w(0).gap(visible ? BRANCH_GAP : 0).items_center().overflow_hidden()
      .on_size_change(({ width }, cx) => {
        if (widths.available === width) return;
        widths.available = width;
        cx.notify();
      })
      .when(Boolean(branch), el => el.child(
        // An absolutely positioned zero-width flex box lets its unshrinkable
        // children report natural text widths without affecting visible layout.
        h_flex().absolute().left(0).top(0).w(0).h(0).overflow_hidden().invisible()
          .child(measure("name", w.name, w.name, 13))
          .child(measure("branch", branch, branch, 11.5))
          .child(measure("suffix", branch, branchSuffix(branch), 11.5)),
      ))
      .child(div().min_w(0).text_color(on ? t.foreground : t.muted).child(w.name)
        .when(visible, el => el.flex_none().whitespace_nowrap())
        .when(!visible, el => el.flex_initial().truncate()))
      .when(visible, el => el.child(div().flex_auto().min_w(0).overflow_hidden().whitespace_nowrap()
        .text_right().text_ellipsis_start().text_size(11.5).text_color(t.dim).child(branch)));
  }

  row({ w, i, g, tree, program }, t) {
    const on = w.active;
    const fromIndex = this.pressed === null ? -1 : spaces().findIndex(s => s.id === this.pressed);
    return v_flex()
      .relative()
      .id(`space-${w.id}`)
      .w_full()
      .px(8)
      .h(rowHeight({ tree }))
      .flex_none()
      .justify_center()
      .rounded(7)
      .when(on, (el) => el.bg(t.selected))
      .when(!on, (el) => el.hover((s) => s.bg(t.hover)))
      .when(this.pressed === w.id && this.over !== w.id, (el) => el.opacity(0.5))
      .when(this.pressed !== null && this.over === w.id && this.pressed !== w.id, (el) => el.child(
        div().absolute().left(0).right(0).h(2).bg(t.accent)
          .when(fromIndex < i, line => line.bottom(0))
          .when(fromIndex > i, line => line.top(0)),
      ))
      .on_mouse_down("left", () => {
        this.pressed = w.id;
        this.over = w.id;
      })
      .on_mouse_move((_e, cx) => {
        const source = spaces().find(s => s.id === this.pressed);
        const over = source && (source.machine ?? null) === (w.machine ?? null) ? w.id : null;
        if (this.pressed !== null && this.over !== over) {
          this.over = over;
          cx.notify();
        }
      })
      .on_mouse_up("left", (_e, cx) => {
        const from = this.pressed;
        const over = this.over;
        this.pressed = null;
        this.over = null;
        if (from !== null && over === w.id && from !== w.id) {
          const index = spaces().findIndex(s => s.id === w.id);
          if (index !== -1) run("space.move", { id: from, index: index + 1 });
        } else if (from === w.id) run("space.select", { id: w.id });
        cx.notify();
      })
      .on_mouse_down("right", () => this.menu(w))
      .child(
        h_flex()
          .gap(9)
          .items_center()
          .when(Boolean(tree), el => el.pl(22))
          .child(h_flex().w(tree ? PROGRAM_ICON_SIZE : 18).flex_none().items_center().justify_center()
            .when(Boolean(program), el => el.child(programIcon(program, t)))
            .when(!program && Boolean(tree), el => el.child(svg("mods/workspace-chrome/branch.svg").size(13).text_color(t.dim)))
            .when(!program && !tree, el => el.child(div().text_size(10.5).font_bold().text_color(on ? t.foreground : t.muted).child(spaceAvatar(w.name)))))
          .child(this.labels(w, g ? g.branch ?? "detached" : "", t, on))
          .when(g?.ahead > 0 || g?.behind > 0, el => el.child(h_flex().flex_none().gap(5).text_size(11.5)
            .when(g?.ahead > 0, el => el.child(div().text_color(t.ansi2).child(`↑${g.ahead}`)))
            .when(g?.behind > 0, el => el.child(div().text_color(t.ansi1).child(`↓${g.behind}`))))),
      );
  }

  compact({ w, i, g, tree, program }, t) {
    const number = String(i + 1);
    const branch = g ? g.branch ?? "detached" : "";
    const tracking = [g?.ahead > 0 ? `↑${g.ahead}` : "", g?.behind > 0 ? `↓${g.behind}` : ""].filter(Boolean).join(" ");
    const tooltip = [w.name, [branch, tracking].filter(Boolean).join(" "), w.status].filter(Boolean).join(" · ");
    return v_flex()
      .id(`space-${w.id}`)
      .w_full()
      .h(rowHeight({ tree }))
      .flex_none()
      .justify_center()
      .items_center()
      .tooltip(tooltip)
      .when(w.active, (el) => el.bg(t.selected))
      .when(!w.active, (el) => el.hover((s) => s.bg(t.hover)))
      .on_click(() => run("space.select", { id: w.id }))
      .child(h_flex().w(36).h(14).flex_none().gap(8).items_center()
        .child(div().w(14).flex_none().truncate().text_right().text_size(Math.min(10, 22 / number.length)).text_color(w.active ? t.foreground : t.muted).child(number))
        .child(programIcon(program, t, 14)));
  }

  // The shipped sheet-side buttons: a rounded backdrop, or a full-width one on the rail.
  button(t, id, glyph, label, action, rail = false) {
    return h_flex().id(id).flex_none().items_center().justify_center()
      .when(rail, el => el.w_full().h(26))
      .when(!rail, el => el.size(26).rounded(7))
      .text_color(t.dim).hover(s => s.bg(t.hover).text_color(t.foreground)).cursor_pointer().tooltip(label)
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation()).on_click(action).child(icon(glyph, 15));
  }

  search(t, mac, width) {
    const hint = formatShortcut(keys().find(k => k.section === "global" && k.action === "app.palette")?.keys, mac);
    return h_flex().id("sidebar-search").h(28).flex_1().min_w(0).items_center().px(9).gap(8).rounded(7)
      .bg(t.hover).text_color(t.dim).hover(s => s.bg(t.selected).text_color(t.foreground)).cursor_pointer()
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation()).on_click(() => run("app.palette"))
      .child(image("frame/welcome/herdr.png").size(16).rounded(4).flex_none())
      .child(div().flex_1().min_w(0).truncate().text_size(12.5).child("Search or run"))
      .when(Boolean(hint) && width >= 210, el => el.child(div().flex_none().text_size(11).child(hint)));
  }

  close() {
    if (props()?.floating && !props()?.part && !this.pendingScrollRestore) {
      this.saveScroll("float");
    }
    if (this.railHoverTimer) {
      this.railHoverTimer.cancel();
      this.railHoverTimer = null;
    }
    if (this.scrollSaveTimer) {
      this.scrollSaveTimer.cancel();
      this.scrollSaveTimer = null;
    }
    if (this.scrollRestoreTimer) {
      this.scrollRestoreTimer.cancel();
      this.scrollRestoreTimer = null;
    }
    this.cancelFloatClose();
    if (props()?.floating && !props()?.part && shared("sidebar.float.id") === props()?.overlay) {
      setShared("sidebar.float.id", null);
      setShared("sidebar.float.parts", null);
    }
  }

  saveScroll(source) {
    if (props()?.part || !this.scroll) return;
    const y = this.scroll.offset()?.y ?? 0;
    const viewport = this.scroll.viewport_size()?.height ?? 0;
    const prev = shared("sidebar.scroll.spaces");
    if (prev && typeof prev === "object" && prev.source === source && Math.abs((prev.y ?? 0) - y) < 0.5 && Math.abs((prev.viewport ?? 0) - viewport) < 0.5) return;
    setShared("sidebar.scroll.spaces", { y, viewport, source, at: Date.now() });
  }

  scheduleSaveScroll(cx, source) {
    if (this.scrollSaveTimer) this.scrollSaveTimer.cancel();
    this.scrollSaveTimer = cx.timer.after(50, () => {
      this.scrollSaveTimer = null;
      this.saveScroll(source);
    });
  }

  onRailHover(hovered, cx) {
    if (this.railHoverTimer) {
      this.railHoverTimer.cancel();
      this.railHoverTimer = null;
    }
    if (!hovered || !narrow() || find(layout(), "sidebar")?.hidden) return;
    if (shared("sidebar.float.id")) return;
    if (Date.now() < (Number(shared("sidebar.float.cooldownUntil")) || 0)) return;
    this.railHoverTimer = cx.timer.after(FLOAT_OPEN_DELAY_MS, () => {
      this.railHoverTimer = null;
      this.saveScroll("rail");
      openFloatingSidebar();
    });
  }

  cancelFloatClose() {
    if (this.floatCloseTimer) {
      this.floatCloseTimer.cancel();
      this.floatCloseTimer = null;
    }
  }

  scheduleFloatClose(cx, delay = FLOAT_CLOSE_DELAY_MS) {
    if (this.floatCloseTimer || this.pressed !== null) return;
    this.floatCloseTimer = cx.timer.after(delay, () => {
      this.floatCloseTimer = null;
      if (this.pressed !== null) return;
      const parts = shared("sidebar.float.parts");
      const anyPart = parts && typeof parts === "object" && Object.values(parts).some(Boolean);
      if (!this.floatOutside && anyPart) return;
      closeFloatingSidebar(props()?.overlay);
    });
  }

  syncFloatingDivider(height) {
    if (!props()?.floating || props()?.part || checking()) return;
    if (!Number.isFinite(height) || height <= 0) return;
    if (this.lastFloatSpacesHeight === null) {
      this.lastFloatSpacesHeight = height;
      return;
    }
    if (Math.abs(height - this.lastFloatSpacesHeight) < 0.5) return;
    this.lastFloatSpacesHeight = height;
    const zoom = Number(settings().zoom) || 1;
    const total = globalThis.window.viewport_size().height / zoom - 46 - 32 - 1;
    if (!Number.isFinite(total) || total <= 180) return;
    const root = layout();
    const wSpaces = find(root, "spaces")?.size?.weight;
    const wAgents = find(root, "agents")?.size?.weight;
    const sum = (Number.isFinite(wSpaces) && Number.isFinite(wAgents) && wSpaces + wAgents > 0)
      ? wSpaces + wAgents
      : 2;
    const clamped = Math.max(90, Math.min(total - 90, height));
    const nextSpaces = (clamped / total) * sum;
    const nextAgents = sum - nextSpaces;
    if (Number.isFinite(wSpaces) && Math.abs(nextSpaces - wSpaces) < 0.002) return;
    run("layout.resize", { id: "spaces", weight: nextSpaces });
    run("layout.resize", { id: "agents", weight: nextAgents });
  }

  // The sidebar's top row, under the window buttons: no brand, only the fold button
  // (and the search field where the window buttons leave room for it).
  top(t, collapsed, floating) {
    const w = window(), mac = w?.platform === "macos";
    const hasLights = mac && !w?.fullscreen;
    const toggleLabel = collapsed || floating ? "Expand sidebar" : "Fold sidebar";
    const toggle = this.button(t, "sidebar-toggle", "sidebar", toggleLabel, toggleSidebar, collapsed);
    if (collapsed) {
      // On the macOS rail the traffic lights fill the row; the agents list's » unfolds it.
      const rail = h_flex().size_full().bg(t.chrome).justify_center();
      if (hasLights && w?.titlebar === "none") return rail;
      return rail.pt(8).items_start().on_hover((hovered, cx) => this.onRailHover(hovered, cx)).child(toggle);
    }
    // pt(11): the same top row as the shipped layout's sidebar.
    const row = hasLights
      ? h_flex().size_full().bg(t.chrome).pt(11).pr(8).items_center().justify_end().child(toggle)
      : h_flex().size_full().bg(t.chrome).pt(11).pl(10).pr(8).gap(3).items_center()
        .child(this.search(t, mac, floating ? expandedWidth() : sidebarWidth())).child(toggle);
    if (!floating) return row;
    return row
      .border_r(1).border_color(t.border)
      .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
      .on_hover((hovered) => setFloatPartHover("top", hovered));
  }

  render() {
    const t = theme();
    const floating = Boolean(props()?.floating);
    const width = floating ? expandedWidth() : sidebarWidth();
    const collapsed = !floating && width < 160;
    if (props()?.part === "top") return this.top(t, collapsed, floating);
    if (floating && !checking()) {
      const s = find(layout(), "sidebar");
      if (!s || s.hidden || !narrow()) {
        this.cancelFloatClose();
        this.cx.timer.after(0, () => closeFloatingSidebar(props()?.overlay));
      } else {
        const parts = shared("sidebar.float.parts");
        const anyPart = parts && typeof parts === "object" && Object.values(parts).some(Boolean);
        if (anyPart) {
          this.floatEverHovered = true;
          this.floatOutside = false;
          this.cancelFloatClose();
        } else if (this.floatEverHovered) {
          this.scheduleFloatClose(this.cx);
        }
      }
    }
    const w = window(), mac = w?.platform === "macos";
    const searchRow = mac && !collapsed && !floating && !w?.fullscreen;
    const sp = spaces();
    const ids = new Set(sp.map(p => p.id));
    for (const id of this.widths.keys()) if (!ids.has(id)) this.widths.delete(id);
    const list = this.grouped(t, collapsed);
    if (collapsed && !checking()) {
      const saved = shared("sidebar.scroll.spaces");
      if (saved && typeof saved === "object" && saved.source === "float" && saved.at && saved.at !== this.lastAppliedScrollAt && Number.isFinite(saved.y)) {
        this.lastAppliedScrollAt = saved.at;
        const currentY = this.scroll.offset()?.y ?? 0;
        if (Math.abs(saved.y - currentY) >= 1) {
          const vp = this.scroll.viewport_size()?.height || saved.viewport || 0;
          if (this.scrollRestoreTimer) {
            this.scrollRestoreTimer.cancel();
            this.scrollRestoreTimer = null;
          }
          this.pendingScrollRestore = { y: saved.y, viewport: vp, direction: saved.y > currentY ? "down" : "up" };
          this.scrollRestoreTriggered = false;
        }
      }
    }
    // Bring the active space into view when it, or its place in the list, changes; a row already in view stays put.
    const active = sp.find(p => p.active)?.id;
    if (this.pendingScrollRestore) {
      this.revealed = active;
      this.revealedAt = this.activeAt;
    } else if (active !== this.revealed || this.activeAt !== this.revealedAt) {
      this.revealed = active;
      this.revealedAt = this.activeAt;
      if (this.activeAt >= 0) this.scroll.scroll_to_item(this.activeAt);
    }
    let children = list;
    if ((floating || collapsed) && this.pendingScrollRestore && list.length > 0 && !checking()) {
      const { y, viewport, direction } = this.pendingScrollRestore;
      const vp = this.scroll.viewport_size()?.height || viewport;
      const anchorTop = direction === "down" ? Math.max(0, y + vp - 1) : Math.max(0, y);
      children = [...list, div().id("spaces-scroll-restore-anchor").absolute().top(anchorTop).h(1).w(0)];
      if (!this.scrollRestoreTriggered) {
        this.scrollRestoreTriggered = true;
        this.scroll.scroll_to_item(list.length);
        const count = list.length;
        this.scrollRestoreTimer = this.cx.timer.after(40, (cx) => {
          this.scrollRestoreTimer = null;
          const actualY = this.scroll.offset()?.y ?? 0;
          if (Math.abs(actualY - y) > 18) {
            const curVp = this.scroll.viewport_size()?.height || vp;
            const fallbackIdx = direction === "down"
              ? Math.min(count - 1, Math.max(0, Math.round((y + curVp) / 30) - 1))
              : Math.min(count - 1, Math.max(0, Math.round(y / 30)));
            this.scroll.scroll_to_item(fallbackIdx);
          }
          this.pendingScrollRestore = null;
          cx.notify();
        });
      }
    }
    return v_flex().id(floating ? "floating-spaces-root" : "spaces-root").size_full().min_h(0).bg(t.chrome).text_size(13)
      .when(collapsed, el => el.on_hover((hovered, cx) => this.onRailHover(hovered, cx)))
      .when(floating, el => el
        .border_r(1).border_color(t.border)
        .on_size_change(({ height }) => this.syncFloatingDivider(height))
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_hover((hovered) => {
          setFloatPartHover("spaces", hovered);
          if (hovered) {
            this.floatEverHovered = true;
            this.floatOutside = false;
            this.cancelFloatClose();
          }
        })
        .on_window_mouse_move((event, cx) => {
          const right = event.bounds.x + event.bounds.width;
          const insideX = event.position.x >= 0 && event.position.x <= right;
          if (event.pressed_button === "left" || insideX) {
            this.floatOutside = false;
            this.cancelFloatClose();
          } else {
            this.floatOutside = true;
            this.scheduleFloatClose(cx);
          }
        }))
      .when(searchRow, el => el.child(h_flex().flex_none().px(8).child(this.search(t, mac, width))))
      .when(collapsed, el => el.child(h_flex().h(31).flex_none().items_center()
        .child(this.button(t, "space-new", "plus", "New space", () => run("space.new"), true))))
      .when(!collapsed, el => el.child(h_flex().h(30).mt(1).mx(8).px(8).flex_none().items_center().justify_between()
        .text_size(11.5).font_medium().text_color(t.dim).child("Spaces")
        .child(this.button(t, "space-new", "plus", "New space", () => run("space.new")))))
      .child(v_flex().id("space-list").relative().flex_1().min_h(0).when(!collapsed, el => el.px(8))
        .overflow_y_scrollbar().mode("hover").track_scroll(this.scroll)
        .when(collapsed, el => el.on_scroll_wheel((_e, cx) => this.scheduleSaveScroll(cx, "rail")))
        .when(floating, el => el.on_scroll_wheel((_e, cx) => this.scheduleSaveScroll(cx, "float")))
        // A block above (another mod's) growing, or the window resizing, shrinks this list and can push the active space out.
        .on_size_change((_size, cx) => { if (!floating && !this.pendingScrollRestore && this.activeAt >= 0) { this.scroll.scroll_to_item(this.activeAt); cx.notify(); } })
        .on_mouse_up("left", (_e, cx) => { this.pressed = null; cx.notify(); })
        .children(children));
  }
}
