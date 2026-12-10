// Adapted from Herdr App 0.1.17's shipped tabs and workspace-status mods (Apache-2.0).
// Dotfiles changes: the 0.1.21 sheet-tabs look flipped for a bottom bar, wider titles, stable close-button space, workspace and host status.
import { View, div, svg, image } from "gpui-kit";
import { h_flex, ScrollHandle } from "gpui-base";
import { spaces, panes, machines, agents, run, openOverlay, theme, window, shared, layout, exec, checking, focused, terminals, setWindowTitle, nextCommand, notify, home, appHome } from "herdr";

const unavailable = "—";
const TAB_HEIGHT = 28;
const autoNamesKey = "auto-tab-names";
const systemToastCommand = "system-toast/"; // Sent by brglng-system-toast.

async function postSystemToast(encoded) {
  /** @type {Parameters<typeof notify>[0] & { brglngInApp?: boolean }} */
  let notification;
  try {
    notification = JSON.parse(decodeURIComponent(encoded));
  } catch {
    return;
  }
  if (typeof notification?.title !== "string" || notification.brglngInApp === true) return;
  try {
    const helper = home() + "/Applications/Herdr Notifications.app/Contents/MacOS/HerdrNotifications";
    const payload = JSON.stringify({
      title: notification.title,
      body: notification.body ?? "",
      action: notification.action,
      appHome: appHome(),
    });
    const result = await exec(helper, ["--post", payload], { timeout: 2500 });
    if (result.code === 0 && result.stdout.trim() === "accepted") return;
  } catch {
    // Missing helper, launch error or deadline. Do not retry an uncertain post.
  }
  // The host passes the marker through as a view prop; the fallback won't repost.
  notification.brglngInApp = true;
  notify(notification);
}

function panesByTab() {
  const groups = new Map();
  for (const pane of panes()) {
    if (!groups.has(pane.tab)) groups.set(pane.tab, []);
    groups.get(pane.tab).push(pane);
  }
  return groups;
}

function tabLead(tabPanes = []) {
  const lead = tabPanes.find(p => p.program?.agent) ?? tabPanes[0];
  const terminal = lead?.terminal ? lead : tabPanes.find(p => p.terminal);
  return { lead, terminal };
}

function readAutoNames() {
  try {
    const saved = JSON.parse(localStorage.getItem(autoNamesKey) ?? "{}");
    return new Map(Object.entries(saved).filter(([, name]) => typeof name === "string" && name.trim()));
  } catch {
    return new Map();
  }
}

// Follow the shipped tab bar's tintable-vs-image split, but use neutral ink.
function iconInk(chrome) {
  const r = parseInt(chrome.slice(1, 3), 16);
  const g = parseInt(chrome.slice(3, 5), 16);
  const b = parseInt(chrome.slice(5, 7), 16);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b < 128 ? "#ffffff" : "#000000";
}

async function readLocal(command, args, timeout) {
  try {
    // No workspace cwd or machine: these commands describe the Mac running the app.
    const result = await exec("/usr/bin/env", ["LC_ALL=C", command, ...args], { timeout });
    return result.code === 0 ? result.stdout : "";
  } catch {
    return "";
  }
}

function parseCpu(output) {
  // The first CPU reading is not an interval sample. Don't fall back to it.
  const sample = output.split(/^Processes:/m)[2] ?? "";
  const idle = Number(sample.match(/^CPU usage:[^\n]*?\b([\d.]+)% idle\b/m)?.[1]);
  return idle >= 0 && idle <= 100 ? `${Math.round(100 - idle)}%` : unavailable;
}

