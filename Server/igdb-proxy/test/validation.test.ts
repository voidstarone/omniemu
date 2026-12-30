import { describe, expect, it } from "vitest";
import { HttpError } from "../src/errors";
import { ALLOWED_PLATFORM_IDS, parseSearchRequest, sanitizeTitle, validateSearchBody } from "../src/validation";

function expect400(fn: () => unknown): void {
  try {
    fn();
  } catch (error) {
    expect(error).toBeInstanceOf(HttpError);
    expect((error as HttpError).status).toBe(400);
    return;
  }
  throw new Error("expected HttpError 400");
}

function post(body: string, contentType = "application/json"): Request {
  return new Request("https://proxy.test/v1/games/search", {
    method: "POST",
    headers: { "Content-Type": contentType },
    body,
  });
}

describe("validateSearchBody", () => {
  it("accepts a valid body and trims the title", () => {
    expect(validateSearchBody({ title: "  time crisis ii ", platformID: 8 })).toEqual({
      title: "time crisis ii",
      platformID: 8,
    });
  });

  it("accepts every allowlisted platform", () => {
    const ids = [52, 7, 8, 9, 19, 18, 33, 22, 24, 4, 29, 64, 35, 78, 32, 86, 150, 59, 66, 60, 61, 119, 120, 13, 21, 5];
    expect([...ALLOWED_PLATFORM_IDS].sort()).toEqual([...ids].sort());
    for (const platformID of ids) {
      expect(validateSearchBody({ title: "x", platformID }).platformID).toBe(platformID);
    }
  });

  it.each([
    ["non-object", "hello"],
    ["null", null],
    ["array", [1]],
    ["missing title", { platformID: 8 }],
    ["numeric title", { title: 5, platformID: 8 }],
    ["empty title", { title: "", platformID: 8 }],
    ["whitespace title", { title: "   ", platformID: 8 }],
    ["title over 200 chars", { title: "a".repeat(201), platformID: 8 }],
    ["title of only quotes and backslashes", { title: '"\\"', platformID: 8 }],
    ["missing platformID", { title: "x" }],
    ["string platformID", { title: "x", platformID: "8" }],
    ["fractional platformID", { title: "x", platformID: 8.5 }],
    ["unlisted platformID", { title: "x", platformID: 6 }],
    ["negative platformID", { title: "x", platformID: -8 }],
  ])("rejects %s", (_name, body) => {
    expect400(() => validateSearchBody(body));
  });

  it("accepts exactly 200 characters after trimming", () => {
    expect(validateSearchBody({ title: ` ${"a".repeat(200)} `, platformID: 8 }).title).toHaveLength(200);
  });
});

describe("sanitizeTitle", () => {
  it("strips quotes and backslashes", () => {
    expect(sanitizeTitle('a"b\\c')).toBe("abc");
  });

  it("replaces control characters with spaces", () => {
    expect(sanitizeTitle("a\nb\tc\u0000")).toBe("a b c");
  });
});

describe("parseSearchRequest", () => {
  it("parses a JSON body", async () => {
    await expect(parseSearchRequest(post('{"title":"Point Blank","platformID":7}'))).resolves.toEqual({
      title: "Point Blank",
      platformID: 7,
    });
  });

  it("accepts a charset parameter on the content type", async () => {
    const request = post('{"title":"x","platformID":7}', "application/json; charset=utf-8");
    await expect(parseSearchRequest(request)).resolves.toMatchObject({ platformID: 7 });
  });

  it("rejects a non-JSON content type", async () => {
    await expect(parseSearchRequest(post('{"title":"x","platformID":7}', "text/plain"))).rejects.toMatchObject({
      status: 400,
    });
  });

  it("rejects malformed JSON", async () => {
    await expect(parseSearchRequest(post("{nope"))).rejects.toMatchObject({ status: 400 });
  });

  it("rejects oversized bodies", async () => {
    const body = JSON.stringify({ title: "x", platformID: 7, pad: "a".repeat(5000) });
    await expect(parseSearchRequest(post(body))).rejects.toMatchObject({ status: 400, message: "body too large" });
  });
});
