import { describe, expect, test } from "bun:test";
import { buildTracesPayload } from "../config/pi/traces-hooks";

describe("pi traces-hooks extension", () => {
  test("includes session_file when a non-empty path is provided", () => {
    expect(
      buildTracesPayload("sess-123", "/home/user/.pi/agent/sessions/p/s.jsonl")
    ).toEqual({
      session_id: "sess-123",
      session_file: "/home/user/.pi/agent/sessions/p/s.jsonl",
    });
  });

  test("omits session_file when absent or empty", () => {
    expect(buildTracesPayload("sess-123")).toEqual({
      session_id: "sess-123",
    });
    expect(buildTracesPayload("sess-123", "")).toEqual({
      session_id: "sess-123",
    });
  });
});
