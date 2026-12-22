import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { Type } from "typebox";

const DISABLED_TOOL_NAME = "questionnaire";

export default function disableQuestionnaire(pi: ExtensionAPI) {
	// Register a hidden placeholder so extensions that lazily register
	// `questionnaire` on `session_start` (such as @firstpick/pi-extension-grill-me)
	// see it already present and skip loading their bundled implementation.
	// Hidden tools are never activated, declared to the model, or callable.
	pi.registerTool({
		name: DISABLED_TOOL_NAME,
		label: "Questionnaire (Disabled)",
		description: "Disabled placeholder for the questionnaire tool.",
		exposure: "hidden",
		parameters: Type.Object({}),
		async execute() {
			return {
				content: [{ type: "text", text: "The questionnaire tool is disabled." }],
				details: {},
			};
		},
	});

	// Belt-and-suspenders: if another extension overwrites the tool later,
	// ensure it is deactivated from the active tool set.
	const deactivate = () => {
		const active = pi.getActiveTools();
		if (!active.includes(DISABLED_TOOL_NAME)) return;
		pi.setActiveTools(active.filter((name) => name !== DISABLED_TOOL_NAME));
	};

	pi.on("session_start", deactivate);
	pi.on("before_agent_start", deactivate);
}
