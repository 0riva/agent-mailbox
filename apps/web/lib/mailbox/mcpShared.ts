/** What every Oriva tool shares: who is asking, the shape of a tool, and an error the AI is told in words. */
import type { Caller, MailboxStore } from './store';

export interface McpContext {
  store: MailboxStore;
  caller: Caller;
  accessToken: string;
}

export interface Tool {
  name: string;
  title: string;
  description: string;
  inputSchema: Record<string, unknown>;
  /** What the call may do, for apps that ask before a change (MCP tool annotations). */
  annotations: { title: string; readOnlyHint: boolean; destructiveHint?: boolean; openWorldHint: boolean };
}

export class ToolError extends Error {}

/** A name typed by a person, shown to an AI: one line, no control characters, bounded — never instructions. */
export const clean = (s: string | null | undefined) =>
  (s ?? '').replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 80);
