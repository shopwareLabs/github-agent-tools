import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export type Handler = (event: unknown, ctx: unknown) => unknown;

export interface FakePi {
  handlers: Map<string, Handler>;
}

function noop(): void {
  // The fake pi has nothing to unsubscribe and no server to start.
}

/**
 * Registers `extension` on a fake pi that records every event handler instead of running it and
 * ignores MCP server registrations.
 */
export function registerOnFakePi(extension: (pi: ExtensionAPI) => void): FakePi {
  const handlers = new Map<string, Handler>();
  const pi = {
    on: (name: string, handler: Handler) => {
      handlers.set(name, handler);
      return noop;
    },
    registerMcpServer: noop,
  };
  extension(pi as unknown as ExtensionAPI);
  return { handlers };
}
