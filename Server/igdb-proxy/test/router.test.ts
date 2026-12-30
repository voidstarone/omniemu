import { describe, expect, it } from "vitest";
import { AppKeyVerifierImpl } from "../src/auth";
import { CacheApiSearchCacheImpl } from "../src/cache";
import { IgdbClientImpl } from "../src/igdb";
import { InMemoryRateLimiterImpl } from "../src/rateLimit";
import { Router } from "../src/router";
import { RequestSpacerImpl } from "../src/throttle";
import { TwitchTokenProviderImpl } from "../src/token";
import { FakeCache, FakeClock, FakeFetch, FakeKV, json, twitchToken, type RecordedCall } from "./helpers";

const SAMPLE = [
  {
    id: 1,
    name: "Time Crisis II",
    first_release_date: 914112000,
    genres: [{ id: 5, name: "Shooter" }],
    involved_companies: [{ id: 9, publisher: true, company: { id: 3, name: "Namco" } }],
    multiplayer_modes: [{ id: 2, offlinemax: 2, offlinecoopmax: 2 }],
  },
];

interface Options {
  appKey?: string;
  rateLimit?: number;
  igdb?: (call: RecordedCall) => Response | Promise<Response>;
  twitch?: (call: RecordedCall) => Response | Promise<Response>;
}

function setup(options: Options = {}) {
  const clock = new FakeClock();
  const fake = new FakeFetch((call) => {
    const host = new URL(call.url).host;
    if (host === "id.twitch.tv") return (options.twitch ?? (() => twitchToken("tok", 3600)))(call);
    if (host === "api.igdb.com") return (options.igdb ?? (() => json(SAMPLE)))(call);
    throw new Error(`unexpected fetch to ${call.url}`);
  });
  const tokens = new TwitchTokenProviderImpl({ clientID: "cid", clientSecret: "sec" }, new FakeKV(), fake.fetch, clock);
  const background: Promise<unknown>[] = [];
  const errors: unknown[] = [];
  const router = new Router({
    auth: new AppKeyVerifierImpl("appKey" in options ? options.appKey : "app-key"),
    rateLimiter: new InMemoryRateLimiterImpl(clock, options.rateLimit ?? 60, 60),
    cache: new CacheApiSearchCacheImpl(new FakeCache()),
    searcher: new IgdbClientImpl("cid", tokens, new RequestSpacerImpl(clock), fake.fetch),
    waitUntil: (promise) => background.push(promise),
    logError: (error) => errors.push(error),
  });
  const settle = () => Promise.all(background);
  return { router, fake, clock, settle, errors };
}

