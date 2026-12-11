import { describe, expect, it } from "vitest";
import { UpstreamError } from "../src/errors";
import { REFRESH_MARGIN_MS, TOKEN_KV_KEY, TwitchTokenProviderImpl } from "../src/token";
import { FakeClock, FakeFetch, FakeKV, json, twitchToken } from "./helpers";

const credentials = { clientID: "client id", clientSecret: "s3cr&t" };

function setup(responder: ConstructorParameters<typeof FakeFetch>[0] = () => twitchToken("tok-1", 3600)) {
  const clock = new FakeClock();
  const kv = new FakeKV();
  const fake = new FakeFetch(responder);
  const provider = new TwitchTokenProviderImpl(credentials, kv, fake.fetch, clock);
  return { clock, kv, fake, provider };
}

describe("TwitchTokenProviderImpl", () => {
  it("requests a client-credentials token from Twitch", async () => {
    const { fake, provider } = setup();
    expect(await provider.getToken()).toBe("tok-1");
    expect(fake.calls).toHaveLength(1);
    const call = fake.calls[0]!;
    expect(call.method).toBe("POST");
    const url = new URL(call.url);
    expect(url.origin + url.pathname).toBe("https://id.twitch.tv/oauth2/token");
    expect(url.searchParams.get("client_id")).toBe("client id");
    expect(url.searchParams.get("client_secret")).toBe("s3cr&t");
    expect(url.searchParams.get("grant_type")).toBe("client_credentials");
  });

  it("caches the token in memory", async () => {
    const { fake, provider } = setup();
    await provider.getToken();
    await provider.getToken();
    expect(fake.calls).toHaveLength(1);
  });

  it("stores the token in KV with a TTL ending at the refresh margin", async () => {
    const { kv, clock, provider } = setup();
    await provider.getToken();
    expect(kv.puts).toHaveLength(1);
    const put = kv.puts[0]!;
    expect(put.key).toBe(TOKEN_KV_KEY);
    expect(JSON.parse(put.value)).toEqual({ accessToken: "tok-1", expiresAt: clock.now() + 3600_000 });
    expect(put.options?.expirationTtl).toBe(3600 - 300);
  });

  it("reuses a fresh token from KV without calling Twitch (new isolate)", async () => {
    const { kv, clock, fake, provider } = setup();
    kv.data.set(TOKEN_KV_KEY, JSON.stringify({ accessToken: "from-kv", expiresAt: clock.now() + 3600_000 }));
    expect(await provider.getToken()).toBe("from-kv");
    expect(fake.calls).toHaveLength(0);
  });

  it("ignores a KV token that is within the refresh margin", async () => {
    const { kv, clock, fake, provider } = setup();
    kv.data.set(TOKEN_KV_KEY, JSON.stringify({ accessToken: "stale", expiresAt: clock.now() + REFRESH_MARGIN_MS - 1 }));
    expect(await provider.getToken()).toBe("tok-1");
    expect(fake.calls).toHaveLength(1);
  });

  it("ignores a corrupt KV entry", async () => {
    const { kv, provider } = setup();
    kv.data.set(TOKEN_KV_KEY, "{not json");
    expect(await provider.getToken()).toBe("tok-1");
  });

  it("refreshes when within 5 minutes of expiry", async () => {
    let n = 0;
    const { clock, kv, fake, provider } = setup(() => twitchToken(`tok-${++n}`, 3600));
    expect(await provider.getToken()).toBe("tok-1");

    clock.advance(3600_000 - REFRESH_MARGIN_MS - 1);
    expect(await provider.getToken()).toBe("tok-1");
    expect(fake.calls).toHaveLength(1);

    clock.advance(1);
    kv.data.clear(); // KV entry would have expired via its TTL by now
    expect(await provider.getToken()).toBe("tok-2");
    expect(fake.calls).toHaveLength(2);
  });

  it("coalesces concurrent refreshes into one Twitch request", async () => {
    let release!: () => void;
    const gate = new Promise<void>((resolve) => (release = resolve));
    const { fake, provider } = setup(async () => {
      await gate;
      return twitchToken("shared", 3600);
    });
    const pending = Promise.all([provider.getToken(), provider.getToken(), provider.getToken()]);
    await Promise.resolve();
    release();
    expect(await pending).toEqual(["shared", "shared", "shared"]);
    expect(fake.calls).toHaveLength(1);
  });

  it("invalidate drops the token from memory and KV so the next call refetches", async () => {
    let n = 0;
    const { kv, fake, provider } = setup(() => twitchToken(`tok-${++n}`, 3600));
    await provider.getToken();
    await provider.invalidate("tok-1");
    expect(kv.deletes).toEqual([TOKEN_KV_KEY]);
    expect(await provider.getToken()).toBe("tok-2");
    expect(fake.calls).toHaveLength(2);
  });

  it("invalidate leaves a newer token in place", async () => {
    const { kv, provider } = setup();
    await provider.getToken();
    await provider.invalidate("some-older-token");
    expect(kv.deletes).toEqual([]);
    expect(await provider.getToken()).toBe("tok-1");
  });

  it("does not cache a failed refresh", async () => {
    let fail = true;
    const { provider } = setup(() => (fail ? json({ message: "nope" }, 500) : twitchToken("ok", 3600)));
    await expect(provider.getToken()).rejects.toBeInstanceOf(UpstreamError);
    fail = false;
    expect(await provider.getToken()).toBe("ok");
  });

  it.each([
    ["HTTP error", () => json({ status: 400 }, 400)],
    ["malformed body", () => new Response("not json")],
    ["missing fields", () => json({ token_type: "bearer" })],
    ["network failure", () => Promise.reject(new TypeError("network"))],
  ])("maps a Twitch %s to UpstreamError (502)", async (_name, responder) => {
    const { provider } = setup(responder);
    await expect(provider.getToken()).rejects.toMatchObject({ status: 502 });
  });

  it("fails with 500 when credentials are not configured", async () => {
    const provider = new TwitchTokenProviderImpl(
      { clientID: "", clientSecret: "" },
      new FakeKV(),
      new FakeFetch(() => twitchToken("x")).fetch,
      new FakeClock(),
    );
    await expect(provider.getToken()).rejects.toMatchObject({ status: 500 });
  });

  it("still serves the token when KV writes fail", async () => {
    const clock = new FakeClock();
    const kv = new FakeKV();
    kv.put = async () => {
      throw new Error("kv down");
    };
    const provider = new TwitchTokenProviderImpl(credentials, kv, new FakeFetch(() => twitchToken("t", 3600)).fetch, clock);
    expect(await provider.getToken()).toBe("t");
  });
});