function parseMemory(output, memsize) {
  const pageSize = Number(output.match(/\bpage size of (\d+) bytes\b/)?.[1]);
  const total = Number(memsize.trim());
  const pages = new Map(Array.from(output.matchAll(/^([A-Za-z ]+):[ \t]*(\d+)\.?$/gm),
    ([, label, count]) => [label, Number(count)]));
  // Count anonymous, wired, and physically compressed memory, excluding
  // file-backed pages and purgeable memory. Don't count logical compressed pages.
  const used = pageSize * (pages.get("Anonymous pages") - pages.get("Pages purgeable")
    + pages.get("Pages wired down") + pages.get("Pages occupied by compressor"));
  if (!(pageSize > 0) || !Number.isFinite(total) || total <= 0 || !(used >= 0 && used <= total)) return unavailable;
  return `${Math.round(100 * used / total)}%`;
}

function formatUptime(output) {
  const boot = Number(output.match(/\bsec\s*=\s*(\d+)/)?.[1]);
  const minutes = Math.floor((Date.now() / 1000 - boot) / 60);
  if (!Number.isFinite(minutes) || !(boot > 0) || minutes < 0) return unavailable;
  const hours = Math.floor(minutes / 60);
  if (hours >= 24) return `${Math.floor(hours / 24)}d ${hours % 24}h`;
  return hours ? `${hours}h ${minutes % 60}m` : `${minutes}m`;
}

// Black or white text, whichever reads better on a program's background (shipped sheet-tabs).
function inkOn(hex) {
  const lin = v => (v /= 255) <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  const [r, g, b] = [1, 3, 5].map(i => lin(parseInt(hex.slice(i, i + 2), 16)));
  const light = 0.2126 * r + 0.7152 * g + 0.0722 * b;
  return (light + 0.05) / 0.05 >= 1.05 / (light + 0.05) ? "#000000" : "#ffffff";
}

function mix(background, foreground, weight) {
  return "#" + [1, 3, 5].map(i => {
    const base = parseInt(background.slice(i, i + 2), 16);
    const ink = parseInt(foreground.slice(i, i + 2), 16);
    return Math.round(base + (ink - base) * weight).toString(16).padStart(2, "0");
  }).join("");
}

function find(node, id) {
  if (node?.id === id) return node;
  for (const child of node?.children ?? []) {
    const found = find(child, id);
    if (found) return found;
  }
  return null;
}

function workspaceStatus(space, t) {
  const list = agents();
  const needs = list.filter(a => a.status === "blocked").length;
  const label = (icon, text, width) => h_flex().min_w(0).gap(4).items_center()
    .child(svg(`mods/workspace-chrome/${icon}.svg`).size(13).flex_none())
    .child(div().min_w(0).max_w(width).truncate().child(text));
  return h_flex().id("workspace-status").min_w(0).max_w("32%").overflow_hidden().h_full().px(8).gap(10)
    .items_center().text_size(11.8).text_color(t.muted)
    .when(Boolean(space?.branch), el => el.child(label("branch", space.branch, 120)))
    .child(h_flex().min_w(0).gap(4).items_center()
      .child(div().size(6).flex_none().rounded(3).bg(t.dim))
      .child(div().min_w(0).truncate().child(`${list.length} ${list.length === 1 ? "agent" : "agents"}`))
      .when(needs > 0, el => el.child(div().min_w(0).truncate().text_color(t.blocked).child(`· ${needs} ${needs === 1 ? "needs" : "need"} you`))));
}

function hostStatus(t, { cpu, mem, uptime }) {
  const metric = (id, label, icon, value) => h_flex().id(id).min_w(0).gap(4).items_center()
    .tooltip(label).accessibility_label(`${label}: ${value}`)
    .child(svg(icon).size(13).flex_none())
    .child(div().min_w(0).truncate().child(value));
  return h_flex().id("host-status").min_w(0).max_w("34%").overflow_hidden().h_full().px(8).gap(8)
    .border_l(1).border_color(t.border).items_center().text_size(11.8).text_color(t.muted)
    .child(metric("host-cpu", "CPU", "mods/brglng-tabs/cpu.svg", cpu))
    .child(metric("host-memory", "Memory used (excluding cache)", "mods/brglng-tabs/memory.svg", mem))
    .child(metric("host-uptime", "Uptime", "mods/workspace-chrome/clock.svg", uptime));
}

