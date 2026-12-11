import type { SearchRequest } from "./validation";

/** 30 days. */
export const CACHE_TTL_SECONDS = 30 * 24 * 60 * 60;
/** Synthetic origin for cache keys; never fetched. */
const CACHE_KEY_ORIGIN = "https://igdb-proxy.cache.internal";

/** Lower-cases and collapses whitespace so equivalent titles share a cache entry. */
export function normalizeTitle(title: string): string {
  return title.trim().replace(/\s+/g, " ").toLowerCase();
}

export function cacheKeyURL({ title, platformID }: SearchRequest): string {
  const url = new URL("/v1/games/search", CACHE_KEY_ORIGIN);
  url.searchParams.set("title", normalizeTitle(title));
  url.searchParams.set("platformID", String(platformID));
  return url.toString();
}

/** Stores raw IGDB response bodies by search request. */
export interface SearchCache {
  get(request: SearchRequest): Promise<string | undefined>;
  put(request: SearchRequest, body: string): Promise<void>;
}

/** The subset of the Workers Cache API we use. */
export interface CacheLike {
  match(request: Request): Promise<Response | undefined>;
  put(request: Request, response: Response): Promise<void>;
}

/** Search cache backed by the Workers Cache API (per Cloudflare data center). */
export class CacheApiSearchCacheImpl implements SearchCache {
  constructor(
    private readonly cache: CacheLike,
    private readonly ttlSeconds: number = CACHE_TTL_SECONDS,
  ) {}

  async get(request: SearchRequest): Promise<string | undefined> {
    try {
      const hit = await this.cache.match(new Request(cacheKeyURL(request)));
      return hit ? await hit.text() : undefined;
    } catch {
      return undefined;
    }
  }

  async put(request: SearchRequest, body: string): Promise<void> {
    const response = new Response(body, {
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        "Cache-Control": `public, max-age=${this.ttlSeconds}`,
      },
    });
    try {
      await this.cache.put(new Request(cacheKeyURL(request)), response);
    } catch {
      // Caching is best effort.
    }
  }
}
