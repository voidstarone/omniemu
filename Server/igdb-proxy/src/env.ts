/**
 * Minimal shape of the Workers Rate Limiting binding. Declared locally so the
 * code does not depend on a particular @cloudflare/workers-types release.
 */
export interface RateLimitBinding {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

/** Bindings and secrets the Worker receives from wrangler.toml / `wrangler secret put`. */
export interface Env {
  /** Twitch application Client ID (secret). */
  TWITCH_CLIENT_ID?: string;
  /** Twitch application Client Secret (secret). */
  TWITCH_CLIENT_SECRET?: string;
  /** Shared key the Mamer app sends in `X-OmniEmu-Key`. Unset = no key required (local dev only). */
  MAMER_APP_KEY?: string;
  /** Path prefix the Worker is routed under, e.g. "/api/igdb" (a plain var in wrangler.toml). */
  BASE_PATH?: string;
  /** KV namespace that shares the Twitch app access token across isolates. */
  TOKENS: KVNamespace;
  /** Optional Workers Rate Limiting binding. Falls back to an in-memory limiter when absent. */
  RATE_LIMITER?: RateLimitBinding;
}