export default class Tabs extends View {
  init(_props, cx) {
    this.metrics = { cpu: unavailable, mem: unavailable, uptime: unavailable };
    this.pressed = null;
    this.hoveredTab = null;
    this.scroll = ScrollHandle.new();
    try { this.panels = JSON.parse(localStorage.getItem("panels") ?? "{}"); } catch { this.panels = {}; }
    if (!this.panels || typeof this.panels !== "object" || Array.isArray(this.panels)) this.panels = {};
    this.swipe = { acc: 0, steps: 0, at: 0, last: 0 };
    this.autoNames = readAutoNames();
    this.titleCandidates = new Map();
    this.titleRequests = new Map();
    if (!checking()) {
      cx.spawn(async cx => {
        for (;;) {
          let command;
          try {
            command = await nextCommand();
          } catch {
            return; // The command channel closed.
          }
          if (command.startsWith(systemToastCommand) && window()?.platform === "macos") {
            // Keep receiving even if one helper invocation is slow.
            cx.spawn(() => postSystemToast(command.slice(systemToastCommand.length)));
          }
        }
      });
      cx.spawn(async cx => {
        this.hostname = (await readLocal("/bin/hostname", [], 1500)).trim();
        cx.notify();
      });
      cx.timer.every(500, () => this.syncTabNames());
      // At startup mod init can precede the first published window snapshot.
      cx.timer.after(0, cx => this.refreshMetrics(cx));
      cx.timer.every(10_000, cx => this.refreshMetrics(cx));
    }
  }

  syncWindowTitle(space, panesByTab) {
    if (checking()) return;
    const target = focused();
    let terminalTitle;
    const address = target?.shown ?? target?.terminal;
    if (space?.id === target?.space && address) {
      const pane = panesByTab.get(target.tab)?.find(p => p.pane === target.pane && p.terminal === address);
      terminalTitle = (pane?.title ?? terminals().find(t => t.address === address)?.title)?.trim();
      if (terminalTitle === address) terminalTitle = undefined;
    }
    const title = [this.hostname, space?.name, terminalTitle].filter(Boolean).join(" · ") || null;
    if (title === this.windowTitle) return;
    setWindowTitle(title);
    this.windowTitle = title;
  }

  async close() {
    if (!checking() && this.windowTitle) setWindowTitle(null);
  }

  syncTabNames() {
    const ready = new Set(machines().filter(m => m.layout === "ready").map(m => m.name));
    const allPanes = panesByTab();
    const candidates = new Map(), requests = new Map(), seen = new Set();
    let changed = false, budget = 4;
    for (const space of spaces()) {
      for (const tab of space.tabs) {
        const { id } = tab;
        seen.add(id);
        if (!ready.has(space.machine)) continue;
        const saved = tab.named ? tab.name : null;
        const request = this.titleRequests.get(id);
        if (request && saved === request.title) {
          this.autoNames.set(id, saved);
          changed = true;
        } else if (request && saved === request.from) {
          // run() only enqueues. Until the saved name changes, don't resend
          // or let a newer title race an unacknowledged rename.
          requests.set(id, request);
          continue;
        }
        if (this.autoNames.has(id) && this.autoNames.get(id) !== saved) {
          this.autoNames.delete(id);
          changed = true;
        }
        if (tab.named && this.autoNames.get(id) !== saved) continue;
        const { terminal } = tabLead(allPanes.get(id));
        const title = terminal?.title?.trim();
        // Herdr uses the terminal address before it has a title and on clear.
        if (!title || title === terminal.terminal || title === saved) continue;
        candidates.set(id, title);
        if (budget && this.titleCandidates.get(id) === title) {
          run("tab.rename", { id, name: title });
          requests.set(id, { from: saved, title });
          budget--;
        }
      }
    }
    // An absent tab on an offline machine may still exist. Keep its ownership.
    for (const id of this.autoNames.keys()) {
      const slash = id.indexOf("/");
      if (!seen.has(id) && ready.has(slash < 0 ? null : id.slice(0, slash))) {
        this.autoNames.delete(id);
        changed = true;
      }
    }
    this.titleCandidates = candidates;
    this.titleRequests = requests;
    if (changed) localStorage.setItem(autoNamesKey, JSON.stringify(Object.fromEntries(this.autoNames)));
  }

