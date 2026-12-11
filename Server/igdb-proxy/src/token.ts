import type { Clock, Fetcher } from "./clock";
import { HttpError, UpstreamError } from "./errors";

export const TWITCH_TOKEN_URL = "https://id.twitch.tv/oauth2/token";
export const TOKEN_KV_KEY = "twitch-app-access-token";
/** Refresh when the token is within this many ms of expiring. */
export const REFRESH_MARGIN_MS = 5 * 60 * 1000;
/** KV's minimum expirationTtl, in seconds. */
const KV_MIN_TTL_SECONDS = 60;

/** The subset of a KV namespace the token provider needs. */
export interface KeyValueStore {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
  delete(key: string): Promise<void>;
}

/** Supplies a valid IGDB bearer token. */
export interface TokenProvider {
  getToken(): Promise<string>;
  /** Discards `token` (e.g. after IGDB answered 401) so the next `getToken` fetches a new one. */
  invalidate(token: string): Promise<void>;
}

interface StoredToken {
  accessToken: string;
  /** Epoch milliseconds. */
  expiresAt: number;
}

export interface TwitchCredentials {
  clientID: string;
  clientSecret: string;
}

/**
 * Client-credentials token provider with three layers:
 * in-isolate memory -> KV (shared across isolates) -> Twitch.
 * Concurrent refreshes in one isolate share a single in-flight promise.
 */
export class TwitchTokenProviderImpl implements TokenProvider {
  private cached: StoredToken | undefined;
  private inflight: Promise<string> | undefined;

  constructor(
    private readonly credentials: TwitchCredentials,
    private readonly store: KeyValueStore,
    private readonly fetcher: Fetcher,
    private readonly clock: Clock,
  ) {}

  async getToken(): Promise<string> {
    if (this.cached && this.isFresh(this.cached)) {
      return this.cached.accessToken;
    }
    if (!this.inflight) {
      this.inflight = this.load().finally(() => {
        this.inflight = undefined;
      });
    }
    return this.inflight;
  }

  async invalidate(token: string): Promise<void> {
    if (this.cached?.accessToken === token) {
      this.cached = undefined;
    }
    const stored = await this.readStore();
    if (stored?.accessToken === token) {
      await this.store.delete(TOKEN_KV_KEY);
    }
  }

  private isFresh(token: StoredToken): boolean {
    return this.clock.now() < token.expiresAt - REFRESH_MARGIN_MS;
  }

  private async load(): Promise<string> {
    const stored = await this.readStore();
    if (stored && this.isFresh(stored)) {
      this.cached = stored;
      return stored.accessToken;
    }
    const fresh = await this.requestToken();
    this.cached = fresh;
    await this.writeStore(fresh);
    return fresh.accessToken;
  }

  private async readStore(): Promise<StoredToken | undefined> {
    try {
      const raw = await this.store.get(TOKEN_KV_KEY);
      if (!raw) return undefined;
      const parsed = JSON.parse(raw) as Partial<StoredToken>;
      if (typeof parsed.accessToken === "string" && typeof parsed.expiresAt === "number") {
        return { accessToken: parsed.accessToken, expiresAt: parsed.expiresAt };
      }
    } catch {
      // A corrupt or unreachable KV entry just means we fetch a new token.
    }
    return undefined;
  }

  private async writeStore(token: StoredToken): Promise<void> {
    const ttlSeconds = Math.floor((token.expiresAt - REFRESH_MARGIN_MS - this.clock.now()) / 1000);
    if (ttlSeconds < KV_MIN_TTL_SECONDS) return;
    try {
      await this.store.put(TOKEN_KV_KEY, JSON.stringify(token), { expirationTtl: ttlSeconds });
    } catch {
      // KV is an optimisation; the in-memory token still serves this isolate.
    }
  }

  private async requestToken(): Promise<StoredToken> {
    const { clientID, clientSecret } = this.credentials;
    if (!clientID || !clientSecret) {
      throw new HttpError(500, "server is missing Twitch credentials");
    }
    const url = new URL(TWITCH_TOKEN_URL);
    url.searchParams.set("client_id", clientID);
    url.searchParams.set("client_secret", clientSecret);
    url.searchParams.set("grant_type", "client_credentials");

    let response: Response;
    try {
      response = await this.fetcher(url.toString(), { method: "POST" });
    } catch {
      throw new UpstreamError("could not reach Twitch");
    }
    if (!response.ok) {
      throw new UpstreamError(`Twitch token request failed (${response.status})`);
    }
    let body: { access_token?: unknown; expires_in?: unknown };
    try {
      body = await response.json();
    } catch {
      throw new UpstreamError("Twitch returned an invalid token response");
    }
    if (typeof body.access_token !== "string" || typeof body.expires_in !== "number") {
      throw new UpstreamError("Twitch returned an invalid token response");
    }
    return {
      accessToken: body.access_token,
      expiresAt: this.clock.now() + body.expires_in * 1000,
    };
  }
}