function search(body: unknown, init: { key?: string | null; ip?: string; contentType?: string } = {}): Request {
  const headers = new Headers({ "Content-Type": init.contentType ?? "application/json" });
  if (init.key !== null) headers.set("X-OmniEmu-Key", init.key ?? "app-key");
  headers.set("CF-Connecting-IP", init.ip ?? "203.0.113.7");
  return new Request("https://proxy.test/v1/games/search", {
    method: "POST",
    headers,
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

async function expectError(response: Response, status: number): Promise<string> {
  expect(response.status).toBe(status);
  expect(response.headers.get("Content-Type")).toContain("application/json");
  const body = (await response.json()) as { error?: unknown };
  expect(typeof body.error).toBe("string");
  return body.error as string;
}

describe("Router", () => {
  it("GET /v1/health returns ok", async () => {
    const { router } = setup();
    const response = await router.handle(new Request("https://proxy.test/v1/health"));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ok: true });
  });

  it("returns 404 JSON for unknown paths", async () => {
    const { router } = setup();
    await expectError(await router.handle(new Request("https://proxy.test/v1/nope")), 404);
    await expectError(await router.handle(new Request("https://proxy.test/")), 404);
  });

  it("returns 405 JSON with Allow for the wrong method", async () => {
    const { router } = setup();
    const getSearch = await router.handle(new Request("https://proxy.test/v1/games/search"));
    expect(getSearch.headers.get("Allow")).toBe("POST");
    await expectError(getSearch, 405);
    const postHealth = await router.handle(new Request("https://proxy.test/v1/health", { method: "POST" }));
    expect(postHealth.headers.get("Allow")).toBe("GET");
    await expectError(postHealth, 405);
  });

  it("passes the IGDB array through unchanged on success", async () => {
    const raw = JSON.stringify(SAMPLE);
    const { router, fake } = setup({ igdb: () => new Response(raw) });
    const response = await router.handle(search({ title: "time crisis ii", platformID: 8 }));
    expect(response.status).toBe(200);
    expect(response.headers.get("Content-Type")).toContain("application/json");
    expect(await response.text()).toBe(raw);
    expect(fake.callsTo("api.igdb.com")[0]!.body).toBe(
      'search "time crisis ii"; fields name,first_release_date,summary,genres.name,involved_companies.publisher,involved_companies.company.name,multiplayer_modes.offlinemax,multiplayer_modes.offlinecoopmax; where platforms = (8); limit 10;',
    );
  });

  it("returns an empty array as 200", async () => {
    const { router } = setup({ igdb: () => json([]) });
    const response = await router.handle(search({ title: "zzz", platformID: 8 }));
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual([]);
  });

  it("serves repeated lookups from the cache without calling IGDB", async () => {
    const { router, fake, settle } = setup();
    const first = await router.handle(search({ title: "Time Crisis II", platformID: 8 }));
    expect(first.headers.get("X-Cache")).toBe("MISS");
    await settle();
    const second = await router.handle(search({ title: "  time   crisis ii", platformID: 8 }));
    expect(second.status).toBe(200);
    expect(second.headers.get("X-Cache")).toBe("HIT");
    expect(await second.json()).toEqual(SAMPLE);
    expect(fake.callsTo("api.igdb.com")).toHaveLength(1);
    expect(fake.callsTo("id.twitch.tv")).toHaveLength(1);
  });

  it("does not cache failures", async () => {
    let fail = true;
    const { router, fake, settle } = setup({ igdb: () => (fail ? json({}, 500) : json(SAMPLE)) });
    await expectError(await router.handle(search({ title: "x", platformID: 8 })), 502);
    await settle();
    fail = false;
    expect((await router.handle(search({ title: "x", platformID: 8 }))).status).toBe(200);
    expect(fake.callsTo("api.igdb.com")).toHaveLength(2);
  });

  it("returns 401 for a missing or wrong app key", async () => {
    const { router, fake } = setup();
    await expectError(await router.handle(search({ title: "x", platformID: 8 }, { key: null })), 401);
    await expectError(await router.handle(search({ title: "x", platformID: 8 }, { key: "wrong" })), 401);
    expect(fake.calls).toHaveLength(0);
  });

  it("requires no app key when MAMER_APP_KEY is unset", async () => {
    const { router } = setup({ appKey: undefined });
    expect((await router.handle(search({ title: "x", platformID: 8 }, { key: null }))).status).toBe(200);
  });

  it.each([
    ["bad JSON", "{oops", undefined],
    ["wrong content type", { title: "x", platformID: 8 }, "text/plain"],
    ["unlisted platform", { title: "x", platformID: 6 }, undefined],
    ["empty title", { title: " ", platformID: 8 }, undefined],
    ["raw Apicalypse field", { query: "fields *;", platformID: 8 }, undefined],
  ])("returns 400 for %s", async (_name, body, contentType) => {
    const { router, fake } = setup();
    await expectError(await router.handle(search(body, { contentType })), 400);
    expect(fake.calls).toHaveLength(0);
  });

  it("returns 429 with Retry-After once a client exceeds its window", async () => {
    const { router } = setup({ rateLimit: 2 });
    expect((await router.handle(search({ title: "a", platformID: 8 }))).status).toBe(200);
    expect((await router.handle(search({ title: "b", platformID: 8 }))).status).toBe(200);
    const limited = await router.handle(search({ title: "c", platformID: 8 }));
    await expectError(limited, 429);
    expect(Number(limited.headers.get("Retry-After"))).toBeGreaterThan(0);
    // A different client is unaffected.
    expect((await router.handle(search({ title: "c", platformID: 8 }, { ip: "198.51.100.1" }))).status).toBe(200);
  });

  it("returns 502 when Twitch fails", async () => {
    const { router } = setup({ twitch: () => json({ message: "invalid client" }, 403) });
    await expectError(await router.handle(search({ title: "x", platformID: 8 })), 502);
  });

  it("returns 502 when IGDB fails", async () => {
    const { router } = setup({ igdb: () => json({ message: "down" }, 503) });
    await expectError(await router.handle(search({ title: "x", platformID: 8 })), 502);
  });

  it("recovers from an IGDB 401 by refreshing the token once", async () => {
    let tokenCount = 0;
    const { router, fake } = setup({
      twitch: () => twitchToken(`tok-${++tokenCount}`, 3600),
      igdb: (call) => (call.headers.get("Authorization") === "Bearer tok-1" ? json({}, 401) : json(SAMPLE)),
    });
    const response = await router.handle(search({ title: "x", platformID: 8 }));
    expect(response.status).toBe(200);
    expect(fake.callsTo("id.twitch.tv")).toHaveLength(2);
    expect(fake.callsTo("api.igdb.com")).toHaveLength(2);
  });

  it("maps unexpected errors to a 500 JSON body without leaking details", async () => {
    const errors: unknown[] = [];
    const router = new Router({
      auth: { verify: async () => {} },
      rateLimiter: { check: async () => ({ allowed: true, retryAfterSeconds: 0 }) },
      cache: {
        get: async () => {
          throw new Error("secret internals");
        },
        put: async () => {},
      },
      searcher: { search: async () => "[]" },
      waitUntil: () => {},
      logError: (error) => errors.push(error),
    });
    const message = await expectError(await router.handle(search({ title: "x", platformID: 8 })), 500);
    expect(message).not.toContain("secret");
    expect(errors).toHaveLength(1);
  });

  it("maps an IGDB network failure to 502", async () => {
    const { router } = setup({
      igdb: () => {
        throw new TypeError("network");
      },
    });
    await expectError(await router.handle(search({ title: "x", platformID: 8 })), 502);
  });
});

describe("Router base path", () => {
  function routerAt(basePath: string) {
    const clock = new FakeClock();
    const fake = new FakeFetch(() => json(SAMPLE));
    const tokens = new TwitchTokenProviderImpl({ clientID: "cid", clientSecret: "sec" }, new FakeKV(), fake.fetch, clock);
    return new Router({
      auth: new AppKeyVerifierImpl(undefined),
      rateLimiter: new InMemoryRateLimiterImpl(clock),
      cache: new CacheApiSearchCacheImpl(new FakeCache() as unknown as Cache),
      searcher: new IgdbClientImpl("cid", tokens, new RequestSpacerImpl(clock), fake.fetch),
      waitUntil: () => {},
      basePath,
    });
  }

  it("serves the routes under the base path only", async () => {
    const router = routerAt("/api/igdb");
    const health = await router.handle(new Request("https://omniemu.voidstar.one/api/igdb/v1/health"));
    expect(health.status).toBe(200);
    const outside = await router.handle(new Request("https://omniemu.voidstar.one/v1/health"));
    expect(outside.status).toBe(404);
    const lookalike = await router.handle(new Request("https://omniemu.voidstar.one/api/igdbx/v1/health"));
    expect(lookalike.status).toBe(404);
  });

  it("normalizes the configured base path", async () => {
    const { normalizedBasePath } = await import("../src/router");
    expect(normalizedBasePath("api/igdb/")).toBe("/api/igdb");
    expect(normalizedBasePath("/")).toBe("");
    expect(normalizedBasePath(undefined)).toBe("");
  });
});
