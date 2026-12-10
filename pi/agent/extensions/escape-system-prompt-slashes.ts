import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/**
 * Providers for which real slash-command tokens in the system prompt are
 * escaped before sending. Add or remove provider IDs here as needed.
 */
export const ENABLED_PROVIDERS: readonly string[] = [
	"antigravity",
	"devin",
];

/**
 * Whether to also escape when the selected model is a Pi virtual/router model
 * (`api === "pi-virtual"`), since virtual routing happens after
 * `context_with_system` and may route or fall back to an enabled provider.
 */
export const ESCAPE_FOR_VIRTUAL_MODELS = true;

/**
 * Built-in upstream slash commands (e.g. Antigravity `agy` / Devin) that may
 * not be registered as Pi commands via `pi.getCommands()`.
 * Combined at runtime with all commands returned by `pi.getCommands()`.
 */
export const UPSTREAM_SLASH_COMMANDS: readonly string[] = [
	"add-dir",
	"agent",
	"agents",
	"boost",
	"browser",
	"changelog",
	"clear",
	"compact",
	"config",
	"context",
	"cost",
	"diff",
	"doctor",
	"effort",
	"exit",
	"goal",
	"grill-me",
	"help",
	"init",
	"learn",
	"login",
	"logout",
	"mcp",
	"memory",
	"mode",
	"model",
	"models",
	"new",
	"permissions",
	"plan",
	"plugin",
	"plugins",
	"quit",
	"quota",
	"remote-control",
	"resume",
	"review",
	"sandbox",
	"schedule",
	"settings",
	"skills",
	"status",
	"swarm",
	"teamwork",
	"think",
	"update",
	"usage",
];

const ENABLED_PROVIDER_SET = new Set(ENABLED_PROVIDERS);
const UPSTREAM_COMMAND_SET = new Set(UPSTREAM_SLASH_COMMANDS.map((cmd) => cmd.toLowerCase()));
const VIRTUAL_MODEL_API = "pi-virtual";

/**
 * Locates candidate standalone `/command` tokens while skipping multi-segment
 * file paths (`/Users/zpan/...`), URLs (`https://...`), XML closing tags
 * (`</rules>`), and ratios (`1/2`, `read/write`).
 *
 * Candidates are then checked against the real command set (Pi's registered
 * commands from `pi.getCommands()` plus `UPSTREAM_SLASH_COMMANDS`), so bare
 * root paths like `/tmp`, `/etc`, or `/dev` are never modified.
 */
const CANDIDATE_SLASH_TOKEN_RE =
	/(^|[\s`(\[{"'‘“])\/([a-zA-Z][a-zA-Z0-9:_-]*)(?=[\s`)\]}"'’”,.;:!?]|$)/g;

interface ModelLike {
	provider?: string;
	api?: string;
}

interface SystemMessageLike {
	role: "system";
	content: string | Array<{ type: string; text?: string }>;
	sections?: Record<string, string | null>;
}

export function collectKnownSlashCommands(pi?: Pick<ExtensionAPI, "getCommands">): Set<string> {
	const known = new Set<string>(UPSTREAM_COMMAND_SET);
	if (!pi) {
		return known;
	}
	try {
		for (const cmd of pi.getCommands()) {
			const normalized = cmd.name.replace(/^\/+/, "").toLowerCase();
			if (normalized) {
				known.add(normalized);
			}
		}
	} catch {
		// Fall back to UPSTREAM_COMMAND_SET if getCommands() is unavailable.
	}
	return known;
}

export function isKnownSlashCommand(token: string, knownCommands: ReadonlySet<string>): boolean {
	const normalized = token.toLowerCase();
	if (knownCommands.has(normalized)) {
		return true;
	}
	const colonIdx = normalized.indexOf(":");
	if (colonIdx > 0 && knownCommands.has(normalized.slice(0, colonIdx))) {
		return true;
	}
	return false;
}

export function escapeSystemPromptSlashes(
	systemPrompt: string,
	knownCommands: ReadonlySet<string> = UPSTREAM_COMMAND_SET,
): string {
	return systemPrompt.replace(CANDIDATE_SLASH_TOKEN_RE, (match, prefix: string, cmd: string) => {
		if (!isKnownSlashCommand(cmd, knownCommands)) {
			return match;
		}
		return `${prefix}\u200B/${cmd}`;
	});
}

export function shouldEscapeForModel(model: ModelLike | undefined): boolean {
	if (!model) {
		return false;
	}
	if (model.provider && ENABLED_PROVIDER_SET.has(model.provider)) {
		return true;
	}
	if (ESCAPE_FOR_VIRTUAL_MODELS && model.api === VIRTUAL_MODEL_API) {
		return true;
	}
	return false;
}

