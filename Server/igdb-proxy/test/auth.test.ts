import { describe, expect, it } from "vitest";
import { AppKeyVerifierImpl, constantTimeEqual } from "../src/auth";

function request(key?: string): Request {
  const headers = new Headers();
  if (key !== undefined) headers.set("X-OmniEmu-Key", key);
  return new Request("https://proxy.test/v1/games/search", { method: "POST", headers });
}

describe("constantTimeEqual", () => {
  it("compares equal and unequal strings, including different lengths", async () => {
    expect(await constantTimeEqual("secret", "secret")).toBe(true);
    expect(await constantTimeEqual("secret", "secreT")).toBe(false);
    expect(await constantTimeEqual("secret", "secret-longer")).toBe(false);
    expect(await constantTimeEqual("", "")).toBe(true);
  });
});

describe("AppKeyVerifierImpl", () => {
  it("accepts the configured key", async () => {
    await expect(new AppKeyVerifierImpl("k3y").verify(request("k3y"))).resolves.toBeUndefined();
  });

  it("rejects a missing key with 401", async () => {
    await expect(new AppKeyVerifierImpl("k3y").verify(request())).rejects.toMatchObject({ status: 401 });
  });

  it("rejects a wrong key with 401", async () => {
    await expect(new AppKeyVerifierImpl("k3y").verify(request("nope"))).rejects.toMatchObject({ status: 401 });
  });

  it("requires no key when the secret is unset or empty (local dev)", async () => {
    await expect(new AppKeyVerifierImpl(undefined).verify(request())).resolves.toBeUndefined();
    await expect(new AppKeyVerifierImpl("").verify(request("anything"))).resolves.toBeUndefined();
  });
});
