// Scripted model for pi_e2e.bats. Registers the faux provider (model faux/faux-1), answers each
// model request with the next turn of the $SCENARIO script, and records every request's messages
// in $TRACE so the suite can assert the system prompt and the tools each request declares.
import { appendFileSync } from "node:fs";
import {
  fauxAssistantMessage,
  fauxProvider,
  type FauxResponseFactory,
  fauxText,
  fauxToolCall,
  type ToolCall,
} from "@earendil-works/pi-ai";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

function requiredEnvironmentVariable(name: string): string {
  const value = process.env[name];
  if (value === undefined || value === "") {
    throw new Error(`driver.ts: ${name} must be set`);
  }
  return value;
}

const SCENARIO = requiredEnvironmentVariable("SCENARIO");
const TRACE = requiredEnvironmentVariable("TRACE");

const REPO = "shopwareLabs/github-agent-tools";
const FILES_ENDPOINT = `repos/${REPO}/pulls/8/files`;

function codemodeCall(tool: string, args: Record<string, unknown>, id: string): ToolCall {
  return fauxToolCall("codemode", { code: `return await tools.${tool}(${JSON.stringify(args)});` }, { id });
}

const prView = codemodeCall("mcp__gh_tooling__pr_view", { fields: "number,title", number: 8, repo: REPO }, "pr-view-8");

const parallelPrViewsAndApiRead = fauxToolCall(
  "codemode",
  {
    code: `
const results = await Promise.all([11, 12, 13].map((number) =>
  tools.mcp__gh_tooling__pr_view({ repo: "${REPO}", number, fields: "number,title" })));
let caught = null;
try {
  await tools.mcp__gh_tooling__api_read({ endpoint: "${FILES_ENDPOINT}" });
} catch (error) {
  caught = error.message;
}
return JSON.stringify({ results, caught });
`,
  },
  { id: "codemode-script" },
);

// With block_api_tool_write, the api gate blocks this endpoint in favour of issue_comment.
const apiIssueCommentPost = fauxToolCall(
  "codemode",
  {
    code: `try { return { resolved: await tools.mcp__gh_tooling_write__api({ endpoint: "repos/${REPO}/issues/8/comments", method: "POST" }) }; } catch (error) { return { threw: error.message }; }`,
  },
  { id: "api-issue-comment-post" },
);

// Pi validates the arguments before the server runs, so a call without the required number rejects.
const issueViewWithoutNumber = fauxToolCall(
  "codemode",
  {
    code: "try { return { resolved: await tools.mcp__gh_tooling__issue_view({}) }; } catch (error) { return { threw: error.message }; }",
  },
  { id: "issue-view-without-number" },
);

// The mcp-override scenario disables the read server, so its tools are missing from the script.
const prViewOfDisabledServer = fauxToolCall(
  "codemode",
  {
    code: `try { return { resolved: await tools.mcp__gh_tooling__pr_view({ repo: "${REPO}", number: 8 }) }; } catch (error) { return { threw: error.message }; }`,
  },
  { id: "pr-view-8" },
);

const ghPrViewInBash = fauxToolCall("bash", { command: "gh pr view 8" }, { id: "bash-gh-pr-view" });

// The body is q"b\s, LF, cr, CR, `t` ${x} end. Its literal is written by hand as host-pi.md tells the
// model to: a double-quoted string with \ as \\, " as \", LF as \n and CR as \r, never JSON.stringify.
const prCommentEscaped = fauxToolCall(
  "codemode",
  {
    code: `return await tools.mcp__gh_tooling_write__pr_comment({ repo: "${REPO}", number: 8, body: "q\\"b\\\\s\\ncr\\r\`t\` \${x} end" });`,
  },
  { id: "pr-comment-escaped" },
);

// The bash gate also sees bash calls a codemode script makes.
const ghPrViewInCodemodeBash = fauxToolCall(
  "codemode",
  {
    code: 'try { return { resolved: await tools.bash({ command: "gh pr view 8" }) }; } catch (error) { return { threw: error.message }; }',
  },
  { id: "codemode-bash-gh-pr-view" },
);

const prViewNotFound = codemodeCall(
  "mcp__gh_tooling__pr_view",
  { fields: "number,title", number: 404, repo: REPO },
  "pr-view-404",
);

function codemodeNoop(id: string): ToolCall {
  return fauxToolCall("codemode", { code: "return 1;" }, { id });
}

/**
 * One assistant turn per model request; the last turn ends the run with plain text.
 */
const SCENARIOS: Record<string, (ToolCall | ToolCall[] | string)[]> = {
  codemode: [
    prView,
    parallelPrViewsAndApiRead,
    apiIssueCommentPost,
    issueViewWithoutNumber,
    ghPrViewInBash,
    prCommentEscaped,
    ghPrViewInCodemodeBash,
    prViewNotFound,
    "done",
  ],
  "environment-leak": [ghPrViewInBash, "done"],
  "mcp-override": [prViewOfDisabledServer, ghPrViewInBash, "done"],
  "tool-change": [codemodeNoop("codemode-noop-1"), codemodeNoop("codemode-noop-2"), "done"],
};

const scenarioTurns = SCENARIOS[SCENARIO];
if (scenarioTurns === undefined) {
  throw new Error(`driver.ts: unknown SCENARIO ${SCENARIO}`);
}
const turns = scenarioTurns;

// The tool-change scenario removes this tool after the first request and adds it back after the
// second, as a positive control for the suite's check that no later system message adds or removes a tool.
const TOOL_REMOVED_MID_RUN = "read";

export default function driver(pi: ExtensionAPI): void {
  const responses: FauxResponseFactory[] = turns.map((turn, index) => (context) => {
    appendFileSync(TRACE, `${JSON.stringify(context.messages)}\n`);
    if (SCENARIO === "tool-change" && index === 0) {
      pi.setActiveTools(pi.getActiveTools().filter((name) => name !== TOOL_REMOVED_MID_RUN));
    }
    if (SCENARIO === "tool-change" && index === 1) {
      pi.setActiveTools([...pi.getActiveTools(), TOOL_REMOVED_MID_RUN]);
    }
    return fauxAssistantMessage(typeof turn === "string" ? fauxText(turn) : turn);
  });
  const faux = fauxProvider();
  faux.setResponses(responses);
  pi.registerProvider(faux.provider);
}
