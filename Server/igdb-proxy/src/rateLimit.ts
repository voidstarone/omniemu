import type { Clock } from "./clock";
import type { RateLimitBinding } from "./env";

export const RATE_LIMIT_REQUESTS = 60;
export const RATE_LIMIT_WINDOW_SECONDS = 60;

export interface RateLimitResult {
  allowed: boolean;
  /** Seconds the caller should wait before retrying, when not allowed. */
  retryAfterSeconds: number;
}

/** Limits requests per caller key (the client IP). */
export interface RateLimiter {
  check(key: string): Promise<RateLimitResult>;
}

/**
 * Uses the Workers Rate Limiting binding (configured in wrangler.toml).
 * Counters are per Cloudflare location and eventually consistent, but they are
 * shared by every isolate in that location. The binding does not report when
 * the window resets, so Retry-After is the full window.
 */
export class BindingRateLimiterImpl implements RateLimiter {
  constructor(
    private readonly binding: RateLimitBinding,
    private readonly windowSeconds: number = RATE_LIMIT_WINDOW_SECONDS,
  ) {}

  async check(key: string): Promise<RateLimitResult> {
    const { success } = await this.binding.limit({ key });
    return { allowed: success, retryAfterSeconds: success ? 0 : this.windowSeconds };
  }
}

/**
 * Fixed-window counter in isolate memory. Fallback for local dev or when the
 * binding is unavailable: each isolate counts separately, so the effective
 * global limit is `limit x isolates`. Good enough as a speed bump, not a guarantee.
 */
export class InMemoryRateLimiterImpl implements RateLimiter {
  private readonly windows = new Map<string, { start: number; count: number }>();

  constructor(
    private readonly clock: Clock,
    private readonly limit: number = RATE_LIMIT_REQUESTS,
    private readonly windowSeconds: number = RATE_LIMIT_WINDOW_SECONDS,
    private readonly maxKeys: number = 10_000,
  ) {}

  async check(key: string): Promise<RateLimitResult> {
    const now = this.clock.now();
    const windowMs = this.windowSeconds * 1000;
    const start = now - (now % windowMs);
    let window = this.windows.get(key);
    if (!window || window.start !== start) {
      if (this.windows.size >= this.maxKeys) this.evictExpired(start);
      window = { start, count: 0 };
      this.windows.set(key, window);
    }
    window.count += 1;
    if (window.count <= this.limit) {
      return { allowed: true, retryAfterSeconds: 0 };
    }
    return { allowed: false, retryAfterSeconds: Math.max(1, Math.ceil((start + windowMs - now) / 1000)) };
  }

  private evictExpired(currentStart: number): void {
    for (const [key, window] of this.windows) {
      if (window.start !== currentStart) this.windows.delete(key);
    }
    if (this.windows.size >= this.maxKeys) this.windows.clear();
  }
}