function escapeSystemContent(
	content: SystemMessageLike["content"],
	knownCommands: ReadonlySet<string>,
): { content: SystemMessageLike["content"]; changed: boolean } {
	if (typeof content === "string") {
		const escaped = escapeSystemPromptSlashes(content, knownCommands);
		return { content: escaped, changed: escaped !== content };
	}
	let changed = false;
	const mapped = content.map((block) => {
		if (block.type !== "text" || typeof block.text !== "string") {
			return block;
		}
		const escaped = escapeSystemPromptSlashes(block.text, knownCommands);
		if (escaped === block.text) {
			return block;
		}
		changed = true;
		return { ...block, text: escaped };
	});
	return { content: changed ? mapped : content, changed };
}

function escapeSystemSections(
	sections: Record<string, string | null>,
	knownCommands: ReadonlySet<string>,
): { sections: Record<string, string | null>; changed: boolean } {
	let changed = false;
	const mapped: Record<string, string | null> = {};
	for (const [key, value] of Object.entries(sections)) {
		if (typeof value !== "string") {
			mapped[key] = value;
			continue;
		}
		const escaped = escapeSystemPromptSlashes(value, knownCommands);
		if (escaped !== value) {
			changed = true;
		}
		mapped[key] = escaped;
	}
	return { sections: changed ? mapped : sections, changed };
}

function escapeSystemMessage<T extends SystemMessageLike>(
	message: T,
	knownCommands: ReadonlySet<string>,
): { message: T; changed: boolean } {
	const contentRes = escapeSystemContent(message.content, knownCommands);
	const sectionsRes = message.sections ? escapeSystemSections(message.sections, knownCommands) : undefined;
	if (!contentRes.changed && !sectionsRes?.changed) {
		return { message, changed: false };
	}
	return {
		message: {
			...message,
			content: contentRes.content,
			...(sectionsRes ? { sections: sectionsRes.sections } : {}),
		},
		changed: true,
	};
}

/**
 * Turns `options.forceSystemPrompt` into an accessor that escapes every assigned string.
 *
 * Pi passes the same options object to every `before_agent_start` handler and assigns
 * `result.systemPrompt` to its `forceSystemPrompt`, so this also covers handlers that run
 * after this extension. Returns `false` if the property cannot be redefined.
 */
export function interceptForcedSystemPrompt(
	options: { forceSystemPrompt?: string },
	knownCommands: ReadonlySet<string>,
): boolean {
	const escapeValue = (value: string | undefined): string | undefined =>
		typeof value === "string" ? escapeSystemPromptSlashes(value, knownCommands) : value;
	let current = escapeValue(options.forceSystemPrompt);
	try {
		Object.defineProperty(options, "forceSystemPrompt", {
			configurable: true,
			enumerable: true,
			get: () => current,
			set: (value: string | undefined) => {
				current = escapeValue(value);
			},
		});
		return true;
	} catch {
		return false;
	}
}

export default function escapeSystemPromptSlashesExtension(pi: ExtensionAPI) {
	// Primary hook: runs before every LLM request (including mid-session model/provider
	// switches, virtual-model routing, retries, steering, and continuations) on a
	// request-scoped clone after all `before_agent_start` and `context` handlers have
	// run, without mutating session history.
	pi.on("context_with_system", (event, ctx) => {
		if (!shouldEscapeForModel(ctx.model)) {
			return;
		}
		const knownCommands = collectKnownSlashCommands(pi);
		let anyChanged = false;
		const messages = event.messages.map((message) => {
			if (message.role !== "system") {
				return message;
			}
			const result = escapeSystemMessage(message, knownCommands);
			if (result.changed) {
				anyChanged = true;
			}
			return result.message;
		});
		if (!anyChanged) {
			return;
		}
		return { messages };
	});

	// Forced-prompt hook: a `forceSystemPrompt` set by any `before_agent_start` handler is
	// projected onto the request after `context_with_system`, replacing the escaped system
	// messages. Handlers that load after this extension (e.g. one returning `{ systemPrompt }`
	// on every run) would otherwise slip through, so intercept every later assignment.
	pi.on("before_agent_start", (event, ctx) => {
		if (!shouldEscapeForModel(ctx.model)) {
			return;
		}
		const knownCommands = collectKnownSlashCommands(pi);
		const options = event.systemPromptOptions;
		if (!interceptForcedSystemPrompt(options, knownCommands)) {
			// Interception unavailable: escape whatever is forced so far.
			const forced = options.forceSystemPrompt;
			if (typeof forced === "string") {
				options.forceSystemPrompt = escapeSystemPromptSlashes(forced, knownCommands);
			}
		}
	});
}
