import type { CacheLike } from "../src/cache";
import type { Clock, Fetcher } from "../src/clock";
import type { KeyValueStore } from "../src/token";

/** Manual clock; `sleep` resolves immediately and records the requested delay without moving time. */
export class FakeClock implements Clock {
  readonly sleeps: number[] = [];
  constructor(public time = 1_700_000_000_000) {}
  now(): number {
    return this.time;
  }
  async sleep(ms: number): Promise<void> {
    this.sleeps.push(ms);
  }
  advance(ms: number): void {
    this.time += ms;
  }
}

export class FakeKV implements KeyValueStore {
  readonly data = new Map<string, string>();
  readonly puts: Array<{ key: string; value: string; options?: { expirationTtl?: number } }> = [];
  readonly deletes: string[] = [];
  async get(key: string): Promise<string | null> {
    return this.data.get(key) ?? null;
  }
  async put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void> {
    this.puts.push({ key, value, options });
    this.data.set(key, value);
  }
  async delete(key: string): Promise<void> {
    this.deletes.push(key);
    this.data.delete(key);
  }
}

export class FakeCache implements CacheLike {
  readonly store = new Map<string, string>();
  async match(request: Request): Promise<Response | undefined> {
    const body = this.store.get(request.url);
    return body === undefined ? undefined : new Response(body);
  }
  async put(request: Request, response: Response): Promise<void> {
    this.store.set(request.url, await response.text());
  }
}

export interface RecordedCall {
  url: string;
  method: string;
  headers: Headers;
  body: string | undefined;
}

type Responder = (call: RecordedCall) => Response | Promise<Response>;

/** A fetch double that records calls and answers via per-host responders. */
export class FakeFetch {
  readonly calls: RecordedCall[] = [];
  constructor(private readonly responder: Responder) {}

  readonly fetch: Fetcher = async (input, init) => {
    const url = input instanceof Request ? input.url : input.toString();
    const call: RecordedCall = {
      url,
      method: init?.method ?? "GET",
      headers: new Headers(init?.headers),
      body: typeof init?.body === "string" ? init.body : undefined,
    };
    this.calls.push(call);
    return this.responder(call);
  };

  callsTo(host: string): RecordedCall[] {
    return this.calls.filter((call) => new URL(call.url).host === host);
  }
}

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

export function twitchToken(accessToken: string, expiresIn = 5_000_000): Response {
  return json({ access_token: accessToken, expires_in: expiresIn, token_type: "bearer" });
}
