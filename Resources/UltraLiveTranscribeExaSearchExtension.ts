import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

type JsonObject = Record<string, unknown>;

type ExaConfig = {
  url: string;
  headers: Record<string, string>;
};

type McpSession = ExaConfig & {
  sessionID?: string;
};

let sessionPromise: Promise<McpSession> | undefined;
let nextRequestID = 1;

const searchParameters = {
  type: "object",
  properties: {
    query: {
      type: "string",
      minLength: 1,
      description: "A natural-language description of the ideal pages to find.",
    },
    numResults: {
      type: "number",
      minimum: 1,
      maximum: 5,
      description: "Number of results to return. Keep this between 1 and 5.",
    },
  },
  required: ["query"],
  additionalProperties: false,
} as any;

function asObject(value: unknown): JsonObject {
  return value && typeof value === "object" ? value as JsonObject : {};
}

async function loadConfig(): Promise<ExaConfig> {
  const configuredURL = process.env.EXA_MCP_URL?.trim();
  if (configuredURL) {
    return { url: configuredURL, headers: {} };
  }

  const configuredPath = process.env.EXA_MCP_CONFIG?.trim()
    || join(homedir(), ".agents", "mcp.json");
  const root = JSON.parse(await readFile(configuredPath, "utf8")) as JsonObject;
  const mcpConfig = asObject(root.mcpConfig);
  const servers = asObject(mcpConfig.mcpServers);
  const exa = asObject(servers.exa);
  const url = typeof exa.url === "string" ? exa.url.trim() : "";
  if (!url) {
    throw new Error("The Exa MCP server is not configured in ~/.agents/mcp.json.");
  }

  const rawHeaders = asObject(exa.headers);
  const headers: Record<string, string> = {};
  for (const [key, value] of Object.entries(rawHeaders)) {
    if (typeof value === "string" && !["accept", "content-type"].includes(key.toLowerCase())) {
      headers[key] = value;
    }
  }
  return { url, headers };
}

function parseJSONRPC(text: string): JsonObject | undefined {
  const candidates = text
    .split(/\r?\n/)
    .filter((line) => line.startsWith("data:"))
    .map((line) => line.slice(5).trim())
    .concat(text.trim());

  for (const candidate of candidates) {
    if (!candidate || candidate.startsWith(":")) continue;
    try {
      const value = JSON.parse(candidate);
      if (value && typeof value === "object") return value as JsonObject;
    } catch {
      // Streamable HTTP may return an SSE envelope; try the next data frame.
    }
  }
  return undefined;
}

async function postJSONRPC(
  session: McpSession,
  method: string,
  params: JsonObject | undefined,
  signal: AbortSignal | undefined,
  includeID = true,
): Promise<JsonObject | undefined> {
  const body: JsonObject = { jsonrpc: "2.0", method };
  if (includeID) body.id = nextRequestID++;
  if (params) body.params = params;

  const headers: Record<string, string> = {
    ...session.headers,
    "Content-Type": "application/json",
    "Accept": "application/json, text/event-stream",
  };
  if (session.sessionID) headers["Mcp-Session-Id"] = session.sessionID;

  const response = await fetch(session.url, {
    method: "POST",
    headers,
    body: JSON.stringify(body),
    signal,
  });
  if (!response.ok) {
    const detail = (await response.text()).slice(0, 300);
    throw new Error(`Exa MCP HTTP ${response.status}${detail ? `: ${detail}` : ""}`);
  }

  const sessionID = response.headers.get("mcp-session-id");
  if (sessionID) session.sessionID = sessionID;
  const text = await response.text();
  if (!text.trim()) return undefined;

  const message = parseJSONRPC(text);
  if (!message) throw new Error("Exa MCP returned an unreadable response.");
  if (message.error) {
    const error = asObject(message.error);
    throw new Error(`Exa MCP error: ${String(error.message || "request failed")}`);
  }
  return message;
}

