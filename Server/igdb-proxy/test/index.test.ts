import { afterEach, describe, expect, it, vi } from "vitest";
import type { Env } from "../src/env";
import worker from "../src/index";
import { FakeCache, FakeKV, json, twitchToken } from "./helpers";

function env(overrides: Partial<Env> = {}): Env {
  return {
    TWITCH_CLIENT_ID: "cid",
    TWITCH_CLIENT_SECRET: "sec",
    MAMER_APP_KEY: "k",
    TOKENS: new FakeKV() as unknown as KVNamespace,
    ...overrides,
  };
}

function ctx(): ExecutionContext & { waits: Promise<unknown>[] } {
  const waits: Promise<unknown>[] = [];
  return {
    waits,
    waitUntil: (promise: Promise<unknown>) => waits.push(promise),
    passThroughOnException: () => {},
    props: {},
  } as unknown as ExecutionContext & { waits: Promise<unknown>[] };
}

function search(): Request {
  return new Request("https://proxy.test/v1/games/search", {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-OmniEmu-Key": "k", "CF-Connecting-IP": "203.0.113.9" },
    body: JSON.stringify({ title: "Point Blank", platformID: 7 }),
  });
}

describe("worker entrypoint", () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("wires the modules together and uses the rate limiting binding when present", async () => {
    const fetchMock = vi.fn(async (input: RequestInfo | URL) => {
      const url = input.toString();
      return url.startsWith("https://id.twitch.tv/") ? twitchToken("tok", 3600) : json([{ id: 1, name: "Point Blank" }]);
    });
    vi.stubGlobal("fetch", fetchMock);
    vi.stubGlobal("caches", { default: new FakeCache() });
    const limit = vi.fn(async () => ({ success: true }));

    const response = await worker.fetch(search(), env({ RATE_LIMITER: { limit } }), ctx());
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual([{ id: 1, name: "Point Blank" }]);
    expect(limit).toHaveBeenCalledWith({ key: "203.0.113.9" });
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("answers health checks", async () => {
    vi.stubGlobal("caches", { default: new FakeCache() });
    const response = await worker.fetch(new Request("https://proxy.test/v1/health"), env(), ctx());
    expect(await response.json()).toEqual({ ok: true });
  });

  it("returns 500 JSON when Twitch credentials are missing", async () => {
    vi.stubGlobal("fetch", vi.fn());
    vi.stubGlobal("caches", { default: new FakeCache() });
    const response = await worker.fetch(search(), env({ TWITCH_CLIENT_ID: undefined }), ctx());
    expect(response.status).toBe(500);
    expect(await response.json()).toEqual({ error: "server is missing Twitch credentials" });
  });
});
