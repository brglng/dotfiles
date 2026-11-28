import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/**
 * Providers for which slash-command tokens in the system prompt are escaped
 * before sending. Add or remove provider IDs here as needed.
 */
export const ENABLED_PROVIDERS: readonly string[] = [
	"antigravity",
	"devin",
];

const ENABLED_PROVIDER_SET = new Set(ENABLED_PROVIDERS);

/**
 * Matches standalone slash-command tokens such as `/grill-me`, `/plan`, or
 * `/bg` while leaving file paths (`/Users/zpan/...`), URLs (`https://...`),
 * XML closing tags (`</rules>`), and fractions (`1/2`) untouched.
 *
 * Inserting U+200B (ZERO WIDTH SPACE) before `/` prevents downstream ACP/CLI
 * slash-command parsers (e.g. `agy acp`) from expanding them.
 */
const SLASH_COMMAND_RE =
	/(^|[\s`(\[{"'‘“])\/(?=[a-zA-Z][a-zA-Z0-9:_-]*(?:[\s`)\]}"'’”,.;:!?]|$))/g;

export function escapeSystemPromptSlashes(systemPrompt: string): string {
	return systemPrompt.replace(SLASH_COMMAND_RE, "$1\u200B/");
}

export default function escapeSystemPromptSlashesExtension(pi: ExtensionAPI) {
	pi.on("before_agent_start", (event, ctx) => {
		const provider = ctx.model?.provider;
		if (!provider || !ENABLED_PROVIDER_SET.has(provider)) {
			return;
		}
		const escaped = escapeSystemPromptSlashes(event.systemPrompt);
		if (escaped === event.systemPrompt) {
			return;
		}
		return {
			systemPrompt: escaped,
		};
	});
}