async function createSession(signal: AbortSignal | undefined): Promise<McpSession> {
  const session: McpSession = await loadConfig();
  const initialized = await postJSONRPC(
    session,
    "initialize",
    {
      protocolVersion: "2025-03-26",
      capabilities: {},
      clientInfo: { name: "ultra-live-transcribe-cohost", version: "1.0" },
    },
    signal,
  );
  if (!initialized?.result) throw new Error("Exa MCP initialization returned no result.");

  try {
    await postJSONRPC(session, "notifications/initialized", {}, signal, false);
  } catch {
    // Some streamable HTTP servers return 202 with no notification body.
  }

  const listed = await postJSONRPC(session, "tools/list", {}, signal);
  const tools = Array.isArray(asObject(listed?.result).tools)
    ? asObject(listed?.result).tools as JsonObject[]
    : [];
  if (!tools.some((tool) => tool.name === "web_search_exa")) {
    throw new Error("The configured Exa MCP server does not expose web_search_exa.");
  }
  return session;
}

async function getSession(signal: AbortSignal | undefined): Promise<McpSession> {
  if (!sessionPromise) {
    sessionPromise = createSession(signal).catch((error) => {
      sessionPromise = undefined;
      throw error;
    });
  }
  return sessionPromise;
}

function formatToolResult(message: JsonObject | undefined): string {
  const result = asObject(message?.result);
  if (result.isError === true) throw new Error("Exa search returned an error.");

  const content = Array.isArray(result.content) ? result.content as JsonObject[] : [];
  const text = content
    .filter((item) => item.type === "text" && typeof item.text === "string")
    .map((item) => item.text as string)
    .join("\n\n");
  if (text.trim()) return text.trim().slice(0, 8_000);

  const structured = result.structuredContent;
  if (structured !== undefined) return JSON.stringify(structured).slice(0, 8_000);
  return "Exa returned no search results.";
}

async function searchExa(
  query: string,
  numResults: number,
  signal: AbortSignal | undefined,
): Promise<string> {
  const session = await getSession(signal);
  try {
    const response = await postJSONRPC(
      session,
      "tools/call",
      {
        name: "web_search_exa",
        arguments: { query, numResults },
      },
      signal,
    );
    return formatToolResult(response);
  } catch (error) {
    if (signal?.aborted) throw error;
    // Reconnect once if the remote MCP session expired between co-host turns.
    sessionPromise = undefined;
    const retrySession = await getSession(signal);
    const response = await postJSONRPC(
      retrySession,
      "tools/call",
      {
        name: "web_search_exa",
        arguments: { query, numResults },
      },
      signal,
    );
    return formatToolResult(response);
  }
}

export default function (pi: ExtensionAPI) {
  pi.registerTool({
    name: "web_search_exa",
    label: "Exa Search",
    description: "Search the web through the configured Exa MCP server and return concise results with URLs and highlights.",
    promptSnippet: "Search the web with Exa when current or unfamiliar facts would improve the answer",
    promptGuidelines: [
      "Use web_search_exa at most once per co-host analysis and only when it materially improves factual accuracy.",
      "Prefer a natural-language description of the ideal page over a short keyword list.",
      "Use the URLs and highlights from web_search_exa as evidence; do not invent details that are not in the transcript or results.",
    ],
    parameters: searchParameters,
    async execute(_toolCallID, params, signal) {
      if (signal?.aborted) throw new Error("Exa search cancelled.");
      const query = String((params as JsonObject).query || "").trim();
      if (!query) throw new Error("Exa search requires a non-empty query.");
      const requested = Number((params as JsonObject).numResults ?? 3);
      const numResults = Number.isFinite(requested)
        ? Math.max(1, Math.min(5, Math.floor(requested)))
        : 3;
      const text = await searchExa(query, numResults, signal);
      return {
        content: [{ type: "text", text }],
        details: { provider: "exa", tool: "web_search_exa", numResults },
      };
    },
  });
}
