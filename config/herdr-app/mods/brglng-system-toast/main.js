import { View, div, image } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { checking, closeOverlay, layout, props, run, theme, window } from "herdr";

const DOT = { error: "blocked", warning: "working", success: "done", info: "accent" };
const DISPATCH = "brglng-tabs.system-toast/";
const MIN_SYSTEM_TIMEOUT = 3500; // Helper deadline (2500 ms) plus 1 s.

function hasDispatcher(node) {
  if (!node || node.hidden) return false;
  if (node.content?.mod === "brglng-tabs") return true;
  if (node.type === "stack") {
    const visible = node.children?.filter(child => !child.hidden);
    return hasDispatcher(visible?.find(child => child.id === node.active) ?? visible?.[0]);
  }
  return node.children?.some(hasDispatcher) ?? false;
}

export default class SystemToast extends View {
  init() {
    if (checking()) return;
    // Herdr supplies overlay data through its host API, not View.init props.
    const { overlay, ...notification } = props() ?? {};
    if (!overlay || typeof notification.title !== "string" || notification.brglngInApp === true
      || notification.timeout < MIN_SYSTEM_TIMEOUT || window()?.platform !== "macos"
      || !hasDispatcher(layout())) return;
    // run() queues without a reply. Stock Herdr reports an undeliverable command
    // with a toast titled "<command> failed"; don't dispatch that error again.
    if (notification.title.startsWith(DISPATCH) && notification.title.endsWith(" failed")) return;
    run(DISPATCH + encodeURIComponent(JSON.stringify(notification)));
    // An empty view still has a native toast frame. Don't leave it open while
    // the helper runs, and don't start work owned by this short-lived view.
    closeOverlay(overlay);
  }

  render() {
    const p = props() ?? {};
    const t = theme();
    const body = p.body ?? "";
    return h_flex().id("system-toast-fallback").size_full().px(18).gap(12).items_center()
      .bg(t.popover).cursor_pointer().hover(s => s.bg(t.hover))
      .on_click(() => {
        if (p.action?.name) run(p.action.name, p.action.args ?? {});
        closeOverlay(p.overlay);
      })
      .child(p.icon ? image(p.icon).w(18).h(18).flex_none()
        : div().size(8).rounded(4).flex_none().bg(t[DOT[p.level] ?? "accent"]))
      .child(v_flex().flex_1().min_w(0).overflow_hidden()
        .child(div().truncate().font_semibold().text_size(13).text_color(t.foreground).child(p.title ?? "Herdr"))
        .when(Boolean(body), el => el.child(div().truncate().tooltip(body).text_size(12)
          .text_color(t.muted).child(body.split("\n", 1)[0]))));
  }
}
