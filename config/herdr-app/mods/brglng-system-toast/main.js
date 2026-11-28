import { View, div, image } from "gpui-kit";
import { h_flex, v_flex } from "gpui-base";
import { appHome, checking, closeOverlay, exec, home, props, run, theme, window } from "herdr";

const DOT = { error: "blocked", warning: "working", success: "done", info: "accent" };
const POST_TIMEOUT = 2500;

export default class SystemToast extends View {
  init(p, cx) {
    // Herdr owns the expiry timer. Leave short toasts in-app rather than
    // risking that the view disappears before it can show a fallback.
    if (checking() || window()?.platform !== "macos" || p.timeout < POST_TIMEOUT + 1000) return;
    this.pending = true;
    cx.spawn(async (cx) => {
      try {
        const helper = home() + "/Applications/Herdr Notifications.app/Contents/MacOS/HerdrNotifications";
        const payload = JSON.stringify({
          title: p.title ?? "Herdr",
          body: p.body ?? "",
          action: p.action,
          appHome: appHome(),
        });
        const result = await exec(helper, ["--post", payload], { timeout: POST_TIMEOUT });
        if (result.code === 0 && result.stdout.trim() === "accepted") {
          closeOverlay(p.overlay);
          return;
        }
      } catch {
        // Missing helper, launch error or deadline. Do not retry an uncertain post.
      }
      this.pending = false;
      cx.notify();
    });
  }

  render() {
    if (this.pending) return div().size_full();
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
