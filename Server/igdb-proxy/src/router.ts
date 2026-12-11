import type { AppKeyVerifier } from "./auth";
import type { SearchCache } from "./cache";
import { errorResponse, HttpError, jsonResponse } from "./errors";
import type { GameSearcher } from "./igdb";
import type { RateLimiter } from "./rateLimit";
import { parseSearchRequest } from "./validation";

export interface RouterDependencies {
  auth: AppKeyVerifier;
  rateLimiter: RateLimiter;
  cache: SearchCache;
  searcher: GameSearcher;
  /** Schedules background work (ctx.waitUntil in production). */
  waitUntil: (promise: Promise<unknown>) => void;
  /** Receives unexpected errors for logging. */
  logError?: (error: unknown) => void;
}

interface Route {
  method: string;
  handle: (request: Request) => Promise<Response>;
}

/** Maps HTTP requests to handlers and every failure to a JSON error response. */
export class Router {
  private readonly routes: Record<string, Route>;

  constructor(private readonly deps: RouterDependencies) {
    this.routes = {
      "/v1/health": { method: "GET", handle: async () => jsonResponse({ ok: true }) },
      "/v1/games/search": { method: "POST", handle: (request) => this.search(request) },
    };
  }

  async handle(request: Request): Promise<Response> {
    try {
      const { pathname } = new URL(request.url);
      const route = this.routes[pathname];
      if (!route) {
        throw new HttpError(404, "not found");
      }
      if (request.method !== route.method) {
        throw new HttpError(405, "method not allowed", { Allow: route.method });
      }
      return await route.handle(request);
    } catch (error) {
      if (error instanceof HttpError) {
        return errorResponse(error);
      }
      this.deps.logError?.(error);
      return errorResponse(new HttpError(500, "internal error"));
    }
  }

  private async search(request: Request): Promise<Response> {
    const clientIP = request.headers.get("CF-Connecting-IP") ?? "unknown";
    const limit = await this.deps.rateLimiter.check(clientIP);
    if (!limit.allowed) {
      throw new HttpError(429, "rate limit exceeded", { "Retry-After": String(limit.retryAfterSeconds) });
    }

    await this.deps.auth.verify(request);
    const searchRequest = await parseSearchRequest(request);

    const cached = await this.deps.cache.get(searchRequest);
    if (cached !== undefined) {
      return rawJSON(cached, "HIT");
    }

    const body = await this.deps.searcher.search(searchRequest);
    this.deps.waitUntil(this.deps.cache.put(searchRequest, body));
    return rawJSON(body, "MISS");
  }
}

function rawJSON(body: string, cacheStatus: "HIT" | "MISS"): Response {
  return new Response(body, {
    status: 200,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "X-Cache": cacheStatus,
    },
  });
}