  refreshMetrics(cx) {
    if (window()?.platform !== "macos" || this.refreshingMetrics) return;
    this.refreshingMetrics = true;
    cx.spawn(async cx => {
      try {
        const [top, vm, memsize, boot] = await Promise.all([
          readLocal("/usr/bin/top", ["-l", "2", "-s", "1", "-n", "0"], 4000),
          readLocal("/usr/bin/vm_stat", [], 1500),
          readLocal("/usr/sbin/sysctl", ["-n", "hw.memsize"], 1500),
          readLocal("/usr/sbin/sysctl", ["-n", "kern.boottime"], 1500),
        ]);
        const next = { cpu: parseCpu(top), mem: parseMemory(vm, memsize), uptime: formatUptime(boot) };
        if (Object.keys(next).some(key => next[key] !== this.metrics[key])) {
          this.metrics = next;
          cx.notify();
        }
      } finally {
        this.refreshingMetrics = false;
      }
    });
  }

  // One tab per wheel notch. A touchpad or smooth-scrolling mouse sends many
  // small events per gesture: a short swipe or one smoothed notch (about
  // 25 px) switches one tab, a longer swipe keeps going a tab per 60 px, at
  // most one every 100 ms so each shows.
  wheel(e) {
    if (e.delta_lines) {
      if (e.delta_lines.y) run(e.delta_lines.y > 0 ? "tab.prev" : "tab.next");
      return;
    }
    const s = this.swipe, now = Date.now();
    // Phases often arrive only as moves (a macOS touchpad included): a pause
    // or a turn starts a new gesture.
    if (e.touch_phase === "started" || now - s.at > 250 || e.delta.y * s.acc < 0) Object.assign(s, { acc: 0, steps: 0 });
    s.at = now;
    s.acc += e.delta.y;
    const need = s.steps ? 60 : 20;
    if (Math.abs(s.acc) < need || now - s.last < 100) return;
    s.acc -= Math.sign(s.acc) * need;
    s.steps++;
    s.last = now;
    run(e.delta.y > 0 ? "tab.prev" : "tab.next");
  }

  // The side panel is remembered per space: switching shows that space's choice
  // (closed if it never had one), and opening or closing it records it.
  syncPanel(space, panel, body, enabled) {
    if (!space || !panel) return;
    const now = panel.hidden ? null : body?.active ?? null;
    if (space.id !== this.space) {
      const first = this.space === undefined;
      this.space = space.id; this.pending = null;
      if (!(first && !(space.id in this.panels))) {
        const stored = this.panels[space.id] ?? null, want = enabled.includes(stored) ? stored : null;
        if (want !== now) {
          this.pending = { want, until: Date.now() + 1000 };
          if (want) { run("layout.select", { stack: "panel-body", child: want }); run("layout.show", { id: "panel" }); }
          else run("layout.hide", { id: "panel" });
          return;
        }
      }
    }
    // Until the restore lands (or something else won), the old state isn't a choice.
    if (this.pending) {
      if (this.pending.want !== now && Date.now() < this.pending.until) return;
      this.pending = null;
    }
    if (this.panels[space.id] === now) return;
    this.panels[space.id] = now;
    localStorage.setItem("panels", JSON.stringify(this.panels));
  }

