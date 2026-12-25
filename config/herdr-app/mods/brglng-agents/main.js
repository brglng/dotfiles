// Adapted from Herdr App 0.1.18's shipped Agents mod (Apache-2.0).
// Agents in grouped or priority views; parents take their most urgent sub-agent's place.

import { View, div, image, svg } from "gpui-kit";
import { v_flex, h_flex, ScrollHandle } from "gpui-base";
import { agents, terminals, panes, focused, spaces, run, theme, shared, setShared, setAgentOrder, openOverlay, closeOverlay, props, window, layout, appHome, readTextFile, checking, updates } from "herdr";

function find(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = find(child, id);
    if (found) return found;
  }
  return null;
}

// The sidebar's rail goes by its width, not a flag: dragging its edge narrows it too.
const sidebar = () => find(layout(), "sidebar");
const sidebarWidth = () => sidebar()?.size?.px ?? Infinity;
const narrow = () => sidebarWidth() < 160;
const expandedWidth = () => {
  const saved = shared("sidebar.width");
  return Number.isFinite(saved) && saved >= 160 ? saved : 268;
};

const FLOAT_KEY = "brglng-sidebar-float";
const FLOAT_OPEN_DELAY_MS = 100;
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
  const s = sidebar();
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

// To the rail (on macOS wide enough for the traffic lights), or back to the width it had.
function toggleSidebar() {
  const width = find(layout(), "sidebar")?.size?.px;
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

// Drops what an agent puts before its title: a status glyph or spinner and the separator
// after it ("✦  Working", "⠋ - Thinking"), and Codex's blinking "[ ! ] " / "[ . ] " mark.
// Stops at an opening bracket or quote, so a title that starts with one ("[web] login") keeps it,
// and at an emoji ("🔴 login", "❤️ deploy"), except for known status marks.
const clean = (s) => (s ?? "").replace(/^(?:\[ [!.] \] |[✋⏳]\uFE0F?(?=\s)|(?!(?:\p{Emoji}\uFE0F|[#*]\u20E3))[^\p{L}\p{N}\p{Ps}\p{Pi}\p{Emoji_Presentation}])+/u, "").trim();

function leadPanes(all) {
  const leads = new Map();
  for (const p of all) {
    if (!p.terminal) continue;
    const current = leads.get(p.tab);
    // First agent, else first focused terminal, else first terminal in the tab.
    if (!current || (!current.program?.agent && (p.program?.agent || (!current.focused && p.focused)))) leads.set(p.tab, p);
  }
  return leads;
}

function title(tab, l) {
  const prog = l?.program?.name;
  const live = clean(l?.title);
  // clean() would strip a path's leading ~ or /: test the title with only its status glyph gone.
  const path = /^[~/]|^[A-Za-z]:\\/.test((l?.title ?? "").replace(/^[^\p{L}\p{N}~/]+/u, ""));
  const telling = live && live !== (l?.terminal ?? l?.address) && live !== prog && !path && !live.includes("@") && live.toLowerCase() !== l?.program?.key;
  return (tab.name === prog || !tab.named) && telling ? live : tab.name;
}
const RANK = { blocked: 4, done: 3, working: 2, idle: 1 };
// A sub-agent without a pane isn't in agents(): its raw word, error counting as
// blocked. It's never done: it reports to its parent, and the parent's done is the news.
// A kept sub-agent (one with a pane) is in agents() too: it keeps its own status, done included.
const kidStatus = (k, listed) => {
  if (listed.has(k.address)) return listed.get(k.address);
  const s = k.status;
  if (s === "error") return "blocked";
  return s === "done" ? "idle" : s;
};
const SORTS = [
  { id: "priority", label: "Priority", icon: "clock" },
  { id: "grouped", label: "Grouped by space", icon: "layers" },
];
const sortOf = () => SORTS.find((s) => s.id === shared("agents.sort")) ?? SORTS[0];
const SECTION = { 4: "Needs you", 3: "Done", 2: "Working", 1: "Idle" };
const SECTION_STATUS = { 4: "blocked", 3: "done", 2: "working" };

function duration(ms) {
  const m = Math.floor(ms / 60000);
  if (m < 1) return "<1m";
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  return h < 24 ? `${h}h` : `${Math.floor(h / 24)}d`;
}

// The agent's icon from the app's program table: a one-color glyph or a picture.
function icon(p, size, color) {
  if (!p?.icon) return null;
  return p.tint ? svg(p.icon).size(size).flex_none().text_color(color) : image(p.icon).w(size).h(size).flex_none();
}

export default class Agents extends View {
  init(_props, cx) {
    this.cx = cx;
    this.railHoverTimer = null;
    this.scrollSaveTimer = null;
    this.scrollRestoreTimer = null;
    this.pendingScrollRestore = null;
    this.scrollRestoreTriggered = false;
    this.lastAppliedScrollAt = 0;
    if (props()?.sortMenu) return;
    if (!props()?.footer) {
      this.scroll = ScrollHandle.new();
      if (!checking()) {
        if (!props()?.floating) {
          setShared("sidebar.scroll.agents", null);
        } else {
          const saved = shared("sidebar.scroll.agents");
          if (saved && typeof saved === "object" && Number.isFinite(saved.y) && saved.y > 0 && Number.isFinite(saved.viewport) && saved.viewport > 0) {
            this.pendingScrollRestore = { y: saved.y, viewport: saved.viewport, direction: "down" };
          }
        }
      }
    }
    this.folded = new Set();
    // Each agent's last state and when it changed (ms), kept across restarts.
    try { this.changed = JSON.parse(localStorage.getItem("changed") ?? "{}"); } catch { this.changed = {}; }
    if (!this.changed || typeof this.changed !== "object" || Array.isArray(this.changed)) this.changed = {};
    try { this.pendingPins = JSON.parse(localStorage.getItem("pins") ?? "[]"); } catch { this.pendingPins = []; }
    if (!Array.isArray(this.pendingPins)) this.pendingPins = [];
    if (!this.pendingPins.length) localStorage.removeItem("pins");
    this.migratingPins = new Set();
    cx.timer.every(30000, (cx) => cx.notify());
  }

  // Stamps agents whose state changed. Done and idle count as one: looking at a
  // finished agent turns done into idle, and looking isn't the agent doing anything.
  track(list, now) {
    let dirty = false;
    for (const a of list) {
      const s = a.status === "done" ? "idle" : a.status;
      if (this.changed[a.address]?.s === s) continue;
      this.changed[a.address] = { s, at: now };
      dirty = true;
    }
    if (!dirty) return;
    // Gone and old: the list alone is empty right after a start.
    const listed = new Set(list.map((a) => a.address));
    for (const [k, c] of Object.entries(this.changed)) if (!listed.has(k) && now - c.at > 30 * 86400000) delete this.changed[k];
    localStorage.setItem("changed", JSON.stringify(this.changed));
  }

  // Keep offline pins until their terminal returns, and keep each pending until
  // core echoes the label so a failed write doesn't erase the old pin.
  migratePins(all) {
    const listed = new Map(all.filter((t) => t.state === "live").map((t) => [t.address, t]));
    const pending = this.pendingPins.filter((address) => {
      const terminal = listed.get(address);
      if (!terminal) return true;
      if (terminal.labels?.["herdr.pinned"]) return false;
      if (!this.migratingPins.has(address)) {
        this.migratingPins.add(address);
        run("terminal.pin", { terminal: address, pinned: true });
      }
      return true;
    });
    if (pending.length === this.pendingPins.length) return;
    this.pendingPins = pending;
    if (pending.length) localStorage.setItem("pins", JSON.stringify(pending));
    else localStorage.removeItem("pins");
  }

  since(a) {
    return this.changed[a.address]?.at ?? 0;
  }

  rank(a) {
    return RANK[a.status] ?? 0;
  }

  sortMenu(t) {
    const on = sortOf().id;
    return v_flex()
      .w_full()
      .p(5)
      .bg(t.popover)
      .text_size(12.8)
      .child(div().px(8).pt(4).pb(6).text_size(11).text_color(t.dim).child("Sort agents"))
      .children(SORTS.map((s) => h_flex()
        .id(`sort-${s.id}`)
        .h(31)
        .px(8)
        .gap(9)
        .rounded(7)
        .items_center()
        .text_color(t.foreground)
        .hover((el) => el.bg(t.hover))
        .on_click(() => {
          setShared("agents.sort", s.id);
          closeOverlay(props().overlay);
        })
        .child(svg(`mods/workspace-chrome/${s.icon}.svg`).size(14).flex_none().text_color(t.muted))
        .child(div().flex_1().child(s.label))
        .when(s.id === on, (el) => el.child(svg("mods/workspace-chrome/check.svg").size(14).flex_none().text_color(t.foreground)))));
  }

  peek(addr) {
    run("terminal.peek", { terminal: addr });
  }

  // Live sub-agents of `addr`, depth first, each with the tree lines in front of it.
  tree(all, addr, lead = []) {
    const kids = all.filter((k) => k.parent === addr && k.state === "live");
    return kids.flatMap((k, i) => {
      const last = i === kids.length - 1;
      return [
        { t: k, lines: [...lead, last ? "└" : "├"] },
        ...this.tree(all, k.address, [...lead, last ? "" : "│"]),
      ];
    });
  }

  subRow(t, s, shown, compact) {
    const k = s.t;
    const st = kidStatus(k, this.listed);
    const pic = icon(k.program, 14, t.foreground);
    const on = k.address === shown;
    return h_flex()
      .id(`sub-${k.address}`)
      .w_full()
      .pl(28)
      .pr(8)
      .h(26)
      .flex_none()
      .gap(0)
      .items_center()
      .rounded(7)
      .text_size(12.5)
      .when(on, (el) => el.bg(t.selected))
      .hover((s) => s.bg(t.hover))
      .on_click(() => (this.listed.has(k.address) ? run("pane.focus", { terminal: k.address }) : this.peek(k.address)))
      .children(s.lines.map(l => div().self_start().mt(-4).w(9).h(17).mr(4).flex_none()
        .when(Boolean(l), el => el.border_l(1.5).border_color(t.input))
        .when(l === "└" || l === "├", el => el.border_b(1.5).rounded_bl(6))))
      .when(Boolean(pic), el => el.child(div().mr(8).child(pic)))
      .child(div().flex_1().truncate().text_color(on ? t.foreground : t.muted).child(k.name || k.template || k.program?.name || k.address))
      .child(this.status(t, { status: st }, compact));
  }

  // compact: a ! for blocked where a header already says "Needs you".
  status(t, a, compact = false) {
    const color = t[a.status] ?? t.dim;
    if (a.status === "working") return svg("mods/workspace-chrome/spinner.svg").size(12).mx(1).flex_none().text_color(t.working).spin(900);
    if (a.status === "blocked" && compact) return div().size(14).flex_none().rounded(4).bg(`${t.blocked}26`).text_size(10.5).font_bold().text_color(t.blocked).flex().items_center().justify_center().child("!");
    if (a.status === "blocked") return div().flex_none().px(6).h(18).rounded(5).bg(`${t.blocked}26`).text_size(10.5).font_semibold().text_color(t.blocked).flex().items_center().child("Needs you");
    // Idle: a ring; done: a dot.
    if (a.status === "idle") return div().size(7).mx(3).flex_none().rounded(4).border(1.5).border_color(t.idle ?? t.dim);
    return div().size(7).mx(3).flex_none().rounded(4).bg(a.status === "done" ? color : `${t.dim}00`);
  }

  defaultSidebar(cx) {
    // Leave the JSON baseline alone: Herdr drops saved size overrides when it changes.
    const atBaseline = () => shared("layout") === "brglng" && sidebarWidth() === 76
      && !sidebar()?.hidden && shared("sidebar.collapsed") !== true;
    if (this.sidebarChecked || checking() || shared("layout") !== "brglng" || !sidebar()) return;
    this.sidebarChecked = true;
    if (!atBaseline()) return;
    cx.spawn(async () => {
      let saved;
      try {
        const text = await readTextFile(`${appHome()}/layouts/.state/brglng.json`);
        saved = text === null ? undefined : JSON.parse(text)?.nodes?.sidebar;
      } catch { return; } // Don't resize if we couldn't check the saved state.
      if (saved?.size != null || saved?.hidden != null || !atBaseline()) return;
      run("layout.resize", { id: "sidebar", px: expandedWidth() });
    });
  }

  close() {
    if (props()?.floating && !props()?.footer && !props()?.sortMenu && !this.pendingScrollRestore) {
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
  }

  saveScroll(source) {
    if (props()?.footer || props()?.sortMenu || !this.scroll) return;
    const y = this.scroll.offset()?.y ?? 0;
    const viewport = this.scroll.viewport_size()?.height ?? 0;
    const prev = shared("sidebar.scroll.agents");
    if (prev && typeof prev === "object" && prev.source === source && Math.abs((prev.y ?? 0) - y) < 0.5 && Math.abs((prev.viewport ?? 0) - viewport) < 0.5) return;
    setShared("sidebar.scroll.agents", { y, viewport, source, at: Date.now() });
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
    if (!hovered || !narrow() || sidebar()?.hidden) return;
    if (shared("sidebar.float.id")) return;
    if (Date.now() < (Number(shared("sidebar.float.cooldownUntil")) || 0)) return;
    this.railHoverTimer = cx.timer.after(FLOAT_OPEN_DELAY_MS, () => {
      this.railHoverTimer = null;
      this.saveScroll("rail");
      openFloatingSidebar();
    });
  }

  footer(t, floating) {
    const collapsed = !floating && narrow();
    // The shipped sheet-side footer: the machine menu and a Settings icon with its update badge.
    const machine = spaces().find(s => s.active)?.machine ?? null;
    const label = machine ?? "This computer";
    const glyph = (name, size) => svg(`mods/workspace-chrome/${name}.svg`).size(size).flex_none();
    const openMachines = () => openOverlay({ mod: "sheet-side", kind: "popup", width: 220, height: 320, props: { menu: "machines" } });
    const { app, mode } = updates();
    const badge = Boolean(app.ready || (app.available && !(mode === "auto" && app.downloading)));
    // On the rail, each button's backdrop fills its half of the row at the same height as expanded.
    const button = (id, name, tip, action) => h_flex().id(id).flex_none().items_center().justify_center()
      .when(collapsed, el => el.flex_1().h(26))
      .when(!collapsed, el => el.size(26).rounded(7))
      .text_color(t.dim).hover(s => s.bg(t.hover).text_color(t.foreground)).cursor_pointer().tooltip(tip)
      .on_click(action).child(glyph(name, 15));
    const settings = button("settings", "settings", "Settings", () => run("app.settings"))
      .relative().when(badge, el => el.child(div().absolute().top(3).right(3).size(5).rounded_full().bg(t.accent)));
    if (collapsed) return h_flex().size_full().bg(t.chrome).items_center().border_t(1).border_color(t.border)
      .on_hover((hovered, cx) => this.onRailHover(hovered, cx))
      .child(button("machines", machine ? "server" : "monitor", label, openMachines))
      .child(settings);
    return h_flex().size_full().bg(t.chrome).px(8).items_center().justify_between().border_t(1).border_color(t.border)
      .when(floating, el => el
        .border_r(1).border_color(t.border)
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_hover((hovered) => setFloatPartHover("footer", hovered)))
      .child(h_flex().id("machines").h(26).min_w(0).px(8).gap(9).items_center().rounded(7)
        .text_size(12.5).text_color(t.muted).hover(s => s.bg(t.hover).text_color(t.foreground)).cursor_pointer().on_click(openMachines)
        .child(glyph(machine ? "server" : "monitor", 15))
        .child(div().min_w(0).truncate().child(label)).child(glyph("chevron-down", 13)))
      .child(settings);
  }

  render(cx) {
    const t = theme();
    const floating = Boolean(props()?.floating);
    if (props()?.footer) return this.footer(t, floating);
    if (props()?.sortMenu) return this.sortMenu(t);
    if (!floating) this.defaultSidebar(cx);
    const width = floating ? expandedWidth() : sidebarWidth();
    const collapsed = !floating && width < 160;
    const flat = collapsed || floating;
      const sort = sortOf();
    let list = agents();
    this.listed = new Map(list.map((a) => [a.address, a.status]));
    const all = terminals();
    this.migratePins(all);
    const shown = focused()?.agent;
    const now = Date.now();
    this.track(list, now);
    // A kept sub-agent (one with a pane) is in agents() too: where a tree shows
    // it, it gets no row of its own, unless it's pinned.
    const nested = new Set(flat ? [] : list.flatMap((a) => this.tree(all, a.address).map((s) => s.t.address)));
    list = list.filter((a) => a.pinned || !nested.has(a.address));
    const tabCounts = new Map();
    for (const a of list) tabCounts.set(a.tab, (tabCounts.get(a.tab) ?? 0) + 1);
    const byPriority = sort.id === "priority";
    // A helper's done is its own row's news: it doesn't pull a working parent out of Working.
    const kidRank = (k) => { const s = kidStatus(k, this.listed); return RANK[s === "done" ? "idle" : s] ?? 0; };
    const urgency = new Map(list.map((a) => [a.address, Math.max(this.rank(a), ...this.tree(all, a.address).map((s) => kidRank(s.t)))]));
    const rankOf = (a) => urgency.get(a.address);
    if (byPriority) list = [...list].sort((x, y) => rankOf(y) - rankOf(x) || this.since(y) - this.since(x) || y.seq - x.seq);
    const pinned = list.filter((a) => a.pinned);
    const rest = list.filter((a) => !a.pinned);
    list = [...pinned, ...rest];
    setAgentOrder(list.map((a) => a.address));

    const withKids = (a, i) => {
      const subs = flat ? [] : this.tree(all, a.address);
      const r = row(a, i, subs);
      if (this.folded.has(a.address)) return [r];
      return [r, ...subs.map((s) => this.subRow(t, s, shown, byPriority))];
    };

    // The fold chevron; folded, the count too, colored by the most urgent one.
    const fold = (a, subs) => {
      const sts = subs.map((s) => kidStatus(s.t, this.listed));
      const top = sts.reduce((m, s) => ((RANK[s] ?? 0) > (RANK[m] ?? 0) ? s : m), null);
      const open = !this.folded.has(a.address);
      return div()
        .id(`fold-${a.address}`)
        .h(18)
        .px(3)
        .gap(3)
        .flex()
        .items_center()
        .rounded(4)
        .text_size(11)
        .text_color(open ? t.dim : (t[top] ?? t.dim))
        .cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .on_click((_e, cx) => {
          cx.stop_propagation();
          if (open) this.folded.add(a.address);
          else this.folded.delete(a.address);
          cx.notify();
        })
        .child(svg(`mods/workspace-chrome/chevron-${open ? "down" : "right"}.svg`).size(11).flex_none())
        .when(!open, (el) => el.child(String(subs.length)));
    };

    // A row reads "space \u00b7 detail": the detail is a tab someone named or the
    // agent's own title, never an automatic tab number unless two rows would
    // otherwise read the same.
    // Read the pane snapshot once: every host read copies the whole list into JS.
    const leads = leadPanes(panes());
    const tabs = new Map(spaces().flatMap(s => s.tabs).map(tab => [tab.id, tab]));
    const labels = new Map(list.map(a => {
      const tab = tabs.get(a.tab);
      const many = tabCounts.get(a.tab) > 1;
      return [a.address, tab ? title(many ? { ...tab, named: false } : tab, many ? a : leads.get(a.tab)) : (a.title || a.program?.name || "")];
    }));
    const label = (a) => labels.get(a.address);
    const detail = new Map(list.map(a => [a.address, /^\d+$/.test(label(a)) ? null : label(a)]));
    const seen = {};
    for (const a of list) { const k = `${a.space_name}\u0000${detail.get(a.address) ?? ""}`; seen[k] = (seen[k] ?? 0) + 1; }
    for (const a of list) {
      if (detail.get(a.address) == null && seen[`${a.space_name}\u0000`] > 1) detail.set(a.address, label(a));
    }

    const row = (a, i, subs = []) => {
      const more = detail.get(a.address);
      const machine = a.address.includes("/") ? a.address.split("/")[0] : null;
      const when = this.since(a);
      const isPinned = a.pinned;
      // Without a space header above (priority, pinned, floating), the expanded row names its space.
      const full = byPriority || isPinned || floating;
      const name = full ? a.space_name || label(a) : more ?? (/^\d+$/.test(label(a)) ? a.program?.name || label(a) : label(a));
      if (collapsed) {
        const number = String(i + 1);
        const tooltip = [...new Set([a.space_name, name, full ? more : null, machine,
          isPinned ? "Pinned" : null, [a.status, when ? duration(now - when) : ""].filter(Boolean).join(" "),
        ].filter(Boolean))].join(" · ");
        const tight = width < 48;
        const iconSize = tight ? 12 : 14;
        const indicatorSize = tight ? 10 : 12;
        const indicator = this.status(t, a, true).mx(0)
          .when(a.status === "blocked" || a.status === "working", el => el.size(indicatorSize));
        return h_flex()
          .id(`ag-${a.address}`)
          .w_full()
          .flex_none()
          .h(30)
          .items_center()
          .justify_center()
          .tooltip(tooltip)
          .when(a.focused, (el) => el.bg(t.selected))
          .hover((s) => s.bg(t.hover))
          .on_click(() => run("pane.focus", { pane: a.pane }))
          // Fit all three elements on the 44 px rail.
          .child(h_flex().w(20 + iconSize).flex_none().gap(8).items_center()
            .child(div().w(12).flex_none().truncate().text_right().text_size(Math.min(10, 20 / number.length)).text_color(a.focused ? t.foreground : t.muted).child(number))
            .child(icon(a.program, iconSize, t.foreground) ?? svg("mods/workspace-chrome/terminal.svg").size(iconSize).flex_none().text_color(t.foreground)))
          .child(h_flex().ml(2).size(indicatorSize).flex_none().items_center().justify_center().child(indicator));
      }
      const pic = icon(a.program, 15, t.foreground);
      const idle = a.status === "idle" && !a.focused;
      const pin = div()
        .id(`pin-${a.address}`)
        .flex_none()
        .p(2)
        .rounded(4)
        .text_color(t.dim)
        .cursor_pointer()
        .hover((s) => s.bg(t.hover).text_color(t.foreground))
        .tooltip(isPinned ? "Unpin" : "Pin to the top")
        .on_click((_e, cx) => {
          cx.stop_propagation();
          run("terminal.pin", { terminal: a.address, pinned: !isPinned });
          // The row moves away from under the pointer, and no hover-out comes.
          this.hovered = null;
          cx.notify();
        })
        .child(svg(`mods/workspace-chrome/${isPinned ? "pin-off" : "pin"}.svg`).size(13));
      return h_flex()
        .id(`ag-${a.address}`)
        .w_full()
        .px(8)
        .h(30)
        .flex_none()
        .items_center()
        .gap(7)
        .rounded(7)
        .when(a.focused, (el) => el.bg(t.selected))
        .cursor_pointer()
        .hover((s) => s.bg(t.hover))
        .on_hover((on, cx) => {
          if (on) this.hovered = a.address;
          else if (this.hovered === a.address) this.hovered = null;
          cx.notify();
        })
        .on_click(() => run("pane.focus", { pane: a.pane }))
        .when(Boolean(pic), el => el.child(div().id(`agent-fold-${a.address}`)
          .when(subs.length > 0, el => el.on_click((_e, cx) => {
            cx.stop_propagation();
            if (this.folded.has(a.address)) this.folded.delete(a.address);
            else this.folded.add(a.address);
            cx.notify();
          })).child(pic)))
        .child(h_flex().flex_1().min_w(0).gap(5).items_center()
          .child(div().min_w(0).max_w(full && more ? 120 : 200).truncate().text_color(idle ? t.muted : t.foreground).child(name))
          .when(full && Boolean(more), el => el.child(div().flex_1().min_w(0).truncate().text_color(t.dim).child(`\u00b7 ${more}`))))
        .when(Boolean(machine), el => el.child(div().text_size(10).text_color(t.dim).child(machine)))
        .when(subs.length > 0, el => el.child(fold(a, subs)))
        .when(this.hovered === a.address, el => el.child(pin))
        .when(this.hovered !== a.address && Boolean(when), el => el.child(div().flex_none().text_size(11.5).text_color(t.dim).child(duration(now - when))))
        .child(this.status(t, a, byPriority && !isPinned));
    };

    // Groups in list order: spaces (grouped) or priority sections. Agents of a
    // space are next to each other in agents(), so neighbours make a group.
    const groups = pinned.length ? [{ id: "pinned", label: "Pinned", status: null, members: pinned }] : [];
    for (const a of rest) {
      const r = rankOf(a) || RANK.idle;
      const id = byPriority ? `sec-${r}` : `sp-${a.space}`;
      if (groups.at(-1)?.id === id) groups.at(-1).members.push(a);
      else groups.push({ id, label: byPriority ? SECTION[r] : a.space_name || "", status: byPriority ? SECTION_STATUS[r] : null, members: [a] });
    }

    // A group's header; it folds the group. Folded, it says how many and the most urgent state.
    const header = (g) => {
      const open = !this.folded.has(g.id);
      const top = g.members.reduce((m, a) => ((RANK[a.status] ?? 0) > (RANK[m] ?? 0) ? a.status : m), null);
      return h_flex()
        .id(g.id)
        .mt(4)
        .px(8)
        .h(26)
        .flex_none()
        .gap(7)
        .items_center()
        .rounded(7)
        .text_size(11.5)
        .cursor_pointer()
        .hover((s) => s.bg(t.hover))
        .on_click((_e, cx) => {
          if (open) this.folded.add(g.id);
          else this.folded.delete(g.id);
          cx.notify();
        })
        .child(div().font_medium().truncate().text_color(t[g.status] ?? t.dim).child(g.label))
        .when(byPriority || !open, (el) => el.child(div().text_color(t.dim).child(String(g.members.length))))
        .child(div().flex_1())
        .when(!open, (el) => el
          .when(!byPriority && top && top !== "idle", (el) => el.child(this.status(t, { status: top }, true)))
          .child(svg("mods/workspace-chrome/chevron-right.svg").size(13).flex_none().text_color(t.dim)));
    };
    const rows = flat
      ? list.flatMap(withKids)
      : groups.flatMap((g) => [header(g), ...(this.folded.has(g.id) ? [] : g.members.flatMap(withKids))]);

    if (collapsed && !checking() && this.scroll) {
      const saved = shared("sidebar.scroll.agents");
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
    let children = rows;
    if ((floating || collapsed) && this.pendingScrollRestore && rows.length > 0 && this.scroll && !checking()) {
      const { y, viewport, direction } = this.pendingScrollRestore;
      const vp = this.scroll.viewport_size()?.height || viewport;
      const anchorTop = direction === "down" ? Math.max(0, y + vp - 1) : Math.max(0, y);
      children = [...rows, div().id("agents-scroll-restore-anchor").absolute().top(anchorTop).h(1).w(0)];
      if (!this.scrollRestoreTriggered) {
        this.scrollRestoreTriggered = true;
        this.scroll.scroll_to_item(rows.length);
        const count = rows.length;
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

    // The shipped sheet-side heading: "Agents 12", and how many need you when grouped by space.
    const needs = byPriority ? 0 : list.filter(a => a.status === "blocked").length;
    return v_flex()
      .size_full()
      .min_h(0)
      .bg(t.chrome)
      .text_size(13)
      .when(collapsed, (el) => el.on_hover((hovered, cx) => this.onRailHover(hovered, cx)))
      .when(floating, (el) => el
        .border_r(1).border_color(t.border)
        .on_mouse_down("left", (_e, cx) => cx.stop_propagation())
        .on_hover((hovered) => setFloatPartHover("agents", hovered)))
      .when(!flat, (el) =>
        el.child(
          h_flex()
            .mx(8)
            .mt(6)
            .h(30)
            .px(8)
            .flex_none()
            .items_center()
            .justify_between()
            .text_size(11.5)
            .font_medium()
            .text_color(t.dim)
            .child(h_flex().gap(6).items_center().child("Agents")
              .when(list.length > 0, el => el.child(div().opacity(0.8).child(String(list.length))))
              .when(needs > 0, el => el.child(div().text_color(t.blocked).child(`${needs} ${needs === 1 ? "needs" : "need"} you`))))
            .child(
              h_flex()
                .id("ag-sort")
                .size(26)
                .flex_none()
                .items_center()
                .justify_center()
                .rounded(7)
                .text_color(t.dim)
                .hover((s) => s.bg(t.hover).text_color(t.foreground))
                .cursor_pointer()
                .on_click(() => openOverlay({ mod: "brglng-agents", kind: "popup", width: 200, height: 140, props: { sortMenu: true } }))
                .tooltip(`Sort agents: ${sort.label}`)
                .child(svg(`mods/workspace-chrome/${sort.icon}.svg`).size(15)),
            ),
        ),
      )
      .when(list.length === 0 && !flat, (el) =>
        el.child(div().px(16).text_size(12).line_height("18px").text_color(t.dim)
          .tooltip("Older versions and agents inside tmux may not report it.")
          .child("Agents show up here once they report their status.")),
      )
      .child(v_flex().id("ag-list").relative().flex_1().min_h(0).when(!collapsed, el => el.px(8))
        .overflow_y_scrollbar().mode("hover").track_scroll(this.scroll)
        .when(collapsed, el => el.on_scroll_wheel((_e, cx) => this.scheduleSaveScroll(cx, "rail")))
        .when(floating, el => el.on_scroll_wheel((_e, cx) => this.scheduleSaveScroll(cx, "float")))
        .children(children))
      .when(flat, (el) =>
        el.child(
          h_flex()
            .id("collapse")
            .w_full()
            .h(30)
            .flex_none()
            .items_center()
            .justify_center()
            .gap(6)
            .text_size(13)
            .text_color(t.dim)
            .cursor_pointer()
            .hover((s) => s.bg(t.hover).text_color(t.foreground))
            .tooltip("Expand sidebar")
            .on_click(toggleSidebar)
            .child("»")
            .when(floating, (b) => b.child(div().text_size(11.5).child("Expand sidebar"))),
        ),
      );
  }
}
