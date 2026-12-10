import {
	type AgentSession,
	type ExtensionAPI,
	InteractiveMode,
	type TerminalInputHandler,
} from "@earendil-works/pi-coding-agent";
import { isKeyRelease, isKeyRepeat, matchesKey } from "@earendil-works/pi-tui";

type PromptMode = {
	addExtensionTerminalInputListener(handler: TerminalInputHandler): () => void;
	editor: object;
	renderer: { getFocusedComponent(): object | null };
	session: Pick<AgentSession, "isIdle" | "abort" | "isBashRunning" | "abortBash">;
};

export default function contextualCtrlC(pi: ExtensionAPI) {
	pi.on("session_start", (_event, ctx) => {
		if (ctx.mode !== "tui" || !ctx.hasUI) return;

		// Pi 1.6.1's ctx.abort() restores queued text into the draft. The
		// terminal-input API does not expose focus or a draft-neutral abort,
		// so capture the owning mode during its synchronous listener setup.
		// Do not replace the editor or leave a prototype patch installed.
		// SAFETY: Pi 1.6.1 uses a prototype method here; its receiver is the live
		// InteractiveMode with the editor, renderer, and session fields above.
		const prototype = InteractiveMode.prototype as unknown as PromptMode;
		const register = prototype.addExtensionTerminalInputListener;
		if (typeof register !== "function") return;

		let mode: PromptMode | undefined;
		prototype.addExtensionTerminalInputListener = function (handler) {
			mode = this;
			return register.call(this, handler);
		};
		try {
			const unsubscribe = ctx.ui.onTerminalInput((data) => {
				if (!matchesKey(data, "ctrl+c") || !mode || mode.renderer.getFocusedComponent() !== mode.editor) {
					return;
				}

				// Consume before the built-in app.interrupt binding. Leave that
				// binding intact for other components and extension-free runs.
				if (!isKeyRelease(data) && !isKeyRepeat(data)) {
					const { session } = mode;
					if (!session.isIdle) {
						void session.abort().catch((error) => ctx.ui.notify(`Interrupt failed: ${error}`, "error"));
					} else if (session.isBashRunning) {
						session.abortBash();
					} else {
						ctx.ui.setEditorText("");
					}
				}
				return { consume: true };
			});
			// If a future Pi no longer registers through this method, fail
			// open and let its normal bindings handle Ctrl+C.
			if (!mode) unsubscribe();
		} finally {
			prototype.addExtensionTerminalInputListener = register;
		}
	});
}