  render() {
    const t = theme();
    const tint = iconInk(t.chrome);
    const space = spaces().find(p => p.active);
    const shown = space?.tabs ?? [];
    const active = shown.findIndex(tab => tab.active);
    const selected = shown[active]?.id;
    if (selected !== this.selected || active !== this.selectedIndex) {
      this.selected = selected;
      this.selectedIndex = active;
      if (active >= 0) this.scroll.scroll_to_item(active);
    }
    const stop = (_e, cx) => cx.stop_propagation();
    const button = (id, content, action) => div().id(id).size(26).flex_none().flex().items_center().justify_center().rounded(6).text_color(t.muted).hover(s => s.bg(t.hover).text_color(t.foreground))
      .on_mouse_down("left", stop).on_click(action).child(content);
    const allPanes = panesByTab();
    this.syncWindowTitle(space, allPanes);
    // As in the shipped sheet tabs: a full-screen program that paints its own background
    // fills the sheet, and the active tab takes that color so it still reads as the sheet.
    const onSheet = allPanes.get(selected) ?? [];
    const sheetColor = (onSheet.find(p => p.zoomed) ?? (onSheet.length === 1 ? onSheet[0] : null))?.program_background ?? null;
    const sheetInk = sheetColor && inkOn(sheetColor);
    const closeInk = sheetColor && mix(sheetColor, sheetInk, 0.78);
    // The shipped sheet tabs, upside down: the active tab hangs from the terminal sheet
    // above, with concave feet joining it to the sheet's bottom edge.
    const foot = side => svg(`mods/brglng-tabs/foot-${side}.svg`).size(9).absolute().top(0).text_color(sheetColor ?? t.background);
    const item = (c, i) => {
      const { lead, terminal } = tabLead(allPanes.get(c.id));
      const program = lead?.program;
      const auto = this.autoNames.get(c.id) === c.name || this.titleRequests.get(c.id)?.title === c.name;
      const name = c.named && !auto ? c.name : terminal?.title || lead?.title || c.name || "Terminal";
      const programSheet = c.active && sheetColor;
      const ink = c.active ? sheetInk ?? t.foreground : t.muted;
      const tab = h_flex().id(`tab-${c.id}`).h(TAB_HEIGHT).px(13).gap(7).rounded_b(9).items_center().flex_none().text_size(12.5)
        .when(c.active, el => el.bg(sheetColor ?? t.background).font_medium())
        .when(!programSheet, el => el.hover(s => s.bg(t.hover)))
        .text_color(ink)
        .on_hover((hovered, cx) => {
          if (hovered === (this.hoveredTab === c.id)) return;
          this.hoveredTab = hovered ? c.id : null;
          cx.notify();
        })
        .on_mouse_down("left", (e, cx) => { cx.stop_propagation(); this.pressed = i; if (e.click_count === 2) run("tab.rename", { id: c.id }); })
        .on_mouse_up("left", () => {
          const from = this.pressed; this.pressed = null;
          if (from !== null && from !== i) run("tab.move", { id: shown[from].id, index: space.tabs.findIndex(x => x.id === c.id) + 1 });
          else run("tab.select", { id: c.id });
        })
        .on_mouse_down("right", (_e, cx) => { cx.stop_propagation(); openOverlay({ mod: "menu", kind: "popup", width: 200, props: { tab: "tab", target: { id: c.id, space: space.id } } }); })
        .when(Boolean(program?.icon), el => {
          const color = programSheet ? ink : program.key === "pi" ? t.foreground : tint;
          const icon = program.tint ? svg(program.icon).text_color(color) : image(program.icon);
          return el.child(div().flex_none().opacity(c.active ? 1 : 0.6).child(icon.size(14)));
        })
        .child(div().max_w(600).truncate().child(name))
        .when(c.zoomed, el => el.child(svg("mods/pane/unzoom.svg").size(12).flex_none().text_color(t.accent)))
        .when(c.status === "working", el => el.child(svg("mods/workspace-chrome/spinner.svg").size(12).flex_none().text_color(t.working).spin(900)))
        .when(c.status === "blocked" || c.status === "done", el => el.child(div().size(6).rounded(3).flex_none().bg(t[c.status])))
        // Reserve the same space whether or not the close button is shown.
        .child(div().size(12).flex_none().when(c.active || this.hoveredTab === c.id, el => el.id(`close-${c.id}`).text_color(programSheet ? closeInk : t.dim)
          .hover(s => s.text_color(ink)).tooltip("Close tab")
          .on_mouse_down("left", stop).on_click((_e, cx) => { cx.stop_propagation(); run("tab.close", { id: c.id }); })
          .child(svg("mods/pane/close.svg").size(12))));
      // Room for the feet beside the active tab, kept on every tab so switching doesn't shift them.
      return h_flex().id(`tab-slot-${c.id}`).relative().h_full().px(9).items_start().flex_none()
        // A rename or status dot on this or an earlier tab can push the active one out.
        .when(i <= active, el => el.on_size_change((_size, cx) => { this.scroll.scroll_to_item(active); cx.notify(); }))
        .child(tab)
        .when(c.active, el => el.child(foot("left").left(0)).child(foot("right").right(0)));
    };
    const root = layout(), w = window();
    const panel = find(root, "panel"), body = find(root, "panel-body");
    const enabled = shared("workspace.panels") ?? ["files", "changes"];
    this.syncPanel(space, panel, body, enabled);
    const panelButton = (id, label, icon) => {
      const on = panel && !panel.hidden && body?.active === id;
      return h_flex().id(`panel-${id}`).size(26).flex_none().items_center().justify_center().rounded(6)
        .tooltip(label).accessibility_label(label)
        .when(on, el => el.bg(t.selected)).text_color(on ? t.foreground : t.muted)
        .hover(s => s.bg(t.hover)).on_mouse_down("left", stop)
        .on_click(() => {
          if (on) run("layout.hide", { id: "panel" });
          else { run("layout.select", { stack: "panel-body", child: id }); run("layout.show", { id: "panel" }); }
        }).child(svg(icon).size(14));
    };
    // The left line separates the bar from the sidebar, whose own divider is hidden.
    return h_flex().size_full().min_w(0).pr(10).gap(3).items_center().bg(t.chrome).border_l(1).border_color(t.background)
      .on_mouse_up("left", () => { this.pressed = null; })
      .on_scroll_wheel(e => this.wheel(e))
      // The tab area takes the leftover width, as before; inside it, the tabs shrink
      // to fit and scroll, and "+" follows the last one as in the shipped sheet tabs.
      // Top-aligned like the tabs, so "+" centers on the 28 px tab row, level with "x".
      .child(h_flex().flex_1().min_w(shown.length ? 48 : 0).h_full().items_start()
        .child(div().flex_initial().min_w(0).h_full()
          .child(h_flex().id("tab-scroll").size_full().items_start().gap(0).overflow_x_scrollbar().track_scroll(this.scroll)
            .on_size_change((_size, cx) => { if (active >= 0) { this.scroll.scroll_to_item(active); cx.notify(); } })
            .children(shown.map(item))))
        .child(button("tab-new", svg("mods/workspace-chrome/plus.svg").size(15),
          () => openOverlay({ mod: "new-menu", kind: "popup", width: 250, height: 512 }))
          .ml(2).h(TAB_HEIGHT).tooltip("New tab").accessibility_label("New tab")))
      .child(workspaceStatus(space, t))
      .when(w?.platform === "macos", el => el.child(hostStatus(t, this.metrics)))
      .child(h_flex().id("tab-tools").h_full().pl(4).gap(3).flex_none().items_center()
        .border_l(1).border_color(t.border)
        .when(enabled.includes("files"), el => el.child(panelButton("files", "Files", "mods/workspace-chrome/folder.svg")))
        .when(enabled.includes("changes"), el => el.child(panelButton("changes", "Changes", "mods/changes/changes.svg"))))
      .when(w?.buttons, el => el.child(button("minimize", w.platform === "windows" ? svg("mods/tabs/win-min.svg").size(16) : "−", () => run("window.minimize")))
        .child(button("maximize", w.platform === "windows" ? svg(`mods/tabs/${w.maximized ? "win-restore" : "win-max"}.svg`).size(16) : "□", () => run("window.maximize")))
        .child(button("close-window", w.platform === "windows" ? svg("mods/tabs/win-close.svg").size(16) : svg("mods/pane/close.svg").size(13), () => run("window.close"))));
  }
}
