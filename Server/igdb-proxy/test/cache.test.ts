import { describe, expect, it } from "vitest";
import { CACHE_TTL_SECONDS, CacheApiSearchCacheImpl, cacheKeyURL, normalizeTitle, type CacheLike } from "../src/cache";
import { FakeCache } from "./helpers";

describe("cache keys", () => {
  it("normalises case and whitespace", () => {
    expect(normalizeTitle("  Time   CRISIS\tII ")).toBe("time crisis ii");
    expect(cacheKeyURL({ title: "Time Crisis II", platformID: 8 })).toBe(
      cacheKeyURL({ title: "time  crisis ii", platformID: 8 }),
    );
  });

  it("separates platforms", () => {
    expect(cacheKeyURL({ title: "x", platformID: 8 })).not.toBe(cacheKeyURL({ title: "x", platformID: 7 }));
  });

  it("encodes titles safely in the key URL", () => {
    const url = new URL(cacheKeyURL({ title: "a&platformID=7", platformID: 8 }));
    expect(url.searchParams.get("title")).toBe("a&platformid=7");
    expect(url.searchParams.get("platformID")).toBe("8");
  });
});

describe("CacheApiSearchCacheImpl", () => {
  it("returns undefined on a miss and the stored body on a hit", async () => {
    const cache = new CacheApiSearchCacheImpl(new FakeCache());
    expect(await cache.get({ title: "x", platformID: 8 })).toBeUndefined();
    await cache.put({ title: "X", platformID: 8 }, "[1]");
    expect(await cache.get({ title: "x", platformID: 8 })).toBe("[1]");
  });

  it("stores responses with a 30-day Cache-Control", async () => {
    let stored: Response | undefined;
    const spy: CacheLike = {
      match: async () => undefined,
      put: async (_request, response) => {
        stored = response;
      },
    };
    await new CacheApiSearchCacheImpl(spy).put({ title: "x", platformID: 8 }, "[]");
    expect(CACHE_TTL_SECONDS).toBe(2_592_000);
    expect(stored?.headers.get("Cache-Control")).toBe("public, max-age=2592000");
  });

  it("treats cache failures as misses", async () => {
    const broken: CacheLike = {
      match: async () => {
        throw new Error("down");
      },
      put: async () => {
        throw new Error("down");
      },
    };
    const cache = new CacheApiSearchCacheImpl(broken);
    expect(await cache.get({ title: "x", platformID: 8 })).toBeUndefined();
    await expect(cache.put({ title: "x", platformID: 8 }, "[]")).resolves.toBeUndefined();
  });
});
