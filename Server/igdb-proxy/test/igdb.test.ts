import { describe, expect, it } from "vitest";
import { buildSearchQuery, IGDB_GAMES_URL, IgdbClientImpl } from "../src/igdb";
import type { RequestSpacer } from "../src/throttle";
import type { TokenProvider } from "../src/token";
import { FakeFetch, json } from "./helpers";

const EXPECTED_FIELDS =
  "name,first_release_date,summary,genres.name,involved_companies.publisher,involved_companies.company.name,multiplayer_modes.offlinemax,multiplayer_modes.offlinecoopmax";

class FakeTokens implements TokenProvider {
  readonly invalidated: string[] = [];
  private n = 1;
  async getToken(): Promise<string> {
    return `tok-${this.n}`;
  }
  async invalidate(token: string): Promise<void> {
    this.invalidated.push(token);
    this.n += 1;
  }
}

class CountingSpacer implements RequestSpacer {
  count = 0;
  async acquire(): Promise<void> {
    this.count += 1;
  }
}

const SAMPLE = [{ id: 1, name: "Time Crisis II", genres: [{ id: 5, name: "Shooter" }] }];

function setup(responder: ConstructorParameters<typeof FakeFetch>[0]) {
  const tokens = new FakeTokens();
  const spacer = new CountingSpacer();
  const fake = new FakeFetch(responder);
  const client = new IgdbClientImpl("cid", tokens, spacer, fake.fetch);
  return { tokens, spacer, fake, client };
}

describe("buildSearchQuery", () => {
  it("builds the exact Apicalypse query", () => {
    expect(buildSearchQuery({ title: "time crisis ii", platformID: 8 })).toBe(
      `search "time crisis ii"; fields ${EXPECTED_FIELDS}; where platforms = (8); limit 10;`,
    );
  });

  it("strips quotes and backslashes so the title cannot escape the string literal", () => {
    const query = buildSearchQuery({ title: 'x"; fields *; where id = 1; \\"', platformID: 52 });
    expect(query).toBe(`search "x; fields *; where id = 1; "; fields ${EXPECTED_FIELDS}; where platforms = (52); limit 10;`);
    expect(query.match(/"/g)).toHaveLength(2);
  });

  it("refuses a non-integer platform", () => {
    expect(() => buildSearchQuery({ title: "x", platformID: 8.5 })).toThrow(TypeError);
  });
});

describe("IgdbClientImpl", () => {
  it("POSTs the query with IGDB headers and returns the body unchanged", async () => {
    const raw = JSON.stringify(SAMPLE);
    const { fake, spacer, client } = setup(() => new Response(raw, { status: 200 }));
    expect(await client.search({ title: "time crisis ii", platformID: 8 })).toBe(raw);

    expect(fake.calls).toHaveLength(1);
    const call = fake.calls[0]!;
    expect(call.url).toBe(IGDB_GAMES_URL);
    expect(call.method).toBe("POST");
    expect(call.headers.get("Client-ID")).toBe("cid");
    expect(call.headers.get("Authorization")).toBe("Bearer tok-1");
    expect(call.headers.get("Accept")).toBe("application/json");
    expect(call.body).toBe(buildSearchQuery({ title: "time crisis ii", platformID: 8 }));
    expect(spacer.count).toBe(1);
  });

  it("returns an empty array as a valid result", async () => {
    const { client } = setup(() => json([]));
    expect(await client.search({ title: "nothing", platformID: 8 })).toBe("[]");
  });

  it("on 401 drops the token, fetches a new one and retries once", async () => {
    const { tokens, fake, spacer, client } = setup((call) =>
      call.headers.get("Authorization") === "Bearer tok-1" ? json({ message: "expired" }, 401) : json(SAMPLE),
    );
    expect(JSON.parse(await client.search({ title: "x", platformID: 8 }))).toEqual(SAMPLE);
    expect(tokens.invalidated).toEqual(["tok-1"]);
    expect(fake.calls.map((c) => c.headers.get("Authorization"))).toEqual(["Bearer tok-1", "Bearer tok-2"]);
    expect(spacer.count).toBe(2);
  });

  it("retries only once on repeated 401", async () => {
    const { fake, client } = setup(() => json({ message: "nope" }, 401));
    await expect(client.search({ title: "x", platformID: 8 })).rejects.toMatchObject({ status: 502 });
    expect(fake.calls).toHaveLength(2);
  });

  it.each([
    ["server error", () => json({ message: "boom" }, 500)],
    ["IGDB rate limit", () => json({ message: "slow down" }, 429)],
    ["invalid JSON", () => new Response("<html>")],
    ["non-array JSON", () => json({ message: "odd" })],
    ["network failure", () => Promise.reject(new TypeError("network"))],
  ])("maps %s to 502", async (_name, responder) => {
    const { client } = setup(responder);
    await expect(client.search({ title: "x", platformID: 8 })).rejects.toMatchObject({ status: 502 });
  });
});
